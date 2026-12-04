import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/calendar/calendar_mark.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/calendar/recurrence.dart';
import 'package:simple_notes/repositories/calendar_repository.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/storage/media_storage.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late ConversationRepository conversations;
  late CalendarRepository calendar;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('calendar_repository_test');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    conversations = ConversationRepository(
      db,
      MediaStorage.withBaseDir(() async => tempDir),
    );
    calendar = CalendarRepository(db);
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'redacts linked protected content and cascades message deletion',
    () async {
      final conversation = await conversations.create(titulo: 'Protegida');
      final messageId = (await conversations.appendMessages(conversation.id, [
        const NewMessage.texto('Texto confidencial'),
      ])).single;
      await conversations.protectConversation(conversation.id, 'senha');

      final markId = await calendar.create(
        CalendarMarkDraft(
          title: 'Não persistir',
          description: 'Texto confidencial',
          date: DateTime(2026, 12, 4, 17),
          conversationId: conversation.id,
          messageId: messageId,
        ),
        reminderOffsets: const [0, 60],
      );

      final raw = await (db.select(
        db.calendarMarks,
      )..where((mark) => mark.id.equals(markId))).getSingle();
      expect(raw.titulo, isNull);
      expect(raw.descricao, isNull);
      expect(raw.data, DateTime(2026, 12, 4));
      expect(
        (await calendar.remindersFor(markId)).map((r) => r.offsetMinutes),
        [0, 60],
      );

      await conversations.deleteMessage(messageId);

      expect(await calendar.byId(markId), isNull);
      expect(await calendar.remindersFor(markId), isEmpty);
    },
  );

  test('keeps standalone marks when a conversation is deleted', () async {
    final conversation = await conversations.create(titulo: 'Conversa');
    final markId = await calendar.create(
      CalendarMarkDraft(
        title: 'Anotação pessoal',
        description: 'Sem vínculo',
        date: DateTime(2026, 12, 10),
      ),
    );

    await conversations.delete(conversation.id);

    expect((await calendar.byId(markId))?.title, 'Anotação pessoal');
  });

  test('edits one recurring occurrence without changing its series', () async {
    final seriesId = await calendar.create(
      CalendarMarkDraft(
        title: 'Série',
        date: DateTime(2026, 12, 1),
        recurrenceType: RecurrenceType.daily,
        recurrenceCount: 5,
      ),
    );

    final overrideId = await calendar.editOccurrence(
      markId: seriesId,
      occurrence: DateTime(2026, 12, 3),
      scope: OccurrenceChangeScope.thisOccurrence,
      draft: CalendarMarkDraft(
        title: 'Exceção editada',
        date: DateTime(2026, 12, 3),
        recurrenceType: RecurrenceType.daily,
        recurrenceCount: 5,
      ),
      reminderOffsets: const [10],
    );

    final series = await calendar.byId(seriesId);
    final override = await calendar.byId(overrideId);
    expect(series!.exceptions, [DateTime(2026, 12, 3)]);
    expect(
      occurrencesBetween(
        series,
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 10),
      ).map((item) => item.date),
      [
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 2),
        DateTime(2026, 12, 4),
        DateTime(2026, 12, 5),
      ],
    );
    expect(override!.title, 'Exceção editada');
    expect(override.isRecurring, isFalse);
    expect((await calendar.remindersFor(overrideId)).single.offsetMinutes, 10);
  });

  test(
    'restores linked calendar marks and reminders with remapped ids',
    () async {
      final createdAt = DateTime(2026, 12, 1);
      const conversationId = 'backup-conversation';
      const messageId = 'backup-message';
      const markId = 'backup-mark';
      const reminderId = 'backup-reminder';

      final restoredConversationId = await conversations.restoreBackup(
        conversation: {
          'id': conversationId,
          'titulo': 'Backup',
          'criadoEm': createdAt.toIso8601String(),
          'atualizadoEm': createdAt.toIso8601String(),
          'protegidoPorSenha': false,
          'senhaHash': null,
          'salt': null,
          'rascunho': '',
        },
        tags: const [],
        messages: [
          {
            'id': messageId,
            'envelopeId': null,
            'tagId': null,
            'position': 1000,
            'tipo': 0,
            'conteudoTexto': 'Conteúdo',
            'arquivoZipName': null,
            'arquivoNomeOriginal': null,
            'arquivoNomeExibicao': null,
            'arquivoMimeType': null,
            'arquivoTamanhoBytes': null,
            'data': createdAt.toIso8601String(),
            'dataEditadaManualmente': false,
          },
        ],
        calendarMarks: [
          {
            'id': markId,
            'titulo': null,
            'descricao': null,
            'data': createdAt.toIso8601String(),
            'horaMinutos': 540,
            'messageId': messageId,
            'recurrenciaTipo': 0,
            'recurrenciaIntervalo': 1,
            'recurrenciaDias': 0,
            'recurrenciaAte': null,
            'recurrenciaCount': null,
            'excecoes': '[]',
            'criadoEm': createdAt.toIso8601String(),
          },
        ],
        markReminders: [
          {'id': reminderId, 'markId': markId, 'offsetMinutos': 60},
        ],
        missingFiles: const [],
        conversationIds: const {conversationId: 'restored-conversation'},
        tagIds: const {},
        messageIds: const {messageId: 'restored-message'},
        calendarMarkIds: const {markId: 'restored-mark'},
        markReminderIds: const {reminderId: 'restored-reminder'},
        extractedMedia: const {},
        onProgress: null,
      );

      final restored = await calendar.byId('restored-mark');
      expect(restored?.conversationId, restoredConversationId);
      expect(restored?.messageId, 'restored-message');
      expect(
        (await calendar.remindersFor('restored-mark')).single.offsetMinutes,
        60,
      );
    },
  );
}
