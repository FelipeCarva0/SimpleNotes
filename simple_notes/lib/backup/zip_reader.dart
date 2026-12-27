import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'zip_writer.dart' show crc32Update;

/// Uma entrada do diretório central de um ZIP, sem o conteúdo.
class ZipEntryInfo {
  final int index;
  final String name;
  final bool isFile;
  final bool isSymbolicLink;

  /// Tamanho descomprimido declarado no diretório central.
  final int size;
  final int compressedSize;
  final int compressionMethod;
  final int crc32;
  final int flags;
  final int localHeaderOffset;

  /// Data/hora DOS da entrada como horário de parede local, ou
  /// `null` se ausente/inválida.
  final DateTime? modified;

  const ZipEntryInfo({
    required this.index,
    required this.name,
    required this.isFile,
    required this.isSymbolicLink,
    required this.size,
    required this.compressedSize,
    required this.compressionMethod,
    required this.crc32,
    required this.flags,
    required this.localHeaderOffset,
    required this.modified,
  });

  bool get isEncrypted => flags & 0x1 != 0;
}

/// Leitor/extrator ZIP em streaming, memória constante.
///
/// Existe pelo mesmo motivo do escritor ZIP do backup: a restauração
/// não pode depender de o `writeContent` do `archive` 4.1.0 (versão
/// fixada) segurar ou não a entrada inteira em memória — um backup
/// com um arquivo de vários GB dentro da nota tem que restaurar sem
/// estourar a RAM. Aqui a estrutura vem do diretório central (lido
/// em blocos, só metadados) e cada entrada é extraída em fluxo,
/// com três garantias que o caminho anterior não tinha:
///
/// - progresso por bytes durante a entrada (arquivo gigante não
///   parece travado na contagem de arquivos);
/// - teto de saída conferido DURANTE a extração: entrada que mente
///   no tamanho declarado (zip-bomb) é abortada ao passar do
///   declarado ou do espaço permitido, sem encher o disco antes
///   da conferência;
/// - CRC32 e tamanho real conferidos ao fim; parcial de qualquer
///   falha é apagado aqui mesmo.
///
/// Métodos suportados: `store` (0, o que o backup do app grava) e
/// `deflate` (8, o de qualquer compactador comum), via
/// `ZLibDecoder(raw: true)` do dart:io em fluxo. Outro método
/// (bzip2, lzma...) ou ZIP com senha vira erro claro nomeando o
/// arquivo, nunca morte silenciosa nem extração pela metade.
/// Zip64 (tamanhos/offsets/quantidade) é lido normalmente.
class StreamingZipReader {
  final File file;
  final List<ZipEntryInfo> entries;

  const StreamingZipReader._(this.file, this.entries);

  static Future<StreamingZipReader> open(File file) async {
    final raf = await file.open();
    try {
      final fileSize = await raf.length();
      if (fileSize < 22) {
        throw const FormatException('O arquivo não é um ZIP válido.');
      }
      final entries = _readCentralDirectory(raf, fileSize);
      return StreamingZipReader._(file, entries);
    } finally {
      await raf.close();
    }
  }

  /// Extrai [entry] para [dest] em fluxo. Devolve os bytes escritos
  /// (== tamanho declarado, senão é erro). [maxOutputBytes] é o
  /// quanto esta entrada ainda pode escrever (espaço permitido
  /// menos o já extraído): passar dele aborta no meio.
  /// [onBytes] recebe o acumulado desta entrada a cada ~1 MB.
  Future<int> extractTo(
    ZipEntryInfo entry,
    File dest, {
    required int maxOutputBytes,
    void Function(int writtenBytes)? onBytes,
  }) async {
    if (!entry.isFile || entry.isSymbolicLink) {
      throw FormatException('Entrada ZIP inesperada: ${entry.name}');
    }
    if (entry.isEncrypted) {
      throw FormatException(
        'Este ZIP está protegido por senha e não pode ser '
        'importado (arquivo "${entry.name}").',
      );
    }
    if (entry.compressionMethod != 0 && entry.compressionMethod != 8) {
      throw FormatException(
        'Método de compressão não suportado (código '
        '${entry.compressionMethod}) no arquivo "${entry.name}". '
        'Recompacte o ZIP com o método padrão (deflate) e tente '
        'de novo.',
      );
    }
    if (entry.size > maxOutputBytes) {
      throw FileSystemException(
        'Espaço insuficiente para extrair "${entry.name}".',
        dest.path,
      );
    }

    final fileSize = await file.length();
    final dataStart = await _dataStart(entry);
    final dataEnd = dataStart + entry.compressedSize;
    if (dataStart < 0 || dataEnd > fileSize) {
      throw FormatException(
        'Arquivo do ZIP truncado: "${entry.name}".',
      );
    }

    await dest.parent.create(recursive: true);
    final sink = dest.openWrite();
    var written = 0;
    var pending = 0;
    var lastReported = 0;
    var crc = 0xFFFFFFFF;
    try {
      var stream = file.openRead(dataStart, dataEnd);
      if (entry.compressionMethod == 8) {
        stream = stream.transform(ZLibDecoder(raw: true));
      }
      await for (final chunk in stream) {
        written += chunk.length;
        // Conferência durante, não depois: zip-bomb que declara
        // pouco e entrega muito para aqui, não com o disco cheio.
        if (written > entry.size) {
          throw FormatException(
            'Arquivo do ZIP com tamanho divergente do declarado: '
            '"${entry.name}" (declarado ${entry.size} bytes).',
          );
        }
        if (written > maxOutputBytes) {
          throw FileSystemException(
            'Espaço insuficiente para extrair "${entry.name}".',
            dest.path,
          );
        }
        crc = crc32Update(crc, chunk);
        sink.add(chunk);
        pending += chunk.length;
        if (pending >= 1024 * 1024) {
          pending = 0;
          await sink.flush();
        }
        if (onBytes != null && written - lastReported >= 1024 * 1024) {
          lastReported = written;
          onBytes(written);
        }
      }
      await sink.flush();
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await dest.exists()) await dest.delete();
      } catch (_) {}
      rethrow;
    }
    await sink.close();

    if (written != entry.size) {
      await _deleteQuietly(dest);
      throw FormatException(
        'Arquivo do ZIP com tamanho divergente do declarado: '
        '"${entry.name}" ($written de ${entry.size} bytes).',
      );
    }
    // CRC zerado com conteúdo é escritor quebrado (o tamanho já foi
    // conferido); CRC presente divergente é corrupção de verdade.
    if ((entry.crc32 != 0 || entry.size == 0) &&
        (crc ^ 0xFFFFFFFF) != entry.crc32) {
      await _deleteQuietly(dest);
      throw FormatException(
        'Arquivo do ZIP corrompido (CRC não confere): '
        '"${entry.name}".',
      );
    }
    onBytes?.call(written);
    return written;
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Início dos dados da entrada: cabeçalho local (30 bytes fixos +
  /// nome + extra próprios dele, que podem diferir do central).
  Future<int> _dataStart(ZipEntryInfo entry) async {
    final raf = await file.open();
    try {
      await raf.setPosition(entry.localHeaderOffset);
      final header = await raf.read(30);
      if (header.length < 30 ||
          _u32(header, 0) != 0x04034b50) {
        throw FormatException(
          'Cabeçalho local inválido no ZIP: "${entry.name}".',
        );
      }
      final nameLength = _u16(header, 26);
      final extraLength = _u16(header, 28);
      return entry.localHeaderOffset + 30 + nameLength + extraLength;
    } finally {
      await raf.close();
    }
  }
}

int _u16(List<int> bytes, int offset) =>
    bytes[offset] | (bytes[offset + 1] << 8);

int _u32(List<int> bytes, int offset) =>
    bytes[offset] |
    (bytes[offset + 1] << 8) |
    (bytes[offset + 2] << 16) |
    (bytes[offset + 3] << 24);

int _u64(List<int> bytes, int offset) {
  var value = 0;
  for (var i = 7; i >= 0; i--) {
    value = (value << 8) | bytes[offset + i];
  }
  return value;
}

List<ZipEntryInfo> _readCentralDirectory(
  RandomAccessFile raf,
  int fileSize,
) {
  // EOCD: últimos 22 bytes + comentário de até 64 KB.
  final tailLength = fileSize < 22 + 65535 ? fileSize : 22 + 65535;
  raf.setPositionSync(fileSize - tailLength);
  final tail = raf.readSync(tailLength);
  var eocdAt = -1;
  for (var i = tail.length - 22; i >= 0; i--) {
    if (_u32(tail, i) == 0x06054b50 &&
        i + 22 + _u16(tail, i + 20) == tail.length) {
      eocdAt = i;
      break;
    }
  }
  if (eocdAt < 0) {
    throw const FormatException('O arquivo não é um ZIP válido.');
  }
  final eocdPos = fileSize - tailLength + eocdAt;
  final disk = _u16(tail, eocdAt + 4);
  final cdDisk = _u16(tail, eocdAt + 6);
  var entryCount = _u16(tail, eocdAt + 10);
  var cdSize = _u32(tail, eocdAt + 12);
  var cdOffset = _u32(tail, eocdAt + 16);
  var cdEnd = eocdPos;

  final needsZip64 =
      entryCount == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF;
  if (needsZip64) {
    // Localizador zip64: 20 bytes imediatamente antes do EOCD.
    if (eocdPos < 20) {
      throw const FormatException('O arquivo não é um ZIP válido.');
    }
    raf.setPositionSync(eocdPos - 20);
    final locator = raf.readSync(20);
    if (locator.length < 20 || _u32(locator, 0) != 0x07064b50) {
      throw const FormatException('O arquivo não é um ZIP válido.');
    }
    final recordPos = _u64(locator, 8);
    if (recordPos < 0 || recordPos + 56 > fileSize) {
      throw const FormatException('O arquivo não é um ZIP válido.');
    }
    raf.setPositionSync(recordPos);
    final record = raf.readSync(56);
    if (record.length < 56 || _u32(record, 0) != 0x06064b50) {
      throw const FormatException('O arquivo não é um ZIP válido.');
    }
    entryCount = _u64(record, 32);
    cdSize = _u64(record, 40);
    cdOffset = _u64(record, 48);
    cdEnd = recordPos;
  }
  if (disk != 0 || cdDisk != 0) {
    throw const FormatException(
      'ZIP dividido em vários discos não é suportado.',
    );
  }
  if (entryCount < 0 || cdSize < 0 || cdOffset < 0) {
    throw const FormatException('O arquivo não é um ZIP válido.');
  }
  // Prefixo autoextraível desloca todos os offsets pelo mesmo tanto.
  final shift = cdEnd - (cdOffset + cdSize);
  if (shift < 0) {
    throw const FormatException('O arquivo não é um ZIP válido.');
  }
  cdOffset += shift;

  final entries = <ZipEntryInfo>[];
  raf.setPositionSync(cdOffset);
  for (var index = 0; index < entryCount; index++) {
    final header = raf.readSync(46);
    if (header.length < 46 || _u32(header, 0) != 0x02014b50) {
      throw const FormatException(
        'Diretório central do ZIP inválido ou truncado.',
      );
    }
    final flags = _u16(header, 8);
    final method = _u16(header, 10);
    final dosTime = _u16(header, 12);
    final dosDate = _u16(header, 14);
    final crc = _u32(header, 16);
    var compressedSize = _u32(header, 20);
    var size = _u32(header, 24);
    final nameLength = _u16(header, 28);
    final extraLength = _u16(header, 30);
    final commentLength = _u16(header, 32);
    final diskStart = _u16(header, 34);
    final externalAttrs = _u32(header, 38);
    var localOffset = _u32(header, 42);

    final nameBytes = raf.readSync(nameLength);
    final extra = raf.readSync(extraLength);
    if (commentLength > 0) raf.readSync(commentLength);
    if (nameBytes.length < nameLength || extra.length < extraLength) {
      throw const FormatException(
        'Diretório central do ZIP inválido ou truncado.',
      );
    }
    if (diskStart != 0 && diskStart != 0xFFFF) {
      throw const FormatException(
        'ZIP dividido em vários discos não é suportado.',
      );
    }

    // Zip64: valores reais no extra 0x0001, na ordem tamanho,
    // tamanho comprimido, offset local, disco — só os campos que
    // vieram saturados no cabeçalho clássico.
    var extraAt = 0;
    while (extraAt + 4 <= extra.length) {
      final id = _u16(extra, extraAt);
      final length = _u16(extra, extraAt + 2);
      final dataAt = extraAt + 4;
      if (dataAt + length > extra.length) break;
      if (id == 0x0001) {
        var at = dataAt;
        if (size == 0xFFFFFFFF && at + 8 <= dataAt + length) {
          size = _u64(extra, at);
          at += 8;
        }
        if (compressedSize == 0xFFFFFFFF && at + 8 <= dataAt + length) {
          compressedSize = _u64(extra, at);
          at += 8;
        }
        if (localOffset == 0xFFFFFFFF && at + 8 <= dataAt + length) {
          localOffset = _u64(extra, at);
          at += 8;
        }
      }
      extraAt = dataAt + length;
    }

    final name = _decodeName(nameBytes, flags);
    final unixMode = externalAttrs >> 16;
    entries.add(
      ZipEntryInfo(
        index: index,
        name: name,
        isFile: !name.endsWith('/'),
        isSymbolicLink: unixMode & 0xF000 == 0xA000,
        size: size,
        compressedSize: compressedSize,
        compressionMethod: method,
        crc32: crc,
        flags: flags,
        localHeaderOffset: localOffset + shift,
        modified: _dosDateTime(dosDate, dosTime),
      ),
    );
  }
  return entries;
}

String _decodeName(Uint8List bytes, int flags) {
  if (flags & 0x800 != 0) return utf8.decode(bytes, allowMalformed: true);
  try {
    return utf8.decode(bytes);
  } on FormatException {
    // Sem flag UTF-8 o padrão é CP437; latin1 preserva os bytes
    // 1:1 e acerta a maioria dos nomes ocidentais. Nomes do backup
    // do app são ASCII e não passam por aqui.
    return latin1.decode(bytes);
  }
}

DateTime? _dosDateTime(int dosDate, int dosTime) {
  if (dosDate == 0) return null;
  final day = dosDate & 0x1F;
  final month = (dosDate >> 5) & 0x0F;
  final year = 1980 + (dosDate >> 9);
  final second = (dosTime & 0x1F) * 2;
  final minute = (dosTime >> 5) & 0x3F;
  final hour = (dosTime >> 11) & 0x1F;
  if (day < 1 ||
      day > 31 ||
      month < 1 ||
      month > 12 ||
      hour > 23 ||
      minute > 59 ||
      second > 60) {
    return null;
  }
  return DateTime(year, month, day, hour, minute, second);
}
