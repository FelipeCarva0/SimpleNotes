import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../repositories/conversation_repository.dart';
import '../services/edit_draft_store.dart';
import '../utils/text_lists.dart';

class MessageEditorScreen extends ConsumerStatefulWidget {
  final Message message;

  const MessageEditorScreen({super.key, required this.message});

  @override
  ConsumerState<MessageEditorScreen> createState() =>
      _MessageEditorScreenState();
}

class _MessageEditorScreenState extends ConsumerState<MessageEditorScreen>
    with WidgetsBindingObserver {
  final _controller = TextEditingController();
  final _undo = UndoHistoryController();
  Timer? _debounce;
  late final ConversationRepository _repo;
  String _original = '';
  bool _loading = true;
  bool _protected = false;
  bool _saving = false;

  bool get _dirty => !_loading && _controller.text != _original;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(conversationRepositoryProvider);
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onChanged);
    _load();
  }

  Future<void> _load() async {
    _original = widget.message.conteudoTexto ?? '';
    _controller.text = _original;
    final conversation = await _repo.getById(widget.message.conversationId);
    if (!mounted) return;
    _protected = conversation?.protegidoPorSenha ?? false;

    if (!_protected) {
      final draft = await EditDraftStore.read(widget.message.id);
      if (!mounted) return;
      if (draft != null) _controller.text = draft;
    }

    setState(() => _loading = false);
    _undo.value = UndoHistoryValue.empty;
    if (_protected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Conversa protegida: a edição não será salva como rascunho.',
              ),
            ),
          );
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_protected) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      if (mounted) Navigator.of(context).pop(false);
    } else if (state == AppLifecycleState.resumed) {
      if (!_repo.isUnlocked(widget.message.conversationId) && mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }

  void _onChanged() {
    if (_loading) return;
    setState(() {});
    _debounce?.cancel();
    if (_protected) return;
    _debounce = Timer(const Duration(milliseconds: 600), () {
      if (_controller.text == _original) {
        EditDraftStore.delete(widget.message.id);
      } else {
        EditDraftStore.save(widget.message.id, _controller.text);
      }
    });
  }

  Future<void> _save() async {
    if (_saving || _loading) return;
    setState(() => _saving = true);
    _debounce?.cancel();
    try {
      await _repo.updateMessageContent(
        widget.message.id,
        _controller.text.trim(),
      );
      await EditDraftStore.delete(widget.message.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Erro ao salvar mensagem: $e');
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível salvar a mensagem.')),
        );
      }
    }
  }

  Future<void> _confirmExit() async {
    if (!_dirty) {
      Navigator.pop(context, false);
      return;
    }
    if (_protected) {
      Navigator.pop(context, false);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Alterações não salvas'),
        content: const Text('Deseja salvar as alterações desta mensagem?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'keep'),
            child: const Text('Continuar editando'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'discard'),
            child: const Text('Descartar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'save'),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'save') {
      await _save();
    } else if (choice == 'discard') {
      _debounce?.cancel();
      await EditDraftStore.delete(widget.message.id);
      if (mounted) Navigator.pop(context, false);
    }
  }

  void _applyPrefix(String prefix) {
    setState(() {
      if (prefix == 'remove') {
        _controller.value = TextLists.removePrefix(_controller.value);
      } else if (prefix == 'renumber') {
        _controller.value = TextLists.renumber(_controller.value);
      } else {
        _controller.value = TextLists.applyPrefix(_controller.value, prefix);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounce?.cancel();
    _controller.removeListener(_onChanged);
    _controller.dispose();
    _undo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _saving) return;
        _confirmExit();
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Editar mensagem'),
          actions: [
            ValueListenableBuilder<UndoHistoryValue>(
              valueListenable: _undo,
              builder: (context, value, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.undo),
                    tooltip: 'Desfazer',
                    onPressed: value.canUndo ? _undo.undo : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.redo),
                    tooltip: 'Refazer',
                    onPressed: value.canRedo ? _undo.redo : null,
                  ),
                ],
              ),
            ),
            IconButton(
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              tooltip: 'Salvar',
              onPressed: (_dirty && !_saving) ? _save : null,
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  _ListFormatBar(onPrefix: _applyPrefix),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      undoController: _undo,
                      autofocus: true,
                      enabled: !_saving,
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      keyboardType: TextInputType.multiline,
                      textAlignVertical: TextAlignVertical.top,
                      inputFormatters: [ListContinuationFormatter()],
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        contentPadding: EdgeInsets.all(16),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _ListFormatBar extends StatelessWidget {
  final ValueChanged<String> onPrefix;

  const _ListFormatBar({required this.onPrefix});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          TextButton(onPressed: () => onPrefix('-'), child: const Text('-')),
          TextButton(onPressed: () => onPrefix('•'), child: const Text('•')),
          TextButton(onPressed: () => onPrefix('1.'), child: const Text('1.')),
          TextButton(
            onPressed: () => onPrefix('remove'),
            child: const Text('Remover'),
          ),
          TextButton(
            onPressed: () => onPrefix('renumber'),
            child: const Text('Renumerar'),
          ),
        ],
      ),
    );
  }
}
