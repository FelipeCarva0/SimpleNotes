import 'dart:io';
import 'package:flutter/services.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../security/media_crypto.dart';

/// Resultado de salvar um arquivo no armazenamento local.
class StoredMedia {
  /// Caminho RELATIVO ao diretório base (é isto que vai para o banco).
  final String relativePath;
  final int sizeBytes;
  final String? mimeType;

  const StoredMedia({
    required this.relativePath,
    required this.sizeBytes,
    required this.mimeType,
  });
}

/// Cópia cancelada pelo usuário no meio (arquivo gigante). Quem
/// chama desfaz o parcial e trata como cancelamento, não erro.
class MediaCopyCancelled implements Exception {
  const MediaCopyCancelled();
}

/// RF07 — guarda os arquivos binários no filesystem do dispositivo.
/// O banco guarda apenas o caminho relativo + metadados (RNF03).
class MediaStorage {
  static const _storageChannel = MethodChannel('simple_notes/storage');

  final Future<Directory> Function() _baseDirProvider;
  final _uuid = const Uuid();

  /// Diretório base resolvido uma vez: antes cada `resolve()` (um
  /// por anexo, milhares numa nota grande) fazia uma chamada de
  /// canal de plataforma, pesando na thread principal.
  Future<Directory>? _baseDirFuture;

  Future<Directory> _baseDir() => _baseDirFuture ??= _baseDirProvider();

  static const _rootFolder = 'media';

  /// Chave de mídia legada (DEK) da nota desbloqueada na sessão,
  /// ou null se bloqueada/sem DEK. Registrado pelo repositório.
  /// Só serve para decifrar mídia cifrada pela versão revertida
  /// de 2026-12-28; mídia nova entra em claro, protegida ou não.
  Future<List<int>?> Function(String conversationId)? mediaKeyProvider;

  String? _conversationIdOf(String relativePath) {
    final parts = p.split(relativePath);
    if (parts.length >= 3 && parts.first == _rootFolder) return parts[1];
    return null;
  }

  Future<List<int>> _requireMediaKey(String conversationId) async {
    final key = await mediaKeyProvider?.call(conversationId);
    if (key == null) {
      throw StateError(
        'Nota protegida, mas a sessão não está desbloqueada. '
        'Desbloqueie antes de abrir a mídia.',
      );
    }
    return key;
  }

  /// Arquivo guardado como está no disco. Backup e a decifragem
  /// do legado usam este; exibição usa [resolve].
  Future<File> resolveStored(String relativePath) async =>
      File(await _absolute(relativePath));

  /// Apaga o cache decifrado legado (da nota, ou de todas).
  /// Chamado ao bloquear e ao reabrir o app.
  Future<void> clearDecryptedCache([String? conversationId]) async {
    try {
      final base = await _baseDir();
      final dir = Directory(
        conversationId == null
            ? p.join(base.path, 'decrypted_cache')
            : p.join(base.path, 'decrypted_cache', conversationId),
      );
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {
      // Best-effort: cache é recriável e a varredura de
      // inicialização também o apaga.
    }
  }

  /// Uso normal do app: base = diretório de documentos.
  MediaStorage() : _baseDirProvider = getApplicationDocumentsDirectory;

  /// Uso em testes: base injetada (ex.: diretório temporário).
  MediaStorage.withBaseDir(Future<Directory> Function() baseDirProvider)
    : _baseDirProvider = baseDirProvider;

  /// Bytes livres no volume dos dados do app, ou `null` se a
  /// plataforma não responder (testes, canal ausente). Quem chama
  /// trata `null` como "não sei" e segue sem bloquear a operação.
  Future<int?> availableBytes() async {
    try {
      return await _storageChannel.invokeMethod<int>('getAvailableBytes');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Copia [source] para `media/<conversationId>/<uuid>.<ext>`.
  /// O arquivo original NÃO é alterado nem movido.
  /// Confere o tamanho final: cópia truncada (disco cheio no meio,
  /// origem removida) é apagada e vira erro, nunca mídia quebrada
  /// gravada como se estivesse íntegra.
  Future<StoredMedia> saveFile(
    File source,
    String conversationId, {
    void Function(int done, int total)? onCopyProgress,
    bool Function()? isCancelled,
  }) async {
    if (!await source.exists()) {
      throw FileSystemException('Arquivo de origem não existe', source.path);
    }
    final sourceSize = await source.length();

    final ext = p.extension(source.path); // inclui o ponto, ex.: ".jpg"
    final relative = p.join(_rootFolder, conversationId, '${_uuid.v4()}$ext');
    final destination = File(await _absolute(relative));

    await destination.parent.create(recursive: true);

    try {
      await copyStreaming(
        source,
        destination,
        sourceSize,
        onCopyProgress,
        isCancelled: isCancelled,
      );
      final size = await destination.length();
      if (size != sourceSize) {
        throw FileSystemException(
          'Cópia incompleta: $size de $sourceSize bytes',
          source.path,
        );
      }
      final mime = lookupMimeType(source.path);
      return StoredMedia(
        relativePath: relative,
        sizeBytes: size,
        mimeType: mime,
      );
    } catch (_) {
      // Evita deixar arquivo parcial/órfão se a cópia falhar no meio.
      if (await destination.exists()) await destination.delete();
      rethrow;
    }
  }

  /// Move [source] para `media/<conversationId>/<uuid>.<ext>`.
  ///
  /// Para arquivos temporários que já são cópia do próprio app
  /// (share recebido, "Abrir com", mídia extraída de backup): mover
  /// evita a segunda cópia de um arquivo de vários GB e o dobro de
  /// espaço. Tenta `rename` (instantâneo no mesmo volume); se o
  /// volume for outro, copia em streaming, confere o tamanho e só
  /// então apaga a origem. Em falha, o destino parcial é apagado e
  /// a origem é preservada sempre que ainda existir.
  Future<StoredMedia> moveFile(
    File source,
    String conversationId, {
    void Function(int done, int total)? onCopyProgress,
    bool Function()? isCancelled,
  }) async {
    if (!await source.exists()) {
      throw FileSystemException('Arquivo de origem não existe', source.path);
    }
    final sourceSize = await source.length();

    final ext = p.extension(source.path);
    final relative = p.join(_rootFolder, conversationId, '${_uuid.v4()}$ext');
    final destination = File(await _absolute(relative));

    await destination.parent.create(recursive: true);

    try {
      try {
        await source.rename(destination.path);
      } on FileSystemException {
        // Outro volume (EXDEV) ou rename recusado: cópia + apagar.
        // Cópia de arquivo gigante sem espaço falha ANTES, com
        // mensagem clara, sem parcial fingindo sucesso.
        final free = await availableBytes();
        if (free != null && free < sourceSize) {
          throw FileSystemException(
            'Espaço insuficiente no aparelho para mover o arquivo: '
            'são necessários ${(sourceSize / (1024 * 1024)).toStringAsFixed(0)} MB '
            'e há ${(free / (1024 * 1024)).toStringAsFixed(0)} MB livres.',
            source.path,
          );
        }
        await copyStreaming(
          source,
          destination,
          sourceSize,
          onCopyProgress,
          isCancelled: isCancelled,
        );
        final copied = await destination.length();
        if (copied != sourceSize) {
          throw FileSystemException(
            'Cópia incompleta: $copied de $sourceSize bytes',
            source.path,
          );
        }
        await source.delete();
      }
      final size = await destination.length();
      if (size != sourceSize) {
        throw FileSystemException(
          'Arquivo movido incompleto: $size de $sourceSize bytes',
          source.path,
        );
      }
      return StoredMedia(
        relativePath: relative,
        sizeBytes: size,
        mimeType: lookupMimeType(source.path),
      );
    } catch (_) {
      if (await destination.exists()) await destination.delete();
      rethrow;
    }
  }

  /// Sobrescreve o conteúdo de um arquivo já armazenado, de forma atômica:
  /// escreve num temporário na MESMA pasta e faz `rename` sobre o original.
  /// Caminho e extensão não mudam. Devolve o novo tamanho em bytes.
  Future<int> overwrite(String relativePath, List<int> bytes) async {
    final target = File(await _absolute(relativePath));
    if (!await target.exists()) {
      throw FileSystemException('Arquivo de destino não existe', target.path);
    }

    final tmp = File('${target.path}.${_uuid.v4()}.tmp');
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
      await _deleteDecryptedCopy(relativePath);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }

    await deleteThumbnail(relativePath);
    return bytes.length;
  }

  /// Substitui o arquivo armazenado pelo conteúdo de [source] (ex.:
  /// vídeo recortado gerado num temporário), sem carregar os bytes na
  /// memória. A troca é atômica: o temporário é movido para a MESMA
  /// pasta do destino e só então `rename` sobre o original — se algo
  /// falhar antes, o original fica intacto. [source] é consumido
  /// (movido/apagado). Caminho e extensão não mudam. Devolve o novo
  /// tamanho em bytes.
  Future<int> replaceWithFile(
    String relativePath,
    File source, {
    void Function(int done, int total)? onCopyProgress,
  }) async {
    final target = File(await _absolute(relativePath));
    if (!await target.exists()) {
      throw FileSystemException('Arquivo de destino não existe', target.path);
    }
    if (p.equals(source.path, target.path)) return target.length();
    final size = await source.length();

    final tmp = File('${target.path}.${_uuid.v4()}.tmp');
    try {
      try {
        await source.rename(tmp.path);
      } on FileSystemException {
        // Temporário em outro volume (ex.: cache): copia para a pasta
        // do destino conferindo o tamanho, e apaga a origem.
        await copyStreaming(source, tmp, size, onCopyProgress);
        if (await tmp.length() != size) {
          throw FileSystemException(
            'Cópia incompleta ao substituir o arquivo',
            source.path,
          );
        }
        await source.delete();
      }
      await tmp.rename(target.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }

    await _deleteDecryptedCopy(relativePath);
    await deleteThumbnail(relativePath);
    return size;
  }

  /// Cópia em streaming com progresso por bytes e backpressure.
  ///
  /// Substitui `File.copy` nos caminhos de arquivo grande: a cópia
  /// nativa do dart:io ocupa uma thread do pool de IO sem reportar
  /// nada (arquivo único de vários GB = spinner sem sinal, e outras
  /// operações de IO da interface esperando atrás dela). Aqui os
  /// chunks chegam do pool de IO, são gravados com `flush` a cada
  /// ~1 MB (backpressure: nunca acumula o arquivo na memória, de
  /// qualquer tamanho) e o progresso é reportado no máximo a cada
  /// 250 ms. Quem chama confere o tamanho final e apaga o parcial
  /// em falha, como antes.
  static Future<void> copyStreaming(
    File source,
    File destination,
    int totalBytes,
    void Function(int done, int total)? onProgress, {
    bool Function()? isCancelled,
  }) async {
    final sink = destination.openWrite();
    var copied = 0;
    var pending = 0;
    var lastEvent = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      await for (final chunk in source.openRead()) {
        if (isCancelled?.call() ?? false) {
          throw const MediaCopyCancelled();
        }
        sink.add(chunk);
        copied += chunk.length;
        pending += chunk.length;
        if (pending >= 1024 * 1024) {
          pending = 0;
          await sink.flush();
          final now = DateTime.now();
          if (onProgress != null &&
              now.difference(lastEvent) >=
                  const Duration(milliseconds: 250)) {
            lastEvent = now;
            onProgress(copied, totalBytes);
          }
        }
      }
      await sink.flush();
    } finally {
      // Erro de fechamento não mascara o erro real da cópia; quem
      // chama confere o tamanho final de qualquer forma.
      try {
        await sink.close();
      } catch (_) {}
    }
    onProgress?.call(copied, totalBytes);
  }

  /// Converte caminho relativo (do banco) em [File] utilizável
  /// para exibição/edição/compartilhar. Mídia em claro devolve o
  /// próprio arquivo. Mídia legada ainda cifrada (versão
  /// revertida de 2026-12-28, antes da decifragem no
  /// desbloqueio) é decifrada em fluxo para cache temporário
  /// (`decrypted_cache/<nota>/`), apagado ao bloquear. Nota
  /// bloqueada: erro nomeado, nunca o arquivo cifrado fingindo
  /// mídia.
  Future<File> resolve(String relativePath) async {
    final stored = File(await _absolute(relativePath));
    if (!await MediaCrypto.isEncryptedFile(stored)) return stored;
    final convId = _conversationIdOf(relativePath);
    if (convId == null) return stored;
    final key = await _requireMediaKey(convId);
    final base = await _baseDir();
    final cacheFile = File(
      p.join(
        base.path,
        'decrypted_cache',
        convId,
        p.basename(relativePath),
      ),
    );
    final plainSize = await MediaCrypto.plaintextSize(stored);
    if (plainSize != null && await cacheFile.exists()) {
      final cacheStat = await cacheFile.stat();
      final storedStat = await stored.stat();
      if (cacheStat.size == plainSize &&
          !cacheStat.modified.isBefore(storedStat.modified)) {
        return cacheFile;
      }
    }
    await cacheFile.parent.create(recursive: true);
    final tmp = File('${cacheFile.path}.${_uuid.v4()}.tmp');
    try {
      final errors = await MediaCrypto.decryptFilesInBackground(
        jobs: [
          (source: stored.path, destination: tmp.path, inPlace: false),
        ],
        key: key,
      );
      if (errors.first != null) {
        throw FormatException(errors.first!);
      }
      await tmp.rename(cacheFile.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
    return cacheFile;
  }

  Future<void> _deleteDecryptedCopy(String relativePath) async {
    final convId = _conversationIdOf(relativePath);
    if (convId == null) return;
    try {
      final base = await _baseDir();
      final cacheFile = File(
        p.join(
          base.path,
          'decrypted_cache',
          convId,
          p.basename(relativePath),
        ),
      );
      if (await cacheFile.exists()) await cacheFile.delete();
    } catch (_) {}
  }

  /// Existe fisicamente? (usado pelo bubble para o estado "arquivo ausente")
  Future<bool> exists(String relativePath) async {
    return (await resolveStored(relativePath)).exists();
  }

  /// Apaga um arquivo. Não falha se ele já não existir.
  Future<void> delete(String relativePath) async {
    final file = await resolveStored(relativePath);
    if (await file.exists()) await file.delete();
    await _deleteDecryptedCopy(relativePath);
    await deleteThumbnail(relativePath);
  }

  /// Apaga a pasta inteira de mídia de uma Nota (usado ao excluí-la).
  Future<void> deleteConversationFolder(String conversationId) async {
    final dir = Directory(await _absolute(p.join(_rootFolder, conversationId)));
    if (await dir.exists()) {
      await for (final entity in dir.list()) {
        if (entity is File) {
          await deleteThumbnail(
            p.join(_rootFolder, conversationId, p.basename(entity.path)),
          );
        }
      }
      await dir.delete(recursive: true);
    }
    await clearDecryptedCache(conversationId);
  }

  Future<String> _absolute(String relativePath) async {
    final base = await _baseDir();
    final resolved = p.normalize(p.join(base.path, relativePath));
    // O caminho vem do banco: um valor adulterado com `../` não pode
    // fazer delete/overwrite atingirem arquivos fora da base.
    if (!p.isWithin(base.path, resolved)) {
      throw FileSystemException('Caminho de mídia inválido', relativePath);
    }
    return resolved;
  }

  /// Pasta de cache de thumbnails de vídeo (recriável, pode ser
  /// apagada). Miniatura é mídia em claro, como o arquivo.
  Future<File> thumbnailFileFor(String relativePath) async {
    final base = await _baseDir();
    final name = p.basenameWithoutExtension(relativePath);
    final dir = Directory(p.join(base.path, 'media_thumbs'));
    if (!await dir.exists()) await dir.create(recursive: true);
    return File(p.join(dir.path, '$name.jpg'));
  }

  /// Apaga o thumbnail de um arquivo (se existir), inclusive o
  /// legado que morava no cache decifrado da nota.
  Future<void> deleteThumbnail(String relativePath) async {
    final f = await thumbnailFileFor(relativePath);
    if (await f.exists()) await f.delete();
    final convId = _conversationIdOf(relativePath);
    if (convId == null) return;
    try {
      final base = await _baseDir();
      final legacy = File(
        p.join(
          base.path,
          'decrypted_cache',
          convId,
          'thumbs',
          '${p.basenameWithoutExtension(relativePath)}.jpg',
        ),
      );
      if (await legacy.exists()) await legacy.delete();
    } catch (_) {}
  }
}
