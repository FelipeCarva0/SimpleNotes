import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../database/tables.dart' show MessageType;
import '../folha/folha_thumbnail.dart';
import '../media/media_cache.dart';
import '../media/video_thumbnail_service.dart';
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
import '../widgets/structured_text.dart'
    show StructuredTextView, isChecklistText, isTableText;
import 'file_viewer_screen.dart' show FileViewerScreen;
import 'folha_editor_screen.dart' show FolhaEditorScreen;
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

class _SearchResultsScreenState extends ConsumerState<SearchResultsScreen> {
  late MessageFilter _filter = widget.initialFilter;

  // Ordem da lista: por envio (posição na nota), alfabética pelo
  // texto/nome exibido ou por tamanho (espaço ocupado). Tocar no
  // ícone da ordem ativa inverte a lista; tocar em outro troca a
  // ordem (começando crescente).
  SearchSortMode _sortMode = SearchSortMode.sent;
  bool _sortAscending = true;

  void _tapSort(SearchSortMode mode) {
    setState(() {
      if (_sortMode == mode) {
        _sortAscending = !_sortAscending;
      } else {
        _sortMode = mode;
        _sortAscending = true;
      }
    });
  }

  List<SearchHit> _sorted(List<SearchHit> hits) =>
      sortSearchHits(hits, _sortMode, _sortAscending, _sizesCache);

  Widget _sortButton(SearchSortMode mode, IconData icon, String tooltip) {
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
  // Tamanho de cada anotação (ver `annotationSizesBytes`), calculado
  // uma vez por lista de anotações: ordenar/exibir não sonda disco
  // nem ressoma envelope a cada reconstrução.
  List<Message>? _sizesSource;
  Map<String, int?> _sizesCache = const {};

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
            if (!identical(_messagesByIdSource, messages)) {
              _messagesByIdSource = messages;
              _messagesByIdCache = {
                for (final message in messages) message.id: message,
              };
            }
            if (!identical(_sizesSource, messages)) {
              _sizesSource = messages;
              _sizesCache = annotationSizesBytes(messages);
            }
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
                  sizeBytes: _sizesCache[hit.message.id],
                  tag: tagsById[hit.message.tagId],
                  containerPath: containerPath,
                  selecting: _selecting,
                  checked: checked,
                  onPreview: () => _previewHit(
                    hit,
                    hit.message.tipo == MessageType.envelope
                        ? messagesById.values
                              .where(
                                (other) =>
                                    other.envelopeId == hit.message.id,
                              )
                              .length
                        : null,
                  ),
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

  /// Pré-visualização pelo toque na miniatura: mostra a
  /// informação/conteúdo da anotação SEM levar para a posição dela
  /// na nota — voltar retorna a esta lista, no mesmo ponto,
  /// ordenação e seleção. Arquivo abre no visualizador interno de
  /// sempre (foto/vídeo deslizam entre as mídias da nota, como ao
  /// abrir pela nota); Folha abre na própria Folha; texto e
  /// envelope mostram o conteúdo numa folha inferior.
  Future<void> _previewHit(SearchHit hit, int? envelopeItems) async {
    final m = hit.message;
    switch (m.tipo) {
      case MessageType.imagem:
      case MessageType.video:
      case MessageType.audio:
      case MessageType.documento:
        if (m.arquivoPath == null) return;
        // O visualizador devolve o id da anotação quando o usuário
        // pede "Mostrar na nota" (ou extrai um ZIP na nota): esse
        // pedido tem que atravessar esta lista e cair na nota, não
        // parar aqui. Fechar sem pedido (voltar) devolve null e a
        // lista continua onde estava.
        final showId = await Navigator.of(context).push<String>(
          MaterialPageRoute(builder: (_) => FileViewerScreen(message: m)),
        );
        if (showId == null || !mounted) return;
        await _showInNoteFromPreview(hit, showId);
      case MessageType.folha:
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => FolhaEditorScreen(
              conversationId: m.conversationId,
              message: m,
            ),
          ),
        );
      case MessageType.texto:
      case MessageType.envelope:
        await showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (context) => _AnnotationPreviewSheet(
            message: m,
            sizeBytes: _sizesCache[m.id],
            envelopeItems: envelopeItems,
          ),
        );
    }
  }

  /// "Mostrar na nota" pedido dentro da pré-visualização: fecha
  /// também esta lista devolvendo o resultado alvo, e a tela da
  /// nota rola até a anotação e a destaca (inclusive trocando de
  /// envelope) — o mesmo caminho do toque no item. O alvo pode
  /// ser outra mídia (deslizou no visualizador) ou uma anotação
  /// recém-extraída de um ZIP, por isso a busca no banco quando
  /// ele não está na lista já carregada.
  Future<void> _showInNoteFromPreview(
    SearchHit hit,
    String messageId,
  ) async {
    var target = _messagesByIdCache[messageId];
    if (target == null) {
      final found = await ref
          .read(conversationRepositoryProvider)
          .getMessagesByIds([messageId]);
      if (!mounted || found.isEmpty) return;
      target = found.first;
    }
    if (!mounted) return;
    final all = _messagesByIdSource;
    final index = all == null
        ? hit.index
        : all.indexWhere((message) => message.id == messageId);
    Navigator.pop(
      context,
      SearchHit(
        index: index >= 0 ? index : hit.index,
        message: target,
        matches: const [],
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

  /// Barra do topo da busca. Em fonte normal, título + ações na
  /// mesma linha, como sempre. Com a fonte grande as ações (5–6
  /// ícones de 48) espremiam o título até ele sumir: elas descem
  /// para uma faixa própria, rolável na horizontal, e o título
  /// fica com a largura toda. Acima da fonte máxima do app a
  /// altura também cresce para o título não cortar.
  PreferredSizeWidget _buildAppBar({
    Widget? leading,
    required String title,
    required List<Widget> actions,
  }) {
    final fontScale = MediaQuery.textScalerOf(context).scale(1);
    final stacked = fontScale > 1.3;
    return AppBar(
      toolbarHeight: fontScale <= 1.5 ? null : 36 * fontScale,
      leading: leading,
      title: Text(title),
      actions: stacked ? null : actions,
      bottom: stacked
          ? PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: constraints.maxWidth,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: actions,
                        ),
                      ),
                    ),
              ),
            )
          : null,
    );
  }

  PreferredSizeWidget _buildNormalAppBar() {
    return _buildAppBar(
      title: tr('Resultados'),
      actions: [
        _sortButton(
          SearchSortMode.sent,
          Icons.schedule_outlined,
          tr('Ordem de envio'),
        ),
        _sortButton(
          SearchSortMode.alpha,
          Icons.sort_by_alpha,
          tr('Ordem alfabética'),
        ),
        _sortButton(
          SearchSortMode.size,
          Icons.storage_outlined,
          tr('Ordem por tamanho'),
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
    return _buildAppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        tooltip: tr('Cancelar seleção'),
        onPressed: _exitSelection,
      ),
      title: tr('$count selecionada${count == 1 ? '' : 's'}'),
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

  /// Espaço ocupado pela anotação; `null` = desconhecido (não
  /// exibido), ver `annotationSizesBytes`.
  final int? sizeBytes;
  final Tag? tag;
  final String? containerPath;
  final bool selecting;
  final bool checked;

  /// Toque na miniatura: pré-visualiza sem sair da busca (vale
  /// também no modo seleção; selecionar é pelo item e pela
  /// marcação à direita).
  final VoidCallback onPreview;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _ResultTile({
    required this.hit,
    required this.sizeBytes,
    required this.tag,
    required this.containerPath,
    required this.selecting,
    required this.checked,
    required this.onPreview,
    required this.onTap,
    this.onLongPress,
  });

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

    // A miniatura fica visível também na seleção; a marcação de
    // selecionado vai na lateral direita (trailing), sem deslocar
    // o conteúdo. Tocar na miniatura pré-visualiza a anotação sem
    // levar para a posição dela na nota — inclusive selecionando.
    final leading = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onPreview,
      child: _ResultThumbnail(message: m),
    );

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
            sizeBytes == null
                ? formatDate(m.data)
                : '${formatDate(m.data)} · ${formatBytes(sizeBytes)}',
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
      // Espaço fixo à direita: a marcação de seleção entra sem
      // deslocar título, texto nem miniatura.
      trailing: SizedBox(
        width: 48,
        child: selecting
            ? Checkbox(value: checked, onChanged: (_) => onTap())
            : hit.matches.isEmpty
            ? Tooltip(
                message: tr('Casou pelo nome original do arquivo'),
                child: const SizedBox(
                  width: 48,
                  height: 48,
                  child: Icon(Icons.info_outline, size: 18),
                ),
              )
            : null,
      ),
      selected: selecting && checked,
      selectedTileColor: scheme.primaryContainer.withValues(alpha: 0.35),
    );
  }
}

/// Miniatura do resultado (64×64, no lugar do ícone de tipo):
///
/// - foto: a própria foto, decodificada já no tamanho da miniatura
///   (`cacheWidth`) e acompanhando a invalidação por versão do
///   `media_cache` ([MediaFileImage]), como na grade da home;
/// - vídeo: a miniatura em disco de sempre, gerada sob demanda pela
///   fila serializada do [VideoThumbnailService] (só os resultados
///   visíveis pedem; rolar a lista não sonda vídeo gigante em
///   paralelo), com o selo de reproduzir;
/// - Folha: a miniatura da Folha ([FolhaThumbnail]);
/// - documento/áudio: ícone + formato (extensão), como a grade da
///   home mostra ícone + formato do que não tem prévia visual;
/// - texto (lista/tabela inclusos) e envelope: só o ícone do tipo.
///
/// A busca só existe dentro da nota aberta (desbloqueada, se
/// protegida) e já mostra texto e nome de cada anotação; a
/// miniatura mantém exatamente essa privacidade — nada dela aparece
/// fora daqui. Arquivo ausente/ilegível cai no ícone do tipo.
class _ResultThumbnail extends ConsumerStatefulWidget {
  final Message message;
  const _ResultThumbnail({required this.message});

  @override
  ConsumerState<_ResultThumbnail> createState() => _ResultThumbnailState();
}

class _ResultThumbnailState extends ConsumerState<_ResultThumbnail> {
  Future<File?>? _future;

  // Miniatura de vídeo acompanhada: recortar o vídeo substitui o
  // arquivo no mesmo caminho e apaga a miniatura; sem ouvir a
  // invalidação, o future já resolvido mantinha a miniatura antiga
  // (mesmo cuidado do balão).
  String? _thumbPath;
  int _thumbVersion = 0;

  @override
  void initState() {
    super.initState();
    mediaFileVersionSignal.addListener(_onMediaVersionChanged);
    _future = _load();
  }

  @override
  void dispose() {
    mediaFileVersionSignal.removeListener(_onMediaVersionChanged);
    super.dispose();
  }

  void _onMediaVersionChanged() {
    final path = _thumbPath;
    if (path == null || mediaFileVersion(path) == _thumbVersion) return;
    _thumbVersion = mediaFileVersion(path);
    if (mounted) setState(() => _future = _load());
  }

  @override
  void didUpdateWidget(covariant _ResultThumbnail old) {
    super.didUpdateWidget(old);
    if (old.message.id != widget.message.id ||
        old.message.tipo != widget.message.tipo ||
        old.message.arquivoPath != widget.message.arquivoPath ||
        old.message.arquivoTamanhoBytes !=
            widget.message.arquivoTamanhoBytes) {
      _future = _load();
    }
  }

  Future<File?> _load() async {
    final m = widget.message;
    final path = m.arquivoPath;
    if (path == null) return null;
    final storage = ref.read(mediaStorageProvider);
    try {
      switch (m.tipo) {
        case MessageType.imagem:
          return await storage.resolve(path);
        case MessageType.video:
          final video = await storage.resolve(path);
          if (!await video.exists()) return null;
          final thumb = await storage.thumbnailFileFor(path);
          _thumbPath = thumb.path;
          _thumbVersion = mediaFileVersion(thumb.path);
          return await VideoThumbnailService.ensure(
            video: video,
            thumb: thumb,
          );
        case MessageType.texto:
        case MessageType.audio:
        case MessageType.documento:
        case MessageType.envelope:
        case MessageType.folha:
          return null;
      }
    } catch (_) {
      // Caminho inválido/arquivo sumido: cai no ícone do tipo.
      return null;
    }
  }

  IconData get _icon {
    final m = widget.message;
    switch (m.tipo) {
      case MessageType.texto:
        final text = m.conteudoTexto ?? '';
        if (isChecklistText(text)) return Icons.checklist_outlined;
        if (isTableText(text)) return Icons.table_chart_outlined;
        return Icons.notes_outlined;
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

  /// Formato (extensão em maiúsculas) de documento/áudio, ou vazio
  /// nos demais tipos e quando não há extensão conhecida.
  String get _formatLabel {
    final m = widget.message;
    if (m.tipo != MessageType.documento && m.tipo != MessageType.audio) {
      return '';
    }
    final ext = p
        .extension(m.arquivoPath ?? m.arquivoNomeExibicao ?? '')
        .replaceFirst('.', '')
        .toUpperCase();
    return ext.length > 5 ? ext.substring(0, 5) : ext;
  }

  Widget _iconBox(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final format = _formatLabel;
    // Sem FittedBox encolhendo o formato: quem cede espaço é o
    // ícone, para ícone + formato caberem nos 64×64 com a fonte
    // no tamanho escolhido (labelSmall = 11, linha ~1,45x).
    final formatLine = format.isEmpty
        ? 0.0
        : MediaQuery.textScalerOf(context).scale(11) * 1.45;
    // 60 e não 64: margem para o arredondamento da linha do
    // texto não estourar a miniatura por fração de pixel.
    final iconSize = (60 - formatLine).clamp(16.0, 30.0);
    return ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_icon, size: iconSize, color: scheme.onSurfaceVariant),
            if (format.isNotEmpty)
              Text(
                format,
                maxLines: 1,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    Widget framed(Widget child) => ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(width: 64, height: 64, child: child),
    );

    final Widget preview;
    switch (m.tipo) {
      case MessageType.folha:
        preview = framed(
          FolhaThumbnail(message: m, width: 64, height: 64),
        );
      case MessageType.imagem:
      case MessageType.video:
        preview = framed(
          FutureBuilder<File?>(
            future: _future,
            builder: (context, snap) {
              final file = snap.data;
              if (file == null) return _iconBox(context);
              final image = MediaFileImage(
                file,
                fit: BoxFit.cover,
                // 64 dp em tela de densidade 3: decodifica já
                // pequeno, sem carregar a foto inteira na lista.
                cacheWidth: 192,
                errorBuilder: (_, _, _) => _iconBox(context),
              );
              if (m.tipo != MessageType.video) return image;
              return Stack(
                fit: StackFit.expand,
                children: [
                  image,
                  const Positioned(
                    right: 2,
                    bottom: 2,
                    child: Icon(
                      Icons.play_circle_fill,
                      size: 20,
                      color: Colors.white70,
                    ),
                  ),
                ],
              );
            },
          ),
        );
      case MessageType.texto:
      case MessageType.audio:
      case MessageType.documento:
      case MessageType.envelope:
        preview = framed(_iconBox(context));
    }
    // O título do resultado já identifica a anotação; a miniatura é
    // só visual (o formato sob o ícone não precisa ser lido à parte).
    return ExcludeSemantics(child: preview);
  }
}

/// Folha inferior de pré-visualização de texto/envelope tocando na
/// miniatura do resultado: conteúdo e informação da anotação sem
/// navegar para a posição dela na nota. Só leitura — editar
/// continua sendo na nota.
class _AnnotationPreviewSheet extends StatelessWidget {
  final Message message;
  final int? sizeBytes;
  final int? envelopeItems;

  const _AnnotationPreviewSheet({
    required this.message,
    required this.sizeBytes,
    required this.envelopeItems,
  });

  @override
  Widget build(BuildContext context) {
    final m = message;
    final isEnvelope = m.tipo == MessageType.envelope;
    final title = shownText(m);
    final media = MediaQuery.of(context);
    // Sem piso forçado: com teclado na horizontal o disponível
    // pode ser menor que 160, e forçar 160 empurrava a folha
    // para fora da tela. O conteúdo rola.
    final maxHeight = (media.size.height - media.viewInsets.bottom - 24)
        .clamp(48.0, media.size.height * 0.8);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title.isEmpty ? tr('(sem texto)') : title,
                style: Theme.of(context).textTheme.titleMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text(
                sizeBytes == null
                    ? formatDate(m.data)
                    : '${formatDate(m.data)} · ${formatBytes(sizeBytes)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              if (isEnvelope)
                Text(
                  envelopeItems == null
                      ? tr('Envelope')
                      : tr('$envelopeItems itens'),
                )
              else
                StructuredTextView(
                  text: m.conteudoTexto ?? '',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
