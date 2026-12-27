import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../calendar/calendar_mark.dart';
import '../calendar/recurrence.dart';
import '../calendar/timetable.dart';
import '../l10n/app_strings.dart';
import '../l10n/translations.dart';
import '../utils/tag_colors.dart';
import '../widgets/calendar_mark_title.dart';
import '../widgets/landscape_form_dialog.dart';

/// Quadro de horários: grade fixa da rotina (segunda a domingo)
/// com as marcações do calendário da semana exibida como
/// lembretes. Item do quadro não aparece no calendário; tocar num
/// lembrete abre os detalhes existentes da marcação ([onMarkTap]).
/// A navegação de semana só muda os lembretes e as datas do
/// cabeçalho — a rotina é a mesma.
///
/// Arrastar é segurar e arrastar (toque curto continua abrindo a
/// edição/detalhes e arrastar sem segurar continua rolando a
/// grade): item do quadro vai para qualquer dia/linha; marcação
/// do calendário muda de horário como quiser — com horário, sem
/// horário ou fora da faixa — mas só dentro da mesma data: linha
/// atribui o horário dela, faixa "Sem horário" tira o horário
/// ([onMarkAssignTime]). Outra data recusa.
class TimetableView extends StatefulWidget {
  final List<CalendarMark> marks;
  final ValueChanged<CalendarMarkOccurrence> onMarkTap;

  /// Muda o horário da marcação arrastada dentro da mesma data:
  /// [timeMinutes] é o horário da linha destino, ou null quando
  /// soltou na faixa "Sem horário" (tira o horário). Devolve se
  /// gravou (a tela do calendário avisa sucesso/falha e reagenda
  /// lembretes pelo mecanismo existente).
  final Future<bool> Function(
    CalendarMarkOccurrence occurrence,
    int? timeMinutes,
  )
  onMarkAssignTime;

  /// Segunda-feira da semana inicial (a do dia selecionado no
  /// calendário).
  final DateTime initialWeekStart;

  const TimetableView({
    super.key,
    required this.marks,
    required this.onMarkTap,
    required this.onMarkAssignTime,
    required this.initialWeekStart,
  });

  @override
  State<TimetableView> createState() => _TimetableViewState();
}

typedef _CellContent = ({
  List<TimetableItem> items,
  List<CalendarMarkOccurrence> marks,
});

const _emptyCell = (
  items: <TimetableItem>[],
  marks: <CalendarMarkOccurrence>[],
);

/// O que está sendo arrastado: item do quadro (qualquer destino)
/// ou marcação do calendário (só mesma data).
class _DragPayload {
  final TimetableItem? item;
  final CalendarMarkOccurrence? occurrence;

  const _DragPayload.item(this.item) : occurrence = null;
  const _DragPayload.mark(this.occurrence) : item = null;
}

class _TimetableViewState extends State<TimetableView> {
  static const double _timeColumnWidth = 56;

  final _store = const TimetableStore();
  late DateTime _weekStart;
  List<TimetableItem> _items = const [];
  TimetableConfig _config = const TimetableConfig();
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _weekStart = timetableWeekStart(widget.initialWeekStart);
    _load();
  }

  @override
  void didUpdateWidget(TimetableView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Só adota a semana inicial nova quando ela muda (dia
    // selecionado no calendário mudou); reconstruções com a mesma
    // semana não desfazem a navegação feita aqui dentro.
    if (timetableWeekStart(widget.initialWeekStart) !=
        timetableWeekStart(oldWidget.initialWeekStart)) {
      _weekStart = timetableWeekStart(widget.initialWeekStart);
    }
  }

  Future<void> _load() async {
    try {
      final loaded = await _store.load();
      if (!mounted) return;
      setState(() {
        _items = loaded.items;
        _config = loaded.config;
        _loaded = true;
      });
    } catch (_) {
      // Sem acesso às preferências o quadro abre vazio/padrão em
      // vez de travar; salvar avisa se também falhar.
      if (mounted) setState(() => _loaded = true);
    }
  }

  double get _fontScale => MediaQuery.textScalerOf(context).scale(1);

  double get _blockHeight => 60 * _fontScale.clamp(1.0, 1.4);

  double _rowHeight(int maxBlocks) {
    if (maxBlocks == 0) return 64;
    // +1 da borda inferior da célula, que consome altura útil:
    // sem ele o bloco estoura 1px (overflow visto no aparelho).
    return math.max(
      64.0,
      9 + maxBlocks * _blockHeight + (maxBlocks - 1) * 4,
    );
  }

  void _showSnack(String text) {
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

  Future<void> _persistItems() async {
    try {
      await _store.saveItems(_items);
    } catch (_) {
      if (mounted) {
        _showSnack(tr('Não foi possível salvar o quadro de horários.'));
      }
    }
  }

  Future<void> _persistConfig() async {
    try {
      await _store.saveConfig(_config);
    } catch (_) {
      if (mounted) {
        _showSnack(tr('Não foi possível salvar o quadro de horários.'));
      }
    }
  }

  Future<void> _createItem(int weekday, int rowStart) async {
    final result = await showDialog<_ItemFormResult>(
      context: context,
      builder: (_) => _ItemFormDialog(
        initialWeekday: weekday,
        initialStartMinutes: rowStart,
        initialEndMinutes: math.min(
          _config.normalized.rowEnd(rowStart),
          1440,
        ),
        initialColorIndex: _items.length % kTagPalette.length,
      ),
    );
    final item = result?.item;
    if (item == null || !mounted) return;
    setState(() => _items = [..._items, item]);
    await _persistItems();
  }

  Future<void> _editItem(TimetableItem item) async {
    final result = await showDialog<_ItemFormResult>(
      context: context,
      builder: (_) => _ItemFormDialog(existing: item),
    );
    if (result == null || !mounted) return;
    if (result.delete) {
      setState(
        () => _items = [
          for (final candidate in _items)
            if (candidate.id != item.id) candidate,
        ],
      );
    } else if (result.item != null) {
      setState(
        () => _items = [
          for (final candidate in _items)
            candidate.id == item.id ? result.item! : candidate,
        ],
      );
    } else {
      return;
    }
    await _persistItems();
  }

  /// Soltar item em outra célula: dia e início da célula destino,
  /// duração mantida (encurtada só se passar das 24:00).
  Future<void> _moveItem(
    TimetableItem item,
    int weekday,
    int rowStart,
  ) async {
    if (item.weekday == weekday && item.startMinutes == rowStart) return;
    final duration = item.endMinutes - item.startMinutes;
    final moved = item.copyWith(
      weekday: weekday,
      startMinutes: rowStart,
      endMinutes: math.min(1440, rowStart + duration),
    );
    setState(
      () => _items = [
        for (final candidate in _items)
          candidate.id == item.id ? moved : candidate,
      ],
    );
    await _persistItems();
  }

  Future<void> _assignMarkTime(
    CalendarMarkOccurrence occurrence,
    int? timeMinutes,
  ) async {
    // Soltar onde já está não grava nada nem avisa sucesso à toa.
    if (occurrence.mark.timeMinutes == timeMinutes) return;
    await widget.onMarkAssignTime(occurrence, timeMinutes);
  }

  Future<void> _adjustConfig() async {
    final config = await showDialog<TimetableConfig>(
      context: context,
      builder: (_) => _ConfigFormDialog(initial: _config),
    );
    if (config == null || !mounted) return;
    setState(() => _config = config);
    await _persistConfig();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final config = _config.normalized;
    final rowStarts = config.rowStarts;
    final today = CalendarMark.dateOnly(DateTime.now());
    final weekDates = [
      for (var offset = 0; offset < 7; offset++) _datePlus(_weekStart, offset),
    ];

    // Conteúdo por célula: (dia, linha) para a grade e listas por
    // dia para as faixas do topo. Nada some: horário fora da
    // faixa configurada e marcação sem horário têm faixa própria.
    final cells = <(int, int), _CellContent>{};
    final noTimeByWeekday = <int, _CellContent>{};
    final outsideByWeekday = <int, _CellContent>{};

    _CellContent cellFor(Map<(int, int), _CellContent> map, (int, int) key) =>
        map.putIfAbsent(key, () => (items: [], marks: []));
    _CellContent dayFor(Map<int, _CellContent> map, int weekday) =>
        map.putIfAbsent(weekday, () => (items: [], marks: []));

    for (final item in _items) {
      final row = config.rowIndexFor(item.startMinutes);
      if (row == null) {
        dayFor(outsideByWeekday, item.weekday).items.add(item);
      } else {
        cellFor(cells, (item.weekday, row)).items.add(item);
      }
    }
    final weekEnd = _datePlus(_weekStart, 6);
    for (final mark in widget.marks) {
      for (final occurrence in occurrencesBetween(mark, _weekStart, weekEnd)) {
        final weekday = occurrence.date.weekday;
        final time = mark.timeMinutes;
        if (time == null) {
          dayFor(noTimeByWeekday, weekday).marks.add(occurrence);
        } else {
          final row = config.rowIndexFor(time);
          if (row == null) {
            dayFor(outsideByWeekday, weekday).marks.add(occurrence);
          } else {
            cellFor(cells, (weekday, row)).marks.add(occurrence);
          }
        }
      }
    }
    for (final content in [
      ...cells.values,
      ...noTimeByWeekday.values,
      ...outsideByWeekday.values,
    ]) {
      content.items.sort((left, right) {
        final byStart = left.startMinutes.compareTo(right.startMinutes);
        if (byStart != 0) return byStart;
        final byEnd = left.endMinutes.compareTo(right.endMinutes);
        return byEnd != 0 ? byEnd : left.title.compareTo(right.title);
      });
      content.marks.sort((left, right) {
        final byTime = (left.mark.timeMinutes ?? -1).compareTo(
          right.mark.timeMinutes ?? -1,
        );
        return byTime != 0 ? byTime : left.mark.id.compareTo(right.mark.id);
      });
    }

    int blocksOf(_CellContent content) =>
        content.items.length + content.marks.length;

    Widget dayCell({
      required double width,
      required double height,
      required int weekday,
      required int? rowStart,
      required _CellContent content,
      required bool isToday,
      // Faixa "Sem horário": destino que tira o horário da
      // marcação arrastada (só mesma data). A faixa "Fora da
      // faixa" não é destino de nada.
      bool noTimeTarget = false,
    }) {
      final blockWidth = width - 8;
      final blocks = <Widget>[
        for (final occurrence in content.marks)
          _markBlock(occurrence, blockWidth),
        for (final item in content.items) _itemBlock(item, blockWidth),
      ];
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          border: Border(
            right: BorderSide(color: scheme.outlineVariant),
            bottom: BorderSide(color: scheme.outlineVariant),
          ),
        ),
        child: DragTarget<_DragPayload>(
          // Item vai para qualquer linha de qualquer dia. Marcação
          // do calendário só muda dentro da mesma data: linha
          // atribui o horário dela, faixa "Sem horário" tira o
          // horário. Outra data e faixa "Fora da faixa" recusam.
          onWillAcceptWithDetails: (details) {
            final occurrence = details.data.occurrence;
            if (occurrence == null) return rowStart != null;
            return occurrence.date.weekday == weekday &&
                (rowStart != null || noTimeTarget);
          },
          onAcceptWithDetails: (details) {
            final item = details.data.item;
            if (item != null) {
              unawaited(_moveItem(item, weekday, rowStart!));
            } else {
              unawaited(
                _assignMarkTime(details.data.occurrence!, rowStart),
              );
            }
          },
          builder: (context, candidate, rejected) => Material(
            color: candidate.isNotEmpty
                ? scheme.primaryContainer.withValues(alpha: 0.45)
                : rejected.isNotEmpty
                ? scheme.errorContainer.withValues(alpha: 0.45)
                : isToday
                ? scheme.primaryContainer.withValues(alpha: 0.18)
                : Colors.transparent,
            child: InkWell(
            // Célula de horário: tocar na parte vazia cria item
            // naquela linha/dia (os blocos têm o próprio toque).
            // Faixas do topo não são horário, não criam.
            onTap: rowStart == null
                ? null
                : () => _createItem(weekday, rowStart),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var index = 0; index < blocks.length; index++) ...[
                      if (index > 0) const SizedBox(height: 4),
                      blocks[index],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget labelCell({
      required double height,
      required Widget child,
      Color? background,
    }) => Container(
      width: _timeColumnWidth,
      height: height,
      decoration: BoxDecoration(
        color: background,
        border: Border(
          right: BorderSide(color: scheme.outlineVariant),
          bottom: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      child: child,
    );

    Widget faixaRow({
      required String label,
      required IconData icon,
      required Map<int, _CellContent> byWeekday,
      required double dayWidth,
      bool noTimeTarget = false,
    }) {
      var maxBlocks = 0;
      for (var weekday = 1; weekday <= 7; weekday++) {
        maxBlocks = math.max(
          maxBlocks,
          blocksOf(byWeekday[weekday] ?? _emptyCell),
        );
      }
      // Faixa vazia ("Sem horário" sempre visível) também precisa
      // caber o rótulo com fonte grande.
      final height = math.max(
        _rowHeight(maxBlocks),
        64 * _fontScale.clamp(1.0, 1.4),
      );
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          labelCell(
            height: height,
            background: scheme.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Column(
                children: [
                  Icon(icon, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (var weekday = 1; weekday <= 7; weekday++)
            dayCell(
              width: dayWidth,
              height: height,
              weekday: weekday,
              rowStart: null,
              content: byWeekday[weekday] ?? _emptyCell,
              isToday: weekDates[weekday - 1] == today,
              noTimeTarget: noTimeTarget,
            ),
        ],
      );
    }

    final dateFormat = DateFormat('dd/MM', _localeCode());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: tr('Semana anterior'),
              icon: const Icon(Icons.chevron_left),
              onPressed: () =>
                  setState(() => _weekStart = _datePlus(_weekStart, -7)),
            ),
            TextButton.icon(
              onPressed: () => setState(
                () => _weekStart = timetableWeekStart(DateTime.now()),
              ),
              icon: const Icon(Icons.today_outlined),
              label: Text(tr('Hoje')),
            ),
            IconButton(
              tooltip: tr('Próxima semana'),
              icon: const Icon(Icons.chevron_right),
              onPressed: () =>
                  setState(() => _weekStart = _datePlus(_weekStart, 7)),
            ),
            Expanded(
              child: Text(
                '${dateFormat.format(weekDates.first)} – '
                '${dateFormat.format(weekDates.last)}',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: tr('Ajustar horários'),
              icon: const Icon(Icons.tune_outlined),
              onPressed: _adjustConfig,
            ),
          ],
        ),
        const Divider(height: 1),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final dayWidth = _dayWidth(available: constraints.maxWidth);
              final headerHeight = 52 * _fontScale.clamp(1.0, 1.4);
              final totalWidth = _timeColumnWidth + dayWidth * 7;
              return SingleChildScrollView(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: totalWidth,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Cabeçalho: dia curto localizado + data;
                        // hoje destacado.
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            labelCell(
                              height: headerHeight,
                              background: scheme.surfaceContainerLow,
                              child: Icon(
                                Icons.view_week_outlined,
                                size: 20,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            for (var weekday = 1; weekday <= 7; weekday++)
                              Container(
                                width: dayWidth,
                                height: headerHeight,
                                decoration: BoxDecoration(
                                  color: weekDates[weekday - 1] == today
                                      ? scheme.primaryContainer
                                      : scheme.surfaceContainerLow,
                                  border: Border(
                                    right: BorderSide(
                                      color: scheme.outlineVariant,
                                    ),
                                    bottom: BorderSide(
                                      color: scheme.outlineVariant,
                                    ),
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      _weekdayShort(weekday),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                            color:
                                                weekDates[weekday - 1] == today
                                                ? scheme.onPrimaryContainer
                                                : null,
                                          ),
                                    ),
                                    Text(
                                      dateFormat.format(
                                        weekDates[weekday - 1],
                                      ),
                                      maxLines: 1,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color:
                                                weekDates[weekday - 1] == today
                                                ? scheme.onPrimaryContainer
                                                : scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        // Sempre visível, mesmo vazia: é o destino
                        // para tirar o horário de uma marcação
                        // arrastando-a para cá.
                        faixaRow(
                          label: tr('Sem horário'),
                          icon: Icons.schedule_outlined,
                          byWeekday: noTimeByWeekday,
                          dayWidth: dayWidth,
                          noTimeTarget: true,
                        ),
                        if (outsideByWeekday.isNotEmpty)
                          faixaRow(
                            label: tr('Fora da faixa'),
                            icon: Icons.timer_off_outlined,
                            byWeekday: outsideByWeekday,
                            dayWidth: dayWidth,
                          ),
                        for (
                          var row = 0;
                          row < rowStarts.length;
                          row++
                        ) ...[
                          Builder(
                            builder: (context) {
                              var maxBlocks = 0;
                              for (var weekday = 1; weekday <= 7; weekday++) {
                                maxBlocks = math.max(
                                  maxBlocks,
                                  blocksOf(
                                    cells[(weekday, row)] ?? _emptyCell,
                                  ),
                                );
                              }
                              final height = _rowHeight(maxBlocks);
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  labelCell(
                                    height: height,
                                    child: Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Text(
                                        formatTimetableMinutes(rowStarts[row]),
                                        textAlign: TextAlign.center,
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                  ),
                                  for (var weekday = 1; weekday <= 7; weekday++)
                                    dayCell(
                                      width: dayWidth,
                                      height: height,
                                      weekday: weekday,
                                      rowStart: rowStarts[row],
                                      content:
                                          cells[(weekday, row)] ?? _emptyCell,
                                      isToday:
                                          weekDates[weekday - 1] == today,
                                    ),
                                ],
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Largura da coluna do dia: mínima legível (rola na horizontal
  /// no retrato) e estica para preencher na paisagem.
  double _dayWidth({required double available}) {
    final minimum = 120.0 * _fontScale.clamp(1.0, 1.6);
    return math.max(minimum, (available - _timeColumnWidth) / 7);
  }

  Widget _itemBlock(TimetableItem item, double width) {
    final theme = Theme.of(context);
    final color = tagColorFromHex(
      kTagPalette[item.colorIndex % kTagPalette.length],
    );
    final block = SizedBox(
      height: _blockHeight,
      child: Material(
        color: color.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: () => _editItem(item),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: color),
              borderRadius: BorderRadius.circular(8),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            // Sem horário no bloco: a posição na grade já diz.
            // Título é o principal; detalhes, se houver, vão
            // discretos numa linha abaixo.
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    item.title,
                    maxLines: item.details.isEmpty ? 3 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (item.details.isNotEmpty)
                  Text(
                    item.details,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return LongPressDraggable<_DragPayload>(
      data: _DragPayload.item(item),
      feedback: _dragFeedback(block, width),
      childWhenDragging: Opacity(opacity: 0.35, child: block),
      child: block,
    );
  }

  /// Bloco seguindo o dedo, com sombra, na largura da célula.
  Widget _dragFeedback(Widget block, double width) => SizedBox(
    width: width,
    child: Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(8),
      child: block,
    ),
  );

  /// Lembrete de marcação do calendário: visual tonal distinto do
  /// item do quadro; tocar abre os detalhes. Arrasta em qualquer
  /// estado (com horário, sem horário, fora da faixa), mas o
  /// destino só aceita a mesma data — linha muda o horário,
  /// faixa "Sem horário" tira o horário.
  Widget _markBlock(CalendarMarkOccurrence occurrence, double width) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mark = occurrence.mark;
    final block = SizedBox(
      height: _blockHeight,
      child: Material(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: () => widget.onMarkTap(occurrence),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(
                color: scheme.secondary.withValues(alpha: 0.5),
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        mark.isRecurring
                            ? Icons.event_repeat_outlined
                            : Icons.event_outlined,
                        size: 14,
                        color: scheme.onSecondaryContainer,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: CalendarMarkTitle(
                          mark: mark,
                          maxLines: 3,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSecondaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return LongPressDraggable<_DragPayload>(
      data: _DragPayload.mark(occurrence),
      feedback: _dragFeedback(block, width),
      childWhenDragging: Opacity(opacity: 0.35, child: block),
      onDragEnd: (details) {
        // Soltou fora da mesma data (ou na faixa "Fora da
        // faixa"): volta sem mudar nada, com aviso do porquê.
        if (!details.wasAccepted && mounted) {
          _showSnack(tr('A marcação só muda de horário no mesmo dia.'));
        }
      },
      child: block,
    );
  }
}

DateTime _datePlus(DateTime date, int days) =>
    DateTime(date.year, date.month, date.day + days);

/// Mesmo mapeamento de idioma que a tela do calendário passa ao
/// TableCalendar.
String _localeCode() => switch (AppStrings.currentCode) {
  'en' => 'en_US',
  'es' => 'es',
  'fr' => 'fr',
  _ => 'pt_BR',
};

// 01/01/2024 foi uma segunda-feira: o dia 1..7 de janeiro de 2024
// cai em segunda..domingo, para nomear o dia pelo intl.
String _weekdayShort(int weekday) =>
    DateFormat.E(_localeCode()).format(DateTime(2024, 1, weekday));


class _ItemFormResult {
  final TimetableItem? item;
  final bool delete;

  const _ItemFormResult({this.item, this.delete = false});
}

class _ItemFormDialog extends StatefulWidget {
  final TimetableItem? existing;
  final int initialWeekday;
  final int initialStartMinutes;
  final int initialEndMinutes;
  final int initialColorIndex;

  const _ItemFormDialog({
    this.existing,
    this.initialWeekday = 1,
    this.initialStartMinutes = 360,
    this.initialEndMinutes = 480,
    this.initialColorIndex = 0,
  });

  @override
  State<_ItemFormDialog> createState() => _ItemFormDialogState();
}

class _ItemFormDialogState extends State<_ItemFormDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _detailsController;

  // Dia e horário não são editáveis no formulário: vêm da célula
  // tocada ao criar e ficam fixos ao editar (mover é segurar e
  // arrastar o item na grade).
  late final int _weekday;
  late final int _startMinutes;
  late final int _endMinutes;
  late int _colorIndex;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _titleController = TextEditingController(text: existing?.title ?? '');
    _detailsController = TextEditingController(
      text: existing?.details ?? '',
    );
    _weekday = existing?.weekday ?? widget.initialWeekday;
    _startMinutes = existing?.startMinutes ?? widget.initialStartMinutes;
    _endMinutes = existing?.endMinutes ?? widget.initialEndMinutes;
    _colorIndex =
        (existing?.colorIndex ?? widget.initialColorIndex) %
        kTagPalette.length;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _detailsController.dispose();
    super.dispose();
  }

  void _save() {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = tr('Informe um título para o item.'));
      return;
    }
    Navigator.pop(
      context,
      _ItemFormResult(
        item: TimetableItem(
          id: widget.existing?.id ?? const Uuid().v4(),
          title: title,
          details: _detailsController.text.trim(),
          weekday: _weekday,
          startMinutes: _startMinutes,
          endMinutes: _endMinutes,
          colorIndex: _colorIndex,
        ),
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.delete_outline,
        title: Text(tr('Excluir item?')),
        content: Text(tr('Esta ação não pode ser desfeita.')),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.pop(context, false),
            icon: const Icon(Icons.close),
            label: Text(tr('Cancelar')),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.delete_outline),
            label: Text(tr('Excluir')),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      Navigator.pop(context, const _ItemFormResult(delete: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final editing = widget.existing != null;
    return LandscapeFormDialog(
      icon: Icons.view_week_outlined,
      title: Text(editing ? tr('Editar item') : tr('Novo item')),
      content: SizedBox(
        width: math.min(420.0, MediaQuery.sizeOf(context).width - 64),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _titleController,
              autofocus: !editing,
              scrollPadding: const EdgeInsets.only(bottom: 24),
              decoration: InputDecoration(
                labelText: tr('Título'),
                prefixIcon: const Icon(Icons.title_outlined),
              ),
              textCapitalization: TextCapitalization.sentences,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _detailsController,
              minLines: 2,
              maxLines: 5,
              scrollPadding: const EdgeInsets.only(bottom: 24),
              decoration: InputDecoration(
                labelText: tr('Detalhes'),
                prefixIcon: const Icon(Icons.notes_outlined),
                alignLabelWithHint: true,
              ),
              textCapitalization: TextCapitalization.sentences,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  Icons.palette_outlined,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(tr('Cor'), style: theme.textTheme.titleSmall),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var index = 0; index < kTagPalette.length; index++)
                  Tooltip(
                    message: '${tr('Cor')} ${index + 1}',
                    child: InkWell(
                      onTap: () => setState(() => _colorIndex = index),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: tagColorFromHex(kTagPalette[index]),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _colorIndex == index
                                ? scheme.onSurface
                                : scheme.outlineVariant,
                            width: _colorIndex == index ? 3 : 1,
                          ),
                        ),
                        child: _colorIndex == index
                            ? Icon(
                                Icons.check,
                                color:
                                    ThemeData.estimateBrightnessForColor(
                                          tagColorFromHex(kTagPalette[index]),
                                        ) ==
                                        Brightness.dark
                                    ? Colors.white
                                    : Colors.black,
                              )
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: scheme.error)),
            ],
            if (editing) ...[
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _confirmDelete,
                  icon: const Icon(Icons.delete_outline),
                  label: Text(tr('Excluir item')),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close),
          label: Text(tr('Cancelar')),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.check),
          label: Text(tr('Salvar')),
        ),
      ],
    );
  }
}

/// Ajustar horários: cada linha da grade é editável uma a uma —
/// adicionar, remover e pôr o horário que quiser. Substitui o
/// ajuste antigo de início/fim/intervalo uniformes; a grade que
/// ele gerava vira a lista inicial, então quem já ajustou não
/// perde nada. O fim é o fim da última linha (e a fronteira da
/// faixa "Fora da faixa").
class _ConfigFormDialog extends StatefulWidget {
  final TimetableConfig initial;

  const _ConfigFormDialog({required this.initial});

  @override
  State<_ConfigFormDialog> createState() => _ConfigFormDialogState();
}

class _ConfigFormDialogState extends State<_ConfigFormDialog> {
  late List<int> _rows;
  late int _endMinutes;
  String? _error;

  @override
  void initState() {
    super.initState();
    final config = widget.initial.normalized;
    _rows = config.rowStarts;
    _endMinutes = config.endMinutes;
  }

  Future<void> _editRow(int index) async {
    final minutes = await _pickMinutes(context, _rows[index]);
    if (minutes == null || !mounted) return;
    if (minutes != _rows[index] && _rows.contains(minutes)) {
      setState(
        () => _error = tr('Já existe uma linha neste horário.'),
      );
      return;
    }
    setState(() {
      _rows = [..._rows]..[index] = minutes;
      _rows.sort();
      _error = null;
    });
  }

  Future<void> _addRow() async {
    // Sugestão: uma hora depois da última linha (ou 06:00 numa
    // grade de uma linha só no fim do dia); o seletor decide.
    final suggestion = math.min(1439, _rows.last + 60);
    final minutes = await _pickMinutes(context, suggestion);
    if (minutes == null || !mounted) return;
    if (_rows.contains(minutes)) {
      setState(
        () => _error = tr('Já existe uma linha neste horário.'),
      );
      return;
    }
    setState(() {
      _rows = [..._rows, minutes]..sort();
      _error = null;
    });
  }

  void _removeRow(int index) {
    // Mínimo de uma linha: grade sem linha nenhuma não tem onde
    // pôr item nem marcação.
    if (_rows.length <= 1) return;
    setState(() {
      _rows = [..._rows]..removeAt(index);
      _error = null;
    });
  }

  Future<void> _chooseEnd() async {
    final minutes = await _pickMinutes(context, _endMinutes);
    if (minutes == null || !mounted) return;
    setState(() {
      _endMinutes = minutes;
      _error = null;
    });
  }

  void _save() {
    if (_endMinutes <= _rows.last) {
      setState(
        () => _error = tr('O fim precisa ser depois da última linha.'),
      );
      return;
    }
    Navigator.pop(
      context,
      TimetableConfig(
        startMinutes: _rows.first,
        endMinutes: _endMinutes,
        stepMinutes: widget.initial.normalized.stepMinutes,
        customRows: _rows,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return LandscapeFormDialog(
      icon: Icons.tune_outlined,
      title: Text(tr('Ajustar horários')),
      content: SizedBox(
        width: math.min(420.0, MediaQuery.sizeOf(context).width - 64),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.view_week_outlined,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Text(
                  tr('Linhas de horário'),
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
            const SizedBox(height: 4),
            for (var index = 0; index < _rows.length; index++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.schedule_outlined),
                title: Text(formatTimetableMinutes(_rows[index])),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: tr('Remover linha'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: _rows.length <= 1
                          ? null
                          : () => _removeRow(index),
                    ),
                    const Icon(Icons.edit_outlined, size: 18),
                  ],
                ),
                onTap: () => _editRow(index),
              ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: _addRow,
                icon: const Icon(Icons.add),
                label: Text(tr('Adicionar linha')),
              ),
            ),
            const SizedBox(height: 12),
            _TimeField(
              icon: Icons.timer_outlined,
              label: tr('Fim'),
              minutes: _endMinutes,
              onTap: _chooseEnd,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: TextStyle(color: scheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close),
          label: Text(tr('Cancelar')),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.check),
          label: Text(tr('Salvar')),
        ),
      ],
    );
  }
}

/// Linha de horário tocável (ícone + rótulo + valor), abrindo o
/// seletor de horário do sistema.
class _TimeField extends StatelessWidget {
  final IconData icon;
  final String label;
  final int minutes;
  final VoidCallback onTap;

  const _TimeField({
    required this.icon,
    required this.label,
    required this.minutes,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(icon),
    title: Text(label),
    subtitle: Text(formatTimetableMinutes(minutes)),
    trailing: const Icon(Icons.edit_outlined, size: 18),
    onTap: onTap,
  );
}

/// showTimePicker não tem 24:00: fim às 24:00 abre o seletor em
/// 23:59 (confirmar sem mexer grava 23:59).
Future<int?> _pickMinutes(BuildContext context, int minutes) async {
  final clamped = minutes.clamp(0, 1439);
  final picked = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: clamped ~/ 60, minute: clamped % 60),
  );
  return picked == null ? null : picked.hour * 60 + picked.minute;
}
