import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simple_notes/media/media_edit_logic.dart';
import 'package:simple_notes/services/video_trim_service.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/utils/file_kind.dart';

void main() {
  group('menu ⋮ do visualizador', () {
    test('imagem: editar, mostrar, compartilhar, excluir, abrir', () {
      expect(
        mediaMenuActions(kind: FileKind.image, inNote: true),
        [
          MediaMenuAction.editImage,
          MediaMenuAction.showInNote,
          MediaMenuAction.share,
          MediaMenuAction.delete,
          MediaMenuAction.openExternal,
        ],
      );
    });

    test('vídeo: editar vídeo no lugar de editar imagem', () {
      final actions = mediaMenuActions(kind: FileKind.video, inNote: true);
      expect(actions.first, MediaMenuAction.editVideo);
      expect(actions, isNot(contains(MediaMenuAction.editImage)));
    });

    test('áudio abre sozinho: sem editar, com mostrar/compartilhar/excluir',
        () {
      expect(
        mediaMenuActions(kind: FileKind.audio, inNote: true),
        [
          MediaMenuAction.showInNote,
          MediaMenuAction.share,
          MediaMenuAction.delete,
          MediaMenuAction.openExternal,
        ],
      );
    });

    test('PDF mantém pesquisar e modo leitura depois das novas opções', () {
      expect(
        mediaMenuActions(kind: FileKind.pdf, inNote: true),
        [
          MediaMenuAction.showInNote,
          MediaMenuAction.share,
          MediaMenuAction.delete,
          MediaMenuAction.search,
          MediaMenuAction.readingMode,
          MediaMenuAction.openExternal,
        ],
      );
    });

    test('texto mantém pesquisar; SVG não ganha editar imagem', () {
      expect(
        mediaMenuActions(kind: FileKind.text, inNote: true),
        contains(MediaMenuAction.search),
      );
      expect(
        mediaMenuActions(kind: FileKind.svg, inNote: true),
        isNot(contains(MediaMenuAction.editImage)),
      );
    });

    test('ZIP na nota ganha extrair na nota; fora da nota, não', () {
      expect(
        mediaMenuActions(kind: FileKind.zip, inNote: true),
        [
          MediaMenuAction.showInNote,
          MediaMenuAction.extractZip,
          MediaMenuAction.share,
          MediaMenuAction.delete,
          MediaMenuAction.search,
          MediaMenuAction.openExternal,
        ],
      );
      expect(
        mediaMenuActions(kind: FileKind.zip, inNote: false),
        isNot(contains(MediaMenuAction.extractZip)),
      );
    });

    test('fora de uma nota esconde mostrar/compartilhar/excluir', () {
      expect(
        mediaMenuActions(kind: FileKind.image, inNote: false),
        [MediaMenuAction.editImage, MediaMenuAction.openExternal],
      );
    });
  });

  group('índice do swipe após excluir', () {
    test('excluir do meio: a seguinte ocupa o lugar', () {
      expect(indexAfterDelete(1, 2), 1);
    });

    test('excluir a última da lista: volta uma', () {
      expect(indexAfterDelete(2, 2), 1);
    });

    test('excluir a única mídia: sai da tela', () {
      expect(indexAfterDelete(0, 0), isNull);
    });
  });

  group('retângulo de corte', () {
    const full = Rect.fromLTWH(0, 0, 1, 1);

    test('arrastar canto encolhe e limita à imagem', () {
      final r = dragCropRect(
        full,
        CropHandle.bottomRight,
        const Offset(-0.4, -0.25),
      );
      expect(r.right, closeTo(0.6, 1e-9));
      expect(r.bottom, closeTo(0.75, 1e-9));
      final clamped = dragCropRect(
        full,
        CropHandle.topLeft,
        const Offset(-1, -1),
      );
      expect(clamped.left, 0);
      expect(clamped.top, 0);
    });

    test('borda não cruza a oposta: para no lado mínimo', () {
      final r = dragCropRect(full, CropHandle.left, const Offset(2, 0));
      expect(r.left, closeTo(1 - minCropFraction, 1e-9));
      expect(r.width, closeTo(minCropFraction, 1e-9));
    });

    test('mover conserva o tamanho e para nas bordas', () {
      const rect = Rect.fromLTWH(0.2, 0.2, 0.4, 0.4);
      final moved = dragCropRect(rect, CropHandle.move, const Offset(1, -1));
      expect(moved.left, closeTo(0.6, 1e-9));
      expect(moved.top, 0);
      expect(moved.width, closeTo(0.4, 1e-9));
      expect(moved.height, closeTo(0.4, 1e-9));
    });

    test('alça sob o ponto: canto vence borda, miolo move, fora é null', () {
      const rect = Rect.fromLTWH(0.2, 0.2, 0.4, 0.4);
      expect(
        cropHandleAt(rect, const Offset(0.2, 0.2), 0.03),
        CropHandle.topLeft,
      );
      expect(
        cropHandleAt(rect, const Offset(0.4, 0.2), 0.03),
        CropHandle.top,
      );
      expect(
        cropHandleAt(rect, const Offset(0.4, 0.4), 0.03),
        CropHandle.move,
      );
      expect(cropHandleAt(rect, const Offset(0.9, 0.9), 0.03), isNull);
    });

    test('pixels do corte arredondam para fora, mínimo 1px', () {
      final px = cropPixelRect(
        const Rect.fromLTRB(0.101, 0.2, 0.899, 0.8),
        const Size(1000, 500),
      );
      expect(px, const Rect.fromLTRB(101, 100, 899, 400));
      final tiny = cropPixelRect(
        const Rect.fromLTRB(0.5, 0.5, 0.5001, 0.5001),
        const Size(100, 100),
      );
      expect(tiny.width, greaterThanOrEqualTo(1));
      expect(tiny.height, greaterThanOrEqualTo(1));
    });

    test('girar troca os eixos só nos quartos ímpares', () {
      const size = Size(400, 300);
      expect(rotatedSize(size, 1), const Size(300, 400));
      expect(rotatedSize(size, -1), const Size(300, 400));
      expect(rotatedSize(size, 2), size);
      expect(rotatedSize(size, 4), size);
    });
  });

  group('trecho do recorte de vídeo', () {
    const duration = Duration(seconds: 60);

    test('inteiro é full e não é edição', () {
      final range = TrimRange.full(duration);
      expect(range.isFull, isTrue);
      expect(range.length, duration);
    });

    test('início/fim limitados à duração e ao comprimento mínimo', () {
      final range = TrimRange.clamped(
        start: const Duration(seconds: -5),
        end: const Duration(seconds: 90),
        duration: duration,
      );
      expect(range.start, Duration.zero);
      expect(range.end, duration);

      final squeezed = TrimRange.full(duration)
          .withStart(const Duration(seconds: 59, milliseconds: 900));
      expect(squeezed.length, TrimRange.minTrimLength);
      expect(squeezed.end, duration);
    });

    test('withStart/withEnd não invertem o trecho', () {
      final range = TrimRange.clamped(
        start: const Duration(seconds: 10),
        end: const Duration(seconds: 20),
        duration: duration,
      );
      expect(
        range.withStart(const Duration(seconds: 30)).start,
        const Duration(seconds: 19, milliseconds: 500),
      );
      expect(
        range.withEnd(const Duration(seconds: 5)).end,
        const Duration(seconds: 10, milliseconds: 500),
      );
    });

    test('vídeo mais curto que o mínimo devolve o inteiro', () {
      final range = TrimRange.clamped(
        start: const Duration(milliseconds: 100),
        end: const Duration(milliseconds: 200),
        duration: const Duration(milliseconds: 300),
      );
      expect(range.isFull, isTrue);
    });
  });

  group('plano real do recorte (quadro-chave)', () {
    test('duração esperada inclui o trecho até o quadro-chave', () {
      // Escolheu 10s..20s, mas o quadro-chave anterior é 8,5s: o
      // arquivo salvo tem 11,5s, e é isso que a tela mostra.
      final plan = trimPlan(
        requestedStart: const Duration(seconds: 10),
        actualStart: const Duration(milliseconds: 8500),
        end: const Duration(seconds: 20),
      );
      expect(plan.expectedLength, const Duration(milliseconds: 11500));
      expect(plan.headExtra, const Duration(milliseconds: 1500));
    });

    test('início efetivo fora do trecho é limitado', () {
      final plan = trimPlan(
        requestedStart: const Duration(seconds: 10),
        actualStart: const Duration(seconds: -2),
        end: const Duration(seconds: 20),
      );
      expect(plan.actualStart, Duration.zero);
      expect(plan.expectedLength, const Duration(seconds: 20));
    });

    test('rebase descarta antes do início real e a partir do fim', () {
      const actual = Duration(milliseconds: 8500);
      const end = Duration(seconds: 20);
      // Áudio/B-frame antes do quadro-chave: fora (nada de PTS 0
      // grampeado, que era a travadinha no início).
      expect(
        rebasedSampleTime(
          sampleTime: const Duration(milliseconds: 8400),
          actualStart: actual,
          end: end,
        ),
        isNull,
      );
      // Quadro-chave abre em 0; áudio logo depois preserva o offset.
      expect(
        rebasedSampleTime(
          sampleTime: actual,
          actualStart: actual,
          end: end,
        ),
        Duration.zero,
      );
      expect(
        rebasedSampleTime(
          sampleTime: const Duration(milliseconds: 8523),
          actualStart: actual,
          end: end,
        ),
        const Duration(milliseconds: 23),
      );
      expect(
        rebasedSampleTime(
          sampleTime: end,
          actualStart: actual,
          end: end,
        ),
        isNull,
      );
    });

    test('varredura só para depois da margem de reordenação', () {
      const end = Duration(seconds: 20);
      // Primeira amostra além do fim não encerra: B-frames seguintes
      // ainda podem estar dentro do trecho.
      expect(
        trimScanFinished(
          sampleTime: const Duration(milliseconds: 20100),
          end: end,
        ),
        isFalse,
      );
      expect(
        trimScanFinished(
          sampleTime: end + trimReorderMargin,
          end: end,
        ),
        isTrue,
      );
    });
  });

  group('canal do recorte de vídeo', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(VideoTrimService.channel, null);
    });

    test('trim envia trecho e devolve o início real (keyframe)', () async {
      Map<dynamic, dynamic>? sent;
      messenger.setMockMethodCallHandler(VideoTrimService.channel, (
        call,
      ) async {
        if (call.method == 'trim') {
          sent = call.arguments as Map<dynamic, dynamic>;
          return {'actualStartMs': 1800};
        }
        return null;
      });

      final service = VideoTrimService();
      final actual = await service.trim(
        input: File('/tmp/in.mp4'),
        output: File('/tmp/out.mp4'),
        start: const Duration(seconds: 2),
        end: const Duration(seconds: 5),
      );
      expect(actual, const Duration(milliseconds: 1800));
      expect(sent?['input'], '/tmp/in.mp4');
      expect(sent?['output'], '/tmp/out.mp4');
      expect(sent?['startMs'], 2000);
      expect(sent?['endMs'], 5000);
      expect(service.isTrimming, isFalse);
    });

    test('probe devolve início real e duração esperada', () async {
      Map<dynamic, dynamic>? sent;
      messenger.setMockMethodCallHandler(VideoTrimService.channel, (
        call,
      ) async {
        if (call.method == 'probe') {
          sent = call.arguments as Map<dynamic, dynamic>;
          return {'actualStartMs': 8500, 'expectedDurationMs': 11500};
        }
        return null;
      });

      final probe = await VideoTrimService().probe(
        input: File('/tmp/in.mp4'),
        start: const Duration(seconds: 10),
        end: const Duration(seconds: 20),
      );
      expect(probe.actualStart, const Duration(milliseconds: 8500));
      expect(probe.expectedDuration, const Duration(milliseconds: 11500));
      expect(sent?['startMs'], 10000);
      expect(sent?['endMs'], 20000);
    });

    test('erro do nativo vira VideoTrimException com o código', () async {
      messenger.setMockMethodCallHandler(VideoTrimService.channel, (
        call,
      ) async {
        throw PlatformException(code: 'unsupported', message: 'codec');
      });

      final service = VideoTrimService();
      await expectLater(
        service.trim(
          input: File('/tmp/in.mkv'),
          output: File('/tmp/out.mp4'),
          start: Duration.zero,
          end: const Duration(seconds: 1),
        ),
        throwsA(
          isA<VideoTrimException>()
              .having((e) => e.code, 'code', 'unsupported')
              .having((e) => e.isUnsupported, 'isUnsupported', isTrue),
        ),
      );
      expect(service.isTrimming, isFalse);
    });

    test('cancel pede o cancelamento do job ativo', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(VideoTrimService.channel, (
        call,
      ) async {
        calls.add(call.method);
        if (call.method == 'trim') {
          // Segura o trim até o cancel chegar.
          await Future<void>.delayed(const Duration(milliseconds: 50));
          throw PlatformException(code: 'cancelled');
        }
        return null;
      });

      final service = VideoTrimService();
      final future = service.trim(
        input: File('/tmp/in.mp4'),
        output: File('/tmp/out.mp4'),
        start: Duration.zero,
        end: const Duration(seconds: 1),
      );
      await service.cancel();
      await expectLater(
        future,
        throwsA(
          isA<VideoTrimException>().having(
            (e) => e.isCancelled,
            'isCancelled',
            isTrue,
          ),
        ),
      );
      expect(calls, ['trim', 'cancel']);
    });
  });

  group('troca atômica do arquivo da anotação', () {
    late Directory tmp;
    late MediaStorage storage;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('media_edit_test');
      storage = MediaStorage.withBaseDir(() async => tmp);
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('replaceWithFile troca o conteúdo e consome o temporário', () async {
      final source = File(p.join(tmp.path, 'video.mp4'));
      await source.writeAsBytes([1, 2, 3, 4, 5]);
      final stored = await storage.saveFile(source, 'conv1');

      final trimmed = File(p.join(tmp.path, 'trim.mp4'));
      await trimmed.writeAsBytes([9, 9]);
      final size = await storage.replaceWithFile(stored.relativePath, trimmed);

      expect(size, 2);
      expect(await trimmed.exists(), isFalse);
      final file = await storage.resolve(stored.relativePath);
      expect(await file.readAsBytes(), [9, 9]);
    });

    test('replaceWithFile sem destino falha e não cria arquivo', () async {
      final trimmed = File(p.join(tmp.path, 'trim.mp4'));
      await trimmed.writeAsBytes([9]);
      await expectLater(
        storage.replaceWithFile('media/conv1/nao_existe.mp4', trimmed),
        throwsA(isA<FileSystemException>()),
      );
      expect(await storage.exists('media/conv1/nao_existe.mp4'), isFalse);
    });
  });
}
