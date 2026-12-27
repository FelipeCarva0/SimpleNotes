import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/backup/zip_reader.dart';
import 'package:simple_notes/backup/zip_writer.dart';

/// Monta um ZIP mínimo à mão (local + central + EOCD) para
/// exercitar métodos/flags que o escritor do app não produz.
class _Entry {
  final String name;
  final List<int> content;
  final int method;
  final int flags;
  final int externalAttrs;

  /// Tamanho declarado no central (null = o real). Para o teste
  /// de zip-bomb que mente no cabeçalho.
  final int? declaredSize;

  const _Entry(
    this.name,
    this.content, {
    this.method = 0,
    this.flags = 0x0800,
    this.externalAttrs = 0,
    this.declaredSize,
  });
}

List<int> _buildZip(List<_Entry> entries) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  for (final entry in entries) {
    final nameBytes = utf8.encode(entry.name);
    final data = entry.method == 8
        ? ZLibEncoder(raw: true).convert(entry.content)
        : entry.content;
    final crc = crc32Of(entry.content);
    final declared = entry.declaredSize ?? entry.content.length;
    final offset = out.length;

    final local = ByteData(30);
    local.setUint32(0, 0x04034b50, Endian.little);
    local.setUint16(4, 20, Endian.little);
    local.setUint16(6, entry.flags, Endian.little);
    local.setUint16(8, entry.method, Endian.little);
    local.setUint32(14, crc, Endian.little);
    local.setUint32(18, data.length, Endian.little);
    local.setUint32(22, declared, Endian.little);
    local.setUint16(26, nameBytes.length, Endian.little);
    out.add(local.buffer.asUint8List());
    out.add(nameBytes);
    out.add(data);

    final header = ByteData(46);
    header.setUint32(0, 0x02014b50, Endian.little);
    header.setUint16(6, 20, Endian.little);
    header.setUint16(8, entry.flags, Endian.little);
    header.setUint16(10, entry.method, Endian.little);
    header.setUint32(16, crc, Endian.little);
    header.setUint32(20, data.length, Endian.little);
    header.setUint32(24, declared, Endian.little);
    header.setUint16(28, nameBytes.length, Endian.little);
    header.setUint32(38, entry.externalAttrs, Endian.little);
    header.setUint32(42, offset, Endian.little);
    central.add(header.buffer.asUint8List());
    central.add(nameBytes);
  }
  final centralBytes = central.toBytes();
  final cdOffset = out.length;
  out.add(centralBytes);
  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054b50, Endian.little);
  eocd.setUint16(8, entries.length, Endian.little);
  eocd.setUint16(10, entries.length, Endian.little);
  eocd.setUint32(12, centralBytes.length, Endian.little);
  eocd.setUint32(16, cdOffset, Endian.little);
  out.add(eocd.buffer.asUint8List());
  return out.toBytes();
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('zip_reader_test');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<File> writeZip(String name, List<int> bytes) async {
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  test('store do escritor do app: escala e extração íntegra com bytes',
      () async {
    final zipFile = File('${dir.path}/backup.zip');
    final writer = await StreamingZipWriter.create(zipFile);
    final manifest = File('${dir.path}/manifest.json');
    await manifest.writeAsString('{}');
    await writer.addFile(manifest, 'manifest.json');
    // Arquivo "gigante" em escala de teste + milhares de entradas.
    final big = File('${dir.path}/grande.bin');
    final bigBytes = List<int>.generate(5 * 1024 * 1024, (i) => i % 251);
    await big.writeAsBytes(bigBytes, flush: true);
    await writer.addFile(big, 'media/grande.bin');
    for (var i = 0; i < 2000; i++) {
      final media = File('${dir.path}/m$i.bin');
      await media.writeAsBytes(List.filled(i % 97, i % 251));
      await writer.addFile(media, 'media/$i.bin');
    }
    await writer.close();

    final reader = await StreamingZipReader.open(zipFile);
    expect(reader.entries.length, 2002);
    final entry = reader.entries[1];
    expect(entry.name, 'media/grande.bin');
    expect(entry.size, bigBytes.length);

    final events = <int>[];
    final dest = File('${dir.path}/extraido.bin');
    final written = await reader.extractTo(
      entry,
      dest,
      maxOutputBytes: entry.size,
      onBytes: events.add,
    );
    expect(written, bigBytes.length);
    expect(await dest.readAsBytes(), bigBytes);
    // Progresso por bytes durante a entrada, monotônico, fecha no total.
    expect(events.length, greaterThan(1));
    expect(events.last, bigBytes.length);
    for (var i = 1; i < events.length; i++) {
      expect(events[i], greaterThanOrEqualTo(events[i - 1]));
    }
  });

  test('deflate de compactador comum extrai em fluxo', () async {
    final content = List<int>.generate(300000, (i) => (i * 7) % 256);
    final zip = await writeZip(
      'deflate.zip',
      _buildZip([_Entry('pasta/arquivo.bin', content, method: 8)]),
    );
    final reader = await StreamingZipReader.open(zip);
    final dest = File('${dir.path}/saida.bin');
    await reader.extractTo(
      reader.entries.single,
      dest,
      maxOutputBytes: content.length,
    );
    expect(await dest.readAsBytes(), content);
  });

  test('zip64 forçado por limiar pequeno é lido e extraído', () async {
    final zipFile = File('${dir.path}/zip64.zip');
    final writer = await StreamingZipWriter.create(
      zipFile,
      zip64Threshold: 10,
    );
    final big = File('${dir.path}/grande.bin');
    await big.writeAsBytes(List.filled(5000, 7), flush: true);
    await writer.addFile(big, 'media/grande.bin');
    await writer.close();

    final reader = await StreamingZipReader.open(zipFile);
    expect(reader.entries.single.size, 5000);
    final dest = File('${dir.path}/saida.bin');
    await reader.extractTo(
      reader.entries.single,
      dest,
      maxOutputBytes: 5000,
    );
    expect(await dest.readAsBytes(), List.filled(5000, 7));
  });

  test('zip-bomb que mente no tamanho declarado aborta no meio',
      () async {
    // Declara 10 bytes, entrega 200 mil: a recusa é durante a
    // extração e o parcial não fica no disco.
    final content = List<int>.filled(200000, 0);
    final zip = await writeZip(
      'bomba.zip',
      _buildZip([
        _Entry('bomba.bin', content, method: 8, declaredSize: 10),
      ]),
    );
    final reader = await StreamingZipReader.open(zip);
    final dest = File('${dir.path}/bomba-extraida.bin');
    await expectLater(
      reader.extractTo(
        reader.entries.single,
        dest,
        maxOutputBytes: 1024 * 1024,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(await dest.exists(), isFalse);
  });

  test('teto de espaço recusa antes de escrever', () async {
    final zip = await writeZip(
      'grande.zip',
      _buildZip([_Entry('grande.bin', List.filled(10000, 1))]),
    );
    final reader = await StreamingZipReader.open(zip);
    final dest = File('${dir.path}/nao-escreve.bin');
    await expectLater(
      reader.extractTo(reader.entries.single, dest, maxOutputBytes: 100),
      throwsA(isA<FileSystemException>()),
    );
    expect(await dest.exists(), isFalse);
  });

  test('método não suportado e senha viram erro claro nomeando o arquivo',
      () async {
    final zip = await writeZip(
      'metodos.zip',
      _buildZip([
        _Entry('bzip2.bin', [1, 2, 3], method: 12),
        _Entry('segredo.bin', [4, 5, 6], flags: 0x0801),
      ]),
    );
    final reader = await StreamingZipReader.open(zip);
    await expectLater(
      reader.extractTo(
        reader.entries[0],
        File('${dir.path}/a.bin'),
        maxOutputBytes: 100,
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('bzip2.bin'),
        ),
      ),
    );
    await expectLater(
      reader.extractTo(
        reader.entries[1],
        File('${dir.path}/b.bin'),
        maxOutputBytes: 100,
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('protegido por senha'),
        ),
      ),
    );
  });

  test('link simbólico é marcado e nunca extraído', () async {
    final zip = await writeZip(
      'link.zip',
      _buildZip([
        _Entry(
          'link',
          utf8.encode('/etc/passwd'),
          externalAttrs: 0xA1FF << 16,
        ),
      ]),
    );
    final reader = await StreamingZipReader.open(zip);
    expect(reader.entries.single.isSymbolicLink, isTrue);
    await expectLater(
      reader.extractTo(
        reader.entries.single,
        File('${dir.path}/link'),
        maxOutputBytes: 100,
      ),
      throwsA(isA<FormatException>()),
    );
  });

  test('arquivo que não é ZIP e ZIP truncado são recusados', () async {
    final notZip = await writeZip('nao.zip', utf8.encode('texto puro'));
    await expectLater(
      StreamingZipReader.open(notZip),
      throwsA(isA<FormatException>()),
    );
    final whole = _buildZip([_Entry('a.bin', List.filled(1000, 3))]);
    final truncated = await writeZip(
      'truncado.zip',
      whole.sublist(0, whole.length - 30),
    );
    await expectLater(
      StreamingZipReader.open(truncated),
      throwsA(isA<FormatException>()),
    );
  });
}
