import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/screens/chat_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;
  late ConversationRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('envelope_widget_test');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = ConversationRepository(
      db,
      MediaStorage.withBaseDir(() async => tempDir),
    );
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('creates a nested envelope without a disposed-listener error', (
    tester,
  ) async {
    final conversation = await repo.create(titulo: 'Conversa');
    final parentId = (await repo.appendMessages(conversation.id, [
      const NewMessage.envelope('Pai'),
    ])).single;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          conversationRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          home: ChatScreen(
            conversationId: conversation.id,
            envelopeId: parentId,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Mais'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Novo envelope'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Filho',
    );
    await tester.tap(find.text('Criar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final nestedIds = await repo.getMessageIds(
      conversation.id,
      envelopeId: parentId,
    );
    expect(nestedIds, hasLength(1));
    expect(
      (await repo.getMessagesByIds(nestedIds)).single.conteudoTexto,
      'Filho',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
