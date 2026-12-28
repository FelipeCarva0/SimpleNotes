import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/backup/zip_reader.dart';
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

  // Leitura única (2026-12-28): cabeçalho local zerado com bit 3,
  // descritor com assinatura/CRC/tamanhos após os dados, central
  // com valores reais. Largura do descritor: 4 bytes no normal,
  // 8 bytes na entrada zip64 pelo tamanho.
  int u16(List<int> b, int o) => b[o] | (b[o + 1] << 8);
  int u32(List<int> b, int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
  int u64(List<int> b, int o) => u32(b, o) | (u32(b, o + 4) << 32);

  test('data descriptor: estrutura crua e releitura pelo leitor próprio',
      () async {
    final zipFile = File('${dir.path}/descriptor.zip');
    final writer = await StreamingZipWriter.create(zipFile);
    final content = List<int>.generate(100000, (i) => i % 251);
    final media = await makeFile('grande.bin', content);
    final fractions = <double>[];
    await writer.addFile(
      media,
      'media/grande.bin',
      onProgress: fractions.add,
    );
    await writer.addBytes(utf8.encode('{}'), 'manifest.json');
    await writer.close();

    // Progresso da cópia única: monotônico, fecha em 1.
    expect(fractions.last, 1);
    for (var i = 1; i < fractions.length; i++) {
      expect(fractions[i], greaterThanOrEqualTo(fractions[i - 1]));
    }

    final raw = await zipFile.readAsBytes();
    // Cabeçalho local: bit 3 ligado, CRC e tamanhos zerados.
    expect(u32(raw, 0), 0x04034b50);
    expect(u16(raw, 6) & 0x0808, 0x0808);
    expect(u32(raw, 14), 0);
    expect(u32(raw, 18), 0);
    expect(u32(raw, 22), 0);
    final nameLength = u16(raw, 26);
    final dataStart = 30 + nameLength;
    // Descritor logo após os dados: assinatura, CRC, tamanhos 4B.
    final descriptorAt = dataStart + content.length;
    expect(u32(raw, descriptorAt), 0x08074b50);
    expect(u32(raw, descriptorAt + 4), crc32Of(content));
    expect(u32(raw, descriptorAt + 8), content.length);
    expect(u32(raw, descriptorAt + 12), content.length);

    // Leitor próprio (diretório central): CRC/tamanho/conteúdo.
    final reader = await StreamingZipReader.open(zipFile);
    expect(reader.entries.length, 2);
    final entry = reader.entries.first;
    expect(entry.flags & 0x8, 0x8);
    expect(entry.crc32, crc32Of(content));
    expect(entry.size, content.length);
    final dest = File('${dir.path}/extraido.bin');
    await reader.extractTo(entry, dest, maxOutputBytes: entry.size);
    expect(await dest.readAsBytes(), content);
    // Manifesto via addBytes: sem bit 3, cabeçalho completo.
    expect(reader.entries.last.flags & 0x8, 0);
  });

  test('data descriptor zip64: tamanhos do descritor em 8 bytes',
      () async {
    final zipFile = File('${dir.path}/descriptor64.zip');
    final writer = await StreamingZipWriter.create(
      zipFile,
      zip64Threshold: 10,
    );
    final content = List.filled(5000, 7);
    final big = await makeFile('grande.bin', content);
    await writer.addFile(big, 'media/grande.bin');
    await writer.close();

    final raw = await zipFile.readAsBytes();
    expect(u16(raw, 6) & 0x0808, 0x0808);
    expect(u32(raw, 14), 0);
    expect(u32(raw, 18), 0xFFFFFFFF);
    expect(u32(raw, 22), 0xFFFFFFFF);
    final nameLength = u16(raw, 26);
    final extraLength = u16(raw, 28);
    expect(extraLength, 20);
    // Extra zip64 local zerado com data descriptor.
    expect(u64(raw, 30 + nameLength + 4), 0);
    expect(u64(raw, 30 + nameLength + 12), 0);
    final descriptorAt =
        30 + nameLength + extraLength + content.length;
    expect(u32(raw, descriptorAt), 0x08074b50);
    expect(u32(raw, descriptorAt + 4), crc32Of(content));
    expect(u64(raw, descriptorAt + 8), content.length);
    expect(u64(raw, descriptorAt + 16), content.length);

    final reader = await StreamingZipReader.open(zipFile);
    final entry = reader.entries.single;
    expect(entry.size, content.length);
    expect(entry.crc32, crc32Of(content));
    final dest = File('${dir.path}/extraido64.bin');
    await reader.extractTo(entry, dest, maxOutputBytes: entry.size);
    expect(await dest.readAsBytes(), content);

    // Leitor externo do pacote archive também aceita.
    final archive = ZipDecoder().decodeStream(InputFileStream(zipFile.path));
    expect(archive.files.single.readBytes(), content);
  });
}
