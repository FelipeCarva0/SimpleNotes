import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../repositories/new_message.dart';
import '../utils/text_normalize.dart';

Future<String?> showEnvelopePickerSheet(
  BuildContext context, {
  required String conversationId,
  required List<Message> envelopes,
  Set<String> excludedEnvelopeIds = const {},
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _EnvelopePickerSheet(
      conversationId: conversationId,
      envelopes: envelopes,
      excludedEnvelopeIds: excludedEnvelopeIds,
    ),
  );
}

class _EnvelopePickerSheet extends ConsumerStatefulWidget {
  final String conversationId;
  final List<Message> envelopes;
  final Set<String> excludedEnvelopeIds;

  const _EnvelopePickerSheet({
    required this.conversationId,
    required this.envelopes,
    required this.excludedEnvelopeIds,
  });

  @override
  ConsumerState<_EnvelopePickerSheet> createState() =>
      _EnvelopePickerSheetState();
}

class _EnvelopePickerSheetState extends ConsumerState<_EnvelopePickerSheet> {
  final _searchController = TextEditingController();
  String _query = '';
  bool _creating = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Message> get _eligibleEnvelopes =>
      widget.envelopes
          .where(
            (envelope) => !widget.excludedEnvelopeIds.contains(envelope.id),
          )
          .toList()
        ..sort(_compareMessages);

  static int _compareMessages(Message left, Message right) {
    final byPosition = left.position.compareTo(right.position);
    return byPosition != 0 ? byPosition : left.id.compareTo(right.id);
  }

  List<_EnvelopeOption> _options() {
    final eligible = _eligibleEnvelopes;
    final byId = {for (final envelope in eligible) envelope.id: envelope};
    final children = <String?, List<Message>>{};
    for (final envelope in eligible) {
      final parentId = byId.containsKey(envelope.envelopeId)
          ? envelope.envelopeId
          : null;
      (children[parentId] ??= []).add(envelope);
    }
    for (final group in children.values) {
      group.sort(_compareMessages);
    }

    final query = normalizeText(_query.trim());
    final options = <_EnvelopeOption>[];
    if (query.isNotEmpty) {
      for (final envelope in eligible) {
        final path = <String>[];
        var current = envelope;
        final seen = <String>{};
        while (seen.add(current.id)) {
          path.insert(0, current.conteudoTexto ?? 'Envelope');
          final parent = byId[current.envelopeId];
          if (parent == null) break;
          current = parent;
        }
        final pathLabel = path.join(' › ');
        if (normalizeText(pathLabel).contains(query)) {
          options.add(
            _EnvelopeOption(
              message: envelope,
              depth: 0,
              path: pathLabel == envelope.conteudoTexto ? null : pathLabel,
            ),
          );
        }
      }
      return options;
    }

    void addChildren(String? parentId, int depth, Set<String> visited) {
      for (final envelope in children[parentId] ?? const <Message>[]) {
        if (!visited.add(envelope.id)) continue;
        options.add(_EnvelopeOption(message: envelope, depth: depth));
        addChildren(envelope.id, depth + 1, visited);
      }
    }

    addChildren(null, 0, {});
    return options;
  }

  Future<void> _createAndPick() async {
    if (_creating) return;
    var enteredName = '';
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Novo envelope'),
        content: TextField(
          autofocus: true,
          onChanged: (value) => enteredName = value,
          decoration: const InputDecoration(labelText: 'Nome'),
          textCapitalization: TextCapitalization.sentences,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, enteredName.trim()),
            child: const Text('Criar'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;

    setState(() => _creating = true);
    try {
      final id = (await ref.read(conversationRepositoryProvider).appendMessages(
        widget.conversationId,
        [NewMessage.envelope(name.trim())],
      )).single;
      if (mounted) Navigator.pop(context, id);
    } catch (error) {
      debugPrint('Erro ao criar envelope para seleção: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Não foi possível criar o envelope.')),
        );
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = _options();
    final maxHeight = MediaQuery.sizeOf(context).height * 0.8;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    labelText: 'Buscar envelope',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Limpar busca',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.close),
                          ),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              ListTile(
                leading: _creating
                    ? const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.create_new_folder_outlined),
                title: const Text('Novo envelope'),
                enabled: !_creating,
                onTap: _creating ? null : _createAndPick,
              ),
              const Divider(height: 1),
              Expanded(
                child: options.isEmpty
                    ? const Center(child: Text('Nenhum envelope disponível.'))
                    : ListView.builder(
                        itemCount: options.length,
                        itemBuilder: (context, index) {
                          final option = options[index];
                          return ListTile(
                            contentPadding: EdgeInsetsDirectional.fromSTEB(
                              16 + option.depth * 20,
                              0,
                              16,
                              0,
                            ),
                            leading: const Icon(Icons.folder_outlined),
                            title: Text(
                              option.message.conteudoTexto ?? 'Envelope',
                            ),
                            subtitle: option.path == null
                                ? null
                                : Text(
                                    option.path!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                            onTap: () =>
                                Navigator.pop(context, option.message.id),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EnvelopeOption {
  final Message message;
  final int depth;
  final String? path;

  const _EnvelopeOption({
    required this.message,
    required this.depth,
    this.path,
  });
}
