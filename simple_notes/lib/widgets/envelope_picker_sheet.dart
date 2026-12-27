import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../repositories/new_message.dart';
import '../utils/text_normalize.dart';
import '../l10n/translations.dart';
import 'landscape_form_dialog.dart';

/// Folha de seleção de envelope (buscar, criar novo, escolher da
/// árvore). Devolve o id do envelope escolhido, ou `null` se a folha
/// for fechada sem escolha. [excludedEnvelopeIds] ficam fora da
/// lista (com as subárvores já resolvidas por quem chama).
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
    builder: (_) => _EnvelopePickerSheet<String>(
      conversationId: conversationId,
      envelopes: envelopes,
      excludedEnvelopeIds: excludedEnvelopeIds,
      resultFor: (envelopeId, copy) => envelopeId,
    ),
  );
}

/// Folha "Enviar para envelope": a mesma seleção de envelope, mas
/// com a pergunta Mover/Copiar no topo (padrão: Mover) — a escolha
/// que antes eram dois itens do menu de seleção mora aqui dentro, e
/// tocar num envelope executa a ação escolhida. As exclusões da
/// lista acompanham a escolha: mover não oferece
/// [moveExcludedEnvelopeIds] (envelope atual e envelopes
/// selecionados, com as subárvores já resolvidas por quem chama);
/// copiar oferece qualquer envelope, inclusive o atual. Devolve o
/// envelope e a ação, ou `null` se a folha for fechada sem escolha.
Future<({String envelopeId, bool copy})?> showEnvelopeSendSheet(
  BuildContext context, {
  required String conversationId,
  required List<Message> envelopes,
  Set<String> moveExcludedEnvelopeIds = const {},
}) {
  return showModalBottomSheet<({String envelopeId, bool copy})>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _EnvelopePickerSheet<({String envelopeId, bool copy})>(
      conversationId: conversationId,
      envelopes: envelopes,
      excludedEnvelopeIds: moveExcludedEnvelopeIds,
      askMoveOrCopy: true,
      resultFor: (envelopeId, copy) => (envelopeId: envelopeId, copy: copy),
    ),
  );
}

class _EnvelopePickerSheet<T> extends ConsumerStatefulWidget {
  final String conversationId;
  final List<Message> envelopes;

  /// Envelopes fora da lista. Na folha "Enviar para envelope", são
  /// as exclusões do Mover; no Copiar, qualquer envelope aparece.
  final Set<String> excludedEnvelopeIds;

  /// Pergunta Mover/Copiar no topo da folha (só no fluxo "Enviar
  /// para envelope"; os demais usos do picker não perguntam).
  final bool askMoveOrCopy;

  /// Monta o resultado da folha a partir do envelope tocado (ou
  /// recém-criado) e da ação escolhida.
  final T Function(String envelopeId, bool copy) resultFor;

  const _EnvelopePickerSheet({
    required this.conversationId,
    required this.envelopes,
    required this.excludedEnvelopeIds,
    this.askMoveOrCopy = false,
    required this.resultFor,
  });

  @override
  ConsumerState<_EnvelopePickerSheet<T>> createState() =>
      _EnvelopePickerSheetState<T>();
}

class _EnvelopePickerSheetState<T>
    extends ConsumerState<_EnvelopePickerSheet<T>> {
  final _searchController = TextEditingController();
  String _query = '';
  bool _creating = false;

  /// Ação escolhida na pergunta da folha "Enviar para envelope":
  /// `false` = Mover (padrão), `true` = Copiar.
  bool _copy = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Message> get _eligibleEnvelopes {
    // Copiar pode ir para qualquer envelope (inclusive o atual e os
    // selecionados); mover respeita as exclusões de quem chamou.
    final excluded = _copy ? const <String>{} : widget.excludedEnvelopeIds;
    return widget.envelopes
        .where((envelope) => !excluded.contains(envelope.id))
        .toList()
      ..sort(_compareMessages);
  }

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
          path.insert(0, current.conteudoTexto ?? tr('Envelope'));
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
      builder: (context) => LandscapeFormDialog(
        icon: Icons.create_new_folder_outlined,
        title: Text(tr('Novo envelope')),
        content: TextField(
          autofocus: true,
          onChanged: (value) => enteredName = value,
          decoration: InputDecoration(labelText: tr('Nome')),
          textCapitalization: TextCapitalization.sentences,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, enteredName.trim()),
            child: Text(tr('Criar')),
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
      if (mounted) Navigator.pop(context, widget.resultFor(id, _copy));
    } catch (error) {
      debugPrint(tr('Erro ao criar envelope para seleção: $error'));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Não foi possível criar o envelope.'))),
        );
      }
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final options = _options();
    final media = MediaQuery.of(context);
    final maxHeight =
        (media.size.height - media.viewInsets.bottom - 24).clamp(160.0, media.size.height * 0.8);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            children: [
              // Os controles do topo rolam quando fonte grande +
              // teclado deixam pouca altura: antes a coluna fixa
              // estourava (a lista encolhia a zero e o resto não
              // cabia). Em uso normal o Flexible ocupa só o tamanho
              // do conteúdo e nada muda.
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.askMoveOrCopy) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              tr('Enviar para envelope'),
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                          child: SegmentedButton<bool>(
                            // Em fonte grande os ícones saem: com eles os
                            // dois segmentos passavam da largura da folha.
                            segments: [
                              ButtonSegment(
                                value: false,
                                icon: scale > 1.6
                                    ? null
                                    : const Icon(Icons.drive_file_move_outline),
                                label: Text(tr('Mover')),
                              ),
                              ButtonSegment(
                                value: true,
                                icon: scale > 1.6
                                    ? null
                                    : const Icon(Icons.copy_all_outlined),
                                label: Text(tr('Copiar')),
                              ),
                            ],
                            selected: {_copy},
                            onSelectionChanged: (selection) =>
                                setState(() => _copy = selection.single),
                          ),
                        ),
                      ],
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: TextField(
                          controller: _searchController,
                          decoration: InputDecoration(
                            labelText: tr('Buscar envelope'),
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: tr('Limpar busca'),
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
                        title: Text(tr('Novo envelope')),
                        enabled: !_creating,
                        onTap: _creating ? null : _createAndPick,
                      ),
                      const Divider(height: 1),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: options.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            tr('Nenhum envelope disponível.'),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: options.length,
                        itemBuilder: (context, index) {
                          final option = options[index];
                          return ListTile(
                            // Recuo por nível com teto: envelope
                            // muito aninhado não pode espremer o
                            // nome até sumir em fonte grande.
                            contentPadding: EdgeInsetsDirectional.fromSTEB(
                              16 +
                                  (option.depth * 20.0)
                                      .clamp(0.0, media.size.width * 0.3),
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
                            onTap: () => Navigator.pop(
                              context,
                              widget.resultFor(option.message.id, _copy),
                            ),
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
