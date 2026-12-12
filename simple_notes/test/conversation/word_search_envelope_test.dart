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

/// Bombeamento fixo de quadros: a tela tem spinner inicial e
/// animações de rota/rolagem; nada de pumpAndSettle aqui.
Future<void> _pumpFrames(WidgetTester tester, [int count = 30]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late ConversationRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('word_search_envelope');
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

  testWidgets(
    'busca simples atravessa envelopes sem perder barra nem contagem',
    (tester) async {
      final conversation = await repo.create(titulo: 'Conversa');
      // Posições crescentes entre contêineres (com preenchimento),
      // para a ordem das ocorrências ser determinística:
      // fora (raiz) -> depois (raiz) -> dentro (Caixa) -> aninhado.
      final rootIds = await repo.appendMessages(conversation.id, [
        const NewMessage.texto('alvo fora'),
        const NewMessage.envelope('Caixa'),
        const NewMessage.texto('alvo depois'),
      ]);
      final caixaId = rootIds[1];
      final caixaIds = await repo.appendMessages(
        conversation.id,
        [
          const NewMessage.texto('preenchimento 1'),
          const NewMessage.texto('preenchimento 2'),
          const NewMessage.texto('preenchimento 3'),
          const NewMessage.texto('alvo dentro'),
          const NewMessage.envelope('Interno'),
        ],
        envelopeId: caixaId,
      );
      await repo.appendMessages(
        conversation.id,
        [
          const NewMessage.texto('fundo 1'),
          const NewMessage.texto('fundo 2'),
          const NewMessage.texto('fundo 3'),
          const NewMessage.texto('fundo 4'),
          const NewMessage.texto('fundo 5'),
          const NewMessage.texto('alvo aninhado'),
        ],
        envelopeId: caixaIds[4],
      );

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
      await _pumpFrames(tester);

      // Pesquisa simples por "alvo": 4 ocorrências no total.
      await tester.tap(find.byTooltip('Mais'));
      await _pumpFrames(tester, 10);
      await tester.tap(find.text('Pesquisar'));
      await _pumpFrames(tester, 10);
      await tester.enterText(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.byType(TextField),
        ),
        'alvo',
      );
      await tester.tap(find.text('Buscar'));
      await _pumpFrames(tester);

      void expectSearchBar(String count) {
        expect(find.text('"alvo"'), findsOneWidget);
        expect(find.text(count), findsOneWidget);
        expect(find.byTooltip('Ocorrência anterior'), findsOneWidget);
        expect(find.byTooltip('Próxima ocorrência'), findsOneWidget);
      }

      int chatScreensInStack() =>
          find.byType(ChatScreen, skipOffstage: false).evaluate().length;

      expectSearchBar('1 de 4');
      expect(find.textContaining('alvo fora'), findsOneWidget);
      expect(chatScreensInStack(), 1);

      // Próxima ainda na raiz.
      await tester.tap(find.byTooltip('Próxima ocorrência'));
      await _pumpFrames(tester);
      expectSearchBar('2 de 4');
      expect(find.textContaining('alvo depois'), findsOneWidget);
      expect(chatScreensInStack(), 1);

      // Próxima entra no envelope: a barra de busca vai junto.
      await tester.tap(find.byTooltip('Próxima ocorrência'));
      await _pumpFrames(tester);
      expectSearchBar('3 de 4');
      expect(find.textContaining('alvo dentro'), findsOneWidget);
      expect(chatScreensInStack(), 2);

      // Próxima desce para o envelope aninhado.
      await tester.tap(find.byTooltip('Próxima ocorrência'));
      await _pumpFrames(tester);
      expectSearchBar('4 de 4');
      expect(find.textContaining('alvo aninhado'), findsOneWidget);
      expect(chatScreensInStack(), 3);

      // Próxima volta ao início, fora do envelope, reutilizando a
      // tela da raiz que já estava na pilha (sem duplicadas).
      await tester.tap(find.byTooltip('Próxima ocorrência'));
      await _pumpFrames(tester);
      expectSearchBar('1 de 4');
      expect(find.textContaining('alvo fora'), findsOneWidget);
      expect(chatScreensInStack(), 1);

      // Anterior volta ao fim (aninhado) e depois sobe nível a
      // nível, sem a pilha crescer com telas duplicadas.
      await tester.tap(find.byTooltip('Ocorrência anterior'));
      await _pumpFrames(tester);
      expectSearchBar('4 de 4');
      expect(find.textContaining('alvo aninhado'), findsOneWidget);
      expect(chatScreensInStack(), 2);

      await tester.tap(find.byTooltip('Ocorrência anterior'));
      await _pumpFrames(tester);
      expectSearchBar('3 de 4');
      expect(find.textContaining('alvo dentro'), findsOneWidget);
      expect(chatScreensInStack(), 2);

      await tester.tap(find.byTooltip('Ocorrência anterior'));
      await _pumpFrames(tester);
      expectSearchBar('2 de 4');
      expect(find.textContaining('alvo depois'), findsOneWidget);
      expect(chatScreensInStack(), 1);

      // Entra no envelope de novo e fecha a busca lá dentro: ao
      // voltar, a raiz também está sem busca.
      await tester.tap(find.byTooltip('Próxima ocorrência'));
      await _pumpFrames(tester);
      expectSearchBar('3 de 4');
      await tester.tap(find.byTooltip('Fechar busca'));
      await _pumpFrames(tester, 10);
      expect(find.text('"alvo"'), findsNothing);
      expect(find.text('3 de 4'), findsNothing);
      expect(find.byTooltip('Próxima ocorrência'), findsNothing);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await _pumpFrames(tester);
      expect(find.text('"alvo"'), findsNothing);
      expect(find.byTooltip('Próxima ocorrência'), findsNothing);
      expect(find.byTooltip('Ocorrência anterior'), findsNothing);
      expect(chatScreensInStack(), 1);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
