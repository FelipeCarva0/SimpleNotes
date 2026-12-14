import 'package:flutter/material.dart';

import '../calendar/calendar_mark.dart';
import '../l10n/translations.dart';

class CalendarMarkEditorResult {
  final CalendarMarkDraft draft;
  final List<int> reminderOffsets;

  const CalendarMarkEditorResult({
    required this.draft,
    required this.reminderOffsets,
  });
}

Future<CalendarMarkEditorResult?> showCalendarMarkEditor(
  BuildContext context, {
  required DateTime initialDate,
  CalendarMark? mark,
  String? conversationId,
  String? messageId,
  List<int> reminderOffsets = const [],
  bool overrideMarkDate = false,
}) => showDialog<CalendarMarkEditorResult>(
  context: context,
  builder: (_) => _CalendarMarkEditor(
    initialDate: initialDate,
    mark: mark,
    conversationId: conversationId ?? mark?.conversationId,
    messageId: messageId ?? mark?.messageId,
    reminderOffsets: reminderOffsets,
    overrideMarkDate: overrideMarkDate,
  ),
);

class _CalendarMarkEditor extends StatefulWidget {
  final DateTime initialDate;
  final CalendarMark? mark;
  final String? conversationId;
  final String? messageId;
  final List<int> reminderOffsets;
  final bool overrideMarkDate;

  const _CalendarMarkEditor({
    required this.initialDate,
    required this.mark,
    required this.conversationId,
    required this.messageId,
    required this.reminderOffsets,
    required this.overrideMarkDate,
  });

  @override
  State<_CalendarMarkEditor> createState() => _CalendarMarkEditorState();
}

class _CalendarMarkEditorState extends State<_CalendarMarkEditor> {
  late final TextEditingController _titleController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _intervalController;
  late final TextEditingController _countController;
  late DateTime _date;
  late int? _timeMinutes;
  late RecurrenceType _recurrenceType;
  late int _recurrenceDays;
  late int _recurrenceEndMode;
  late DateTime? _recurrenceUntil;
  late Set<int> _reminderOffsets;
  String? _error;

  bool get _isLinked =>
      widget.conversationId != null && widget.messageId != null;

  @override
  void initState() {
    super.initState();
    final mark = widget.mark;
    _titleController = TextEditingController(text: mark?.title ?? '');
    _descriptionController = TextEditingController(
      text: mark?.description ?? '',
    );
    _intervalController = TextEditingController(
      text: '${mark?.recurrenceInterval ?? 1}',
    );
    _countController = TextEditingController(
      text: mark?.recurrenceCount?.toString() ?? '',
    );
    _date = CalendarMark.dateOnly(
      mark != null && !widget.overrideMarkDate ? mark.date : widget.initialDate,
    );
    _timeMinutes = mark?.timeMinutes;
    _recurrenceType = mark?.recurrenceType ?? RecurrenceType.none;
    _recurrenceDays = mark?.recurrenceDays ?? (1 << (_date.weekday - 1));
    _recurrenceUntil = mark?.recurrenceUntil;
    _recurrenceEndMode = mark?.recurrenceCount != null
        ? 2
        : mark?.recurrenceUntil != null
        ? 1
        : 0;
    _reminderOffsets = widget.reminderOffsets.toSet();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _intervalController.dispose();
    _countController.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200),
    );
    if (date != null) setState(() => _date = CalendarMark.dateOnly(date));
  }

  Future<void> _chooseTime() async {
    final initial = _timeMinutes == null
        ? TimeOfDay.now()
        : TimeOfDay(hour: _timeMinutes! ~/ 60, minute: _timeMinutes! % 60);
    final time = await showTimePicker(context: context, initialTime: initial);
    if (time != null) {
      setState(() => _timeMinutes = time.hour * 60 + time.minute);
    }
  }

  Future<void> _chooseUntil() async {
    final until = await showDatePicker(
      context: context,
      initialDate: _recurrenceUntil ?? _date,
      firstDate: _date,
      lastDate: DateTime(2200),
    );
    if (until != null) {
      setState(() => _recurrenceUntil = CalendarMark.dateOnly(until));
    }
  }

  Future<void> _addCustomReminder() async {
    var enteredMinutes = '';
    final minutes = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Antecedência personalizada')),
        content: TextField(
          keyboardType: TextInputType.number,
          onChanged: (value) => enteredMinutes = value,
          decoration: InputDecoration(
            labelText: tr('Minutos antes'),
            hintText: tr('Ex.: 30'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, int.tryParse(enteredMinutes.trim())),
            child: Text(tr('Adicionar')),
          ),
        ],
      ),
    );
    if (minutes == null) return;
    if (minutes < 0) {
      setState(() => _error = tr('A antecedência precisa ser zero ou maior.'));
      return;
    }
    setState(() {
      _reminderOffsets.add(minutes);
      _error = null;
    });
  }

  String _reminderLabel(int minutes) {
    if (minutes == 0) return tr('Na hora');
    if (minutes == 10) return '10 min';
    if (minutes == 60) return '1 h';
    if (minutes == 1440) return tr('1 dia');
    if (minutes == 10080) return tr('1 semana');
    return '$minutes min';
  }

  void _save() {
    final title = _titleController.text.trim();
    if (!_isLinked && title.isEmpty) {
      setState(() => _error = tr('Informe um título para a marcação.'));
      return;
    }
    final interval = int.tryParse(_intervalController.text.trim()) ?? 0;
    if (interval < 1) {
      setState(() => _error = 'O intervalo deve ser maior que zero.');
      return;
    }
    final count =
        _recurrenceType != RecurrenceType.none && _recurrenceEndMode == 2
        ? int.tryParse(_countController.text.trim())
        : null;
    if (_recurrenceType != RecurrenceType.none &&
        _recurrenceEndMode == 2 &&
        (count == null || count < 1)) {
      setState(() => _error = tr('Informe uma quantidade válida de ocorrências.'));
      return;
    }
    if (_recurrenceType == RecurrenceType.weekly && _recurrenceDays == 0) {
      setState(() => _error = tr('Selecione ao menos um dia da semana.'));
      return;
    }

    final draft = CalendarMarkDraft(
      title: title.isEmpty ? null : title,
      description: _isLinked ? null : _descriptionController.text.trim(),
      date: _date,
      timeMinutes: _timeMinutes,
      conversationId: widget.conversationId,
      messageId: widget.messageId,
      recurrenceType: _recurrenceType,
      recurrenceInterval: _recurrenceType == RecurrenceType.none ? 1 : interval,
      recurrenceDays: _recurrenceType == RecurrenceType.weekly
          ? _recurrenceDays
          : 0,
      recurrenceUntil:
          _recurrenceType != RecurrenceType.none && _recurrenceEndMode == 1
          ? _recurrenceUntil
          : null,
      recurrenceCount:
          _recurrenceType != RecurrenceType.none && _recurrenceEndMode == 2
          ? count
          : null,
      exceptions: widget.mark?.exceptions ?? const [],
    );
    Navigator.pop(
      context,
      CalendarMarkEditorResult(
        draft: draft,
        reminderOffsets: _reminderOffsets.toList()..sort(),
      ),
    );
  }

  String _dateLabel(BuildContext context, DateTime date) =>
      MaterialLocalizations.of(context).formatMediumDate(date);

  @override
  Widget build(BuildContext context) {
    final linked = _isLinked;
    final screenSize = MediaQuery.sizeOf(context);
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      scrollable: true,
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      actionsOverflowButtonSpacing: 8,
      title: Text(widget.mark == null ? tr('Nova marcação') : tr('Editar marcação')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SizedBox(
          width: screenSize.width > 452 ? 420 : screenSize.width - 64,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _titleController,
                autofocus: !linked,
                scrollPadding: const EdgeInsets.only(bottom: 260),
                decoration: InputDecoration(
                  labelText: tr('Título'),
                  hintText: linked
                      ? tr('Vazio usa o formato da anotação')
                      : null,
                ),
                textCapitalization: TextCapitalization.sentences,
              ),
              const SizedBox(height: 12),
              if (!linked) ...[
                TextField(
                  controller: _descriptionController,
                  scrollPadding: const EdgeInsets.only(bottom: 260),
                  decoration: InputDecoration(labelText: tr('Descrição')),
                  minLines: 2,
                  maxLines: 4,
                ),
                const SizedBox(height: 12),
              ],
              ListTile(
                contentPadding: EdgeInsets.zero,
                // ITEM 5 — ícone identificador à esquerda (antes era
                // trailing; o toque na linha continua abrindo o seletor).
                leading: const Icon(Icons.calendar_month),
                title: Text(tr('Data')),
                subtitle: Text(_dateLabel(context, _date)),
                onTap: _chooseDate,
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.schedule_outlined),
                title: Text(tr('Horário')),
                subtitle: Text(
                  _timeMinutes == null
                      ? tr('Usar horário padrão')
                      : MaterialLocalizations.of(context).formatTimeOfDay(
                          TimeOfDay(
                            hour: _timeMinutes! ~/ 60,
                            minute: _timeMinutes! % 60,
                          ),
                        ),
                ),
                trailing: Wrap(
                  children: [
                    if (_timeMinutes != null)
                      IconButton(
                        tooltip: tr('Remover horário'),
                        onPressed: () => setState(() => _timeMinutes = null),
                        icon: const Icon(Icons.clear),
                      ),
                    IconButton(
                      tooltip: tr('Escolher horário'),
                      onPressed: _chooseTime,
                      icon: const Icon(Icons.schedule),
                    ),
                  ],
                ),
              ),
              DropdownButtonFormField<RecurrenceType>(
                initialValue: _recurrenceType,
                decoration: InputDecoration(labelText: tr('Repetir')),
                items: [
                  DropdownMenuItem(
                    value: RecurrenceType.none,
                    child: Row(
                      children: [
                        Icon(Icons.block_outlined),
                        SizedBox(width: 12),
                        Text(tr('Nunca')),
                      ],
                    ),
                  ),
                  DropdownMenuItem(
                    value: RecurrenceType.daily,
                    child: Row(
                      children: [
                        Icon(Icons.today_outlined),
                        SizedBox(width: 12),
                        Text(tr('Todo dia')),
                      ],
                    ),
                  ),
                  DropdownMenuItem(
                    value: RecurrenceType.weekly,
                    child: Row(
                      children: [
                        Icon(Icons.date_range_outlined),
                        SizedBox(width: 12),
                        Text(tr('Toda semana')),
                      ],
                    ),
                  ),
                  DropdownMenuItem(
                    value: RecurrenceType.monthly,
                    child: Row(
                      children: [
                        Icon(Icons.calendar_view_month_outlined),
                        SizedBox(width: 12),
                        Text(tr('Todo mês')),
                      ],
                    ),
                  ),
                  DropdownMenuItem(
                    value: RecurrenceType.yearly,
                    child: Row(
                      children: [
                        Icon(Icons.event_repeat_outlined),
                        SizedBox(width: 12),
                        Text(tr('Todo ano')),
                      ],
                    ),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _recurrenceType = value);
                },
              ),
              if (_recurrenceType != RecurrenceType.none) ...[
                const SizedBox(height: 16),
                TextField(
                  controller: _intervalController,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: tr('Repetir a cada'),
                    suffixText: tr('intervalo(s)'),
                  ),
                ),
                if (_recurrenceType == RecurrenceType.weekly)
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 12),
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 6,
                      children: [
                        for (var weekday = 1; weekday <= 7; weekday++)
                          FilterChip(
                            label: Text(
                              const [
                                'S',
                                'T',
                                'Q',
                                'Q',
                                'S',
                                'S',
                                'D',
                              ][weekday - 1],
                            ),
                            selected:
                                (_recurrenceDays & (1 << (weekday - 1))) != 0,
                            onSelected: (selected) => setState(() {
                              final bit = 1 << (weekday - 1);
                              _recurrenceDays = selected
                                  ? _recurrenceDays | bit
                                  : _recurrenceDays & ~bit;
                            }),
                          ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: DropdownButtonFormField<int>(
                    initialValue: _recurrenceEndMode,
                    decoration: InputDecoration(labelText: tr('Termina')),
                    items: [
                      DropdownMenuItem(
                        value: 0,
                        child: Row(
                          children: [
                            Icon(Icons.block_outlined),
                            SizedBox(width: 12),
                            Text(tr('Nunca')),
                          ],
                        ),
                      ),
                      DropdownMenuItem(
                        value: 1,
                        child: Row(
                          children: [
                            Icon(Icons.event_outlined),
                            SizedBox(width: 12),
                            Text(tr('Em uma data')),
                          ],
                        ),
                      ),
                      DropdownMenuItem(
                        value: 2,
                        child: Row(
                          children: [
                            Icon(Icons.repeat_outlined),
                            SizedBox(width: 12),
                            Text(tr('Após N vezes')),
                          ],
                        ),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        _recurrenceEndMode = value;
                        _recurrenceUntil = value == 1
                            ? (_recurrenceUntil ?? _date)
                            : null;
                        if (value == 2 && _countController.text.isEmpty) {
                          _countController.text = '1';
                        }
                        if (value != 2) _countController.clear();
                      });
                    },
                  ),
                ),
                if (_recurrenceUntil != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      // ITEM 5 — ícone identificador à esquerda.
                      leading: const Icon(Icons.event_outlined),
                      title: Text(tr('Data final')),
                      subtitle: Text(_dateLabel(context, _recurrenceUntil!)),
                      onTap: _chooseUntil,
                    ),
                  ),
                if (_recurrenceEndMode == 2)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextField(
                      controller: _countController,
                      keyboardType: TextInputType.number,
                      scrollPadding: const EdgeInsets.only(bottom: 260),
                      decoration: InputDecoration(
                        labelText: tr('Número de ocorrências'),
                      ),
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              Text(tr('Lembretes'), style: Theme.of(context).textTheme.titleSmall),
              Wrap(
                spacing: 4,
                runSpacing: 6,
                children: [
                  for (final offset in const [0, 10, 60, 1440, 10080])
                    FilterChip(
                      // ITEM 5 — ícone identificador em cada opção.
                      avatar: const Icon(Icons.alarm_outlined, size: 18),
                      label: Text(_reminderLabel(offset)),
                      selected: _reminderOffsets.contains(offset),
                      onSelected: (selected) => setState(() {
                        if (selected) {
                          _reminderOffsets.add(offset);
                        } else {
                          _reminderOffsets.remove(offset);
                        }
                      }),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.add_alarm_outlined, size: 18),
                    label: Text(tr('Personalizado')),
                    onPressed: _addCustomReminder,
                  ),
                  for (final offset in _reminderOffsets.difference({
                    0,
                    10,
                    60,
                    1440,
                    10080,
                  }))
                    InputChip(
                      avatar: const Icon(Icons.alarm_outlined, size: 18),
                      label: Text(_reminderLabel(offset)),
                      selected: true,
                      onDeleted: () =>
                          setState(() => _reminderOffsets.remove(offset)),
                    ),
                ],
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(onPressed: _save, child: Text(tr('Salvar'))),
      ],
    );
  }
}
