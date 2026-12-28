import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path/path.dart' as p;
import 'package:simple_notes/calendar/calendar_mark.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/calendar_repository.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/screens/calendar_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/widgets/file_viewers.dart';
import 'package:simple_notes/widgets/message_content_view.dart';

// PNG 1x1 transparente.
const _png1x1 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
    'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
const _svgSimples = '<svg xmlns="http://www.w3.org/2000/svg" width="10" '
    'height="10"><rect width="10" height="10" fill="red"/></svg>';


/// Bomba um número fixo de quadros em vez de `pumpAndSettle`: nestes
/// testes a folha depende de trabalho async real (renderização da
/// miniatura com `toImage`, decodificação de `Image.file`, leitura do
/// rascunho no disco), que nem sempre assenta no relógio fake do
/// `flutter_test` — o spinner (`CircularProgressIndicator`) fica
/// girando e o `pumpAndSettle` trava até o timeout. Bombear quadros
/// com avanço de tempo deixa os futures completarem.
Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('MessageContentView (Sprint 22 — RF26)', () {
    late Directory tempDir;
    late MediaStorage storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint22_test');
      storage = MediaStorage.withBaseDir(() async => tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> writeMedia(String relativePath, List<int> bytes) async {
      final file = File(p.join(tempDir.path, relativePath));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    }

    Widget view(Message message, {List<Override> overrides = const []}) {
      return ProviderScope(
        overrides: [
          mediaStorageProvider.overrideWithValue(storage),
          ...overrides,
        ],
        child: MaterialApp(
          home: Scaffold(body: MessageContentView(message: message)),
        ),
      );
    }

    final day = DateTime(2026, 12, 4);

    testWidgets('texto: mostra o conteúdo completo e rolável', (
      tester,
    ) async {
      final longText = [
        'Primeira linha do texto',
        ...List.generate(60, (i) => 'linha $i'),
        'Última linha do texto',
      ].join('\n');

      await tester.pumpWidget(
        view(
          Message(
            id: 'm1',
            conversationId: 'c1',
            position: 1000,
            tipo: MessageType.texto,
            conteudoTexto: longText,
            data: day,
          ),
        ),
      );

      expect(find.byType(SelectableText), findsOneWidget);
      expect(find.textContaining('Primeira linha do texto'), findsOneWidget);
      expect(find.textContaining('Última linha do texto'), findsOneWidget);
    });

    testWidgets('lista: marcar o checkbox atualiza a lista na hora', (
      tester,
    ) async {
      // Como no diálogo do calendário: a anotação chega como foto
      // fixa, sem stream. Marcar tem que refletir na tela e gravar.
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = ConversationRepository(db, storage);
      final conversation = await repo.create(titulo: 'Compras');
      final messageId = (await repo.appendMessages(conversation.id, [
        const NewMessage.texto('- [ ] leite\n- [x] pão'),
      ])).single;
      final message = (await repo.getMessagesByIds([messageId])).single;

      await tester.pumpWidget(
        view(
          message,
          overrides: [conversationRepositoryProvider.overrideWithValue(repo)],
        ),
      );
      await tester.pumpAndSettle();

      Checkbox box(int i) =>
          tester.widgetList<Checkbox>(find.byType(Checkbox)).elementAt(i);
      expect(box(0).value, isFalse);
      expect(box(1).value, isTrue);

      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();
      expect(box(0).value, isTrue);
      expect(
        (await repo.getMessagesByIds([messageId])).single.conteudoTexto,
        '- [x] leite\n- [x] pão',
      );

      await tester.tap(find.byType(Checkbox).last);
      await tester.pumpAndSettle();
      expect(box(1).value, isFalse);
      expect(
        (await repo.getMessagesByIds([messageId])).single.conteudoTexto,
        '- [x] leite\n- [ ] pão',
      );
    });

    testWidgets('imagem: mostra com zoom', (tester) async {
      await writeMedia(
        'media/c1/foto.png',
        base64Decode(_png1x1),
      );

      await tester.pumpWidget(
        view(
          Message(
            id: 'm2',
            conversationId: 'c1',
            position: 1000,
            tipo: MessageType.imagem,
            arquivoPath: 'media/c1/foto.png',
            arquivoNomeExibicao: 'foto.png',
            data: day,
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.byType(ImageViewer), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
    });

    testWidgets('svg: mostra com zoom', (tester) async {
      await writeMedia(
        'media/c1/desenho.svg',
        utf8.encode(_svgSimples),
      );

      await tester.pumpWidget(
        view(
          Message(
            id: 'm3',
            conversationId: 'c1',
            position: 1000,
            tipo: MessageType.imagem,
            arquivoPath: 'media/c1/desenho.svg',
            arquivoNomeExibicao: 'desenho.svg',
            data: day,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SvgViewer), findsOneWidget);
    });

    testWidgets('vídeo: miniatura + play', (tester) async {
      await writeMedia('media/c1/video.mp4', utf8.encode('vídeo falso'));

      await tester.pumpWidget(
        view(
          Message(
            id: 'm4',
            conversationId: 'c1',
            position: 1000,
            tipo: MessageType.video,
            arquivoPath: 'media/c1/video.mp4',
            arquivoNomeExibicao: 'video.mp4',
            arquivoTamanhoBytes: 2048,
            data: day,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.play_circle_fill), findsOneWidget);
      expect(find.byTooltip('Reproduzir'), findsOneWidget);
      expect(find.text('2.0 KB'), findsOneWidget);
    });

    testWidgets('áudio: player compacto', (tester) async {
      await writeMedia('media/c1/audio.mp3', utf8.encode('áudio falso'));

      await tester.pumpWidget(
        view(
          Message(
            id: 'm5',
            conversationId: 'c1',
            position: 1000,
            tipo: MessageType.audio,
            arquivoPath: 'media/c1/audio.mp3',
            arquivoNomeExibicao: 'audio.mp3',
            data: day,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Em teste não há player nativo: o MediaViewer é montado e cai no
      // fallback de erro; o que importa aqui é o ramo do áudio usar o
      // player compacto (que pausa em segundo plano — invariante 34).
      expect(find.byType(MediaViewer), findsOneWidget);
    });

    testWidgets('documento: ícone, nome, tamanho e abrir', (tester) async {
      await tester.pumpWidget(
        view(
          Message(
            id: 'm6',
            conversationId: 'c1',
            position: 1000,
            tipo: MessageType.documento,
            arquivoPath: 'media/c1/relatorio.pdf',
            arquivoNomeExibicao: 'relatorio.pdf',
            arquivoTamanhoBytes: 2048,
            data: day,
          ),
        ),
      );

      expect(find.text('relatorio.pdf'), findsOneWidget);
      expect(find.text('2.0 KB'), findsOneWidget);
      expect(find.text('Abrir arquivo'), findsOneWidget);
      expect(find.byIcon(Icons.picture_as_pdf_outlined), findsOneWidget);
    });

    testWidgets('envelope: nome e contagem de itens', (tester) async {
      await tester.pumpWidget(
        view(
          Message(
            id: 'env-1',
            conversationId: 'c1',
            position: 1000,
            tipo: MessageType.envelope,
            conteudoTexto: 'Recibos',
            data: day,
          ),
          overrides: [
            envelopeItemCountProvider(
              'env-1',
            ).overrideWith((ref) => Stream.value(3)),
          ],
        ),
      );

      expect(find.text('Recibos'), findsOneWidget);
      expect(find.text('3 itens'), findsOneWidget);
    });

    testWidgets('arquivo ausente: avisa em vez de quebrar', (tester) async {
      await tester.pumpWidget(
        view(
          Message(
            id: 'm7',
            conversationId: 'c1',
            position: 1000,
            tipo: MessageType.imagem,
            arquivoPath: 'media/c1/falta.png',
            arquivoNomeExibicao: 'falta.png',
            data: day,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Arquivo indisponível.'), findsOneWidget);
    });
  });

  group('calendário (RF26): conteúdo protegido', () {
    late Directory tempDir;
    late AppDatabase db;
    late ConversationRepository repo;
    late CalendarRepository calendar;

    setUp(() async {
      await initializeDateFormatting('pt_BR');
      tempDir = await Directory.systemTemp.createTemp('sprint22_calendar');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      final storage = MediaStorage.withBaseDir(() async => tempDir);
      repo = ConversationRepository(db, storage);
      calendar = CalendarRepository(db);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('só revela o conteúdo após o desbloqueio', (tester) async {
      const secret = 'Texto confidencial da marcação';
      final conversation = await repo.create(titulo: 'Pessoal');
      final messageId = (await repo.appendMessages(conversation.id, [
        const NewMessage.texto(secret),
      ])).single;
      await repo.protectConversation(conversation.id, 'segredo');
      await calendar.create(
        CalendarMarkDraft(
          date: CalendarMark.dateOnly(DateTime.now()),
          conversationId: conversation.id,
          messageId: messageId,
        ),
        reminderOffsets: const [],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            mediaStorageProvider.overrideWithValue(
              MediaStorage.withBaseDir(() async => tempDir),
            ),
            conversationRepositoryProvider.overrideWithValue(repo),
            calendarRepositoryProvider.overrideWithValue(calendar),
          ],
          child: MaterialApp(home: CalendarScreen(isTab: true)),
        ),
      );
      await tester.pumpAndSettle();

      // Na lista, só o rótulo genérico — nunca o conteúdo (inv. 58).
      expect(find.text(secret), findsNothing);
      expect(find.text('Conteúdo protegido'), findsOneWidget);

      // Abrir a marcação pede a senha antes de mostrar qualquer conteúdo.
      await tester.tap(find.text('Conteúdo protegido'));
      await tester.pumpAndSettle();
      expect(
        find.text('Esta nota está protegida por senha.'),
        findsOneWidget,
      );
      expect(find.text(secret), findsNothing);

      // Senha correta: o diálogo passa a mostrar o conteúdo completo, com
      // o "Ir para a anotação" preservado.
      await tester.enterText(find.byType(TextField), 'segredo');
      await tester.tap(find.text('Desbloquear'));
      // O desbloqueio deriva a chave em isolate (tempo real): aguardar o
      // diálogo de detalhes aparecer.
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 500));
        if (find.text('Ir para a anotação').evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();

      expect(find.text(secret), findsOneWidget);
      expect(find.text('Ir para a anotação'), findsOneWidget);

      // Desmonta a tela antes do tearDown fechar o banco.
      await tester.pumpWidget(MaterialApp(home: SizedBox()));
    });
  });
}
