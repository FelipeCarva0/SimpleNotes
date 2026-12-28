import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Cancelamento pedido durante a escrita do ZIP.
class ZipWriteCancelled implements Exception {
  const ZipWriteCancelled();
}

/// Destino dos bytes do ZIP: arquivo temporário ou escrita direta
/// no documento escolhido (SAF), quando o temporário bate no
/// limite de espaço/cota do aplicativo. Quem escreve não sabe a
/// diferença: os bytes saem em fluxo, com memória constante.
abstract interface class ZipByteSink {
  Future<void> write(List<int> bytes);
  Future<void> flush();
  Future<void> close();

  /// Fecha sem finalizar (erro/cancelamento). O parcial é apagado
  /// por quem chama, nunca compartilhado/salvo como sucesso.
  Future<void> abort();
}

class _FileZipSink implements ZipByteSink {
  final RandomAccessFile _out;

  _FileZipSink(this._out);

  @override
  Future<void> write(List<int> bytes) => _out.writeFrom(bytes);

  @override
  Future<void> flush() => _out.flush();

  @override
  Future<void> close() async {
    await _out.flush();
    await _out.close();
  }

  @override
  Future<void> abort() async {
    try {
      await _out.close();
    } catch (_) {}
  }
}

/// Escritor ZIP em streaming, método "store" (sem compressão).
///
/// Existe porque o `ZipFileEncoder` do `archive` 4.1.0 (versão
/// fixada) trata o nível `store` como deflate nível 0 segurando a
/// entrada inteira em memória — um arquivo de 1 GB pedia ~2 GB de
/// RAM (corrigido só em versões posteriores do pacote). Num backup
/// com mídia gigante isso estourava a memória e o Android matava o
/// processo sem exceção Dart: o contador parava e o app morria.
///
/// Aqui nada é lido inteiro: cada arquivo passa em fluxo UMA vez,
/// em blocos, com memória constante qualquer que seja o tamanho.
/// O cabeçalho local nasce com CRC e tamanhos zerados e o bit 3
/// (data descriptor) ligado; o CRC32 é calculado durante a própria
/// cópia e gravado, com os tamanhos reais, no descritor logo após
/// os dados da entrada. O diretório central carrega os valores
/// reais, como sempre — é por ele que o leitor da restauração lê.
/// Antes eram duas passadas (CRC e cópia): backup de 23 GB lia
/// ~46 GB do disco. Zip64 é escrito quando tamanho/offset/
/// quantidade passam do limite clássico, então não há teto de
/// tamanho nem de entradas.
class StreamingZipWriter {
  final ZipByteSink _sink;

  /// Limite a partir do qual um campo vira zip64. Parâmetro só para
  /// teste conseguir exercitar o caminho zip64 sem arquivo de 4 GB.
  final int zip64Threshold;

  int _offset = 0;
  final _central = <_CentralEntry>[];
  bool _closed = false;

  StreamingZipWriter._(this._sink, this.zip64Threshold);

  static Future<StreamingZipWriter> create(
    File file, {
    int zip64Threshold = 0xFFFFFFFF,
  }) async {
    final raf = await file.open(mode: FileMode.write);
    return StreamingZipWriter._(_FileZipSink(raf), zip64Threshold);
  }

  /// Escritor sobre um destino qualquer (escrita direta no SAF):
  /// mesmo formato, mesmos cabeçalhos, sem arquivo temporário.
  factory StreamingZipWriter.toSink(
    ZipByteSink sink, {
    int zip64Threshold = 0xFFFFFFFF,
  }) => StreamingZipWriter._(sink, zip64Threshold);

  /// Acrescenta [source] como [entryName] (caminho POSIX no ZIP).
  ///
  /// Leitura única: cabeçalho local com CRC/tamanhos zerados e bit
  /// 3 (data descriptor), dados copiados uma vez calculando o
  /// CRC32 durante a cópia, descritor com assinatura
  /// (0x08074b50) + CRC + tamanhos reais logo após os dados. Os
  /// tamanhos do descritor têm 8 bytes quando a entrada é zip64
  /// pelo tamanho, 4 bytes nos demais casos.
  ///
  /// [onProgress] recebe a fração 0..1 deste arquivo (a cópia).
  /// Arquivo que muda de tamanho durante a cópia, some ou fica
  /// ilegível lança [FileSystemException] — quem chama nomeia o
  /// arquivo no erro e apaga o parcial; nada aqui derruba o
  /// processo. Como o cabeçalho já foi gravado quando a mudança
  /// é detectada, o ZIP parcial nunca é finalizado.
  Future<void> addFile(
    File source,
    String entryName, {
    void Function(double fraction)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final stat = await source.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw FileSystemException('Não é um arquivo legível', source.path);
    }
    final size = stat.size;
    if (isCancelled?.call() ?? false) throw const ZipWriteCancelled();

    final nameBytes = utf8.encode(entryName);
    final localOffset = _offset;
    final zip64Sizes = size >= zip64Threshold;
    final versionNeeded = (zip64Sizes || localOffset >= zip64Threshold)
        ? 45
        : 20;
    final (dosTime, dosDate) = _dosDateTime(stat.modified);

    await _writeLocalHeader(
      nameBytes: nameBytes,
      size: size,
      crc: 0,
      dosTime: dosTime,
      dosDate: dosDate,
      versionNeeded: versionNeeded,
      zip64Sizes: zip64Sizes,
      dataDescriptor: true,
    );

    // Passada única: cópia em fluxo calculando o CRC32 junto.
    var crc = 0xFFFFFFFF;
    var written = 0;
    var lastReported = -1;
    await for (final chunk in source.openRead()) {
      if (isCancelled?.call() ?? false) throw const ZipWriteCancelled();
      crc = _crc32Update(crc, chunk);
      await _write(chunk);
      written += chunk.length;
      if (written > size) {
        throw FileSystemException(
          'O arquivo mudou de tamanho durante o backup',
          source.path,
        );
      }
      final percent = size == 0 ? 100 : (written * 100) ~/ size;
      if (percent != lastReported) {
        lastReported = percent;
        onProgress?.call(size == 0 ? 1 : written / size);
      }
    }
    if (written != size) {
      throw FileSystemException(
        'O arquivo mudou de tamanho durante o backup',
        source.path,
      );
    }
    crc ^= 0xFFFFFFFF;
    onProgress?.call(1);

    // Data descriptor: assinatura + CRC + tamanhos reais. Largura
    // dos tamanhos: 8 bytes na entrada zip64 pelo tamanho, 4 nos
    // demais casos (offset zip64 sozinho não alarga o descritor,
    // os tamanhos cabem em 4 bytes).
    final descriptor = ByteData(zip64Sizes ? 24 : 16);
    descriptor.setUint32(0, 0x08074b50, Endian.little);
    descriptor.setUint32(4, crc, Endian.little);
    if (zip64Sizes) {
      descriptor.setUint64(8, size, Endian.little);
      descriptor.setUint64(16, size, Endian.little);
    } else {
      descriptor.setUint32(8, size, Endian.little);
      descriptor.setUint32(12, size, Endian.little);
    }
    await _write(descriptor.buffer.asUint8List());

    _central.add(
      _CentralEntry(
        nameBytes: nameBytes,
        crc: crc,
        size: size,
        localOffset: localOffset,
        dosTime: dosTime,
        dosDate: dosDate,
        versionNeeded: versionNeeded,
        dataDescriptor: true,
      ),
    );
  }

  /// Acrescenta bytes já em memória como [entryName] (o manifesto
  /// do backup): sem arquivo temporário só para ele, o que importa
  /// na escrita direta — nada do ZIP passa pelo armazenamento do
  /// aplicativo. Como os bytes já estão em memória, CRC e tamanho
  /// são conhecidos antes: cabeçalho completo, sem data
  /// descriptor — leitura de disco aqui não existe.
  Future<void> addBytes(
    List<int> bytes,
    String entryName, {
    DateTime? modified,
  }) async {
    final size = bytes.length;
    final crc = crc32Of(bytes);
    final nameBytes = utf8.encode(entryName);
    final localOffset = _offset;
    final zip64Sizes = size >= zip64Threshold;
    final versionNeeded = (zip64Sizes || localOffset >= zip64Threshold)
        ? 45
        : 20;
    final (dosTime, dosDate) = _dosDateTime(modified ?? DateTime.now());
    await _writeLocalHeader(
      nameBytes: nameBytes,
      size: size,
      crc: crc,
      dosTime: dosTime,
      dosDate: dosDate,
      versionNeeded: versionNeeded,
      zip64Sizes: zip64Sizes,
      dataDescriptor: false,
    );
    await _write(bytes);
    _central.add(
      _CentralEntry(
        nameBytes: nameBytes,
        crc: crc,
        size: size,
        localOffset: localOffset,
        dosTime: dosTime,
        dosDate: dosDate,
        versionNeeded: versionNeeded,
        dataDescriptor: false,
      ),
    );
  }

  Future<void> _writeLocalHeader({
    required Uint8List nameBytes,
    required int size,
    required int crc,
    required int dosTime,
    required int dosDate,
    required int versionNeeded,
    required bool zip64Sizes,
    required bool dataDescriptor,
  }) async {
    final header = ByteData(30);
    header.setUint32(0, 0x04034b50, Endian.little);
    header.setUint16(4, versionNeeded, Endian.little);
    // Nome em UTF-8; bit 3 = CRC/tamanhos no data descriptor
    // após os dados, cabeçalho local zerado nesses campos.
    header.setUint16(
      6,
      dataDescriptor ? 0x0808 : 0x0800,
      Endian.little,
    );
    header.setUint16(8, 0, Endian.little); // store
    header.setUint16(10, dosTime, Endian.little);
    header.setUint16(12, dosDate, Endian.little);
    header.setUint32(14, dataDescriptor ? 0 : crc, Endian.little);
    header.setUint32(
      18,
      zip64Sizes ? 0xFFFFFFFF : (dataDescriptor ? 0 : size),
      Endian.little,
    );
    header.setUint32(
      22,
      zip64Sizes ? 0xFFFFFFFF : (dataDescriptor ? 0 : size),
      Endian.little,
    );
    header.setUint16(26, nameBytes.length, Endian.little);
    header.setUint16(28, zip64Sizes ? 20 : 0, Endian.little);
    await _write(header.buffer.asUint8List());
    await _write(nameBytes);
    if (zip64Sizes) {
      // Extra zip64 local: com data descriptor os valores vão
      // zerados (os reais estão no descritor e no central).
      final extra = ByteData(20);
      extra.setUint16(0, 0x0001, Endian.little);
      extra.setUint16(2, 16, Endian.little);
      extra.setUint64(4, dataDescriptor ? 0 : size, Endian.little);
      extra.setUint64(12, dataDescriptor ? 0 : size, Endian.little);
      await _write(extra.buffer.asUint8List());
    }
  }

  /// Escreve o diretório central e fecha. Depois disto o ZIP está
  /// completo e legível.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final centralOffset = _offset;
    for (final entry in _central) {
      final zip64Sizes = entry.size >= zip64Threshold;
      final zip64Offset = entry.localOffset >= zip64Threshold;
      final extraValues = <int>[
        if (zip64Sizes) entry.size,
        if (zip64Sizes) entry.size,
        if (zip64Offset) entry.localOffset,
      ];
      final header = ByteData(46);
      header.setUint32(0, 0x02014b50, Endian.little);
      header.setUint16(4, entry.versionNeeded, Endian.little);
      header.setUint16(6, entry.versionNeeded, Endian.little);
      header.setUint16(
        8,
        entry.dataDescriptor ? 0x0808 : 0x0800,
        Endian.little,
      );
      header.setUint16(10, 0, Endian.little);
      header.setUint16(12, entry.dosTime, Endian.little);
      header.setUint16(14, entry.dosDate, Endian.little);
      header.setUint32(16, entry.crc, Endian.little);
      header.setUint32(
        20,
        zip64Sizes ? 0xFFFFFFFF : entry.size,
        Endian.little,
      );
      header.setUint32(
        24,
        zip64Sizes ? 0xFFFFFFFF : entry.size,
        Endian.little,
      );
      header.setUint16(28, entry.nameBytes.length, Endian.little);
      header.setUint16(
        30,
        extraValues.isEmpty ? 0 : 4 + extraValues.length * 8,
        Endian.little,
      );
      // comentário, disco, atributos internos/externos: zero.
      header.setUint32(
        42,
        zip64Offset ? 0xFFFFFFFF : entry.localOffset,
        Endian.little,
      );
      await _write(header.buffer.asUint8List());
      await _write(entry.nameBytes);
      if (extraValues.isNotEmpty) {
        final extra = ByteData(4 + extraValues.length * 8);
        extra.setUint16(0, 0x0001, Endian.little);
        extra.setUint16(2, extraValues.length * 8, Endian.little);
        for (var i = 0; i < extraValues.length; i++) {
          extra.setUint64(4 + i * 8, extraValues[i], Endian.little);
        }
        await _write(extra.buffer.asUint8List());
      }
    }
    final centralSize = _offset - centralOffset;
    final count = _central.length;
    final needsZip64 =
        count >= 0xFFFF ||
        centralOffset >= zip64Threshold ||
        centralSize >= zip64Threshold;
    if (needsZip64) {
      final zip64Offset = _offset;
      final record = ByteData(56);
      record.setUint32(0, 0x06064b50, Endian.little);
      record.setUint64(4, 44, Endian.little);
      record.setUint16(12, 45, Endian.little);
      record.setUint16(14, 45, Endian.little);
      record.setUint32(16, 0, Endian.little);
      record.setUint32(20, 0, Endian.little);
      record.setUint64(24, count, Endian.little);
      record.setUint64(32, count, Endian.little);
      record.setUint64(40, centralSize, Endian.little);
      record.setUint64(48, centralOffset, Endian.little);
      await _write(record.buffer.asUint8List());

      final locator = ByteData(20);
      locator.setUint32(0, 0x07064b50, Endian.little);
      locator.setUint32(4, 0, Endian.little);
      locator.setUint64(8, zip64Offset, Endian.little);
      locator.setUint32(16, 1, Endian.little);
      await _write(locator.buffer.asUint8List());
    }
    final end = ByteData(22);
    end.setUint32(0, 0x06054b50, Endian.little);
    end.setUint16(8, count >= 0xFFFF ? 0xFFFF : count, Endian.little);
    end.setUint16(10, count >= 0xFFFF ? 0xFFFF : count, Endian.little);
    end.setUint32(
      12,
      centralSize >= zip64Threshold ? 0xFFFFFFFF : centralSize,
      Endian.little,
    );
    end.setUint32(
      16,
      centralOffset >= zip64Threshold ? 0xFFFFFFFF : centralOffset,
      Endian.little,
    );
    await _write(end.buffer.asUint8List());
    await _sink.flush();
    await _sink.close();
  }

  /// Fecha sem finalizar (erro/cancelamento): o parcial é apagado
  /// por quem chama, nunca compartilhado.
  Future<void> abort() async {
    if (_closed) return;
    _closed = true;
    await _sink.abort();
  }

  Future<void> _write(List<int> bytes) async {
    await _sink.write(bytes);
    _offset += bytes.length;
  }

  static (int, int) _dosDateTime(DateTime time) {
    final year = time.year.clamp(1980, 2107).toInt();
    final dosTime = (time.hour << 11) | (time.minute << 5) | (time.second ~/ 2);
    final dosDate = ((year - 1980) << 9) | (time.month << 5) | time.day;
    return (dosTime, dosDate);
  }
}

class _CentralEntry {
  final Uint8List nameBytes;
  final int crc;
  final int size;
  final int localOffset;
  final int dosTime;
  final int dosDate;
  final int versionNeeded;
  final bool dataDescriptor;

  const _CentralEntry({
    required this.nameBytes,
    required this.crc,
    required this.size,
    required this.localOffset,
    required this.dosTime,
    required this.dosDate,
    required this.versionNeeded,
    required this.dataDescriptor,
  });
}

// CRC32 (IEEE) slicing-by-8: 8 tabelas, um passo por 8 bytes —
// rápido o bastante para arquivo de vários GB sem virar o gargalo.
final _crcTables = _buildCrcTables();

List<Uint32List> _buildCrcTables() {
  const poly = 0xEDB88320;
  final tables = List.generate(8, (_) => Uint32List(256));
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (c >> 1) ^ poly : c >> 1;
    }
    tables[0][i] = c;
  }
  for (var i = 0; i < 256; i++) {
    for (var k = 1; k < 8; k++) {
      final c = tables[k - 1][i];
      tables[k][i] = (c >> 8) ^ tables[0][c & 0xFF];
    }
  }
  return tables;
}

/// CRC32 completo de [bytes] (para teste e usos pequenos).
int crc32Of(List<int> bytes) => _crc32Update(0xFFFFFFFF, bytes) ^ 0xFFFFFFFF;

/// Atualiza um CRC32 em andamento (começando em `0xFFFFFFFF` e
/// fechando com `^ 0xFFFFFFFF`), para conferir arquivo em fluxo
/// sem carregá-lo inteiro — usado pelo leitor ZIP da restauração.
int crc32Update(int crc, List<int> bytes) => _crc32Update(crc, bytes);

int _crc32Update(int crc, List<int> bytes) {
  final t = _crcTables;
  var i = 0;
  final length = bytes.length;
  while (i + 8 <= length) {
    final x = crc ^
        (bytes[i] |
            (bytes[i + 1] << 8) |
            (bytes[i + 2] << 16) |
            (bytes[i + 3] << 24));
    final y = bytes[i + 4] |
        (bytes[i + 5] << 8) |
        (bytes[i + 6] << 16) |
        (bytes[i + 7] << 24);
    crc = t[7][x & 0xFF] ^
        t[6][(x >> 8) & 0xFF] ^
        t[5][(x >> 16) & 0xFF] ^
        t[4][(x >> 24) & 0xFF] ^
        t[3][y & 0xFF] ^
        t[2][(y >> 8) & 0xFF] ^
        t[1][(y >> 16) & 0xFF] ^
        t[0][(y >> 24) & 0xFF];
    i += 8;
  }
  while (i < length) {
    crc = t[0][(crc ^ bytes[i]) & 0xFF] ^ (crc >> 8);
    i++;
  }
  return crc & 0xFFFFFFFF;
}
