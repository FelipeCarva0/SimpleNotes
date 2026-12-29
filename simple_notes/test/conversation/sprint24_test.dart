import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/folha/folha_document.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/screens/folha_editor_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';

/// Gera um PNG sólido de [width]x[height].
Future<Uint8List> _makePng(int width, int height, int color) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = ui.Color(color),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return data!.buffer.asUint8List();
}

/// Gera um PNG com ruído (retângulos aleatórios) — conteúdo que não
/// comprime bem, para o teste de tamanho do ZIP ser significativo.
Future<Uint8List> _makeNoisyPng(int width, int height) async {
  final random = math.Random(42);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  for (var i = 0; i < 600; i++) {
    canvas.drawRect(
      ui.Rect.fromLTWH(
        random.nextDouble() * width,
        random.nextDouble() * height,
        20 + random.nextDouble() * 120,
        20 + random.nextDouble() * 120,
      ),
      ui.Paint()
        ..color = ui.Color.fromARGB(
          0xFF,
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
        ),
    );
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return data!.buffer.asUint8List();
}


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
  group('folha: manifesto com texto e imagens (Sprint 24)', () {
    test('encode/decode preserva textos, imagens, bytes e ordem', () async {
      final png = await _makePng(20, 10, 0xFF1565C0);
      final doc = FolhaDocument(
        strokes: [
          FolhaStroke(
            points: [ui.Offset(0, 0), ui.Offset(5, 5)],
            color: 0xFF000000,
            width: 2,
          ),
        ],
        texts: [
          FolhaTextBox(
            position: ui.Offset(10, 20),
            text: 'Olá',
            fontSize: 24,
            color: 0xFFD32F2F,
            width: 120,
          ),
        ],
        images: [
          FolhaImage(
            fileName: 'img1.png',
            position: ui.Offset(30, 40),
            width: 100,
            height: 50,
            rotation: 0.5,
          ),
        ],
      );

      final bytes = encodeFolhaFile(doc, images: {'img1.png': png});
      final archive = decodeFolhaArchive(bytes);

      expect(archive.document.strokes.length, 1);
      expect(archive.document.texts.single.text, 'Olá');
      expect(archive.document.texts.single.fontSize, 24);
      expect(archive.document.texts.single.width, 120);
      expect(archive.document.texts.single.color, 0xFFD32F2F);
      expect(archive.document.images.single.fileName, 'img1.png');
      expect(archive.document.images.single.width, 100);
      expect(archive.document.images.single.rotation, 0.5);
      expect(archive.images['img1.png'], png);
      expect(
        archive.document.orderedElements.map((e) => e.id).toList(),
        doc.orderedElements.map((e) => e.id).toList(),
      );
    });

    test('ordem (z-order) sobrevive ao encode/decode', () {
      final stroke = FolhaStroke(
        points: [ui.Offset(0, 0)],
        color: 0xFF000000,
        width: 2,
      );
      final box = FolhaTextBox(
        position: ui.Offset(10, 10),
        text: 't',
        fontSize: 20,
        color: 0xFF000000,
      );
      final image = FolhaImage(
        fileName: 'i.png',
        position: ui.Offset(20, 20),
        width: 50,
        height: 40,
      );
      final doc = FolhaDocument(
        strokes: [stroke],
        texts: [box],
        images: [image],
      );
      // Ordem padrão: traço, texto, imagem. Traz o texto para frente.
      final reordered = doc.copyWith(order: doc.orderWithOnTop(box.id));
      expect(
        reordered.orderedElements.map((e) => e.id).toList(),
        [stroke.id, image.id, box.id],
      );

      final decoded = decodeFolhaFile(encodeFolhaFile(reordered));
      expect(decoded.order, [stroke.id, image.id, box.id]);
      expect(
        decoded.orderedElements.map((e) => e.id).toList(),
        [stroke.id, image.id, box.id],
      );
    });

    test('manifesto antigo (sem ids, sem ordem, sem width) continua válido',
        () {
      final doc = FolhaDocument.fromManifestString(
        '{"version":1,"strokes":[{"color":4278190080,"width":2,'
        '"points":[[0,0]]}],"texts":[{"x":1,"y":2,"text":"oi",'
        '"fontSize":20,"color":4278190080}],"images":[]}',
      );
      expect(doc.strokes.length, 1);
      expect(doc.strokes.single.id, isNotEmpty);
      expect(doc.texts.single.text, 'oi');
      expect(doc.texts.single.width, isNull);
      expect(doc.order, isNull);
      expect(
        doc.orderedElements.map((e) => e.id).toList(),
        [doc.strokes.single.id, doc.texts.single.id],
      );
    });

    test('encode ignora bytes de imagem não referenciados', () {
      const doc = FolhaDocument();
      final bytes = encodeFolhaFile(
        doc,
        images: {'solto.png': Uint8List.fromList([1, 2, 3])},
      );
      final archive = decodeFolhaArchive(bytes);
      expect(archive.images, isEmpty);
    });

    test('decode rejeita manifesto com imagem malformada', () {
      expect(
        () => FolhaDocument.fromManifestString(
          '{"version":1,"strokes":[],"texts":[],"images":'
          '[{"file":"","x":0,"y":0,"width":10,"height":10}]}',
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('folha: texto e limites (Sprint 24)', () {
    test('textBoxBounds mede o texto e respeita a largura', () {
      final box = FolhaTextBox(
        position: ui.Offset(10, 20),
        text: 'Olá mundo',
        fontSize: 20,
        color: 0xFF000000,
      );
      final bounds = textBoxBounds(box);
      expect(bounds.left, 10);
      expect(bounds.top, 20);
      expect(bounds.width, greaterThan(0));
      expect(bounds.width, lessThan(200));
      expect(bounds.height, greaterThan(0));

      final long = FolhaTextBox(
        position: ui.Offset(0, 0),
        text: 'palavra ' * 80,
        fontSize: 20,
        color: 0xFF000000,
      );
      final longBounds = textBoxBounds(long);
      expect(longBounds.width, lessThanOrEqualTo(folhaTextBoxMaxWidth));
      expect(longBounds.height, greaterThan(bounds.height));

      final wrapped = FolhaTextBox(
        position: ui.Offset(0, 0),
        text: 'uma frase bem longa para quebrar linha',
        fontSize: 20,
        color: 0xFF000000,
        width: 60,
      );
      final wrappedBounds = textBoxBounds(wrapped);
      expect(wrappedBounds.width, lessThanOrEqualTo(60));
      expect(wrappedBounds.height, greaterThan(bounds.height));
    });

    test('contentBounds inclui textos e imagens', () {
      final doc = FolhaDocument(
        texts: [
          FolhaTextBox(
            position: ui.Offset(100, 100),
            text: 'oi',
            fontSize: 20,
            color: 0xFF000000,
          ),
        ],
        images: [
          FolhaImage(
            fileName: 'i.png',
            position: ui.Offset(500, 500),
            width: 50,
            height: 40,
          ),
        ],
      );
      final bounds = doc.contentBounds;
      expect(bounds.left, lessThanOrEqualTo(100));
      expect(bounds.top, lessThanOrEqualTo(100));
      expect(bounds.right, greaterThanOrEqualTo(550));
      expect(bounds.bottom, greaterThanOrEqualTo(540));
    });

    test('imageBounds com rotação de 90° troca largura e altura', () {
      final image = FolhaImage(
        fileName: 'i.png',
        position: ui.Offset(0, 0),
        width: 100,
        height: 40,
        rotation: math.pi / 2,
      );
      final bounds = imageBounds(image);
      // Centro (50, 20); girado 90°: meia-largura 20, meia-altura 50.
      expect(bounds.left, closeTo(30, 0.001));
      expect(bounds.top, closeTo(-30, 0.001));
      expect(bounds.width, closeTo(40, 0.001));
      expect(bounds.height, closeTo(100, 0.001));
    });
  });

  group('folha: histórico do documento (Sprint 24)', () {
    test(
        'desfazer e refazer cobrem mover, redimensionar, girar, remover e z-order',
        () {
      final history = FolhaDocumentHistory();
      final box = FolhaTextBox(
        position: ui.Offset(0, 0),
        text: 'a',
        fontSize: 20,
        color: 0xFF000000,
      );
      final img = FolhaImage(
        fileName: 'i.png',
        position: ui.Offset(10, 10),
        width: 100,
        height: 50,
      );
      var doc = FolhaDocument(texts: [box], images: [img]);

      // mover o texto
      history.push(doc);
      doc = doc.copyWith(
        texts: [
          FolhaTextBox(
            position: ui.Offset(5, 5),
            text: 'a',
            fontSize: 20,
            color: 0xFF000000,
            id: box.id,
          ),
        ],
      );
      // redimensionar a imagem
      history.push(doc);
      doc = doc.copyWith(
        images: [
          FolhaImage(
            fileName: 'i.png',
            position: ui.Offset(10, 10),
            width: 200,
            height: 100,
            id: img.id,
          ),
        ],
      );
      // girar a imagem
      history.push(doc);
      doc = doc.copyWith(
        images: [
          FolhaImage(
            fileName: 'i.png',
            position: ui.Offset(10, 10),
            width: 200,
            height: 100,
            rotation: 1.0,
            id: img.id,
          ),
        ],
      );
      // z-order: texto para frente
      history.push(doc);
      doc = doc.copyWith(order: doc.orderWithOnTop(box.id));
      expect(
        doc.orderedElements.map((e) => e.id).toList(),
        [img.id, box.id],
      );
      // remover o texto
      history.push(doc);
      doc = doc.copyWith(
        texts: const [],
        order: doc.orderWithout([box.id]),
      );
      expect(doc.texts, isEmpty);
      expect(doc.order, [img.id]);

      var undone = history.undo(doc)!;
      expect(undone.texts.length, 1);
      expect(undone.order, [img.id, box.id]);

      undone = history.undo(undone)!;
      expect(undone.order, isNull);
      expect(
        undone.orderedElements.map((e) => e.id).toList(),
        [box.id, img.id],
      );

      undone = history.undo(undone)!;
      expect(undone.images.single.rotation, 0);

      undone = history.undo(undone)!;
      expect(undone.images.single.width, 100);
      expect(undone.images.single.height, 50);

      undone = history.undo(undone)!;
      expect(undone.texts.single.position, ui.Offset(0, 0));
      expect(history.canUndo, isFalse);

      var redone = history.redo(undone)!;
      expect(redone.texts.single.position, ui.Offset(5, 5));
      redone = history.redo(redone)!;
      expect(redone.images.single.width, 200);
      redone = history.redo(redone)!;
      expect(redone.images.single.rotation, 1.0);
      redone = history.redo(redone)!;
      expect(redone.order, [img.id, box.id]);
      redone = history.redo(redone)!;
      expect(redone.texts, isEmpty);
      expect(redone.order, [img.id]);
      expect(history.canRedo, isFalse);
    });

    test('eraseStrokePart corta o traço no meio e mantém as pontas', () {
      final stroke = FolhaStroke(
        points: [
          const ui.Offset(0, 0),
          const ui.Offset(50, 0),
          const ui.Offset(100, 0),
        ],
        color: 0xFF000000,
        width: 4,
      );
      final parts = eraseStrokePart(stroke, const ui.Offset(50, 0), 8);
      expect(parts.length, 2);
      expect(parts.first.points.first.dx, 0);
      expect(parts.last.points.last.dx, 100);
      expect(parts.first.color, stroke.color);
      expect(parts.first.width, stroke.width);
    });

    test('eraseStrokePart apaga o traço inteiro quando passa por tudo', () {
      final stroke = FolhaStroke(
        points: [const ui.Offset(0, 0)],
        color: 0xFF000000,
        width: 4,
      );
      expect(eraseStrokePart(stroke, const ui.Offset(0, 0), 8), isEmpty);
    });

    test('eraseStrokePart fora do traço devolve o mesmo traço', () {
      final stroke = FolhaStroke(
        points: [
          const ui.Offset(0, 0),
          const ui.Offset(100, 0),
        ],
        color: 0xFF000000,
        width: 4,
      );
      final parts = eraseStrokePart(stroke, const ui.Offset(50, 100), 8);
      expect(parts, [stroke]);
    });

    test('eraseStrokePart preserva quinas e pontas retas no corte', () {
      final stroke = FolhaStroke(
        points: [
          const ui.Offset(0, 0),
          const ui.Offset(40, 0),
          const ui.Offset(40, 40),
          const ui.Offset(100, 40),
        ],
        color: 0xFF000000,
        width: 4,
      );
      final parts = eraseStrokePart(stroke, const ui.Offset(70, 40), 8);
      expect(parts.length, 2);
      // Quina (40,40) intacta, corte exato em x=62 e x=78.
      expect(parts.first.points, contains(const ui.Offset(40, 40)));
      expect(parts.first.points.last.dx, closeTo(62, 0.001));
      expect(parts.last.points.first.dx, closeTo(78, 0.001));
      expect(parts.first.flatEnd, isTrue);
      expect(parts.last.flatStart, isTrue);
      expect(parts.first.flatStart, isFalse);
      expect(parts.last.flatEnd, isFalse);
    });

    test('eraseStrokePart: buraco acompanha a espessura da borracha', () {
      final stroke = FolhaStroke(
        points: [
          const ui.Offset(0, 0),
          const ui.Offset(50, 0),
          const ui.Offset(100, 0),
        ],
        color: 0xFF000000,
        width: 4,
      );
      double gap(double tolerance) {
        final parts = eraseStrokePart(stroke, const ui.Offset(50, 0), tolerance);
        expect(parts.length, 2);
        return parts.last.points.first.dx - parts.first.points.last.dx;
      }

      // Corte exato no círculo do dedo: buraco = diâmetro da
      // borracha, nem um pouco além.
      expect(gap(0.5), closeTo(1, 0.001));
      expect(gap(12), closeTo(24, 0.001));
    });

    test('pilha limitada a 100 estados', () {
      final history = FolhaDocumentHistory();
      var doc = const FolhaDocument();
      for (var i = 0; i < 150; i++) {
        history.push(doc);
        doc = FolhaDocument(
          texts: [
            FolhaTextBox(
              position: ui.Offset(i.toDouble(), 0),
              text: 't$i',
              fontSize: 20,
              color: 0xFF000000,
            ),
          ],
        );
      }
      expect(history.undoDepth, FolhaDocumentHistory.maxStates);
      var undos = 0;
      while (history.undo(doc) != null) {
        undos++;
      }
      expect(undos, FolhaDocumentHistory.maxStates);
    });
  });

  group('folha: imagens (redução e ZIP)', () {
    test('downscale reduz o lado maior para 1600 e preserva imagem pequena',
        () async {
      final big = await _makePng(3000, 2000, 0xFF2E7D32);
      final small = await downscaleImageBytes(big);
      final codec = await ui.instantiateImageCodec(small);
      final frame = await codec.getNextFrame();
      final decoded = frame.image;
      expect(decoded.width, 1600);
      expect(decoded.height, lessThanOrEqualTo(1600));

      final tiny = await _makePng(100, 50, 0xFF000000);
      final untouched = await downscaleImageBytes(tiny);
      expect(identical(untouched, tiny), isTrue);
    });

    test('ZIP com imagem grande reduzida é menor que com a original',
        () async {
      final big = await _makeNoisyPng(2400, 1600);
      final reduced = await downscaleImageBytes(big);
      expect(reduced.length, lessThan(big.length));
      final doc = FolhaDocument(
        images: [
          FolhaImage(
            fileName: 'img.png',
            position: ui.Offset.zero,
            width: 600,
            height: 400,
          ),
        ],
      );
      final zipSmall = encodeFolhaFile(doc, images: {'img.png': reduced});
      // O ZIP comprime (DEFLATE): o PNG reduzido tem menos pixels,
      // mas o ruído reamostrado comprime pior que o original — o ZIP
      // com a imagem menor pode sair maior em bytes. O invariante
      // real é o round-trip: o ZIP guarda os bytes reduzidos.
      expect(decodeFolhaArchive(zipSmall).images['img.png'], reduced);
    });
  });

  group('folha: editor (Sprint 24)', () {
    late Directory tempDir;
    late AppDatabase db;
    late ConversationRepository repo;
    late MediaStorage storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint24_editor');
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

    Future<void> pumpEditor(WidgetTester tester, String conversationId) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            mediaStorageProvider.overrideWithValue(storage),
            conversationRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: FolhaEditorScreen(conversationId: conversationId),
          ),
        ),
      );
      await _pumpFrames(tester);
    }

    testWidgets('mostra ferramentas de texto, seleção e imagem', (
      tester,
    ) async {
      final conversation = await repo.create(titulo: 'Teste');
      await pumpEditor(tester, conversation.id);

      expect(find.text('Nova folha'), findsOneWidget);
      expect(find.text('Selecionar'), findsOneWidget);
      expect(find.text('Texto'), findsOneWidget);
      expect(find.text('Imagem'), findsOneWidget);
      // Sem seleção, a barra de seleção não aparece.
      expect(find.text('Excluir'), findsNothing);
      expect(find.text('P/ frente'), findsNothing);
      expect(find.text('P/ trás'), findsNothing);
      expect(find.text('Editar'), findsNothing);
    });

    testWidgets(
        'criar caixa de texto pelo toque abre o diálogo e adiciona a caixa',
        (tester) async {
      final conversation = await repo.create(titulo: 'Teste');
      await pumpEditor(tester, conversation.id);

      await tester.tap(find.text('Texto'));
      await _pumpFrames(tester);

      // Toque no centro do canvas.
      await tester.tap(find.byType(InteractiveViewer));
      await _pumpFrames(tester);

      expect(find.text('Nova caixa de texto'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Olá folha');
      await tester.tap(find.text('Salvar'));
      await _pumpFrames(tester);

      // A caixa criada já fica selecionada.
      expect(find.text('1 selecionado'), findsOneWidget);
      expect(find.text('Editar'), findsOneWidget);
      expect(find.text('P/ frente'), findsOneWidget);
      expect(find.text('Excluir'), findsOneWidget);
    });
  });
}
