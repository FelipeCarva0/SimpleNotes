import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/settings_repository.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/utils/conversation_view.dart';
import 'package:simple_notes/utils/format.dart';
import 'package:simple_notes/widgets/chat_message_row.dart';
import 'package:simple_notes/widgets/message_bubble.dart';
import 'package:simple_notes/widgets/notebook_entry.dart';
import 'package:simple_notes/widgets/tag_ribbon.dart';

void main() {
  group('resolução de modo (conversa > global > Padrão)', () {
    test('sem escolha na conversa, vale a global', () {
      expect(
        resolveConversationView(
          conversationMode: null,
          globalMode: ConversationViewMode.notebook,
        ),
        ConversationViewMode.notebook,
      );
      expect(
        resolveConversationView(
          conversationMode: null,
          globalMode: ConversationViewMode.standard,
        ),
        ConversationViewMode.standard,
      );
    });

    test('a escolha da conversa sobrepõe a global', () {
      expect(
        resolveConversationView(
          conversationMode: conversationViewNotebookValue,
          globalMode: ConversationViewMode.standard,
        ),
        ConversationViewMode.notebook,
      );
      expect(
        resolveConversationView(
          conversationMode: conversationViewStandardValue,
          globalMode: ConversationViewMode.notebook,
        ),
        ConversationViewMode.standard,
      );
    });

    test('valor desconhecido cai para a global', () {
      expect(
        resolveConversationView(
          conversationMode: 99,
          globalMode: ConversationViewMode.notebook,
        ),
        ConversationViewMode.notebook,
      );
    });
  });

  group('resolução de ocultar nome (conversa > global)', () {
    test('sem escolha na conversa, vale a global', () {
      expect(
        resolveHideMediaNames(conversationValue: null, globalValue: true),
        isTrue,
      );
      expect(
        resolveHideMediaNames(conversationValue: null, globalValue: false),
        isFalse,
      );
    });

    test('a escolha da conversa sobrepõe a global', () {
      expect(
        resolveHideMediaNames(
          conversationValue: hideMediaNamesHideValue,
          globalValue: false,
        ),
        isTrue,
      );
      expect(
        resolveHideMediaNames(
          conversationValue: hideMediaNamesShowValue,
          globalValue: true,
        ),
        isFalse,
      );
    });

    test('valor desconhecido cai para a global', () {
      expect(
        resolveHideMediaNames(conversationValue: 99, globalValue: true),
        isTrue,
      );
    });
  });

  group('repositório', () {
    late Directory tempDir;
    late AppDatabase db;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint21_test');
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

    test('modo e ocultar nome persistem por conversa', () async {
      final conversation = await repo.create(titulo: 'Modos');
      await repo.setModoVisualizacao(conversation.id, 1);
      await repo.setOcultarNomesMidia(conversation.id, 1);

      var after = await repo.getById(conversation.id);
      expect(after?.modoVisualizacao, 1);
      expect(after?.ocultarNomesMidia, 1);

      await repo.setModoVisualizacao(conversation.id, null);
      await repo.setOcultarNomesMidia(conversation.id, 0);
      after = await repo.getById(conversation.id);
      expect(after?.modoVisualizacao, isNull);
      expect(after?.ocultarNomesMidia, 0);
    });

    test('preferências de exibição não alteram atualizadoEm', () async {
      final conversation = await repo.create(titulo: 'Sem tocar');
      final before = await repo.getById(conversation.id);
      await repo.setModoVisualizacao(conversation.id, 1);
      await repo.setOcultarNomesMidia(conversation.id, 1);
      final after = await repo.getById(conversation.id);
      expect(after?.atualizadoEm, before?.atualizadoEm);
    });

    test('restauração v4 aplica modo e ocultar nome, sem fixadaEm', () async {
      final restoredId = await repo.restoreBackup(
        conversation: {
          'id': 'old-conversation',
          'titulo': 'Caderno',
          'criadoEm': DateTime(2026, 1, 1).toIso8601String(),
          'atualizadoEm': DateTime(2026, 1, 2).toIso8601String(),
          'protegidoPorSenha': false,
          'senhaHash': null,
          'salt': null,
          'rascunho': '',
          'modoVisualizacao': 1,
          'ocultarNomesMidia': 1,
          // fixadaEm NÃO entra no backup; mesmo presente, é ignorada.
          'fixadaEm': DateTime(2026, 1, 2).toIso8601String(),
        },
        tags: const [],
        messages: [
          {
            'id': 'old-message',
            'envelopeId': null,
            'tagId': null,
            'position': 1000,
            'tipo': 0,
            'conteudoTexto': 'oi',
            'arquivoZipName': null,
            'arquivoNomeOriginal': null,
            'arquivoNomeExibicao': null,
            'arquivoMimeType': null,
            'arquivoTamanhoBytes': null,
            'data': DateTime(2026, 1, 2).toIso8601String(),
            'dataEditadaManualmente': false,
          },
        ],
        missingFiles: const [],
        conversationIds: const {'old-conversation': 'new-conversation'},
        tagIds: const {},
        messageIds: const {'old-message': 'new-message'},
        extractedMedia: const {},
        onProgress: null,
      );

      final restored = await repo.getById(restoredId);
      expect(restored?.modoVisualizacao, 1);
      expect(restored?.ocultarNomesMidia, 1);
      expect(restored?.tituloAutomatico, isFalse);
      expect(restored?.fixadaEm, isNull);
    });

    test('restauração de backup antigo (v1) deixa modo e nome nulos',
        () async {
      final restoredId = await repo.restoreBackup(
        conversation: {
          'id': 'old-conversation',
          'titulo': 'Antiga',
          'criadoEm': DateTime(2026, 1, 1).toIso8601String(),
          'atualizadoEm': DateTime(2026, 1, 2).toIso8601String(),
          'protegidoPorSenha': false,
          'senhaHash': null,
          'salt': null,
          'rascunho': '',
        },
        tags: const [],
        messages: const [],
        missingFiles: const [],
        conversationIds: const {'old-conversation': 'new-conversation'},
        tagIds: const {},
        messageIds: const {},
        extractedMedia: const {},
        onProgress: null,
      );

      final restored = await repo.getById(restoredId);
      expect(restored?.modoVisualizacao, isNull);
      expect(restored?.ocultarNomesMidia, isNull);
      expect(restored?.tituloAutomatico, isFalse);
    });
  });

  group('widgets', () {
    // A data existe no modelo, mas o Caderno não a exibe: 04/05/2020
    // serve para provar a ausência.
    final day = DateTime(2020, 5, 4);

    testWidgets('Caderno mostra o texto sem data e sem tag', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: NotebookEntry(
                message: Message(
                  id: 'm1',
                  conversationId: 'c1',
                  position: 1000,
                  tipo: MessageType.texto,
                  conteudoTexto: 'Olá caderno',
                  data: day,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Olá caderno'), findsOneWidget);
      expect(find.text(formatDate(day)), findsNothing);
      expect(find.byType(TagRibbon), findsNothing);
    });

    testWidgets('Caderno mostra linha compacta de mídia e respeita ocultar',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  NotebookEntry(
                    message: Message(
                      id: 'm2',
                      conversationId: 'c1',
                      position: 1000,
                      tipo: MessageType.imagem,
                      arquivoNomeExibicao: 'foto.jpg',
                      arquivoTamanhoBytes: 1234,
                      data: day,
                    ),
                  ),
                  NotebookEntry(
                    message: Message(
                      id: 'm2',
                      conversationId: 'c1',
                      position: 1000,
                      tipo: MessageType.imagem,
                      arquivoNomeExibicao: 'foto.jpg',
                      arquivoTamanhoBytes: 1234,
                      data: day,
                    ),
                    hideMediaName: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.textContaining('foto.jpg'), findsOneWidget);
      // Ocultar no Caderno esconde a identificação inteira: a
      // segunda entrada fica só com o ícone — sem nome, sem rótulo
      // genérico e sem tamanho (o tamanho só aparece na primeira).
      expect(find.textContaining('Foto'), findsNothing);
      expect(find.textContaining('1.2 KB'), findsOneWidget);
    });

    testWidgets('Caderno mostra envelope com contagem de itens', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            envelopeItemCountProvider(
              'env-1',
            ).overrideWith((ref) => Stream.value(3)),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: NotebookEntry(
                message: Message(
                  id: 'env-1',
                  conversationId: 'c1',
                  position: 1000,
                  tipo: MessageType.envelope,
                  conteudoTexto: 'Recibos',
                  data: day,
                ),
              ),
            ),
          ),
        ),
      );

      // O contador vem de um Stream: sem bombear, o valor ainda não
      // foi entregue e o texto '3 itens' não existe na árvore.
      await tester.pump();
      await tester.pump();

      expect(find.text('Recibos'), findsOneWidget);
      expect(find.text('3 itens'), findsOneWidget);
    });

    testWidgets('Caderno marca pin e seleção', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: NotebookEntry(
                message: Message(
                  id: 'm1',
                  conversationId: 'c1',
                  position: 1000,
                  tipo: MessageType.texto,
                  conteudoTexto: 'Marcada',
                  data: day,
                ),
                calendarMarked: true,
                selected: true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Marcada'), findsOneWidget);
      expect(find.byIcon(Icons.push_pin_outlined), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
    });

    testWidgets('balão oculta a legenda de foto quando pedido', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  MessageBubble(
                    message: Message(
                      id: 'm2',
                      conversationId: 'c1',
                      position: 1000,
                      tipo: MessageType.imagem,
                      arquivoNomeExibicao: 'foto.jpg',
                      data: day,
                    ),
                  ),
                  MessageBubble(
                    message: Message(
                      id: 'm2',
                      conversationId: 'c1',
                      position: 1000,
                      tipo: MessageType.imagem,
                      arquivoNomeExibicao: 'foto.jpg',
                      data: day,
                    ),
                    hideMediaName: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('foto.jpg'), findsOneWidget);
    });

    testWidgets('linha desliga o swipe no Caderno e mantém no Padrão', (
      tester,
    ) async {
      final message = Message(
        id: 'm1',
        conversationId: 'c1',
        position: 1000,
        tipo: MessageType.texto,
        conteudoTexto: 'Swipe?',
        data: day,
      );
      Widget row(bool notebook) => ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ChatMessageRow(
              message: message,
              selecting: false,
              selected: false,
              highlighted: false,
              dimmed: false,
              canDrag: true,
              notebook: notebook,
              hideMediaName: false,
              moveTarget: false,
              calendarMarked: false,
              onTagSwipe: () {},
              onDetailsSwipe: () {},
            ),
          ),
        ),
      );

      await tester.pumpWidget(row(true));
      expect(find.byType(Dismissible), findsNothing);
      expect(find.text('Swipe?'), findsOneWidget);

      await tester.pumpWidget(row(false));
      expect(find.byType(Dismissible), findsOneWidget);
    });
  });
}
