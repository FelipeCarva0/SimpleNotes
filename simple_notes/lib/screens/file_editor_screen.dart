import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../repositories/conversation_repository.dart';
import '../services/edit_draft_store.dart';
import '../storage/media_storage.dart';
import '../utils/file_kind.dart';
import '../utils/text_encoding.dart';
import '../widgets/file_viewers.dart' show UnsupportedView;
import '../widgets/highlighted_text.dart'
    show externalUriForHref, openExternalLink;
import '../l10n/translations.dart';
import '../widgets/landscape_form_dialog.dart';

/// Sprint 11 (RF15) — editor de texto/Markdown/código. Tela separada do
/// visualizador (invariante 47). Salvar só troca os bytes e o tamanho
/// (invariante 48); o rascunho nunca substitui o arquivo (invariante 49).
class FileEditorScreen extends ConsumerStatefulWidget {
  final Message message;
  final VoidCallback onOpenExternal;
  const FileEditorScreen({
    super.key,
    required this.message,
    required this.onOpenExternal,
  });

  @override
  ConsumerState<FileEditorScreen> createState() => _FileEditorScreenState();
}

class _FileEditorScreenState extends ConsumerState<FileEditorScreen>
    with WidgetsBindingObserver {
  // Guardados no initState: dispose/ciclo de vida não dependem de `ref`
  // (invariante 43).
  late final ConversationRepository _repo;
  late final MediaStorage _storage;
  late final bool _isMarkdown;

  final _controller = TextEditingController();
  final _undo = UndoHistoryController();
  Timer? _debounce;

  DecodedText? _decoded;
  String _original = '';
  String? _refusal;
  bool _loading = true;
  bool _saving = false;
  bool _preview = false;
  bool _protected = false;

  bool get _dirty => !_loading && _controller.text != _original;
  String get _id => widget.message.id;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(conversationRepositoryProvider);
    _storage = ref.read(mediaStorageProvider);
    _isMarkdown = fileKindOf(widget.message) == FileKind.markdown;
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onChanged);
    _load();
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

  // ---------------------------------------------------------------
  // Carregar (com as travas de segurança do 11.4)
  // ---------------------------------------------------------------

  Future<void> _load() async {
    // Nota protegida: rascunho só em memória (invariante 67, mesma
    // regra da folha) — nada de texto puro em disco.
    final conv = await _repo.getById(widget.message.conversationId);
    _protected = conv?.protegidoPorSenha ?? false;
    if (!mounted) return;
    final path = widget.message.arquivoPath;
    if (path == null) return _refuse(tr('Arquivo indisponível.'));

    final file = await _storage.resolve(path);
    if (!await file.exists()) return _refuse(tr('Arquivo indisponível.'));

    // Checa o tamanho ANTES de ler tudo para a memória.
    if (await file.length() > kMaxEditBytes) {
      return _refuse(
        tr('Arquivo maior que 1 MB: não pode ser editado aqui (salvar ') +
        tr('poderia truncar o conteúdo).'),
      );
    }

    final result = decodeForEdit(await file.readAsBytes());
    final decoded = result.value;
    if (decoded == null) {
      return _refuse(switch (result.refusal!) {
        EditRefusal.tooLarge =>
          tr('Arquivo maior que 1 MB: não pode ser editado aqui.'),
        EditRefusal.binary => tr('O arquivo parece binário, não texto.'),
        EditRefusal.invalidUtf8 =>
          tr('O arquivo não é UTF-8 válido; salvar poderia corrompê-lo.'),
      });
    }
    if (!mounted) return;

    _decoded = decoded;
    _original = decoded.text;
    _controller.text = decoded.text;

    // Rascunho pendente (ex.: nota bloqueou no meio da edição).
    final draft = await EditDraftStore.read(_id, allowDisk: !_protected);
    if (!mounted) return;
    if (draft != null && draft != _original) {
      final restore = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => StandardDialog(
          icon: Icons.history,
          title: Text(tr('Restaurar rascunho?')),
          content: Text(
            tr('Há uma edição não salva deste arquivo. O arquivo original ') +
            tr('continua intacto.'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Descartar')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Restaurar')),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (restore == true) {
        _controller.text = draft;
      } else {
        await EditDraftStore.delete(_id);
      }
    }

    setState(() => _loading = false);
  }

  void _refuse(String reason) {
    if (!mounted) return;
    setState(() {
      _refusal = reason;
      _loading = false;
    });
  }

  // ---------------------------------------------------------------
  // Edição / rascunho
  // ---------------------------------------------------------------

  void _onChanged() {
    if (_loading) return;
    setState(() {}); // atualiza o estado "sujo" (botão Salvar)
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), () {
      if (_controller.text != _original) {
        EditDraftStore.save(
          _id,
          _controller.text,
          persistToDisk: !_protected,
        );
      } else {
        EditDraftStore.delete(_id);
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // Grava já o que está na tela: se a nota bloquear em background,
      // nada se perde (o arquivo original não é tocado).
      if (_dirty) {
        _debounce?.cancel();
        unawaited(
          EditDraftStore.save(
            _id,
            _controller.text,
            persistToDisk: !_protected,
          ),
        );
      }
    } else if (state == AppLifecycleState.resumed) {
      _checkLock();
    }
  }

  /// Mesma regra do FileViewerScreen (invariante 33): nota protegida que
  /// perdeu a chave => fecha até a Home. O rascunho já está em disco.
  Future<void> _checkLock() async {
    final conv = await _repo.getById(widget.message.conversationId);
    if (!mounted) return;
    if (conv != null && conv.protegidoPorSenha && !_repo.isUnlocked(conv.id)) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  // ---------------------------------------------------------------
  // Salvar / sair
  // ---------------------------------------------------------------

  Future<void> _save() async {
    final decoded = _decoded;
    if (_saving || decoded == null) return;
    setState(() => _saving = true);
    _debounce?.cancel();
    try {
      final bytes = encodeForSave(_controller.text, decoded);
      await _repo.updateAttachmentContent(_id, bytes);
      await EditDraftStore.delete(_id);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Erro ao salvar arquivo editado: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tr('Não foi possível salvar o arquivo.'))),
        );
    }
  }

  Future<void> _confirmExit() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.save_outlined,
        title: Text(tr('Alterações não salvas')),
        content: Text(tr('Deseja salvar as alterações neste arquivo?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'keep'),
            child: Text(tr('Continuar editando')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'discard'),
            child: Text(tr('Descartar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'save'),
            child: Text(tr('Salvar')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'save') {
      await _save();
    } else if (choice == 'discard') {
      _debounce?.cancel();
      await EditDraftStore.delete(_id);
      if (mounted) Navigator.pop(context, false);
    }
  }

  // ---------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final title = widget.message.arquivoNomeExibicao ??
        widget.message.arquivoNomeOriginal ??
        tr('Arquivo');

    return PopScope(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _saving) return;
        _confirmExit();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Editar: $title'), overflow: TextOverflow.ellipsis),
          actions: [
            if (_refusal == null && !_loading) ...[
              ValueListenableBuilder<UndoHistoryValue>(
                valueListenable: _undo,
                builder: (context, v, _) => Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.undo),
                      tooltip: tr('Desfazer'),
                      onPressed: v.canUndo ? _undo.undo : null,
                    ),
                    IconButton(
                      icon: const Icon(Icons.redo),
                      tooltip: tr('Refazer'),
                      onPressed: v.canRedo ? _undo.redo : null,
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
                tooltip: tr('Salvar'),
                onPressed: (_dirty && !_saving) ? _save : null,
              ),
            ],
          ],
        ),
        body: _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());

    if (_refusal != null) {
      return UnsupportedView(
        reason: _refusal!,
        onOpenExternal: widget.onOpenExternal,
      );
    }

    return Column(
      children: [
        if (_isMarkdown)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            // Em fonte grande ocupa a largura toda e os rótulos
            // dividem o espaço (antes estourava a tela).
            child: SizedBox(
              width: MediaQuery.textScalerOf(context).scale(1) > 1.3
                  ? double.infinity
                  : null,
              child: SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: false,
                  icon: Icon(Icons.edit_outlined),
                  label: Text(
                    tr('Editar'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ButtonSegment(
                  value: true,
                  icon: Icon(Icons.visibility_outlined),
                  label: Text(
                    tr('Visualizar'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              selected: {_preview},
              onSelectionChanged: (s) => setState(() => _preview = s.first),
              ),
            ),
          ),
        Expanded(
          child: Stack(
            children: [
              // O TextField fica sempre montado (preserva foco e histórico
              // de desfazer); a prévia o cobre quando ativa.
              Offstage(
                offstage: _preview,
                child: TextField(
                  controller: _controller,
                  undoController: _undo,
                  enabled: !_saving,
                  maxLines: null,
                  expands: true,
                  keyboardType: TextInputType.multiline,
                  textAlignVertical: TextAlignVertical.top,
                  autocorrect: false,
                  enableSuggestions: false,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    height: 1.35,
                  ),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.all(12),
                  ),
                ),
              ),
              if (_preview)
                Markdown(
                  data: _controller.text,
                  selectable: true,
                  padding: const EdgeInsets.all(16),
                  onTapLink: (text, href, title) {
                    // Mesmo comportamento do visualizador: site abre
                    // no navegador externo; âncora/caminho relativo
                    // só mostra o destino, sem sair do app.
                    final uri = externalUriForHref(href);
                    if (uri != null) {
                      openExternalLink(context, uri);
                      return;
                    }
                    if (href == null) return;
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(SnackBar(content: Text(href)));
                  },
                  imageBuilder: (uri, title, alt) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      '[imagem: ${(alt != null && alt.isNotEmpty) ? alt : uri.toString()}]',
                      style: TextStyle(
                        fontStyle: FontStyle.italic,
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}