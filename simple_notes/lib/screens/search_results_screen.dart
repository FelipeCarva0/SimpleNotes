import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../database/tables.dart' show MessageType;
import '../models/message.dart';
import '../models/tag.dart';
import '../providers/conversation_providers.dart';
import '../providers/tag_providers.dart';
import '../search/message_filter.dart';
import '../search/message_search.dart';
import '../utils/format.dart';
import '../widgets/highlighted_text.dart';
import '../widgets/tag_chip.dart';
import '../widgets/tag_picker_many_sheet.dart';
import '../widgets/search_options_sheet.dart';
import '../widgets/app_state_view.dart';
import '../l10n/translations.dart';
import '../widgets/landscape_form_dialog.dart';

/// RF05/4.5/4.6 — lista de resultados de busca dentro de uma Nota.
///
/// Duas responsabilidades:
/// - 4.5: mostrar todos os `SearchHit`s com filtros (texto/tipo/tag/data)
///   combináveis; toque leva ao local da anotação na nota (via
///   [Navigator.pop] com o [SearchHit] escolhido).
/// - 4.6: quando o filtro inclui faixa de datas, ativa seleção múltipla e
///   ações em lote (definir/remover tag, editar data, excluir).
///
/// A nota NUNCA é filtrada — esta tela é separada da `ChatScreen`.
class SearchResultsScreen extends ConsumerStatefulWidget {
  final String conversationId;
  final MessageFilter initialFilter;

  const SearchResultsScreen({
    super.key,
    required this.conversationId,
    required this.initialFilter,
  });

  @override
  ConsumerState<SearchResultsScreen> createState() =>
      _SearchResultsScreenState();
}

enum _SortMode { sent, alpha }

class _SearchResultsScreenState extends ConsumerState<SearchResultsScreen> {
  late MessageFilter _filter = widget.initialFilter;

  // Ordem da lista: por envio (posição na nota) ou alfabética pelo
  // texto/nome exibido. Tocar no ícone da ordem ativa inverte a
  // lista; tocar no outro troca a ordem.
  _SortMode _sortMode = _SortMode.sent;
  bool _sortAscending = true;

  void _tapSort(_SortMode mode) {
    setState(() {
      if (_sortMode == mode) {
        _sortAscending = !_sortAscending;
      } else {
        _sortMode = mode;
        _sortAscending = true;
      }
    });
  }

  List<SearchHit> _sorted(List<SearchHit> hits) {
    final sorted = [...hits];
    sorted.sort((a, b) {
      final cmp = _sortMode == _SortMode.sent
          ? a.index.compareTo(b.index)
          : shownText(a.message)
                .toLowerCase()
                .compareTo(shownText(b.message).toLowerCase());
      final tie = cmp != 0 ? cmp : a.index.compareTo(b.index);
      return _sortAscending ? tie : -tie;
    });
    return sorted;
  }

  Widget _sortButton(_SortMode mode, IconData icon, String tooltip) {
    final scheme = Theme.of(context).colorScheme;
    final active = _sortMode == mode;
    return IconButton(
      tooltip: tooltip,
      onPressed: () => _tapSort(mode),
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(icon, color: active ? scheme.primary : null),
          if (active)
            Positioned(
              right: -6,
              bottom: -4,
              child: Icon(
                _sortAscending
                    ? Icons.arrow_upward
                    : Icons.arrow_downward,
                size: 12,
                color: scheme.primary,
              ),
            ),
        ],
      ),
    );
  }

  // Modo seleção múltipla: segurar um resultado ou tocar no ícone
  // de seleção; operações em lote na barra do topo.
  bool _selecting = false;
  final Set<String> _selectedIds = {};
  List<SearchHit>? _hits;
  bool _computing = true;
  final Map<MessageFilter, List<SearchHit>> _hitsCache = {};
  List<Message>? _messagesByIdSource;
  Map<String, Message> _messagesByIdCache = const {};

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _openFilters() async {
    final tagsAsync =
        ref.read(tagsStreamProvider(widget.conversationId)).valueOrNull ??
        const <Tag>[];

    final updated = await showSearchFilterSheet(
      context,
      filter: _filter,
      availableTags: tagsAsync,
    );
    if (updated == null || !mounted) return;

    setState(() {
      _filter = updated;
      _exitSelection();
    });
    _recomputeHits();
  }

  void _clearFilters() {
    setState(() {
      _filter = MessageFilter.empty;
      _exitSelection();
    });
    _recomputeHits();
  }

  Future<void> _pickTagForMany() async {
    if (_selectedIds.isEmpty) return;
    final choice = await showTagPickerManySheet(
      context,
      conversationId: widget.conversationId,
      count: _selectedIds.length,
    );
    if (choice == null || !mounted) return;
    if (choice.tagId == null && !choice.clear) return; // cancelado

    try {
      await ref
          .read(conversationRepositoryProvider)
          .setMessageTagMany(_selectedIds, choice.clear ? null : choice.tagId);
      if (!mounted) return;
      _showSnack(
        choice.clear
            ? tr('Tag removida de ${_selectedIds.length} anotações.')
            : tr('Tag aplicada a ${_selectedIds.length} anotações.'),
      );
      _exitSelection();
    } catch (e) {
      debugPrint('Erro ao aplicar tag em lote: $e');
      _showSnack(tr('Não foi possível aplicar a tag.'));
    }
  }

  Future<void> _pickDateForMany() async {
    if (_selectedIds.isEmpty) return;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      helpText: tr('Nova data para as anotações'),
    );
    if (picked == null || !mounted) return;

    try {
      await ref
          .read(conversationRepositoryProvider)
          .setMessageDateMany(_selectedIds, picked);
      if (!mounted) return;
      _showSnack(tr('Data alterada em ${_selectedIds.length} anotações.'));
      _exitSelection();
    } catch (e) {
      debugPrint('Erro ao alterar data em lote: $e');
      _showSnack(tr('Não foi possível alterar a data.'));
    }
  }

  Future<void> _recomputeHits() async {
  final messages =
      ref.read(messagesStreamProvider(widget.conversationId)).valueOrNull;

  // Dados ainda não chegaram: não calcula, não guarda nada no cache.
  // O spinner continua e o `ref.listen` do build recalcula quando chegarem.
  if (messages == null) {
    if (mounted) setState(() => _computing = true);
    return;
  }

  final cached = _hitsCache[_filter];
  if (cached != null) {
    setState(() {
      _hits = cached;
      _computing = false;
    });
    return;
  }

  // `searchMessages` é O(n) síncrono (~5 ms em 10k com cache quente).
  final hits = searchMessages(messages, _filter);

  if (!mounted) return;
  _hitsCache[_filter] = hits;
  setState(() {
    _hits = hits;
    _computing = false;
  });
}

  Future<void> _deleteMany() async {
    if (_selectedIds.isEmpty) return;
    final repo = ref.read(conversationRepositoryProvider);
    final selectedMessages = await repo.getMessagesByIds(_selectedIds);
    if (!mounted) return;
    final count = await repo.countMessagesToDelete(_selectedIds);
    final containsEnvelope = selectedMessages.any(
      (message) => message.tipo == MessageType.envelope,
    );
    if (!mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.delete_outline,
        title: Text('${tr('Excluir')} $count ${count == 1 ? tr('anotação') : tr('anotações')}?'),
        content: Text(
          containsEnvelope
              ? tr('Os itens dentro dos envelopes selecionados também serão ') +
                    tr('excluídos. Essa ação não pode ser desfeita.')
              : tr('Essa ação não pode ser desfeita.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancelar')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    try {
      await repo.deleteMessagesMany(_selectedIds);
      if (!mounted) return;
      _showSnack(
        '$count ${count == 1 ? tr('anotação excluída') : tr('anotações excluídas')}.',
      );
      _exitSelection();
    } catch (e) {
      debugPrint('Erro ao excluir em lote: $e');
      _showSnack(tr('Não foi possível excluir.'));
    }
  }

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 5),
          dismissDirection: DismissDirection.horizontal,
        ),
      );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _recomputeHits();
    });
  }

  @override
  Widget build(BuildContext context) {
    final messagesAsync = ref.watch(
      messagesStreamProvider(widget.conversationId),
    );
    final tagsAsync = ref.watch(tagsStreamProvider(widget.conversationId));

    final tagsById = <String, Tag>{
      for (final t in tagsAsync.maybeWhen(
        data: (tags) => tags,
        orElse: () => const <Tag>[],
      ))
        t.id: t,
    };
    // 6.9.3 — se o conjunto de anotações mudou, o cache de hits fica velho.
    // (Barato: `clear` só se a identidade da lista mudou.)
    ref.listen(messagesStreamProvider(widget.conversationId), (_, _) {
      _hitsCache.clear();
      if (mounted) _recomputeHits();
    });
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _exitSelection();
      },
      child: Scaffold(
        appBar: _selecting ? _buildSelectionAppBar() : _buildNormalAppBar(),
        body: messagesAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) {
            debugPrint('Falha ao carregar resultados da busca: $error');
            return AppStateView(
              icon: Icons.cloud_off_outlined,
              title: tr('Não foi possível carregar as anotações'),
              message: tr('Tente novamente.'),
              isError: true,
              action: FilledButton.tonalIcon(
                onPressed: () => ref.invalidate(
                  messagesStreamProvider(widget.conversationId),
                ),
                icon: const Icon(Icons.refresh),
                label: Text(tr('Tentar novamente')),
              ),
            );
          },
          data: (messages) {
            final hits = _sorted(_hits ?? const <SearchHit>[]);
            if (_computing) {
              return const Center(child: CircularProgressIndicator());
            }
            if (hits.isEmpty) {
              return AppStateView(
                icon: Icons.search_off,
                title: _filter.isEmpty
                    ? tr('Nenhuma anotação nesta nota')
                    : tr('Nenhuma anotação corresponde aos filtros'),
                message: _filter.isEmpty
                    ? tr('As anotações desta nota aparecerão aqui.')
                    : null,
                action: FilledButton.tonalIcon(
                  onPressed: _openFilters,
                  icon: const Icon(Icons.filter_alt_outlined),
                  label: Text(tr('Ajustar filtros')),
                ),
              );
            }

            if (!identical(_messagesByIdSource, messages)) {
              _messagesByIdSource = messages;
              _messagesByIdCache = {
                for (final message in messages) message.id: message,
              };
            }
            final messagesById = _messagesByIdCache;
            return ListView.separated(
              itemCount: hits.length,
              separatorBuilder: (context, index) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final hit = hits[index];
                final checked = _selectedIds.contains(hit.message.id);
                final containerPath = _containerPathFor(
                  hit.message,
                  messagesById,
                );
                return _ResultTile(
                  hit: hit,
                  tag: tagsById[hit.message.tagId],
                  containerPath: containerPath,
                  selecting: _selecting,
                  checked: checked,
                  onTap: () {
                    if (_selecting) {
                      _toggleSelected(hit.message.id);
                    } else {
                      Navigator.pop(context, hit);
                    }
                  },
                  onLongPress: !_selecting
                      ? () {
                          setState(() {
                            _selecting = true;
                            _selectedIds.add(hit.message.id);
                          });
                        }
                      : null,
                );
              },
            );
          },
        ),
      ),
    );
  }

  String? _containerPathFor(
    Message message,
    Map<String, Message> byId,
  ) {
    final names = <String>[];
    var parentId = message.envelopeId;
    final seen = <String>{};
    while (parentId != null && seen.add(parentId)) {
      final parent = byId[parentId];
      if (parent == null) break;
      names.add(parent.conteudoTexto ?? 'Envelope');
      parentId = parent.envelopeId;
    }
    if (names.isEmpty) return null;
    return 'Em: ${names.reversed.join(' › ')}';
  }

  PreferredSizeWidget _buildNormalAppBar() {
    return AppBar(
      title: Text(tr('Resultados')),
      actions: [
        _sortButton(
          _SortMode.sent,
          Icons.schedule_outlined,
          tr('Ordem de envio'),
        ),
        _sortButton(
          _SortMode.alpha,
          Icons.sort_by_alpha,
          tr('Ordem alfabética'),
        ),
        IconButton(
          icon: const Icon(Icons.checklist),
          tooltip: tr('Selecionar'),
          onPressed: () => setState(() => _selecting = true),
        ),
        IconButton(
          icon: const Icon(Icons.filter_alt_outlined),
          tooltip: tr('Filtros'),
          onPressed: _openFilters,
        ),
        if (!_filter.isEmpty)
          IconButton(
            icon: const Icon(Icons.filter_alt_off_outlined),
            tooltip: tr('Limpar filtros'),
            onPressed: _clearFilters,
          ),
      ],
    );
  }

  PreferredSizeWidget _buildSelectionAppBar() {
    final count = _selectedIds.length;
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        tooltip: tr('Cancelar seleção'),
        onPressed: _exitSelection,
      ),
      title: Text(tr('$count selecionada${count == 1 ? '' : 's'}')),
      actions: [
        IconButton(
          icon: const Icon(Icons.select_all),
          tooltip: tr('Selecionar tudo'),
          onPressed: () => setState(() {
            _selectedIds
              ..clear()
              ..addAll((_hits ?? const <SearchHit>[]).map(
                (hit) => hit.message.id,
              ));
          }),
        ),
        IconButton(
          icon: const Icon(Icons.label_outline),
          tooltip: tr('Definir tag'),
          onPressed: count == 0 ? null : _pickTagForMany,
        ),
        IconButton(
          icon: const Icon(Icons.event_outlined),
          tooltip: tr('Editar data'),
          onPressed: count == 0 ? null : _pickDateForMany,
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline),
          tooltip: tr('Excluir'),
          onPressed: count == 0 ? null : _deleteMany,
        ),
      ],
    );
  }
}

class _ResultTile extends StatelessWidget {
  final SearchHit hit;
  final Tag? tag;
  final String? containerPath;
  final bool selecting;
  final bool checked;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _ResultTile({
    required this.hit,
    required this.tag,
    required this.containerPath,
    required this.selecting,
    required this.checked,
    required this.onTap,
    this.onLongPress,
  });

  IconData get _icon {
    switch (hit.message.tipo) {
      case MessageType.texto:
        return Icons.chat_bubble_outline;
      case MessageType.imagem:
        return Icons.image_outlined;
      case MessageType.video:
        return Icons.videocam_outlined;
      case MessageType.audio:
        return Icons.audiotrack_outlined;
      case MessageType.documento:
        return Icons.insert_drive_file_outlined;
      case MessageType.envelope:
        return Icons.folder_outlined;
      case MessageType.folha:
        return Icons.draw_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final m = hit.message;
    final previewText = shownText(m);
    final previewStyle = TextStyle(color: scheme.onSurface);

    final highlight = SearchHighlight(
      matches: hit.matches,
      currentMatch: -1,
      originalNameOnly: hit.matches.isEmpty,
    );

    final leading = selecting
        ? Checkbox(value: checked, onChanged: (_) => onTap())
        : Icon(_icon);

    final subtitleParts = <Widget>[
      highlightedText(
        previewText.isEmpty ? tr('(sem texto)') : previewText,
        previewStyle,
        highlight,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      const SizedBox(height: 4),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            formatDate(m.data),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (tag != null) TagChip(tag: tag!, compact: true, maxWidth: 120),
          if (containerPath != null)
            Text(
              containerPath!,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (hit.steps > 1)
            Text(
              tr('${hit.steps} ocorrências'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    ];

    return ListTile(
      leading: leading,
      title: highlightedText(
        previewText.isEmpty ? tr('(sem texto)') : previewText,
        previewStyle.copyWith(fontWeight: FontWeight.w500),
        highlight,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: subtitleParts,
      ),
      onTap: onTap,
      onLongPress: onLongPress,
      trailing: hit.matches.isEmpty
          ? Tooltip(
              message: tr('Casou pelo nome original do arquivo'),
              child: Icon(Icons.info_outline, size: 18),
            )
          : null,
    );
  }
}
