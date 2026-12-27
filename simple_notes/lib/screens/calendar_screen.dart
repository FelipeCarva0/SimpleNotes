import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:table_calendar/table_calendar.dart';

import '../calendar/calendar_mark.dart';
import '../calendar/recurrence.dart';
import '../calendar/timetable.dart' show timetableWeekStart;
import '../models/conversation.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../providers/security_providers.dart';
import '../security/unlock_flow.dart';
import 'calendar_mark_editor.dart';
import 'chat_screen.dart';
import 'calendar_settings_screen.dart';
import 'timetable_view.dart';
import '../widgets/calendar_mark_title.dart';
import '../widgets/app_state_view.dart';
import '../widgets/message_content_view.dart';
import '../l10n/translations.dart';
import '../l10n/app_strings.dart';
import '../widgets/landscape_form_dialog.dart';

Future<void> createCalendarMarksForMessages(
  BuildContext context,
  WidgetRef ref,
  List<Message> messages,
) async {
  if (messages.isEmpty) return;
  final dateChoice = await showModalBottomSheet<_MessageMarkDateChoice>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        child: Wrap(
        children: [
          ListTile(title: Text(tr('Quando marcar?'))),
          ListTile(
            leading: const Icon(Icons.event_available_outlined),
            title: Text(tr('Na data da anotação')),
            onTap: () => Navigator.pop(
              context,
              const _MessageMarkDateChoice(useMessageDate: true),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.today_outlined),
            title: Text(tr('Na data de hoje')),
            onTap: () => Navigator.pop(
              context,
              const _MessageMarkDateChoice(useToday: true),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.calendar_month),
            title: Text(tr('Escolher data')),
            onTap: () => Navigator.pop(context, const _MessageMarkDateChoice()),
          ),
          ],
        ),
      ),
    ),
  );
  if (dateChoice == null || !context.mounted) return;

  DateTime? commonDate;
  if (dateChoice.useToday) {
    // Sem date picker: todas as anotações selecionadas são marcadas
    // hoje, e o editor já abre com a data de hoje.
    commonDate = CalendarMark.dateOnly(DateTime.now());
  } else if (!dateChoice.useMessageDate) {
    commonDate = await showDatePicker(
      context: context,
      initialDate: messages.first.data,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (commonDate == null || !context.mounted) return;
  }

  final editorResult = await showCalendarMarkEditor(
    context,
    initialDate: commonDate ?? messages.first.data,
    conversationId: messages.first.conversationId,
    messageId: messages.first.id,
  );
  if (editorResult == null || !context.mounted) return;

  final drafts = messages
      .map(
        (message) => CalendarMarkDraft(
          date: CalendarMark.dateOnly(commonDate ?? message.data),
          timeMinutes: editorResult.draft.timeMinutes,
          conversationId: message.conversationId,
          messageId: message.id,
          recurrenceType: editorResult.draft.recurrenceType,
          recurrenceInterval: editorResult.draft.recurrenceInterval,
          recurrenceDays: editorResult.draft.recurrenceDays,
          recurrenceUntil: editorResult.draft.recurrenceUntil,
          recurrenceCount: editorResult.draft.recurrenceCount,
        ),
      )
      .toList();
  try {
    final created = await ref
        .read(calendarRepositoryProvider)
        .createMany(drafts, reminderOffsets: editorResult.reminderOffsets);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            created.length == 1
                ? tr('Marcação criada.')
                : tr('${created.length} marcações criadas.'),
          ),
          duration: const Duration(seconds: 5),
          dismissDirection: DismissDirection.horizontal,
        ),
      );
    }
  } catch (error) {
    debugPrint(tr('Erro ao criar marcação de anotação: $error'));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('Não foi possível criar a marcação.')),
          duration: Duration(seconds: 5),
          dismissDirection: DismissDirection.horizontal,
        ),
      );
    }
  }
}

class _MessageMarkDateChoice {
  final bool useMessageDate;
  final bool useToday;

  const _MessageMarkDateChoice({
    this.useMessageDate = false,
    this.useToday = false,
  });
}

class CalendarScreen extends ConsumerStatefulWidget {
  final String? initialMarkId;
  final DateTime? initialOccurrenceDate;
  final bool isTab;

  const CalendarScreen({
    super.key,
    this.initialMarkId,
    this.initialOccurrenceDate,
    this.isTab = false,
  });

  @override
  ConsumerState<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends ConsumerState<CalendarScreen>
    with WidgetsBindingObserver {
  String? _protectedDetailsConversationId;
  DateTime _focusedDay = CalendarMark.dateOnly(DateTime.now());
  DateTime _selectedDay = CalendarMark.dateOnly(DateTime.now());
  bool _initialMarkOpened = false;

  /// Quadro de horários no lugar do calendário (mesma tela,
  /// ícone no AppBar alterna).
  bool _showTimetable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Ocorrências do mês visível pré-computadas uma vez por emissão de
  // marcações/mês: o eventLoader é chamado para ~42 dias por build e
  // antes cada chamada varria todas as marcações expandindo recorrência.
  List<CalendarMark>? _cachedMarks;
  DateTime? _cachedMonth;
  Map<DateTime, List<CalendarMarkOccurrence>> _cachedOccurrences = const {};

  Map<DateTime, List<CalendarMarkOccurrence>> _occurrencesByDay(
    List<CalendarMark> marks,
  ) {
    final month = DateTime(_focusedDay.year, _focusedDay.month);
    if (identical(_cachedMarks, marks) && _cachedMonth == month) {
      return _cachedOccurrences;
    }
    // Grade do mês: até 6 semanas, com dias dos meses vizinhos.
    final rangeStart = month.subtract(const Duration(days: 7));
    final rangeEnd = DateTime(month.year, month.month + 1, 7);
    final byDay = <DateTime, List<CalendarMarkOccurrence>>{};
    for (final mark in marks) {
      for (final occurrence in occurrencesBetween(mark, rangeStart, rangeEnd)) {
        (byDay[CalendarMark.dateOnly(occurrence.date)] ??= []).add(occurrence);
      }
    }
    for (final occurrences in byDay.values) {
      occurrences.sort((left, right) {
        final byTime = (left.mark.timeMinutes ?? 24 * 60).compareTo(
          right.mark.timeMinutes ?? 24 * 60,
        );
        return byTime != 0 ? byTime : left.mark.id.compareTo(right.mark.id);
      });
    }
    _cachedMarks = marks;
    _cachedMonth = month;
    _cachedOccurrences = byDay;
    return byDay;
  }

  List<CalendarMarkOccurrence> _occurrencesFor(
    List<CalendarMark> marks,
    DateTime day,
  ) =>
      _occurrencesByDay(marks)[CalendarMark.dateOnly(day)] ?? const [];

  Future<void> _createStandalone() async {
    final result = await showCalendarMarkEditor(
      context,
      initialDate: _selectedDay,
    );
    if (result == null || !mounted) return;
    try {
      await ref
          .read(calendarRepositoryProvider)
          .create(result.draft, reminderOffsets: result.reminderOffsets);
      if (mounted) _showSnack(tr('Marcação criada.'));
    } catch (error) {
      debugPrint(tr('Erro ao criar marcação avulsa: $error'));
      if (mounted) _showSnack(tr('Não foi possível criar a marcação.'));
    }
  }

  Future<void> _showDetails(CalendarMarkOccurrence occurrence) async {
    final calendar = ref.read(calendarRepositoryProvider);
    final conversationRepo = ref.read(conversationRepositoryProvider);
    try {
      final mark = await calendar.byId(occurrence.mark.id);
      if (!mounted || mark == null) {
        if (mounted) _showSnack(tr('Esta marcação não existe mais.'));
        return;
      }

      Conversation? conversation;
      Message? message;
      if (mark.conversationId != null && mark.messageId != null) {
        conversation = await conversationRepo.getById(mark.conversationId!);
        if (conversation == null) {
          if (mounted) _showSnack(tr('A nota desta marcação não existe mais.'));
          return;
        }
        if (!mounted) return;
        if (conversation.protegidoPorSenha &&
            !conversationRepo.isUnlocked(conversation.id)) {
          final outcome = await runUnlockFlow(
            context: context,
            conversationId: conversation.id,
            conversationTitle: conversation.tituloExibido,
            repo: conversationRepo,
            bio: ref.read(biometricUnlockProvider),
          );
          if (!mounted ||
              (outcome != UnlockOutcome.unlockedByBiometric &&
                  outcome != UnlockOutcome.unlockedByPassword)) {
            return;
          }
        }
        message = (await conversationRepo.getMessagesByIds([
          mark.messageId!,
        ])).firstOrNull;
        if (message == null) {
          if (mounted) _showSnack(tr('A anotação desta marcação não existe mais.'));
          return;
        }
      }

      if (!mounted) return;
      _protectedDetailsConversationId = conversation?.protegidoPorSenha == true
          ? conversation!.id
          : null;
      try {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => _CalendarMarkDetailsDialog(
            occurrence: CalendarMarkOccurrence(
              mark: mark,
              date: occurrence.date,
            ),
            conversation: conversation,
            message: message,
            onOpenMessage: message == null
                ? null
                : () {
                    Navigator.pop(dialogContext);
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => ChatScreen(
                          conversationId: conversation!.id,
                          initialMessageId: message!.id,
                        ),
                      ),
                    );
                  },
            onEdit: () {
              Navigator.pop(dialogContext);
              unawaited(_editOccurrence(occurrence));
            },
            onDelete: () {
              Navigator.pop(dialogContext);
              unawaited(_deleteOccurrence(occurrence));
            },
          ),
        );
      } finally {
        _protectedDetailsConversationId = null;
      }
    } catch (error) {
      debugPrint(tr('Erro ao abrir marcação: $error'));
      if (mounted) _showSnack(tr('Não foi possível abrir a marcação.'));
    }
  }

  /// Quadro de horários: marcação arrastada dentro da mesma data
  /// muda de horário como quiser — linha atribui o horário dela,
  /// faixa "Sem horário" tira o horário ([timeMinutes] null),
  /// valendo com horário, sem horário ou fora da faixa. É a mesma
  /// marcação (o calendário reflete); recorrente muda só esta
  /// ocorrência (exceção na série), sem tocar nas outras.
  /// Lembretes existentes acompanham pelo reagendamento que já
  /// escuta mudanças no banco.
  Future<bool> _assignMarkTime(
    CalendarMarkOccurrence occurrence,
    int? timeMinutes,
  ) async {
    final repository = ref.read(calendarRepositoryProvider);
    try {
      final mark = await repository.byId(occurrence.mark.id);
      if (mark == null) return false;
      final reminders = await repository.remindersFor(mark.id);
      await repository.editOccurrence(
        markId: mark.id,
        occurrence: occurrence.date,
        scope: mark.isRecurring
            ? OccurrenceChangeScope.thisOccurrence
            : OccurrenceChangeScope.all,
        draft: CalendarMarkDraft(
          title: mark.title,
          description: mark.description,
          date: mark.isRecurring ? occurrence.date : mark.date,
          timeMinutes: timeMinutes,
          conversationId: mark.conversationId,
          messageId: mark.messageId,
          recurrenceType: mark.recurrenceType,
          recurrenceInterval: mark.recurrenceInterval,
          recurrenceDays: mark.recurrenceDays,
          recurrenceUntil: mark.recurrenceUntil,
          recurrenceCount: mark.recurrenceCount,
          exceptions: mark.exceptions,
        ),
        reminderOffsets: reminders
            .map((reminder) => reminder.offsetMinutes)
            .toList(),
      );
      if (mounted) _showSnack(tr('Marcação atualizada.'));
      return true;
    } catch (error) {
      debugPrint(tr('Erro ao definir horário da marcação: $error'));
      if (mounted) {
        _showSnack(tr('Não foi possível editar a marcação.'));
      }
      return false;
    }
  }

  Future<OccurrenceChangeScope?> _chooseScope({required bool deleting}) =>
      showDialog<OccurrenceChangeScope>(
        context: context,
        builder: (context) => StandardDialog(
          icon: deleting ? Icons.delete_outline : Icons.edit_outlined,
          title: Text(deleting ? tr('Excluir recorrência') : tr('Editar recorrência')),
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            // ITEM 5 — ícone identificador em cada opção.
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.pop(context, OccurrenceChangeScope.thisOccurrence),
              child: Row(
                children: [
                  Icon(Icons.event_outlined),
                  SizedBox(width: 12),
                  Text(tr('Só esta ocorrência')),
                ],
              ),
            ),
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.pop(context, OccurrenceChangeScope.thisAndFuture),
              child: Row(
                children: [
                  Icon(Icons.event_repeat_outlined),
                  SizedBox(width: 12),
                  Text(tr('Esta e as próximas')),
                ],
              ),
            ),
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.pop(context, OccurrenceChangeScope.all),
              child: Row(
                children: [
                  Icon(Icons.event_repeat),
                  SizedBox(width: 12),
                  Text(tr('Todas')),
                ],
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context),
              child: Row(
                children: [
                  Icon(Icons.close),
                  SizedBox(width: 12),
                  Text(tr('Cancelar')),
                ],
              ),
            ),
            ],
          ),
        ),
      );

  Future<void> _editOccurrence(CalendarMarkOccurrence occurrence) async {
    final repository = ref.read(calendarRepositoryProvider);
    final mark = await repository.byId(occurrence.mark.id);
    if (!mounted || mark == null) return;
    final scope = mark.isRecurring
        ? await _chooseScope(deleting: false)
        : OccurrenceChangeScope.all;
    if (scope == null || !mounted) return;
    final reminders = await repository.remindersFor(mark.id);
    if (!mounted) return;
    final useOccurrenceDate = scope != OccurrenceChangeScope.all;
    final result = await showCalendarMarkEditor(
      context,
      initialDate: useOccurrenceDate ? occurrence.date : mark.date,
      mark: mark,
      reminderOffsets: reminders
          .map((reminder) => reminder.offsetMinutes)
          .toList(),
      overrideMarkDate: useOccurrenceDate,
    );
    if (result == null || !mounted) return;
    try {
      await repository.editOccurrence(
        markId: mark.id,
        occurrence: occurrence.date,
        scope: scope,
        draft: result.draft,
        reminderOffsets: result.reminderOffsets,
      );
      if (mounted) _showSnack(tr('Marcação atualizada.'));
    } catch (error) {
      debugPrint(tr('Erro ao editar marcação: $error'));
      if (mounted) _showSnack(tr('Não foi possível editar a marcação.'));
    }
  }

  Future<void> _deleteOccurrence(CalendarMarkOccurrence occurrence) async {
    final mark = await ref
        .read(calendarRepositoryProvider)
        .byId(occurrence.mark.id);
    if (!mounted || mark == null) return;
    final scope = mark.isRecurring
        ? await _chooseScope(deleting: true)
        : OccurrenceChangeScope.all;
    if (scope == null || !mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.delete_outline,
        title: Text(tr('Excluir marcação?')),
        content: Text(tr('Esta ação não pode ser desfeita.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref
          .read(calendarRepositoryProvider)
          .deleteOccurrence(
            markId: mark.id,
            occurrence: occurrence.date,
            scope: scope,
          );
      if (mounted) _showSnack(tr('Marcação excluída.'));
    } catch (error) {
      debugPrint(tr('Erro ao excluir marcação: $error'));
      if (mounted) _showSnack(tr('Não foi possível excluir a marcação.'));
    }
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final conversationId = _protectedDetailsConversationId;
    if (conversationId == null) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (ref.read(appLockShieldProvider).isProtecting) return;
      _returnHomeFromProtectedDetails();
    } else if (state == AppLifecycleState.resumed &&
        !ref.read(conversationRepositoryProvider).isUnlocked(conversationId)) {
      _returnHomeFromProtectedDetails();
    }
  }

  void _returnHomeFromProtectedDetails() {
    _protectedDetailsConversationId = null;
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final marksAsync = ref.watch(calendarMarksProvider);
    final scheme = Theme.of(context).colorScheme;
    // Tamanho da fonte das configurações (textScaler): as alturas
    // fixas da biblioteca (dias da semana 16, linha 52) cortavam os
    // rótulos dom/seg/ter... com a fonte maior. Acompanham a escala,
    // com teto para o calendário não deformar.
    final fontScale = MediaQuery.textScalerOf(context).scale(1);
    final screenSize = MediaQuery.sizeOf(context);
    final isLandscape =
        screenSize.width > screenSize.height && screenSize.width >= 560;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.isTab,
        title: Text(
          _showTimetable ? tr('Quadro de horários') : tr('Calendário'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: _showTimetable
                ? tr('Calendário')
                : tr('Quadro de horários'),
            icon: Icon(
              _showTimetable
                  ? Icons.calendar_month
                  : Icons.view_week_outlined,
            ),
            onPressed: () =>
                setState(() => _showTimetable = !_showTimetable),
          ),
          IconButton(
            tooltip: tr('Configurações de lembretes'),
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CalendarSettingsScreen()),
            ),
          ),
        ],
      ),
      // Na horizontal o botão entra no painel esquerdo, para não
      // cobrir marcações nem o calendário. No quadro de horários
      // ele some: item novo nasce tocando numa célula vazia (a
      // dica fica no topo do quadro).
      floatingActionButton: isLandscape || _showTimetable
          ? null
          : FloatingActionButton.extended(
              heroTag: null,
              onPressed: _createStandalone,
              icon: const Icon(Icons.add),
              label: Text(tr('Nova marcação')),
            ),
      body: marksAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) {
          debugPrint(tr('Falha ao carregar marcações: $error'));
          return AppStateView(
            icon: Icons.event_busy_outlined,
            title: tr('Não foi possível carregar o calendário'),
            message: tr('Tente novamente.'),
            isError: true,
            action: FilledButton.tonalIcon(
              onPressed: () => ref.invalidate(calendarMarksProvider),
              icon: const Icon(Icons.refresh),
              label: Text(tr('Tentar novamente')),
            ),
          );
        },
        data: (marks) {
          _openInitialMarkIfRequested(marks);
          if (_showTimetable) {
            return TimetableView(
              marks: marks,
              onMarkTap: _showDetails,
              onMarkAssignTime: _assignMarkTime,
              initialWeekStart: timetableWeekStart(_selectedDay),
            );
          }
          final occurrences = _occurrencesFor(marks, _selectedDay);
          // Até 2,5 (margem acima do máximo do app, 1,5): o
          // teto 2,0 parava de acompanhar e dom/seg/ter cortava.
          final daysOfWeekHeight = 20 * fontScale.clamp(1.0, 2.5);

          Widget calendar(double rowHeight, {bool sixWeeks = false}) =>
              TableCalendar<CalendarMarkOccurrence>(
                locale: switch (AppStrings.currentCode) {
                  'en' => 'en_US',
                  'es' => 'es',
                  'fr' => 'fr',
                  _ => 'pt_BR',
                },
                // 20 = altura de linha do texto padrão; escala com a
                // fonte para os dias da semana não cortarem (o padrão
                // da biblioteca é 16 fixo). Linha do dia escala com
                // teto menor, só para o número respirar. Na horizontal
                // a altura da linha é calculada para o mês inteiro
                // caber na altura disponível, sem rolagem.
                daysOfWeekHeight: daysOfWeekHeight,
                rowHeight: rowHeight,
                firstDay: DateTime(1900),
                lastDay: DateTime(2200),
                focusedDay: _focusedDay,
                calendarFormat: CalendarFormat.month,
                sixWeekMonthsEnforced: sixWeeks,
                availableCalendarFormats: {CalendarFormat.month: tr('Mês')},
                selectedDayPredicate: (day) => isSameDay(_selectedDay, day),
                eventLoader: (day) => _occurrencesFor(marks, day),
                onDaySelected: (selected, focused) => setState(() {
                  _selectedDay = CalendarMark.dateOnly(selected);
                  _focusedDay = focused;
                }),
                onPageChanged: (focused) =>
                    setState(() => _focusedDay = focused),
                headerStyle: const HeaderStyle(
                  titleCentered: true,
                  formatButtonVisible: false,
                  headerPadding: EdgeInsets.zero,
                  leftChevronPadding: EdgeInsets.all(8),
                  rightChevronPadding: EdgeInsets.all(8),
                  titleTextStyle: TextStyle(fontSize: 16),
                ),
                calendarStyle: CalendarStyle(
                  // O limiar do número menor acompanha a fonte:
                  // 24 fixo em fonte 2,5 punha número de 14 (35
                  // na tela) numa linha que não o comporta.
                  defaultTextStyle: TextStyle(
                    fontSize: rowHeight < 24 * fontScale ? 11 : 14,
                  ),
                  weekendTextStyle: TextStyle(
                    fontSize: rowHeight < 24 * fontScale ? 11 : 14,
                  ),
                  outsideTextStyle: TextStyle(
                    fontSize: rowHeight < 24 * fontScale ? 11 : 14,
                  ),
                  markerSize: rowHeight < 24 * fontScale ? 4 : 6,
                  markerDecoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                  todayDecoration: BoxDecoration(
                    color: scheme.tertiaryContainer,
                    shape: BoxShape.circle,
                  ),
                  selectedDecoration: BoxDecoration(
                    color: scheme.primary,
                    shape: BoxShape.circle,
                  ),
                  todayTextStyle: TextStyle(
                    color: scheme.onTertiaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                  selectedTextStyle: TextStyle(
                    color: scheme.onPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              );

          if (!isLandscape) {
            final rowHeight = 52 * fontScale.clamp(1.0, 1.25);
            return LayoutBuilder(
              builder: (context, constraints) {
                // Fonte máxima + altura curta (tela dividida): o
                // mês inteiro + lista mínima não cabem; rola a
                // tela toda em vez de estourar a coluna.
                final calendarHeight =
                    56 + daysOfWeekHeight + 6 * rowHeight + 1;
                if (constraints.maxHeight < calendarHeight + 160) {
                  return SingleChildScrollView(
                    child: Column(
                      children: [
                        calendar(rowHeight),
                        const Divider(height: 1),
                        SizedBox(
                          height: 320,
                          child: _DayMarkList(
                            occurrences: occurrences,
                            onTap: _showDetails,
                          ),
                        ),
                      ],
                    ),
                  );
                }
                return Column(
                  children: [
                    calendar(rowHeight),
                    const Divider(height: 1),
                    Expanded(
                      child: _DayMarkList(
                        occurrences: occurrences,
                        onTap: _showDetails,
                      ),
                    ),
                  ],
                );
              },
            );
          }

          // Horizontal: avisos/marcações da data selecionada à
          // esquerda, calendário à direita. Os dois lados ocupam a
          // altura toda; a lista rola sozinha e o mês cabe inteiro.
          return LayoutBuilder(
            builder: (context, constraints) {
              // Cabeçalho compacto do mês (~56) + dias da semana + 6 semanas.
              // A linha nunca fica menor que o número do dia na
              // fonte do usuário (11 * escala + respiro): com
              // fonte grande/altura curta o mês rola no painel
              // direito em vez de cortar os números.
              final desiredRow = 52.0 * fontScale.clamp(1.0, 1.25);
              final rawMinRow = 11 * fontScale * 1.4 + 8;
              final minRow = rawMinRow < desiredRow
                  ? rawMinRow
                  : desiredRow;
              final rowHeight =
                  ((constraints.maxHeight - 56 - daysOfWeekHeight) / 6)
                      .clamp(minRow, desiredRow);
              // Com o teclado aberto atrás do formulário, a altura
              // pode cair para ~118: o painel esquerdo achata o
              // título e o botão e rola, para não estourar.
              final compactPanel = constraints.maxHeight < 200;
              final panelTitle = Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  compactPanel ? 6 : 12,
                  16,
                  compactPanel ? 0 : 4,
                ),
                child: Text(
                  MaterialLocalizations.of(
                    context,
                  ).formatMediumDate(_selectedDay),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: compactPanel
                      ? Theme.of(context).textTheme.titleSmall
                      : Theme.of(context).textTheme.titleMedium,
                ),
              );
              final panelButton = Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  compactPanel ? 4 : 8,
                  16,
                  compactPanel ? 8 : 12,
                ),
                child: FilledButton.icon(
                  onPressed: _createStandalone,
                  style: compactPanel
                      ? FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(36),
                          visualDensity: VisualDensity.compact,
                        )
                      : null,
                  icon: const Icon(Icons.add),
                  label: Text(tr('Nova marcação')),
                ),
              );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 5,
                    child: compactPanel
                        ? SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.stretch,
                              children: [
                                panelTitle,
                                SizedBox(
                                  height: 120,
                                  child: _DayMarkList(
                                    occurrences: occurrences,
                                    onTap: _showDetails,
                                  ),
                                ),
                                panelButton,
                              ],
                            ),
                          )
                        : Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.stretch,
                            children: [
                              panelTitle,
                              Expanded(
                                child: _DayMarkList(
                                  occurrences: occurrences,
                                  onTap: _showDetails,
                                ),
                              ),
                              panelButton,
                            ],
                          ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    flex: 6,
                    child: SingleChildScrollView(
                      child: calendar(rowHeight, sixWeeks: true),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  void _openInitialMarkIfRequested(List<CalendarMark> marks) {
    final id = widget.initialMarkId;
    final date = widget.initialOccurrenceDate;
    if (_initialMarkOpened || id == null || date == null) return;
    _initialMarkOpened = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      CalendarMark? mark;
      for (final candidate in marks) {
        if (candidate.id == id) {
          mark = candidate;
          break;
        }
      }
      if (mark == null) {
        _showSnack(tr('Esta marcação não existe mais.'));
        return;
      }
      final occurrence = occurrencesBetween(mark, date, date).firstOrNull;
      if (occurrence == null) {
        _showSnack(tr('Esta ocorrência não está mais disponível.'));
        return;
      }
      setState(() {
        _selectedDay = CalendarMark.dateOnly(date);
        _focusedDay = CalendarMark.dateOnly(date);
      });
      unawaited(_showDetails(occurrence));
    });
  }
}

class _DayMarkList extends ConsumerWidget {
  final List<CalendarMarkOccurrence> occurrences;
  final ValueChanged<CalendarMarkOccurrence> onTap;

  const _DayMarkList({required this.occurrences, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (occurrences.isEmpty) {
      return AppStateView(
        icon: Icons.event_note_outlined,
        title: tr('Nenhuma marcação neste dia'),
      );
    }
    return ListView.builder(
      itemCount: occurrences.length,
      itemBuilder: (context, index) {
        final occurrence = occurrences[index];
        final mark = occurrence.mark;
        final time = mark.timeMinutes;
        final subtitle = mark.conversationId == null ? mark.description : null;
        return ListTile(
          leading: Icon(
            mark.isRecurring ? Icons.repeat : Icons.event_note_outlined,
          ),
          title: CalendarMarkTitle(mark: mark),
          subtitle: mark.conversationId == null
              ? subtitle == null || subtitle.isEmpty
                    ? null
                    : Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      )
              : _ConversationLabel(conversationId: mark.conversationId!),
          trailing: time == null
              ? null
              : Text(
                  MaterialLocalizations.of(context).formatTimeOfDay(
                    TimeOfDay(hour: time ~/ 60, minute: time % 60),
                  ),
                ),
          onTap: () => onTap(occurrence),
        );
      },
    );
  }
}

class _ConversationLabel extends ConsumerStatefulWidget {
  final String conversationId;

  const _ConversationLabel({required this.conversationId});

  @override
  ConsumerState<_ConversationLabel> createState() =>
      _ConversationLabelState();
}

class _ConversationLabelState extends ConsumerState<_ConversationLabel> {
  late Future<Conversation?> _future;

  @override
  void initState() {
    super.initState();
    _future = ref
        .read(conversationRepositoryProvider)
        .getById(widget.conversationId);
  }

  @override
  void didUpdateWidget(_ConversationLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversationId != widget.conversationId) {
      _future = ref
          .read(conversationRepositoryProvider)
          .getById(widget.conversationId);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Conversation?>(
    future: _future,
    builder: (context, snapshot) {
      final conversation = snapshot.data;
      if (snapshot.hasError) return Text(tr('Nota indisponível'));
      if (conversation == null) {
        return Text(tr('Carregando nota...'));
      }
      return Text(
        conversation.protegidoPorSenha
            ? tr('${conversation.tituloExibido} · Conteúdo protegido')
            : conversation.tituloExibido,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    },
  );
}

class _CalendarMarkDetailsDialog extends StatelessWidget {
  final CalendarMarkOccurrence occurrence;
  final Conversation? conversation;
  final Message? message;
  final VoidCallback? onOpenMessage;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _CalendarMarkDetailsDialog({
    required this.occurrence,
    required this.conversation,
    required this.message,
    required this.onOpenMessage,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final mark = occurrence.mark;
    final date = MaterialLocalizations.of(
      context,
    ).formatMediumDate(occurrence.date);
    final time = mark.timeMinutes == null
        ? null
        : MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay(
              hour: mark.timeMinutes! ~/ 60,
              minute: mark.timeMinutes! % 60,
            ),
          );
    return StandardDialog(
      icon: Icons.event_note_outlined,
      title: Text(
        mark.title ?? (message == null ? tr('Marcação') : tr('Marcação de anotação')),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(time == null ? date : '$date · $time'),
          if (conversation != null) ...[
            const SizedBox(height: 8),
            Text('${tr('Nota')}: ${conversation!.tituloExibido}'),
          ],
          if (message != null) ...[
            const SizedBox(height: 8),
            // Sprint 22 (RF26): conteúdo completo da anotação no
            // pop-up, pelo widget reutilizável. A anotação só chega
            // aqui após o desbloqueio (invariante 58).
            MessageContentView(message: message!),
          ],
          if (mark.description?.isNotEmpty == true) ...[
            const SizedBox(height: 8),
            Text(mark.description!),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: onDelete, child: Text(tr('Excluir'))),
        TextButton(onPressed: onEdit, child: Text(tr('Editar'))),
        if (onOpenMessage != null)
          FilledButton(
            onPressed: onOpenMessage,
            child: Text(tr('Ir para a anotação')),
          ),
        if (onOpenMessage == null)
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Fechar')),
          ),
      ],
    );
  }
}
