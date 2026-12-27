import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/folha/folha_document.dart';
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/screens/folha_editor_screen.dart';
import 'package:simple_notes/search/message_filter.dart';
import 'package:simple_notes/search/message_search.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/utils/file_kind.dart';
import 'package:simple_notes/widgets/message_bubble.dart';
import 'package:simple_notes/widgets/notebook_entry.dart';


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

const _pathProviderChannel = MethodChannel(
  'plugins.flutter.io/path_provider',
);

void main() {
  group('folha: serialização do .folha', () {
    test('encode/decode preserva traços, cor e espessura', () {
      final doc = FolhaDocument(
        strokes: [
          FolhaStroke(
            points: [ui.Offset(0, 0), ui.Offset(10, 20), ui.Offset(30, 5)],
            color: 0xFFD32F2F,
            width: 4,
          ),
          FolhaStroke(
            points: [ui.Offset(100, 100)],
            color: 0xFF000000,
            width: 2,
          ),
        ],
      );

      final bytes = encodeFolhaFile(doc);
      final decoded = decodeFolhaFile(bytes);

      expect(decoded.strokes.length, 2);
      expect(decoded.strokes[0].points, [
        const ui.Offset(0, 0),
        const ui.Offset(10, 20),
        const ui.Offset(30, 5),
      ]);
      expect(decoded.strokes[0].color, 0xFFD32F2F);
      expect(decoded.strokes[0].width, 4);
      expect(decoded.strokes[1].points, [const ui.Offset(100, 100)]);
      expect(decoded.texts, isEmpty);
      expect(decoded.images, isEmpty);
    });

    test('decode rejeita bytes que não são ZIP', () {
      expect(
        () => decodeFolhaFile([1, 2, 3, 4]),
        throwsA(isA<FormatException>()),
      );
    });

    test('decode rejeita ZIP sem manifest.json', () {
      // ZIP vazio válido (só o registro de fim de arquivo central).
      final emptyZip = Uint8List.fromList([
        0x50, 0x4B, 0x05, 0x06, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        0, 0,
      ]);
      expect(
        () => decodeFolhaFile(emptyZip),
        throwsA(isA<FormatException>()),
      );
    });

    test('decode rejeita manifesto de versão desconhecida', () {
      expect(
        () => FolhaDocument.fromManifestString(
          '{"version":99,"strokes":[],"texts":[],"images":[]}',
        ),
        throwsA(isA<FormatException>()),
      );
      // O encode de um documento vazio funciona.
      expect(encodeFolhaFile(const FolhaDocument()), isNotEmpty);
    });

    test('decode rejeita traço sem pontos', () {
      expect(
        () => FolhaDocument.fromManifestString(
          '{"version":1,"strokes":[{"color":4278190080,"width":4,'
          '"points":[]}],"texts":[],"images":[]}',
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('nome padrão da folha tem extensão .folha e sem ":"', () {
      final name = defaultFolhaFileName(DateTime(2026, 12, 11, 7, 59, 38));
      expect(name, 'Folha 20261211-075938.folha');
    });
  });

  group('folha: simplificação de pontos', () {
    test('descarta pontos redundantes e guarda o último', () {
      final points = [
        const ui.Offset(0, 0),
        const ui.Offset(0.5, 0.5),
        const ui.Offset(1, 1),
        const ui.Offset(10, 0),
        const ui.Offset(10.5, 0.2),
        const ui.Offset(20, 0),
      ];
      final simplified = simplifyPoints(points, minDistance: 2.0);
      expect(simplified, [
        const ui.Offset(0, 0),
        const ui.Offset(10, 0),
        const ui.Offset(20, 0),
      ]);
    });

    test('listas com 2 pontos ou menos passam intactas', () {
      expect(simplifyPoints([const ui.Offset(1, 2)]), [
        const ui.Offset(1, 2),
      ]);
      expect(
        simplifyPoints([const ui.Offset(1, 2), const ui.Offset(3, 4)]),
        [const ui.Offset(1, 2), const ui.Offset(3, 4)],
      );
    });
  });

  group('folha: culling', () {
    test('só os traços que cruzam a viewport', () {
      final strokes = [
        FolhaStroke(
          points: [ui.Offset(0, 0), ui.Offset(10, 10)],
          color: 0xFF000000,
          width: 4,
        ),
        FolhaStroke(
          points: [ui.Offset(1000, 1000), ui.Offset(1010, 1010)],
          color: 0xFF000000,
          width: 4,
        ),
        FolhaStroke(
          points: [ui.Offset(90, 90), ui.Offset(110, 110)],
          color: 0xFF000000,
          width: 4,
        ),
      ];
      final visible = visibleStrokes(
        strokes,
        const ui.Rect.fromLTWH(0, 0, 100, 100),
      );
      expect(visible.length, 2);
      expect(visible, contains(strokes[0]));
      expect(visible, contains(strokes[2]));
    });

    test('milhares de traços fora da viewport não pesam no desenho', () {
      final strokes = List.generate(
        5000,
        (i) => FolhaStroke(
          points: [
            ui.Offset(10000 + i.toDouble(), 10000),
            ui.Offset(10010 + i.toDouble(), 10010),
          ],
          color: 0xFF000000,
          width: 2,
        ),
      );
      final visible = visibleStrokes(
        strokes,
        const ui.Rect.fromLTWH(0, 0, 100, 100),
      );
      expect(visible, isEmpty);
    });
  });

  group('folha: undo/redo', () {
    final strokeA = FolhaStroke(
      points: [ui.Offset(0, 0), ui.Offset(1, 1)],
      color: 0xFF000000,
      width: 2,
    );
    final strokeB = FolhaStroke(
      points: [ui.Offset(5, 5), ui.Offset(6, 6)],
      color: 0xFFD32F2F,
      width: 4,
    );

    test('desfazer e refazer restauram os estados', () {
      final history = FolhaHistory();
      var strokes = <FolhaStroke>[];
      history.push(strokes);
      strokes = [strokeA];
      history.push(strokes);
      strokes = [strokeA, strokeB];

      strokes = history.undo(strokes)!;
      expect(strokes, [strokeA]);
      strokes = history.undo(strokes)!;
      expect(strokes, isEmpty);
      expect(history.undo(strokes), isNull);

      strokes = history.redo(strokes)!;
      expect(strokes, [strokeA]);
      strokes = history.redo(strokes)!;
      expect(strokes, [strokeA, strokeB]);
      expect(history.redo(strokes), isNull);
    });

    test('nova ação limpa o refazer', () {
      final history = FolhaHistory();
      var strokes = <FolhaStroke>[];
      history.push(strokes);
      strokes = [strokeA];
      expect(history.undo(strokes), isNotNull);
      history.push(const []);
      strokes = [strokeB];
      expect(history.canRedo, isFalse);
    });

    test('pilha limitada a 100 estados', () {
      final history = FolhaHistory();
      var strokes = <FolhaStroke>[];
      for (var i = 0; i < 150; i++) {
        history.push(strokes);
        strokes = [
          FolhaStroke(
            points: [ui.Offset(i.toDouble(), 0)],
            color: 0xFF000000,
            width: 2,
          ),
        ];
      }
      expect(history.undoDepth, FolhaHistory.maxStates);
      var undos = 0;
      while (history.undo(strokes) != null) {
        undos++;
      }
      expect(undos, FolhaHistory.maxStates);
    });
  });

  group('folha: file_kind e busca', () {
    test('fileKindOf classifica .folha', () {
      final message = Message(
        id: 'f1',
        conversationId: 'c1',
        position: 1000,
        tipo: MessageType.folha,
        arquivoPath: 'media/c1/folha.folha',
        arquivoNomeExibicao: 'Folha 20261211.folha',
        data: DateTime(2026, 12, 11),
      );
      expect(fileKindOf(message), FileKind.folha);
    });

    test('busca por nome encontra a folha', () {
      final message = Message(
        id: 'f1',
        conversationId: 'c1',
        position: 1000,
        tipo: MessageType.folha,
        arquivoPath: 'media/c1/folha.folha',
        arquivoNomeExibicao: 'Folha da reunião.folha',
        arquivoNomeOriginal: 'Folha 20261211.folha',
        data: DateTime(2026, 12, 11),
      );
      final hits = searchMessages(
        [message],
        const MessageFilter(text: 'reunião'),
      );
      expect(hits.length, 1);
      expect(hits.first.message.id, 'f1');
    });

    test('MessageType.folha é o último do enum (persistido por índice)', () {
      expect(MessageType.values.last, MessageType.folha);
      expect(MessageType.folha.index, 6);
      expect(MessageType.texto.index, 0);
      expect(MessageType.envelope.index, 5);
    });
  });

  group('folha: repositório (appendMessages + prévia)', () {
    late Directory tempDir;
    late AppDatabase db;
    late ConversationRepository repo;
    late MediaStorage storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint23_test');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      storage = MediaStorage.withBaseDir(() async => tempDir);
      repo = ConversationRepository(db, storage);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<File> writeFolhaFile(FolhaDocument doc, String name) async {
      final file = File('${tempDir.path}/$name');
      await file.writeAsBytes(encodeFolhaFile(doc));
      return file;
    }

    test('criação pelo appendMessages grava arquivo e metadados', () async {
      final conversation = await repo.create(titulo: 'Teste');
      final doc = FolhaDocument(
        strokes: [
          FolhaStroke(
            points: [ui.Offset(0, 0), ui.Offset(10, 10)],
            color: 0xFF1565C0,
            width: 4,
          ),
        ],
      );
      final source = await writeFolhaFile(doc, 'rascunho.folha');

      final ids = await repo.appendMessages(conversation.id, [
        NewMessage.arquivo(
          tipo: MessageType.folha,
          arquivo: source,
          nomeOriginal: 'Folha 20261211-075938.folha',
          mimeTypeOverride: folhaMimeType,
        ),
      ]);

      expect(ids.length, 1);
      final created = (await repo.getMessagesByIds(ids)).single;
      expect(created.tipo, MessageType.folha);
      expect(created.arquivoPath, endsWith('.folha'));
      expect(created.arquivoNomeExibicao, 'Folha 20261211-075938.folha');
      expect(created.arquivoMimeType, folhaMimeType);
      expect(
        created.arquivoTamanhoBytes,
        await source.length(),
      );

      // Bytes em claro no disco (D7) e decodificáveis de volta.
      final stored = await storage.resolve(created.arquivoPath!);
      expect(await stored.exists(), isTrue);
      final roundTrip = decodeFolhaFile(await stored.readAsBytes());
      expect(roundTrip.strokes.length, 1);
      expect(roundTrip.strokes.first.color, 0xFF1565C0);
    });

    test('prévia da lista mostra "Folha: nome"', () async {
      final conversation = await repo.create(titulo: 'Teste');
      final source = await writeFolhaFile(
        FolhaDocument(
          strokes: [
            FolhaStroke(
              points: [ui.Offset(0, 0)],
              color: 0xFF000000,
              width: 2,
            ),
          ],
        ),
        'rascunho.folha',
      );
      await repo.appendMessages(conversation.id, [
        NewMessage.arquivo(
          tipo: MessageType.folha,
          arquivo: source,
          nomeOriginal: 'Folha 20261211-075938.folha',
          mimeTypeOverride: folhaMimeType,
        ),
      ]);

      final summaries = await repo.watchSummaries().first;
      expect(summaries.length, 1);
      expect(
        summaries.single.lastPreview,
        'Folha: Folha 20261211-075938.folha',
      );
    });

    test('em nota protegida, o nome é cifrado e o arquivo fica em claro',
        () async {
      final conversation = await repo.create(titulo: 'Segredo');
      await repo.protectConversation(conversation.id, 'senha123');
      final source = await writeFolhaFile(
        FolhaDocument(
          strokes: [
            FolhaStroke(
              points: [ui.Offset(0, 0)],
              color: 0xFF000000,
              width: 2,
            ),
          ],
        ),
        'rascunho.folha',
      );
      final ids = await repo.appendMessages(conversation.id, [
        NewMessage.arquivo(
          tipo: MessageType.folha,
          arquivo: source,
          nomeOriginal: 'Folha secreta.folha',
          mimeTypeOverride: folhaMimeType,
        ),
      ]);

      final created = (await repo.getMessagesByIds(ids)).single;
      expect(created.arquivoNomeExibicao, 'Folha secreta.folha');

      // No banco, o nome cifrado não é o texto em claro...
      final row = await (db.select(
        db.messages,
      )..where((m) => m.id.equals(ids.single))).getSingle();
      expect(row.arquivoNomeExibicao, isNot('Folha secreta.folha'));
      // ...mas os bytes do arquivo continuam em claro (D7).
      final stored = await storage.resolve(row.arquivoPath!);
      expect(
        decodeFolhaFile(await stored.readAsBytes()).strokes.length,
        1,
      );
    });

    test('sobrescrita atômica atualiza o tamanho sem mudar a data', () async {
      final conversation = await repo.create(titulo: 'Teste');
      final source = await writeFolhaFile(
        FolhaDocument(
          strokes: [
            FolhaStroke(
              points: [ui.Offset(0, 0)],
              color: 0xFF000000,
              width: 2,
            ),
          ],
        ),
        'rascunho.folha',
      );
      final ids = await repo.appendMessages(conversation.id, [
        NewMessage.arquivo(
          tipo: MessageType.folha,
          arquivo: source,
          nomeOriginal: 'Folha.folha',
          mimeTypeOverride: folhaMimeType,
        ),
      ]);
      final before = (await repo.getMessagesByIds(ids)).single;

      final bigger = FolhaDocument(
        strokes: [
          FolhaStroke(
            points: [ui.Offset(0, 0), ui.Offset(50, 50)],
            color: 0xFF000000,
            width: 2,
          ),
          FolhaStroke(
            points: [ui.Offset(10, 10), ui.Offset(60, 60)],
            color: 0xFFD32F2F,
            width: 8,
          ),
        ],
      );
      await repo.updateAttachmentContent(
        before.id,
        Uint8List.fromList(encodeFolhaFile(bigger)),
      );

      final after = (await repo.getMessagesByIds(ids)).single;
      expect(after.data, before.data);
      expect(after.position, before.position);
      expect(
        after.arquivoTamanhoBytes,
        greaterThan(before.arquivoTamanhoBytes!),
      );
      final stored = await storage.resolve(after.arquivoPath!);
      expect(decodeFolhaFile(await stored.readAsBytes()).strokes.length, 2);
    });
  });

  group('folha: widgets (balão e caderno)', () {
    late Directory tempDir;
    late MediaStorage storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint23_widgets');
      storage = MediaStorage.withBaseDir(() async => tempDir);
      // O cartão do balão resolve o arquivo via MediaStorage: o arquivo
      // precisa existir de verdade, senão mostra "Arquivo indisponível".
      final file = File('${tempDir.path}/media/c1/folha.folha');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(
        encodeFolhaFile(
          FolhaDocument(
            strokes: [
              FolhaStroke(
                points: [ui.Offset(0, 0)],
                color: 0xFF000000,
                width: 2,
              ),
            ],
          ),
        ),
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('balão mostra ícone, nome e tamanho', (tester) async {
      final message = Message(
        id: 'f1',
        conversationId: 'c1',
        position: 1000,
        tipo: MessageType.folha,
        arquivoPath: 'media/c1/folha.folha',
        arquivoNomeExibicao: 'Folha 20261211.folha',
        arquivoTamanhoBytes: 2048,
        data: DateTime(2026, 12, 11),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(
              body: MessageBubble(message: message),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.text('Folha 20261211.folha'), findsOneWidget);
      expect(find.text('2.0 KB'), findsOneWidget);
      expect(find.byIcon(Icons.draw_outlined), findsOneWidget);
    });

    testWidgets(
        'caderno (miniatura desligada) mostra linha com nome e tamanho',
        (tester) async {
      final message = Message(
        id: 'f1',
        conversationId: 'c1',
        position: 1000,
        tipo: MessageType.folha,
        arquivoPath: 'media/c1/folha.folha',
        arquivoNomeExibicao: 'Folha 20261211.folha',
        arquivoTamanhoBytes: 2048,
        data: DateTime(2026, 12, 11),
      );
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              // Desligado: miniatura pequena + linha. Ligado, a folha
              // aparece grande (ver media_thumbnail_test).
              body: NotebookEntry(message: message, mediaThumbnail: false),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.textContaining('Folha 20261211.folha'), findsOneWidget);
      expect(find.byIcon(Icons.draw_outlined), findsOneWidget);
    });
  });

  group('folha: editor (FolhaEditorScreen)', () {
    late Directory tempDir;
    late AppDatabase db;
    late ConversationRepository repo;
    late MediaStorage storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint23_editor');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      storage = MediaStorage.withBaseDir(() async => tempDir);
      repo = ConversationRepository(db, storage);
    // O editor lê o rascunho em disco (`FolhaDraftStore`), que usa
    // `path_provider`: sem mock, o canal sem implementação pode nunca
    // responder no ambiente de teste e o `_load` do editor nunca
    // termina (spinner para sempre, `pumpAndSettle` trava).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      _pathProviderChannel,
      (MethodCall call) async {
        switch (call.method) {
          case 'getApplicationSupportDirectory':
          case 'getApplicationDocumentsDirectory':
          case 'getTemporaryDirectory':
            return tempDir.path;
          default:
            return null;
        }
      },
    );
    });

    tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, null);
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('abre com ferramentas e recusa salvar folha vazia', (
      tester,
    ) async {
      final conversation = await repo.create(titulo: 'Teste');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            mediaStorageProvider.overrideWithValue(storage),
            conversationRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: FolhaEditorScreen(conversationId: conversation.id),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.text('Nova folha'), findsOneWidget);
      expect(find.text('Desenhar'), findsOneWidget);
      expect(find.text('Borracha · Só a parte'), findsOneWidget);
      expect(find.text('Mover'), findsOneWidget);
      expect(find.byTooltip('Desfazer'), findsOneWidget);
      expect(find.byTooltip('Refazer'), findsOneWidget);
      expect(find.byTooltip('Salvar'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);

      await tester.tap(find.byTooltip('Salvar'));
      await _pumpFrames(tester);
      expect(find.text('Desenhe algo antes de salvar.'), findsOneWidget);

      // Nenhuma anotação foi criada.
      expect(await repo.countMessages(conversation.id), 0);
    });
  });
}
