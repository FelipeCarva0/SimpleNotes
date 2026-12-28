import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Leitura do formato legado `ENVM1` (2026-12-28).
///
/// A cifragem de mídia foi revertida no mesmo dia em que entrou,
/// por peso: mídia nova entra em claro e só o texto é cifrado.
/// Este arquivo fica apenas para decifrar o que já foi cifrado —
/// mídia em disco de nota protegida e backup protegido formato 5
/// (manifesto e mídia) — sem perda. Nada aqui cifra.
///
/// Formato: cabeçalho de 28 bytes (magic 8 + prefixo de nonce 8 +
/// tamanho em claro int64 LE + tamanho do bloco int32 LE) e blocos
/// de até 1 MiB, cada um `len int32 LE || ciphertext || tag GCM
/// 16`. O nonce de cada bloco é `prefixo(8) || contador(4 BE)`.
/// A decifragem é em fluxo, bloco a bloco: o arquivo inteiro
/// nunca entra na memória.
class MediaCrypto {
  static const int chunkBytes = 1024 * 1024;
  static const int headerBytes = 28;
  static const _tagBytes = 16;
  static const _magic = <int>[
    0x45, 0x4e, 0x56, 0x4d, 0x31, 0x00, 0x00, 0x00, // ENVM1\0\0\0
  ];

  static final _aes = AesGcm.with256bits();

  /// True se [file] começa com o cabeçalho ENVM1.
  static Future<bool> isEncryptedFile(File file) async {
    try {
      final raf = await file.open();
      try {
        final head = await raf.read(8);
        if (head.length < 8) return false;
        for (var i = 0; i < 8; i++) {
          if (head[i] != _magic[i]) return false;
        }
        return true;
      } finally {
        await raf.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// Tamanho em claro declarado no cabeçalho, ou null se não é
  /// arquivo cifrado neste formato.
  static Future<int?> plaintextSize(File file) async {
    try {
      final raf = await file.open();
      try {
        final head = await raf.read(headerBytes);
        if (head.length < headerBytes) return null;
        for (var i = 0; i < 8; i++) {
          if (head[i] != _magic[i]) return null;
        }
        final data = ByteData.sublistView(Uint8List.fromList(head));
        return data.getInt64(16, Endian.little);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return null;
    }
  }

  static Uint8List _nonce(List<int> prefix, int counter) {
    final nonce = Uint8List(12);
    nonce.setRange(0, 8, prefix);
    ByteData.sublistView(nonce).setUint32(8, counter, Endian.big);
    return nonce;
  }

  /// Decifra [source] (ENVM1) para [destination] em fluxo,
  /// conferindo a tag de cada bloco e o tamanho final. Chave
  /// errada/corrupção lança [FormatException] nomeada.
  static Future<int> decryptFile(
    File source,
    File destination,
    List<int> key, {
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final raf = await source.open();
    final sink = destination.openWrite();
    try {
      final head = await raf.read(headerBytes);
      if (head.length < headerBytes) {
        throw const FormatException('Arquivo cifrado inválido.');
      }
      for (var i = 0; i < 8; i++) {
        if (head[i] != _magic[i]) {
          throw const FormatException('Arquivo cifrado inválido.');
        }
      }
      final prefix = head.sublist(8, 16);
      final data = ByteData.sublistView(Uint8List.fromList(head));
      final total = data.getInt64(16, Endian.little);
      final storedChunk = data.getInt32(24, Endian.little);
      if (total < 0 || storedChunk <= 0 || storedChunk > 64 * 1024 * 1024) {
        throw const FormatException('Arquivo cifrado inválido.');
      }
      var counter = 0;
      var done = 0;
      while (done < total || (total == 0 && counter == 0)) {
        if (isCancelled?.call() ?? false) {
          throw const MediaCryptoCancelled();
        }
        final lenBytes = await raf.read(4);
        if (lenBytes.length < 4) {
          throw const FormatException(
            'Arquivo cifrado truncado ou corrompido.',
          );
        }
        final len = ByteData.sublistView(
          Uint8List.fromList(lenBytes),
        ).getInt32(0, Endian.little);
        if (len < 0 || len > storedChunk) {
          throw const FormatException(
            'Arquivo cifrado truncado ou corrompido.',
          );
        }
        final cipher = await raf.read(len);
        final tag = await raf.read(_tagBytes);
        if (cipher.length < len || tag.length < _tagBytes) {
          throw const FormatException(
            'Arquivo cifrado truncado ou corrompido.',
          );
        }
        final List<int> plain;
        try {
          plain = await _aes.decrypt(
            SecretBox(cipher, nonce: _nonce(prefix, counter), mac: Mac(tag)),
            secretKey: SecretKey(key),
          );
        } catch (_) {
          throw const FormatException(
            'Não foi possível decifrar o arquivo: senha incorreta '
            'ou arquivo corrompido.',
          );
        }
        counter++;
        sink.add(plain);
        done += plain.length;
        onProgress?.call(done, total);
        if (counter % 16 == 0) await sink.flush();
        if (total == 0) break;
      }
      if (done != total) {
        throw const FormatException(
          'Arquivo cifrado truncado ou corrompido.',
        );
      }
      await sink.flush();
      return total;
    } finally {
      try {
        await sink.close();
      } catch (_) {}
      await raf.close();
    }
  }

  /// Decifra [file] (ENVM1) no próprio arquivo, truncando no
  /// tamanho em claro. Só para temporário descartável de
  /// restauração: interromper corrompe o temporário, nunca o
  /// ZIP de origem, e não exige o dobro do espaço de um
  /// arquivo gigante. Mídia guardada na nota usa
  /// [decryptFile] com troca atômica.
  static Future<int> decryptFileInPlace(
    File file,
    List<int> key, {
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final raf = await file.open(mode: FileMode.append);
    try {
      await raf.setPosition(0);
      final head = await raf.read(headerBytes);
      if (head.length < headerBytes) {
        throw const FormatException('Arquivo cifrado inválido.');
      }
      for (var i = 0; i < 8; i++) {
        if (head[i] != _magic[i]) {
          throw const FormatException('Arquivo cifrado inválido.');
        }
      }
      final prefix = head.sublist(8, 16);
      final data = ByteData.sublistView(Uint8List.fromList(head));
      final total = data.getInt64(16, Endian.little);
      final storedChunk = data.getInt32(24, Endian.little);
      if (total < 0 || storedChunk <= 0 || storedChunk > 64 * 1024 * 1024) {
        throw const FormatException('Arquivo cifrado inválido.');
      }
      var readPos = headerBytes;
      var writePos = 0;
      var counter = 0;
      var done = 0;
      while (done < total || (total == 0 && counter == 0)) {
        if (isCancelled?.call() ?? false) {
          throw const MediaCryptoCancelled();
        }
        await raf.setPosition(readPos);
        final lenBytes = await raf.read(4);
        if (lenBytes.length < 4) {
          throw const FormatException(
            'Arquivo cifrado truncado ou corrompido.',
          );
        }
        final len = ByteData.sublistView(
          Uint8List.fromList(lenBytes),
        ).getInt32(0, Endian.little);
        if (len < 0 || len > storedChunk) {
          throw const FormatException(
            'Arquivo cifrado truncado ou corrompido.',
          );
        }
        final cipher = await raf.read(len);
        final tag = await raf.read(_tagBytes);
        if (cipher.length < len || tag.length < _tagBytes) {
          throw const FormatException(
            'Arquivo cifrado truncado ou corrompido.',
          );
        }
        readPos += 4 + len + _tagBytes;
        final List<int> plain;
        try {
          plain = await _aes.decrypt(
            SecretBox(cipher, nonce: _nonce(prefix, counter), mac: Mac(tag)),
            secretKey: SecretKey(key),
          );
        } catch (_) {
          throw const FormatException(
            'Não foi possível decifrar o arquivo: senha incorreta '
            'ou arquivo corrompido.',
          );
        }
        counter++;
        // O claro nunca alcança a leitura: cabeçalho e tags por
        // bloco garantem writePos + plain.length < readPos.
        await raf.setPosition(writePos);
        await raf.writeFrom(plain);
        writePos += plain.length;
        done += plain.length;
        onProgress?.call(done, total);
        if (total == 0) break;
      }
      if (done != total) {
        throw const FormatException(
          'Arquivo cifrado truncado ou corrompido.',
        );
      }
      await raf.truncate(total);
      await raf.flush();
      return total;
    } finally {
      await raf.close();
    }
  }

  /// Decifra bytes em memória no formato legado (manifesto do
  /// backup protegido formato 5, que já vive em memória).
  static Future<Uint8List> decryptBytes(List<int> cipher, List<int> key) async {
    if (cipher.length < headerBytes) {
      throw const FormatException('Arquivo cifrado inválido.');
    }
    for (var i = 0; i < 8; i++) {
      if (cipher[i] != _magic[i]) {
        throw const FormatException('Arquivo cifrado inválido.');
      }
    }
    final prefix = cipher.sublist(8, 16);
    final data = ByteData.sublistView(
      Uint8List.fromList(cipher.sublist(0, headerBytes)),
    );
    final total = data.getInt64(16, Endian.little);
    final storedChunk = data.getInt32(24, Endian.little);
    if (total < 0 || storedChunk <= 0 || storedChunk > 64 * 1024 * 1024) {
      throw const FormatException('Arquivo cifrado inválido.');
    }
    final out = BytesBuilder(copy: false);
    var offset = headerBytes;
    var counter = 0;
    var done = 0;
    while (done < total || (total == 0 && counter == 0)) {
      if (offset + 4 > cipher.length) {
        throw const FormatException('Arquivo cifrado truncado ou corrompido.');
      }
      final len = ByteData.sublistView(
        Uint8List.fromList(cipher.sublist(offset, offset + 4)),
      ).getInt32(0, Endian.little);
      offset += 4;
      if (len < 0 || len > storedChunk || offset + len + _tagBytes > cipher.length) {
        throw const FormatException('Arquivo cifrado truncado ou corrompido.');
      }
      final List<int> plain;
      try {
        plain = await _aes.decrypt(
          SecretBox(
            cipher.sublist(offset, offset + len),
            nonce: _nonce(prefix, counter),
            mac: Mac(cipher.sublist(offset + len, offset + len + _tagBytes)),
          ),
          secretKey: SecretKey(key),
        );
      } catch (_) {
        throw const FormatException(
          'Não foi possível decifrar o arquivo: senha incorreta '
          'ou arquivo corrompido.',
        );
      }
      counter++;
      offset += len + _tagBytes;
      out.add(plain);
      done += plain.length;
      if (total == 0) break;
    }
    if (done != total) {
      throw const FormatException('Arquivo cifrado truncado ou corrompido.');
    }
    return out.toBytes();
  }
  /// Varre [paths] procurando o cabeçalho ENVM1 fora da thread
  /// principal: abrir milhares de arquivos um a um com `await` na
  /// isolate principal (como a decifragem do legado fazia antes
  /// de cada backup/desbloqueio) disputava a interface.
  /// Devolve, na mesma ordem, quais estão cifrados.
  static Future<List<bool>> scanEncryptedInBackground(
    List<String> paths,
  ) async {
    if (paths.isEmpty) return const [];
    return Isolate.run(() {
      return [
        for (final path in paths) _isEncryptedFileSync(File(path)),
      ];
    });
  }

  static bool _isEncryptedFileSync(File file) {
    RandomAccessFile? raf;
    try {
      raf = file.openSync();
      final head = raf.readSync(8);
      if (head.length < 8) return false;
      for (var i = 0; i < 8; i++) {
        if (head[i] != _magic[i]) return false;
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        raf?.closeSync();
      } catch (_) {}
    }
  }

  /// Decifra vários arquivos ENVM1 numa isolate separada.
  ///
  /// O AES-256-GCM do pacote `cryptography` roda em Dart puro:
  /// decifrar na isolate principal (legado no desbloqueio/backup,
  /// mídia do formato 5, cache de exibição) ocupava a thread da
  /// interface bloco a bloco e o Android mostrava "não está
  /// respondendo" numa nota média protegida (2026-12-28). Aqui a
  /// thread principal só recebe progresso limitado e o resultado
  /// por arquivo; diálogo, pílula e toque em Cancelar respondem
  /// durante toda a decifragem.
  ///
  /// Cada job é `(source, destination, inPlace)`: sem [inPlace],
  /// decifra [source] para [destination] (troca atômica é de quem
  /// chama); com [inPlace], decifra no próprio [source] (só
  /// temporário descartável de restauração). Devolve, na mesma
  /// ordem, o erro de cada arquivo (`null` = decifrado): um
  /// arquivo ilegível não impede os outros. Cancelar mata a
  /// isolate e lança [MediaCryptoCancelled] — parcial de job
  /// `inPlace` é temporário descartável e parcial de cópia fica
  /// no destino temporário para quem chama apagar.
  static Future<List<String?>> decryptFilesInBackground({
    required List<({String source, String destination, bool inPlace})>
    jobs,
    required List<int> key,
    void Function(int filesDone, int filesTotal)? onFileProgress,
    bool Function()? isCancelled,
  }) async {
    if (jobs.isEmpty) return const [];
    final messagePort = ReceivePort();
    final errors = ReceivePort();
    final exit = ReceivePort();
    final results = List<String?>.filled(jobs.length, null);
    var filesDone = 0;
    final completer = Completer<List<String?>>();
    Isolate? isolate;
    Timer? cancelTimer;

    void finish() {
      cancelTimer?.cancel();
      messagePort.close();
      errors.close();
      exit.close();
    }

    messagePort.listen((message) {
      if (message is! Map) return;
      switch (message['type']) {
        case 'fileDone':
          final index = message['index'] as int;
          results[index] = message['error'] as String?;
          filesDone++;
          onFileProgress?.call(filesDone, jobs.length);
        case 'done':
          if (!completer.isCompleted) completer.complete(results);
      }
    });
    errors.listen((error) {
      if (!completer.isCompleted) {
        completer.completeError(
          FormatException('Falha ao decifrar mídia antiga: $error'),
        );
      }
    });
    exit.listen((_) {
      if (!completer.isCompleted) {
        completer.completeError(
          const FormatException(
            'A decifragem da mídia antiga foi interrompida.',
          ),
        );
      }
    });
    if (isCancelled != null) {
      cancelTimer = Timer.periodic(const Duration(milliseconds: 200), (
        _,
      ) {
        if (isCancelled() && !completer.isCompleted) {
          isolate?.kill(priority: Isolate.immediate);
          completer.completeError(const MediaCryptoCancelled());
        }
      });
    }
    try {
      isolate = await Isolate.spawn(
        _decryptFilesWorker,
        {
          'sendPort': messagePort.sendPort,
          'key': key,
          'jobs': [
            for (final job in jobs)
              {
                'source': job.source,
                'destination': job.destination,
                'inPlace': job.inPlace,
              },
          ],
        },
        onError: errors.sendPort,
        onExit: exit.sendPort,
      );
      return await completer.future;
    } finally {
      finish();
    }
  }

  /// [decryptBytes] fora da thread principal (manifesto do
  /// formato 5 pode ter MBs numa nota média).
  static Future<Uint8List> decryptBytesInBackground(
    List<int> cipher,
    List<int> key,
  ) {
    return Isolate.run(() => decryptBytes(cipher, key));
  }
}

/// Worker de [MediaCrypto.decryptFilesInBackground]: decifra um
/// arquivo por vez em fluxo e avisa cada conclusão. Erro num
/// arquivo viaja como texto e não para os demais.
Future<void> _decryptFilesWorker(Map<String, Object> args) async {
  final sendPort = args['sendPort']! as SendPort;
  final key = (args['key']! as List).cast<int>();
  final jobs = (args['jobs']! as List).cast<Map<dynamic, dynamic>>();
  for (var i = 0; i < jobs.length; i++) {
    final job = jobs[i];
    String? error;
    try {
      if (job['inPlace'] == true) {
        await MediaCrypto.decryptFileInPlace(
          File(job['source'] as String),
          key,
        );
      } else {
        await MediaCrypto.decryptFile(
          File(job['source'] as String),
          File(job['destination'] as String),
          key,
        );
      }
    } catch (e) {
      error = e.toString();
    }
    sendPort.send({'type': 'fileDone', 'index': i, 'error': error});
  }
  sendPort.send({'type': 'done'});
}

class MediaCryptoCancelled implements Exception {
  const MediaCryptoCancelled();
}
