import 'package:flutter/material.dart';
import '../database/tables.dart' show MessageType;
import '../models/tag.dart';
import '../search/message_filter.dart';
import '../utils/format.dart';
import '../utils/tag_colors.dart';
import '../l10n/translations.dart';

/// Modos de pesquisa dentro de uma Nota (RF05).
///
/// - [goToDate]:          vai para a primeira anotação do dia escolhido (4.3).
/// - [wordInConversation]: destaca as ocorrências e permite saltar entre elas (4.4).
/// - [resultsList]:       pesquisa avançada com filtros e lista de resultados (4.5/4.6).
enum SearchMode { goToDate, wordInConversation, resultsList }

/// Requisição devolvida pelo sheet. [query] só é preenchida em
/// [SearchMode.wordInConversation] e [SearchMode.resultsList].
typedef SearchRequest = ({SearchMode mode, String? query});

/// Sheet "Pesquisar". Devolve a requisição escolhida, ou null se fechado.
Future<SearchRequest?> showSearchOptionsSheet(BuildContext context) {
  return showModalBottomSheet<SearchRequest>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _SearchOptionsSheet(),
  );
}

class _SearchOptionsSheet extends StatefulWidget {
  const _SearchOptionsSheet();

  @override
  State<_SearchOptionsSheet> createState() => _SearchOptionsSheetState();
}

class _SearchOptionsSheetState extends State<_SearchOptionsSheet> {
  final _controller = TextEditingController();
  SearchMode _mode = SearchMode.wordInConversation;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final query = _controller.text.trim();
    Navigator.pop<SearchRequest>(context, (
      mode: _mode,
      query: query.isEmpty ? null : query,
    ));
  }

  bool get _needsText => _mode == SearchMode.wordInConversation;

  Widget _option(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurface;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(height: 6),
            Text(
              title,
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height && size.width >= 560;
    final options = <Widget>[
      // Mesmo cartão da horizontal (ícone, título, descrição e
      // destaque da selecionada), empilhado na vertical.
      for (final option in [
        _option(
          context,
          icon: Icons.event_outlined,
          title: tr('Ir para uma data'),
          subtitle: tr('Vai para a primeira anotação do dia'),
          selected: false,
          onTap: () => Navigator.pop<SearchRequest>(context, (
            mode: SearchMode.goToDate,
            query: null,
          )),
        ),
        _option(
          context,
          icon: Icons.search,
          title: tr('Palavra na nota'),
          subtitle: tr('Destaca e permite saltar entre as ocorrências'),
          selected: _mode == SearchMode.wordInConversation,
          onTap: () =>
              setState(() => _mode = SearchMode.wordInConversation),
        ),
        _option(
          context,
          icon: Icons.list_alt_outlined,
          title: tr('Pesquisa avançada'),
          subtitle: tr('Filtre por data, texto, tipo ou tag'),
          selected: _mode == SearchMode.resultsList,
          onTap: () => Navigator.pop<SearchRequest>(context, (
            mode: SearchMode.resultsList,
            query: null,
          )),
        ),
      ])
        SizedBox(width: double.infinity, child: option),
    ];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(0, 0, 0, bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Na horizontal as 3 opções ficam lado a lado; o
              // campo de texto continua abaixo delas.
              if (isLandscape)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _option(
                          context,
                          icon: Icons.event_outlined,
                          title: tr('Ir para uma data'),
                          subtitle: tr('Vai para a primeira anotação do dia'),
                          selected: false,
                          onTap: () =>
                              Navigator.pop<SearchRequest>(context, (
                                mode: SearchMode.goToDate,
                                query: null,
                              )),
                        ),
                      ),
                      Expanded(
                        child: _option(
                          context,
                          icon: Icons.search,
                          title: tr('Palavra na nota'),
                          subtitle: tr(
                            'Destaca e permite saltar entre as ocorrências',
                          ),
                          selected: _mode == SearchMode.wordInConversation,
                          onTap: () => setState(
                            () => _mode = SearchMode.wordInConversation,
                          ),
                        ),
                      ),
                      Expanded(
                        child: _option(
                          context,
                          icon: Icons.list_alt_outlined,
                          title: tr('Pesquisa avançada'),
                          subtitle: tr('Filtre por data, texto, tipo ou tag'),
                          selected: _mode == SearchMode.resultsList,
                          onTap: () =>
                              Navigator.pop<SearchRequest>(context, (
                                mode: SearchMode.resultsList,
                                query: null,
                              )),
                        ),
                      ),
                    ],
                  ),
                )
              else
                ...options,
              if (_needsText) ...[
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: TextField(
                    controller: _controller,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      labelText: tr('Palavra ou frase'),
                      hintText: tr('Ex.: josé, relatório 2024'),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.arrow_forward),
                        tooltip: tr('Buscar'),
                        onPressed: _submit,
                      ),
                    ),
                    onSubmitted: (_) => _submit(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          tr('Ignora maiúsculas e acentos.'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                      FilledButton(
                        onPressed: _submit,
                        child: Text(tr('Buscar')),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Abre o sheet para editar [filter] (texto, tipos, tags e faixa de datas).
/// Devolve o [MessageFilter] atualizado, ou null se fechado sem salvar.
Future<MessageFilter?> showSearchFilterSheet(
  BuildContext context, {
  required MessageFilter filter,
  required List<Tag> availableTags,
}) {
  return showModalBottomSheet<MessageFilter>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) =>
        _SearchFilterSheet(initial: filter, availableTags: availableTags),
  );
}

class _SearchFilterSheet extends StatefulWidget {
  final MessageFilter initial;
  final List<Tag> availableTags;
  const _SearchFilterSheet({
    required this.initial,
    required this.availableTags,
  });

  @override
  State<_SearchFilterSheet> createState() => _SearchFilterSheetState();
}

class _SearchFilterSheetState extends State<_SearchFilterSheet> {
  late final TextEditingController _textController = TextEditingController(
    text: widget.initial.text,
  );
  late final Set<MessageType> _types = {...widget.initial.types};
  late final Set<String> _tagIds = {...widget.initial.tagIds};
  late DateTime? _from = widget.initial.from;
  late DateTime? _to = widget.initial.to;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  static Map<MessageType, String> get _typeLabels => <MessageType, String>{
    MessageType.texto: tr('Texto'),
    MessageType.imagem: tr('Imagem'),
    MessageType.video: tr('Vídeo'),
    MessageType.audio: tr('Áudio'),
    MessageType.documento: tr('Documento'),
    MessageType.envelope: tr('Envelope'),
    MessageType.folha: tr('Folha'),
  };

  // ITEM 5 — todo chip de escolha tem ícone identificador.
  static const _typeIcons = <MessageType, IconData>{
    MessageType.texto: Icons.text_fields_outlined,
    MessageType.imagem: Icons.image_outlined,
    MessageType.video: Icons.videocam_outlined,
    MessageType.audio: Icons.audiotrack_outlined,
    MessageType.documento: Icons.insert_drive_file_outlined,
    MessageType.envelope: Icons.mail_outline,
    MessageType.folha: Icons.draw_outlined,
  };

  Future<void> _pickDate({required bool isFrom}) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: (isFrom ? _from : _to) ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      helpText: isFrom ? tr('Data inicial') : tr('Data final'),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isFrom) {
        _from = picked;
        if (_to != null && _to!.isBefore(picked)) _to = picked;
      } else {
        _to = picked;
        if (_from != null && _from!.isAfter(picked)) _from = picked;
      }
    });
  }

  void _clearDates() => setState(() {
    _from = null;
    _to = null;
  });

  void _apply() {
    Navigator.pop<MessageFilter>(
      context,
      MessageFilter(
        text: _textController.text.trim(),
        from: _from,
        to: _to,
        types: _types,
        tagIds: _tagIds,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height && size.width >= 560;
    final fontScale = MediaQuery.textScalerOf(context).scale(1);

    Widget section(String title, Widget child) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        child,
      ],
    );

    final tipo = section(
      tr('Tipo'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final entry in _typeLabels.entries)
            FilterChip(
              avatar: Icon(_typeIcons[entry.key], size: 18),
              label: Text(entry.value),
              selected: _types.contains(entry.key),
              onSelected: (on) => setState(() {
                if (on) {
                  _types.add(entry.key);
                } else {
                  _types.remove(entry.key);
                }
              }),
            ),
        ],
      ),
    );

    final tag = section(
      tr('Tag'),
      widget.availableTags.isEmpty
          ? Text(
              tr('Nenhuma tag nesta nota.'),
              style: theme.textTheme.bodySmall,
            )
          : Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tag in widget.availableTags)
                  FilterChip(
                    avatar: Icon(
                      Icons.label,
                      size: 18,
                      color: tagColorFromHex(tag.cor),
                    ),
                    label: Text(tag.nome),
                    selected: _tagIds.contains(tag.id),
                    onSelected: (on) => setState(() {
                      if (on) {
                        _tagIds.add(tag.id);
                      } else {
                        _tagIds.remove(tag.id);
                      }
                    }),
                  ),
              ],
            ),
    );

    final datas = section(
      tr('Datas'),
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Na horizontal as datas empilham na coluna delas; na
          // vertical ficam lado a lado, como sempre — exceto com
          // a fonte grande, em que cada botão fica com a largura
          // toda para o rótulo não quebrar dentro dele.
          if (isLandscape || fontScale > 1.3) ...[
            OutlinedButton.icon(
              icon: const Icon(Icons.event_outlined),
              label: Text(
                _from == null ? tr('Data inicial') : formatDate(_from!),
              ),
              onPressed: () => _pickDate(isFrom: true),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.event_available_outlined),
              label: Text(
                _to == null ? tr('Data final') : formatDate(_to!),
              ),
              onPressed: () => _pickDate(isFrom: false),
            ),
          ] else
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.event_outlined),
                    label: Text(
                      _from == null ? tr('Data inicial') : formatDate(_from!),
                    ),
                    onPressed: () => _pickDate(isFrom: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.event_available_outlined),
                    label: Text(
                      _to == null ? tr('Data final') : formatDate(_to!),
                    ),
                    onPressed: () => _pickDate(isFrom: false),
                  ),
                ),
              ],
            ),
          if (_from != null || _to != null) ...[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: const Icon(Icons.clear),
                label: Text(tr('Limpar datas')),
                onPressed: _clearDates,
              ),
            ),
          ],
        ],
      ),
    );

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Cabeçalho: em fonte normal título e botões na
              // mesma linha; com a fonte grande os botões descem
              // para a linha de baixo (em Wrap, sem estourar a
              // largura) e o título fica inteiro.
              if (fontScale <= 1.3)
                Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.tune_outlined,
                        size: 18,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        tr('Filtros'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(tr('Cancelar')),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _apply,
                      child: Text(tr('Aplicar')),
                    ),
                  ],
                )
              else ...[
                Row(
                  children: [
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.tune_outlined,
                        size: 18,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        tr('Filtros'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(tr('Cancelar')),
                    ),
                    FilledButton(
                      onPressed: _apply,
                      child: Text(tr('Aplicar')),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _textController,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  labelText: tr('Palavra ou frase'),
                  hintText: tr('Ignora maiúsculas e acentos'),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _apply(),
              ),
              const SizedBox(height: 16),
              // Na horizontal Tipo | Datas lado a lado e a Tag
              // embaixo, em fila na largura toda: com muitas tags
              // ela cresce em linhas curtas, não numa coluna
              // gigante. Na vertical empilha.
              if (isLandscape) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 5, child: tipo),
                    const SizedBox(width: 16),
                    Expanded(flex: 3, child: datas),
                  ],
                ),
                const SizedBox(height: 16),
                tag,
              ]
              else ...[
                tipo,
                const SizedBox(height: 16),
                tag,
                const SizedBox(height: 16),
                datas,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
