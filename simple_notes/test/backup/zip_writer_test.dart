import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/backup/zip_writer.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('zip_writer_test');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<File> makeFile(String name, List<int> bytes) async {
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  test('crc32 bate com o vetor conhecido', () {
    expect(crc32Of(utf8.encode('123456789')), 0xCBF43926);
    expect(crc32Of(const []), 0);
    expect(crc32Of(List.filled(100000, 97)), isNonZero);
  });

  test('milhares de entradas pequenas e leitura de volta íntegra',
      () async {
    final zipFile = File('${dir.path}/backup.zip');
    final writer = await StreamingZipWriter.create(zipFile);
    final manifest = await makeFile('manifest.json', utf8.encode('{}'));
    await writer.addFile(manifest, 'manifest.json');
    // Escala da nota relatada: milhares de anotações/mídias.
    for (var i = 0; i < 2000; i++) {
      final media = await makeFile('m$i.bin', List.filled(i % 97, i % 251));
      await writer.addFile(media, 'media/$i.bin');
    }
    await writer.close();

    final archive = ZipDecoder().decodeStream(InputFileStream(zipFile.path));
    expect(archive.files.length, 2001);
    expect(archive.files.first.name, 'manifest.json');
    final last = archive.files.last;
    expect(last.name, 'media/1999.bin');
    expect(last.size, 1999 % 97);
    expect(last.readBytes(), List.filled(1999 % 97, 1999 % 251));
  });

  test('zip64 forçado por limiar pequeno continua legível', () async {
    final zipFile = File('${dir.path}/zip64.zip');
    final writer = await StreamingZipWriter.create(
      zipFile,
      zip64Threshold: 10,
    );
    final big = await makeFile('grande.bin', List.filled(5000, 7));
    final small = await makeFile('pequeno.bin', [1, 2, 3]);
    await writer.addFile(big, 'media/grande.bin');
    await writer.addFile(small, 'media/pequeno.bin');
    await writer.close();

    final archive = ZipDecoder().decodeStream(InputFileStream(zipFile.path));
    expect(archive.files.length, 2);
    expect(archive.files[0].size, 5000);
    expect(archive.files[0].readBytes(), List.filled(5000, 7));
    expect(archive.files[1].readBytes(), [1, 2, 3]);
  });

  test('arquivo problemático no fim vira erro, não morte', () async {
    final zipFile = File('${dir.path}/erro.zip');
    final writer = await StreamingZipWriter.create(zipFile);
    final ok = await makeFile('ok.bin', [9, 9, 9]);
    await writer.addFile(ok, 'media/ok.bin');
    await expectLater(
      writer.addFile(File('${dir.path}/sumiu.bin'), 'media/sumiu.bin'),
      throwsA(isA<FileSystemException>()),
    );
    await writer.abort();
  });

  test('cancelamento no meio lança ZipWriteCancelled', () async {
    final zipFile = File('${dir.path}/cancelado.zip');
    final writer = await StreamingZipWriter.create(zipFile);
    final big = await makeFile('grande.bin', List.filled(1024 * 1024, 3));
    await expectLater(
      writer.addFile(
        big,
        'media/grande.bin',
        isCancelled: () => true,
      ),
      throwsA(isA<ZipWriteCancelled>()),
    );
    await writer.abort();
  });
}
