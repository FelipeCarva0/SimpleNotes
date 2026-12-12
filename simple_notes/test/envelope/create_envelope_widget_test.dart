import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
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

  testWidgets('moves a selected message into an envelope and supports undo', (
    tester,
  ) async {
    final conversation = await repo.create(titulo: 'Conversa');
    final envelopeId = (await repo.appendMessages(conversation.id, [
      const NewMessage.envelope('Destino'),
    ])).single;
    final messageId = (await repo.appendMessages(conversation.id, [
      const NewMessage.texto('Nota'),
    ])).single;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          conversationRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(home: ChatScreen(conversationId: conversation.id)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Nota'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ações (1)'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Enviar para envelope…'));
    await tester.tap(find.text('Enviar para envelope…'));
    await tester.pumpAndSettle();
    // A folha pergunta Mover/Copiar e nasce em Mover.
    expect(find.text('Enviar para envelope'), findsOneWidget);
    expect(find.text('Mover'), findsOneWidget);
    expect(find.text('Copiar'), findsOneWidget);
    expect(
      tester
          .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
          .selected,
      {false},
    );
    await tester.tap(find.text('Destino').last);
    await tester.pumpAndSettle();

    expect(
      (await repo.getMessagesByIds([messageId])).single.envelopeId,
      envelopeId,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Desfazer'));
    await tester.pumpAndSettle();
    expect(
      (await repo.getMessagesByIds([messageId])).single.envelopeId,
      isNull,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('copies into an envelope choosing Copiar in the send sheet', (
    tester,
  ) async {
    final conversation = await repo.create(titulo: 'Cópias');
    final envelopeId = (await repo.appendMessages(conversation.id, [
      const NewMessage.envelope('Destino'),
    ])).single;
    final originalId = (await repo.appendMessages(conversation.id, [
      const NewMessage.texto('Original'),
    ])).single;
    final docFile = File('${tempDir.path}/doc.txt');
    await docFile.writeAsString('conteúdo');
    await repo.appendMessages(conversation.id, [
      NewMessage.arquivo(
        tipo: MessageType.documento,
        arquivo: docFile,
        nomeOriginal: 'doc.txt',
      ),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          conversationRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(home: ChatScreen(conversationId: conversation.id)),
      ),
    );
    await tester.pumpAndSettle();

    // Uma entrada só para envelope no menu: sem "Adicionar como
    // cópia…" — mover ou copiar é perguntado na folha.
    await tester.longPress(find.text('Original'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ações (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Adicionar como cópia…'), findsNothing);
    await tester.ensureVisible(find.text('Enviar para envelope…'));
    await tester.tap(find.text('Enviar para envelope…'));
    await tester.pumpAndSettle();

    // Escolhe Copiar na folha e toca no envelope: copia.
    await tester.tap(find.text('Copiar'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SegmentedButton<bool>>(find.byType(SegmentedButton<bool>))
          .selected,
      {true},
    );
    await tester.tap(find.text('Destino').last);
    await tester.pumpAndSettle();

    final copiedIds = await repo.getMessageIds(
      conversation.id,
      envelopeId: envelopeId,
    );
    expect(copiedIds, hasLength(1));
    expect(copiedIds.single, isNot(originalId));
    expect(
      (await repo.getMessagesByIds([originalId])).single.envelopeId,
      isNull,
    );

    // Anexo selecionado sozinho: sem "Substituir arquivo" no menu
    // ("Renomear arquivo" continua). Espera o snack da cópia sair
    // para ele não cobrir o balão do documento.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('doc.txt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ações (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Substituir arquivo'), findsNothing);
    expect(find.text('Adicionar como cópia…'), findsNothing);
    await tester.ensureVisible(find.text('Renomear arquivo'));
    expect(find.text('Renomear arquivo'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('moves a message up by one position', (tester) async {
    final conversation = await repo.create(titulo: 'Reordenar');
    final ids = await repo.appendMessages(conversation.id, [
      const NewMessage.texto('Primeira'),
      const NewMessage.texto('Segunda'),
      const NewMessage.texto('Terceira'),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          conversationRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(home: ChatScreen(conversationId: conversation.id)),
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Terceira')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(find.text('Segunda')));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(await repo.getMessageIds(conversation.id), [ids[0], ids[2], ids[1]]);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('shows a latest-message button after scrolling up', (
    tester,
  ) async {
    final conversation = await repo.create(titulo: 'Rolar');
    final messages = List.generate(
      30,
      (index) => NewMessage.texto('Mensagem $index'),
    );
    await repo.appendMessages(conversation.id, messages);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          conversationRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(home: ChatScreen(conversationId: conversation.id)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Mensagem 29'), findsOneWidget);
    expect(find.byTooltip('Ir para a última mensagem'), findsNothing);

    await tester.drag(
      find.byType(ScrollablePositionedList),
      const Offset(0, 360),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Ir para a última mensagem'), findsOneWidget);

    await tester.tap(find.byTooltip('Ir para a última mensagem'));
    await tester.pumpAndSettle();
    expect(find.text('Mensagem 29'), findsOneWidget);
    expect(find.byTooltip('Ir para a última mensagem'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('dropping a message over an envelope moves it inside', (
    tester,
  ) async {
    final conversation = await repo.create(titulo: 'Conversa');
    final envelopeId = (await repo.appendMessages(conversation.id, [
      const NewMessage.envelope('Destino'),
    ])).single;
    final messageIds = await repo.appendMessages(conversation.id, [
      const NewMessage.texto('Arrastar'),
      const NewMessage.texto('Segundo'),
    ]);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          conversationRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(home: ChatScreen(conversationId: conversation.id)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Arrastar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Segundo'), warnIfMissed: false);
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Arrastar')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await gesture.moveTo(tester.getCenter(find.text('Destino')));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      (await repo.getMessagesByIds(
        messageIds,
      )).every((message) => message.envelopeId == envelopeId),
      isTrue,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('empties and transfers direct envelope contents', (tester) async {
    final conversation = await repo.create(titulo: 'Conversa');
    final sourceEnvelopeId = (await repo.appendMessages(conversation.id, [
      const NewMessage.envelope('Pai'),
    ])).single;
    final targetEnvelopeId = (await repo.appendMessages(conversation.id, [
      const NewMessage.envelope('Destino'),
    ])).single;
    final childId = (await repo.appendMessages(conversation.id, [
      const NewMessage.texto('Conteúdo'),
    ], envelopeId: sourceEnvelopeId)).single;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          conversationRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(home: ChatScreen(conversationId: conversation.id)),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> openSourceEnvelopeActions() async {
      await tester.longPress(find.text('Pai'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ações (1)'));
      await tester.pumpAndSettle();
    }

    await openSourceEnvelopeActions();
    await tester.ensureVisible(find.text('Esvaziar envelope…'));
    await tester.tap(find.text('Esvaziar envelope…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voltar à origem'));
    await tester.pumpAndSettle();
    expect((await repo.getMessagesByIds([childId])).single.envelopeId, isNull);

    await tester.tap(find.text('Desfazer'));
    await tester.pumpAndSettle();
    expect(
      (await repo.getMessagesByIds([childId])).single.envelopeId,
      sourceEnvelopeId,
    );

    await openSourceEnvelopeActions();
    await tester.ensureVisible(find.text('Transferir conteúdo…'));
    await tester.tap(find.text('Transferir conteúdo…'));
    await tester.pumpAndSettle();
    // Transferir usa o picker sem a pergunta Mover/Copiar — ela é só
    // do fluxo "Enviar para envelope".
    expect(find.byType(SegmentedButton<bool>), findsNothing);
    expect(find.text('Enviar para envelope'), findsNothing);
    await tester.tap(find.text('Destino').last);
    await tester.pumpAndSettle();
    expect(
      (await repo.getMessagesByIds([childId])).single.envelopeId,
      targetEnvelopeId,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
