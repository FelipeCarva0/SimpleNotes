import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simple_notes/storage/media_storage.dart';

void main() {
  late Directory tmp;
  late MediaStorage storage;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('media_storage_test');
    storage = MediaStorage.withBaseDir(() async => tmp);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<File> makeSource(String name, List<int> bytes) async {
    final f = File(p.join(tmp.path, 'origem_$name'));
    await f.writeAsBytes(bytes);
    return f;
  }

  test('salva, lê e apaga um arquivo', () async {
    final source = await makeSource('foto.jpg', [1, 2, 3, 4, 5]);

    final stored = await storage.saveFile(source, 'conv1');

    expect(stored.relativePath, startsWith(p.join('media', 'conv1')));
    expect(stored.relativePath, endsWith('.jpg'));
    expect(stored.sizeBytes, 5);
    expect(stored.mimeType, 'image/jpeg');
    expect(await storage.exists(stored.relativePath), isTrue);

    final copy = await storage.resolve(stored.relativePath);
    expect(await copy.readAsBytes(), [1, 2, 3, 4, 5]);

    await storage.delete(stored.relativePath);
    expect(await storage.exists(stored.relativePath), isFalse);
  });

  test('copia sem alterar o arquivo de origem', () async {
    final source = await makeSource('doc.pdf', [9, 9, 9]);
    await storage.saveFile(source, 'conv1');
    expect(await source.exists(), isTrue);
  });

  test('delete de arquivo inexistente não lança erro', () async {
    await storage.delete('media/conv1/nao_existe.jpg');
  });

  test('deleteConversationFolder remove todos os arquivos da nota',
      () async {
    final a = await storage.saveFile(await makeSource('a.jpg', [1]), 'conv1');
    final b = await storage.saveFile(await makeSource('b.mp3', [2]), 'conv1');
    final other =
        await storage.saveFile(await makeSource('c.jpg', [3]), 'conv2');

    await storage.deleteConversationFolder('conv1');

    expect(await storage.exists(a.relativePath), isFalse);
    expect(await storage.exists(b.relativePath), isFalse);
    expect(await storage.exists(other.relativePath), isTrue); // intacta
  });

  test('moveFile move o temporário e a origem some', () async {
    final source = await makeSource('video.mp4', [7, 8, 9, 10]);

    final stored = await storage.moveFile(source, 'conv1');

    expect(await source.exists(), isFalse);
    expect(stored.sizeBytes, 4);
    final moved = await storage.resolve(stored.relativePath);
    expect(await moved.readAsBytes(), [7, 8, 9, 10]);
  });

  test('moveFile de origem inexistente lança FileSystemException', () async {
    final ghost = File(p.join(tmp.path, 'fantasma.mp4'));
    expect(
      () => storage.moveFile(ghost, 'conv1'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('arquivo de origem inexistente lança FileSystemException', () async {
    final ghost = File(p.join(tmp.path, 'fantasma.jpg'));
    expect(
      () => storage.saveFile(ghost, 'conv1'),
      throwsA(isA<FileSystemException>()),
    );
  });

  test('saveFile reporta progresso por bytes monotônico até o total',
      () async {
    // 3 MB: vários flushes de ~1 MB no streaming.
    final bytes = List<int>.generate(3 * 1024 * 1024, (i) => i % 251);
    final source = await makeSource('grande.bin', bytes);
    final events = <int>[];
    final stored = await storage.saveFile(
      source,
      'conv1',
      onCopyProgress: (done, total) {
        expect(total, bytes.length);
        events.add(done);
      },
    );
    expect(stored.sizeBytes, bytes.length);
    expect(events, isNotEmpty);
    expect(events.last, bytes.length);
    for (var i = 1; i < events.length; i++) {
      expect(events[i], greaterThanOrEqualTo(events[i - 1]));
    }
    final copy = await storage.resolve(stored.relativePath);
    expect(await copy.length(), bytes.length);
  });

  test('replaceWithFile reporta progresso e consome a origem', () async {
    final stored = await storage.saveFile(
      await makeSource('video.mp4', [1, 2, 3]),
      'conv1',
    );
    final bytes = List<int>.generate(2 * 1024 * 1024, (i) => i % 241);
    final trimmed = await makeSource('recortado.mp4', bytes);
    final events = <int>[];
    final size = await storage.replaceWithFile(
      stored.relativePath,
      trimmed,
      onCopyProgress: (done, total) => events.add(done),
    );
    expect(size, bytes.length);
    // Mesmo volume: rename instantâneo, sem eventos de cópia. Se
    // copiar, o último evento é o total.
    if (events.isNotEmpty) expect(events.last, bytes.length);
    final replaced = await storage.resolve(stored.relativePath);
    expect(await replaced.length(), bytes.length);
});

    test('cópia em streaming cancelada no meio lança MediaCopyCancelled',
      () async {
    final source = await makeSource(
      'gigante.bin',
      List.filled(4 * 1024 * 1024, 5),
    );
    final dest = File(p.join(tmp.path, 'copia.bin'));
    var checks = 0;
    await expectLater(
      MediaStorage.copyStreaming(
        source,
        dest,
        4 * 1024 * 1024,
        null,
        isCancelled: () => ++checks > 2,
      ),
      throwsA(isA<MediaCopyCancelled>()),
    );
  });

}
