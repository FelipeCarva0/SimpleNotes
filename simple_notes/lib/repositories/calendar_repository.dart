import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../calendar/calendar_mark.dart';
import '../calendar/recurrence.dart';
import '../database/app_database.dart';

class CalendarRepository {
  final AppDatabase db;
  final _uuid = const Uuid();

  CalendarRepository(this.db);

  Stream<List<CalendarMark>> watchAll() =>
      (db.select(db.calendarMarks)..orderBy([
            (mark) => OrderingTerm.asc(mark.data),
            (mark) => OrderingTerm.asc(mark.horaMinutos),
          ]))
          .watch()
          .map((rows) => rows.map(_toMark).toList());

  Future<List<CalendarMark>> getAll() async =>
      (await (db.select(db.calendarMarks)
                ..orderBy([
                  (mark) => OrderingTerm.asc(mark.data),
                  (mark) => OrderingTerm.asc(mark.horaMinutos),
                ]))
              .get())
          .map(_toMark)
          .toList();

  Future<List<MarkReminder>> allReminders() async =>
      (await db.select(db.markReminders).get())
          .map(
            (row) => MarkReminder(
              id: row.id,
              markId: row.markId,
              offsetMinutes: row.offsetMinutos,
            ),
          )
          .toList();

  Stream<void> watchSchedulingChanges() => db
      .customSelect(
        'SELECT marks.id FROM calendar_marks marks '
        'LEFT JOIN mark_reminders reminders ON reminders.mark_id = marks.id',
        readsFrom: {db.calendarMarks, db.markReminders},
      )
      .watch()
      .map((_) {});

  Stream<List<CalendarMark>> watchBetween(DateTime from, DateTime to) {
    final firstDay = CalendarMark.dateOnly(from);
    final lastDay = CalendarMark.dateOnly(to);
    final table = db.calendarMarks;
    final query = db.select(table)
      ..where(
        (mark) =>
            (mark.data.isBiggerOrEqualValue(firstDay) &
                mark.data.isSmallerOrEqualValue(lastDay)) |
            (mark.recurrenciaTipo.isBiggerThanValue(0) &
                mark.data.isSmallerOrEqualValue(lastDay) &
                (mark.recurrenciaAte.isNull() |
                    mark.recurrenciaAte.isBiggerOrEqualValue(firstDay))),
      )
      ..orderBy([
        (mark) => OrderingTerm.asc(mark.data),
        (mark) => OrderingTerm.asc(mark.horaMinutos),
      ]);
    return query.watch().map((rows) => rows.map(_toMark).toList());
  }

  Future<List<CalendarMark>> byMessage(String messageId) async {
    final rows =
        await (db.select(db.calendarMarks)
              ..where((mark) => mark.messageId.equals(messageId))
              ..orderBy([(mark) => OrderingTerm.asc(mark.data)]))
            .get();
    return rows.map(_toMark).toList();
  }

  Future<List<CalendarMark>> byConversation(String conversationId) async {
    final rows =
        await (db.select(db.calendarMarks)
              ..where((mark) => mark.conversationId.equals(conversationId))
              ..orderBy([(mark) => OrderingTerm.asc(mark.data)]))
            .get();
    return rows.map(_toMark).toList();
  }

  Stream<List<CalendarMark>> watchByConversation(String conversationId) =>
      (db.select(db.calendarMarks)
            ..where((mark) => mark.conversationId.equals(conversationId))
            ..orderBy([(mark) => OrderingTerm.asc(mark.data)]))
          .watch()
          .map((rows) => rows.map(_toMark).toList());

  Future<CalendarMark?> byId(String id) async {
    final row = await (db.select(
      db.calendarMarks,
    )..where((mark) => mark.id.equals(id))).getSingleOrNull();
    return row == null ? null : _toMark(row);
  }

  Future<List<MarkReminder>> remindersFor(String markId) async {
    final rows = await (db.select(
      db.markReminders,
    )..where((reminder) => reminder.markId.equals(markId))).get();
    return rows
        .map(
          (row) => MarkReminder(
            id: row.id,
            markId: row.markId,
            offsetMinutes: row.offsetMinutos,
          ),
        )
        .toList();
  }

  Future<String> create(
    CalendarMarkDraft draft, {
    Iterable<int> reminderOffsets = const [],
  }) async {
    final redactContent = await _validateDraft(draft);
    final offsets = _validateReminderOffsets(reminderOffsets);
    final id = _uuid.v4();
    final now = DateTime.now();
    await db.transaction(() async {
      await db
          .into(db.calendarMarks)
          .insert(_toCompanion(id, draft, now, redactContent));
      await _insertReminders(id, offsets);
    });
    return id;
  }

  Future<List<String>> createMany(
    Iterable<CalendarMarkDraft> drafts, {
    Iterable<int> reminderOffsets = const [],
  }) async {
    final values = drafts.toList();
    if (values.isEmpty) return const [];
    final redactions = <bool>[];
    for (final draft in values) {
      redactions.add(await _validateDraft(draft));
    }
    final offsets = _validateReminderOffsets(reminderOffsets);
    return db.transaction(() async {
      final ids = <String>[];
      for (var index = 0; index < values.length; index++) {
        ids.add(await _insertMark(values[index], offsets, redactions[index]));
      }
      return ids;
    });
  }

  Future<void> update(
    String id,
    CalendarMarkDraft draft, {
    Iterable<int> reminderOffsets = const [],
  }) async {
    final existing = await byId(id);
    if (existing == null) throw StateError('A marcação não existe mais.');
    final redactContent = await _validateDraft(draft);
    final offsets = _validateReminderOffsets(reminderOffsets);
    await db.transaction(() async {
      await (db.update(db.calendarMarks)..where((mark) => mark.id.equals(id)))
          .write(_toCompanion(id, draft, existing.createdAt, redactContent));
      await (db.delete(
        db.markReminders,
      )..where((reminder) => reminder.markId.equals(id))).go();
      await _insertReminders(id, offsets);
    });
  }

  Future<void> addException(String id, DateTime occurrence) async {
    final mark = await byId(id);
    if (mark == null) throw StateError('A marcação não existe mais.');
    if (!mark.isRecurring) {
      await delete(id);
      return;
    }
    final exceptions = {
      ...mark.exceptions.map(CalendarMark.dateOnly),
      CalendarMark.dateOnly(occurrence),
    }.toList()..sort();
    await (db.update(
      db.calendarMarks,
    )..where((row) => row.id.equals(id))).write(
      CalendarMarksCompanion(
        excecoes: Value(
          jsonEncode(exceptions.map((date) => date.toIso8601String()).toList()),
        ),
      ),
    );
  }

  Future<String> editOccurrence({
    required String markId,
    required DateTime occurrence,
    required OccurrenceChangeScope scope,
    required CalendarMarkDraft draft,
    required Iterable<int> reminderOffsets,
  }) async {
    final existing = await byId(markId);
    if (existing == null) throw StateError('A marcação não existe mais.');
    final redactContent = await _validateDraft(draft);
    final offsets = _validateReminderOffsets(reminderOffsets);
    final occurrenceDate = CalendarMark.dateOnly(occurrence);

    return db.transaction(() async {
      if (scope == OccurrenceChangeScope.all || !existing.isRecurring) {
        await (db.update(
          db.calendarMarks,
        )..where((mark) => mark.id.equals(markId))).write(
          _toCompanion(markId, draft, existing.createdAt, redactContent),
        );
        await _replaceReminders(markId, offsets);
        return markId;
      }

      final oneOccurrence = scope == OccurrenceChangeScope.thisOccurrence;
      if (oneOccurrence) {
        final exceptions = {
          ...existing.exceptions.map(CalendarMark.dateOnly),
          occurrenceDate,
        }.toList()..sort();
        final originalDraft = _draftFromMark(
          existing,
          exceptions: exceptions,
        );
        await (db.update(
          db.calendarMarks,
        )..where((mark) => mark.id.equals(markId))).write(
          _toCompanion(
            markId,
            originalDraft,
            existing.createdAt,
            existing.conversationId != null &&
                (await _isProtected(existing.conversationId!)),
          ),
        );
        final overrideDraft = _draftWith(
          draft,
          date: occurrenceDate,
          recurrenceType: RecurrenceType.none,
          recurrenceInterval: 1,
          recurrenceDays: 0,
          recurrenceUntil: null,
          recurrenceCount: null,
          exceptions: const [],
        );
        return _insertMark(overrideDraft, offsets, redactContent);
      }

      final previousDate = occurrenceDate.subtract(const Duration(days: 1));
      final previousCount = occurrencesBetween(
        existing,
        existing.date,
        previousDate,
        includeExceptions: true,
      ).length;
      if (previousCount == 0) {
        await (db.delete(
          db.calendarMarks,
        )..where((mark) => mark.id.equals(markId))).go();
      } else {
        final truncated = _draftFromMark(
          existing,
          recurrenceUntil: previousDate,
          clearRecurrenceCount: true,
        );
        final oldRedact = existing.conversationId != null &&
            (await _isProtected(existing.conversationId!));
        await (db.update(
          db.calendarMarks,
        )..where((mark) => mark.id.equals(markId))).write(
          _toCompanion(markId, truncated, existing.createdAt, oldRedact),
        );
      }
      return _insertMark(draft, offsets, redactContent);
    });
  }

  Future<void> deleteOccurrence({
    required String markId,
    required DateTime occurrence,
    required OccurrenceChangeScope scope,
  }) async {
    final existing = await byId(markId);
    if (existing == null) return;
    if (scope == OccurrenceChangeScope.all || !existing.isRecurring) {
      await delete(markId);
      return;
    }

    final occurrenceDate = CalendarMark.dateOnly(occurrence);
    if (scope == OccurrenceChangeScope.thisOccurrence) {
      await addException(markId, occurrenceDate);
      return;
    }

    final previousDate = occurrenceDate.subtract(const Duration(days: 1));
    final previousCount = occurrencesBetween(
      existing,
      existing.date,
      previousDate,
      includeExceptions: true,
    ).length;
    if (previousCount == 0) {
      await delete(markId);
      return;
    }
    final truncated = _draftFromMark(
      existing,
      recurrenceUntil: previousDate,
      clearRecurrenceCount: true,
    );
    final redact = existing.conversationId != null &&
        (await _isProtected(existing.conversationId!));
    await (db.update(
      db.calendarMarks,
    )..where((mark) => mark.id.equals(markId))).write(
      _toCompanion(markId, truncated, existing.createdAt, redact),
    );
  }

  Future<void> delete(String id) async {
    await (db.delete(
      db.calendarMarks,
    )..where((mark) => mark.id.equals(id))).go();
  }

  Future<void> deleteForConversation(String conversationId) async {
    await (db.delete(
      db.calendarMarks,
    )..where((mark) => mark.conversationId.equals(conversationId))).go();
  }

  Future<void> deleteForMessages(Iterable<String> messageIds) async {
    final ids = messageIds.toSet().toList();
    for (var start = 0; start < ids.length; start += 500) {
      final end = (start + 500).clamp(0, ids.length);
      await (db.delete(
        db.calendarMarks,
      )..where((mark) => mark.messageId.isIn(ids.sublist(start, end)))).go();
    }
  }

  CalendarMark _toMark(CalendarMarkRow row) {
    final typeIndex = row.recurrenciaTipo;
    if (typeIndex < 0 || typeIndex >= RecurrenceType.values.length) {
      throw FormatException('Tipo de recorrência inválido: $typeIndex.');
    }
    return CalendarMark(
      id: row.id,
      title: row.titulo,
      description: row.descricao,
      date: CalendarMark.dateOnly(row.data),
      timeMinutes: row.horaMinutos,
      conversationId: row.conversationId,
      messageId: row.messageId,
      recurrenceType: RecurrenceType.values[typeIndex],
      recurrenceInterval: row.recurrenciaIntervalo,
      recurrenceDays: row.recurrenciaDias,
      recurrenceUntil: row.recurrenciaAte == null
          ? null
          : CalendarMark.dateOnly(row.recurrenciaAte!),
      recurrenceCount: row.recurrenciaCount,
      exceptions: CalendarMark.decodeExceptions(row.excecoes),
      createdAt: row.criadoEm,
    );
  }

  CalendarMarksCompanion _toCompanion(
    String id,
    CalendarMarkDraft draft,
    DateTime createdAt,
    bool redactContent,
  ) {
    final recurring = draft.recurrenceType != RecurrenceType.none;
    return CalendarMarksCompanion.insert(
      id: id,
      titulo: Value(redactContent ? null : draft.title),
      descricao: Value(redactContent ? null : draft.description),
      data: CalendarMark.dateOnly(draft.date),
      horaMinutos: Value(draft.timeMinutes),
      conversationId: Value(draft.conversationId),
      messageId: Value(draft.messageId),
      recurrenciaTipo: Value(draft.recurrenceType.index),
      recurrenciaIntervalo: Value(recurring ? draft.recurrenceInterval : 1),
      recurrenciaDias: Value(
        recurring && draft.recurrenceType == RecurrenceType.weekly
            ? draft.recurrenceDays
            : 0,
      ),
      recurrenciaAte: Value(
        recurring && draft.recurrenceCount == null
            ? draft.recurrenceUntil == null
                  ? null
                  : CalendarMark.dateOnly(draft.recurrenceUntil!)
            : null,
      ),
      recurrenciaCount: Value(recurring ? draft.recurrenceCount : null),
      excecoes: Value(
        jsonEncode(
          recurring
              ? draft.exceptions
                    .map(CalendarMark.dateOnly)
                    .toSet()
                    .toList()
                    .map((date) => date.toIso8601String())
                    .toList()
              : const <String>[],
        ),
      ),
      criadoEm: createdAt,
    );
  }

  Future<String> _insertMark(
    CalendarMarkDraft draft,
    List<int> offsets,
    bool redactContent,
  ) async {
    final id = _uuid.v4();
    await db
        .into(db.calendarMarks)
        .insert(_toCompanion(id, draft, DateTime.now(), redactContent));
    await _insertReminders(id, offsets);
    return id;
  }

  Future<void> _replaceReminders(String markId, List<int> offsets) async {
    await (db.delete(
      db.markReminders,
    )..where((reminder) => reminder.markId.equals(markId))).go();
    await _insertReminders(markId, offsets);
  }

  CalendarMarkDraft _draftFromMark(
    CalendarMark mark, {
    List<DateTime>? exceptions,
    DateTime? recurrenceUntil,
    int? recurrenceCount,
    bool clearRecurrenceCount = false,
  }) => CalendarMarkDraft(
    title: mark.title,
    description: mark.description,
    date: mark.date,
    timeMinutes: mark.timeMinutes,
    conversationId: mark.conversationId,
    messageId: mark.messageId,
    recurrenceType: mark.recurrenceType,
    recurrenceInterval: mark.recurrenceInterval,
    recurrenceDays: mark.recurrenceDays,
    recurrenceUntil: recurrenceUntil ?? mark.recurrenceUntil,
    recurrenceCount: clearRecurrenceCount
        ? null
        : recurrenceCount ?? mark.recurrenceCount,
    exceptions: exceptions ?? mark.exceptions,
  );

  CalendarMarkDraft _draftWith(
    CalendarMarkDraft draft, {
    DateTime? date,
    RecurrenceType? recurrenceType,
    int? recurrenceInterval,
    int? recurrenceDays,
    DateTime? recurrenceUntil,
    int? recurrenceCount,
    List<DateTime>? exceptions,
  }) => CalendarMarkDraft(
    title: draft.title,
    description: draft.description,
    date: date ?? draft.date,
    timeMinutes: draft.timeMinutes,
    conversationId: draft.conversationId,
    messageId: draft.messageId,
    recurrenceType: recurrenceType ?? draft.recurrenceType,
    recurrenceInterval: recurrenceInterval ?? draft.recurrenceInterval,
    recurrenceDays: recurrenceDays ?? draft.recurrenceDays,
    recurrenceUntil: recurrenceUntil,
    recurrenceCount: recurrenceCount,
    exceptions: exceptions ?? draft.exceptions,
  );

  Future<bool> _isProtected(String conversationId) async {
    final row = await (db.select(
      db.conversations,
    )..where((conversation) => conversation.id.equals(conversationId)))
        .getSingleOrNull();
    return row?.protegidoPorSenha ?? false;
  }

  Future<bool> _validateDraft(CalendarMarkDraft draft) async {
    if ((draft.conversationId == null) != (draft.messageId == null)) {
      throw ArgumentError(
        'Uma marcação ligada precisa informar conversa e mensagem.',
      );
    }
    if (draft.timeMinutes != null &&
        (draft.timeMinutes! < 0 || draft.timeMinutes! >= 24 * 60)) {
      throw ArgumentError('O horário da marcação é inválido.');
    }
    if (draft.recurrenceInterval < 1) {
      throw ArgumentError('O intervalo de recorrência deve ser positivo.');
    }
    if (draft.recurrenceType == RecurrenceType.weekly &&
        (draft.recurrenceDays <= 0 || draft.recurrenceDays > 127)) {
      throw ArgumentError('Selecione ao menos um dia da semana.');
    }
    if (draft.recurrenceCount != null && draft.recurrenceCount! < 1) {
      throw ArgumentError('A quantidade de ocorrências deve ser positiva.');
    }
    if (draft.recurrenceCount != null && draft.recurrenceUntil != null) {
      throw ArgumentError(
        'Defina o fim da recorrência por data ou por quantidade, não ambos.',
      );
    }
    if (draft.recurrenceUntil != null &&
        CalendarMark.dateOnly(
          draft.recurrenceUntil!,
        ).isBefore(CalendarMark.dateOnly(draft.date))) {
      throw ArgumentError(
        'O término não pode anteceder a primeira ocorrência.',
      );
    }

    final conversationId = draft.conversationId;
    final messageId = draft.messageId;
    if (conversationId == null || messageId == null) return false;

    final conversation = await (db.select(
      db.conversations,
    )..where((row) => row.id.equals(conversationId))).getSingleOrNull();
    final message = await (db.select(
      db.messages,
    )..where((row) => row.id.equals(messageId))).getSingleOrNull();
    if (conversation == null ||
        message == null ||
        message.conversationId != conversationId) {
      throw StateError('A mensagem selecionada não existe mais.');
    }
    return conversation.protegidoPorSenha;
  }

  List<int> _validateReminderOffsets(Iterable<int> offsets) {
    final values = offsets.toSet().toList()..sort();
    if (values.any((offset) => offset < 0)) {
      throw ArgumentError('A antecedência do lembrete não pode ser negativa.');
    }
    return values;
  }

  Future<void> _insertReminders(String markId, List<int> offsets) async {
    if (offsets.isEmpty) return;
    await db.batch((batch) {
      for (final offset in offsets) {
        batch.insert(
          db.markReminders,
          MarkRemindersCompanion.insert(
            id: _uuid.v4(),
            markId: markId,
            offsetMinutos: offset,
          ),
        );
      }
    });
  }
}
