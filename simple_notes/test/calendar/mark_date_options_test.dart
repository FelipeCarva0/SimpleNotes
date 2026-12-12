import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/calendar/calendar_mark.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/calendar_repository.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/screens/calendar_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';

Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late ConversationRepository conversations;
  late CalendarRepository calendar;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('mark_date_options');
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

  testWidgets(
    'opções são mensagem/hoje/escolher e hoje marca todas hoje',
    (tester) async {
      final conversation = await conversations.create(titulo: 'Conversa');
      final ids = await conversations.appendMessages(conversation.id, [
        const NewMessage.texto('Antiga 1'),
        const NewMessage.texto('Antiga 2'),
      ]);
      await conversations.setMessageDateManually(
        ids[0],
        DateTime(2020, 1, 2),
      );
      await conversations.setMessageDateManually(
        ids[1],
        DateTime(2021, 3, 4),
      );
      final messages = await conversations.getMessagesByIds(ids);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            calendarRepositoryProvider.overrideWithValue(calendar),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => ElevatedButton(
                  onPressed: () => createCalendarMarksForMessages(
                    context,
                    ref,
                    messages,
                  ),
                  child: const Text('Marcar'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Marcar'));
      await _pumpFrames(tester);

      // Exatamente as três opções pedidas, nesta ordem, com ícone.
      final messageDate = find.text('Na data da mensagem');
      final today = find.text('Na data de hoje');
      final choose = find.text('Escolher data');
      expect(messageDate, findsOneWidget);
      expect(today, findsOneWidget);
      expect(choose, findsOneWidget);
      expect(find.text('Marcação futura'), findsNothing);
      expect(
        tester.getTopLeft(messageDate).dy,
        lessThan(tester.getTopLeft(today).dy),
      );
      expect(
        tester.getTopLeft(today).dy,
        lessThan(tester.getTopLeft(choose).dy),
      );
      for (final label in [messageDate, today, choose]) {
        final tile = find.ancestor(of: label, matching: find.byType(ListTile));
        expect(
          find.descendant(of: tile, matching: find.byType(Icon)),
          findsOneWidget,
        );
      }

      // "Na data de hoje": sem date picker, o editor abre com hoje.
      await tester.tap(today);
      await _pumpFrames(tester);
      expect(find.text('Nova marcação'), findsOneWidget);
      final editorContext = tester.element(find.text('Nova marcação'));
      final todayLabel = MaterialLocalizations.of(
        editorContext,
      ).formatMediumDate(CalendarMark.dateOnly(DateTime.now()));
      expect(find.text(todayLabel), findsOneWidget);

      await tester.tap(find.text('Salvar'));
      await _pumpFrames(tester);

      // As duas mensagens selecionadas foram marcadas hoje, apesar
      // de as datas delas serem antigas e diferentes.
      final marks = await calendar.getAll();
      expect(marks, hasLength(2));
      expect(
        marks.map((mark) => mark.messageId).toSet(),
        ids.toSet(),
      );
      for (final mark in marks) {
        expect(mark.date, CalendarMark.dateOnly(DateTime.now()));
      }
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
