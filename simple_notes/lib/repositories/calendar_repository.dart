import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../calendar/calendar_mark.dart';
import '../calendar/recurrence.dart';
import '../database/app_database.dart';
import '../security/password_crypto.dart';

class CalendarRepository {
  final AppDatabase db;
  final _uuid = const Uuid();

  /// Chave da sessão da nota (registrada pelo provider). Só
  /// serve para ler marcação legada ainda cifrada (versão
  /// revertida de 2026-12-28) antes da decifragem no
  /// desbloqueio; marcação nova nasce em claro, protegida ou
  /// não. Bloqueada, a legada lê como sem título/descrição.
  List<int>? Function(String conversationId)? keyProvider;

  CalendarRepository(this.db);

  Future<List<CalendarMark>> _decodeAll(List<CalendarMarkRow> rows) async {
    final marks = <CalendarMark>[];
    for (final row in rows) {
      marks.add(await _toMark(row));
    }
    return marks;
  }

  Stream<List<CalendarMark>> watchAll() =>
      (db.select(db.calendarMarks)..orderBy([
            (mark) => OrderingTerm.asc(mark.data),
            (mark) => OrderingTerm.asc(mark.horaMinutos),
          ]))
          .watch()
          .asyncMap(_decodeAll);

  Future<List<CalendarMark>> getAll() async => _decodeAll(
    await (db.select(db.calendarMarks)
          ..orderBy([
            (mark) => OrderingTerm.asc(mark.data),
            (mark) => OrderingTerm.asc(mark.horaMinutos),
          ]))
        .get(),
  );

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

  /// Só sinaliza mudança (o resultado é descartado): o JOIN antigo
  /// juntava marcações×lembretes a cada escrita sem necessidade.
  Stream<void> watchSchedulingChanges() => db
      .customSelect(
        'SELECT 1 FROM calendar_marks LIMIT 1',
        readsFrom: {db.calendarMarks, db.markReminders},
      )
      .watch()
      .map((_) {});

  Stream<List<CalendarMark>> watchByConversation(String conversationId) =>
      (db.select(db.calendarMarks)
            ..where((mark) => mark.conversationId.equals(conversationId))
            ..orderBy([(mark) => OrderingTerm.asc(mark.data)]))
          .watch()
          .asyncMap(_decodeAll);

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
    await _validateDraft(draft);
    final offsets = _validateReminderOffsets(reminderOffsets);
    final id = _uuid.v4();
    final now = DateTime.now();
    await db.transaction(() async {
      await db
          .into(db.calendarMarks)
          .insert(await _toCompanion(id, draft, now));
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
    for (final draft in values) {
      await _validateDraft(draft);
    }
    final offsets = _validateReminderOffsets(reminderOffsets);
    return db.transaction(() async {
      final ids = <String>[];
      for (var index = 0; index < values.length; index++) {
        ids.add(await _insertMark(values[index], offsets));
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
    await _validateDraft(draft);
    final offsets = _validateReminderOffsets(reminderOffsets);
    await db.transaction(() async {
      await (db.update(db.calendarMarks)..where((mark) => mark.id.equals(id)))
          .write(await _toCompanion(id, draft, existing.createdAt));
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
    await (db.update(
      db.calendarMarks,
    )..where((row) => row.id.equals(id))).write(
      CalendarMarksCompanion(
        excecoes: Value(
          CalendarMark.encodeExceptionDates([
            ...mark.exceptions,
            occurrence,
          ]),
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
    await _validateDraft(draft);
    final offsets = _validateReminderOffsets(reminderOffsets);
    final occurrenceDate = CalendarMark.dateOnly(occurrence);

    return db.transaction(() async {
      if (scope == OccurrenceChangeScope.all || !existing.isRecurring) {
        await (db.update(
          db.calendarMarks,
        )..where((mark) => mark.id.equals(markId))).write(
          await _toCompanion(markId, draft, existing.createdAt),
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
          await _toCompanion(markId, originalDraft, existing.createdAt),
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
        return _insertMark(
          overrideDraft,
          offsets,
          preserveEncryptedFromId: markId,
        );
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
        await (db.update(
          db.calendarMarks,
        )..where((mark) => mark.id.equals(markId))).write(
          await _toCompanion(markId, truncated, existing.createdAt),
        );
      }
      return _insertMark(
        draft,
        offsets,
        preserveEncryptedFromId: markId,
      );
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
    await (db.update(
      db.calendarMarks,
    )..where((mark) => mark.id.equals(markId))).write(
      await _toCompanion(markId, truncated, existing.createdAt),
    );
  }

  Future<void> delete(String id) async {
    await (db.delete(
      db.calendarMarks,
    )..where((mark) => mark.id.equals(id))).go();
  }

  Future<CalendarMark> _toMark(CalendarMarkRow row) async {
    final typeIndex = row.recurrenciaTipo;
    if (typeIndex < 0 || typeIndex >= RecurrenceType.values.length) {
      throw FormatException('Tipo de recorrência inválido: $typeIndex.');
    }
    var title = row.titulo;
    var description = row.descricao;
    final convId = row.conversationId;
    if (convId != null &&
        (PasswordCrypto.looksEncrypted(title) ||
            PasswordCrypto.looksEncrypted(description))) {
      final key = keyProvider?.call(convId);
      if (key == null) {
        title = null;
        description = null;
      } else {
        try {
          if (title != null && PasswordCrypto.looksEncrypted(title)) {
            title = await PasswordCrypto.decryptField(title, key);
          }
          if (description != null &&
              PasswordCrypto.looksEncrypted(description)) {
            description = await PasswordCrypto.decryptField(
              description,
              key,
            );
          }
        } catch (_) {
          title = null;
          description = null;
        }
      }
    }
    return CalendarMark(
      id: row.id,
      title: title,
      description: description,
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

  Future<CalendarMarksCompanion> _toCompanion(
    String id,
    CalendarMarkDraft draft,
    DateTime createdAt, {
    String? preserveEncryptedFromId,
  }) async {
    // Título/descrição em claro. Exceção legada: marcação ainda
    // cifrada editada com a nota bloqueada chega aqui com
    // título/descrição nulos (não deu para ler); preservar o
    // valor cifrado cru em vez de apagar, para decifrar no
    // próximo desbloqueio. Com a chave na sessão, nulo é
    // limpeza intencional e vale.
    var title = draft.title;
    var description = draft.description;
    if (title == null || description == null) {
      final raw = await (db.select(db.calendarMarks)
            ..where(
              (mark) => mark.id.equals(preserveEncryptedFromId ?? id),
            ))
          .getSingleOrNull();
      final convId = raw?.conversationId ?? draft.conversationId;
      final locked =
          convId == null || keyProvider?.call(convId) == null;
      if (locked && raw != null) {
        if (title == null && PasswordCrypto.looksEncrypted(raw.titulo)) {
          title = raw.titulo;
        }
        if (description == null &&
            PasswordCrypto.looksEncrypted(raw.descricao)) {
          description = raw.descricao;
        }
      }
    }
    final recurring = draft.recurrenceType != RecurrenceType.none;
    return CalendarMarksCompanion.insert(
      id: id,
      titulo: Value(title),
      descricao: Value(description),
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
        CalendarMark.encodeExceptionDates(
          recurring ? draft.exceptions : const <DateTime>[],
        ),
      ),
      criadoEm: createdAt,
    );
  }

  Future<String> _insertMark(
    CalendarMarkDraft draft,
    List<int> offsets, {
    String? preserveEncryptedFromId,
  }) async {
    final id = _uuid.v4();
    await db
        .into(db.calendarMarks)
        .insert(
          await _toCompanion(
            id,
            draft,
            DateTime.now(),
            preserveEncryptedFromId: preserveEncryptedFromId,
          ),
        );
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

  Future<void> _validateDraft(CalendarMarkDraft draft) async {
    if ((draft.conversationId == null) != (draft.messageId == null)) {
      throw ArgumentError(
        'Uma marcação ligada precisa informar nota e anotação.',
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
    if (conversationId == null || messageId == null) return;

    final conversation = await (db.select(
      db.conversations,
    )..where((row) => row.id.equals(conversationId))).getSingleOrNull();
    final message = await (db.select(
      db.messages,
    )..where((row) => row.id.equals(messageId))).getSingleOrNull();
    if (conversation == null ||
        message == null ||
        message.conversationId != conversationId) {
      throw StateError('A anotação selecionada não existe mais.');
    }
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
