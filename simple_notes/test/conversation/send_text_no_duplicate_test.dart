import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/screens/chat_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;
  late ConversationRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('send_text_test');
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

  testWidgets('toque rápido repetido no enviar não duplica o texto',
      (tester) async {
    final conversation = await repo.create(titulo: 'Nota');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          conversationRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          home: ChatScreen(conversationId: conversation.id),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, 'sem duplicar');
    await tester.pump();
    // Dois toques sem esperar o envio terminar: com processo em
    // segundo plano o banco demora e era aqui que duplicava.
    await tester.tap(find.byIcon(Icons.send));
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();

    final ids = await repo.getMessageIds(conversation.id);
    expect(ids, hasLength(1));
    expect(
      (await repo.getMessagesByIds(ids)).single.conteudoTexto,
      'sem duplicar',
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
