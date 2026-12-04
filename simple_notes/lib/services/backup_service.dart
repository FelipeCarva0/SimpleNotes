import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../backup/backup_manifest.dart';
import '../database/app_database.dart';
import '../repositories/conversation_repository.dart';
import '../security/app_lock_shield.dart';
import '../storage/media_storage.dart';

class BackupCancelled implements Exception {
  const BackupCancelled();
}

class BackupService {
  final AppDatabase db;
  final ConversationRepository repo;
  final MediaStorage storage;
  final AppLockShield shield;

  BackupService({
    required this.db,
    required this.repo,
    required this.storage,
    required this.shield,
  });

  static const _storageChannel = MethodChannel('simple_notes/storage');
  static const _shareTmp = 'share_tmp';
  static const _restoreTmp = 'restore_tmp';
  final _uuid = const Uuid();

  Future<int?> availableBytes() async {
    try {
      final value = await _storageChannel.invokeMethod<int>(
        'getAvailableBytes',
      );
      return value;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<void> _ensureExportSpace(int requiredBytes) async {
    final free = await availableBytes();
    if (free != null && free < requiredBytes) {
      throw Exception(
        'Espaço insuficiente. São necessários aproximadamente '
        '${requiredBytes ~/ (1024 * 1024)} MB.',
      );
    }
  }

  Future<void> _ensureRestoreSpace(int requiredBytes) async {
    final free = await availableBytes();
    if (free != null && free < requiredBytes) {
      throw Exception('Espaço insuficiente para restaurar o backup.');
    }
  }

  Future<ShareResult> exportConversation(
    String conversationId, {
    required void Function(int current, int total) onProgress,
    required bool Function() isCancelled,
  }) async {
    final conv = await repo.getConversationRowRaw(conversationId);
    if (conv == null) throw StateError('A conversa não existe mais.');
    if (conv.protegidoPorSenha && !repo.isUnlocked(conversationId)) {
      throw StateError('Desbloqueie a conversa antes de fazer o backup.');
    }

    final tags = await repo.getTagRowsRaw(conversationId);
    final messages = await repo.getMessageRowsRaw(conversationId);

    var mediaBytes = 0;
    final mediaEntries = <(MessageRow, String, File)>[];
    final missingFiles = <String>[];
    for (var i = 0; i < messages.length; i++) {
      final message = messages[i];
      onProgress(i + 1, messages.length);
      if (isCancelled()) throw const BackupCancelled();
      final rel = message.arquivoPath;
      if (rel == null) continue;
      final file = await storage.resolve(rel);
      if (!await file.exists()) {
        missingFiles.add(message.id);
        continue;
      }
      final zipName =
          '${message.id}${p.extension(file.path).isEmpty ? '' : p.extension(file.path)}';
      final size = await file.length();
      mediaBytes += size;
      mediaEntries.add((message, zipName, file));
    }

    await _ensureExportSpace(mediaBytes + 64 * 1024);

    final base = await getApplicationDocumentsDirectory();
    final sessionId = _uuid.v4();
    final sessionDir = Directory(p.join(base.path, _shareTmp, sessionId));
    await sessionDir.create(recursive: true);
    final zipFile = File(p.join(sessionDir.path, 'conversa.zip'));

    final manifestMessages = messages.map((row) {
      String? zipName;
      for (final entry in mediaEntries) {
        if (identical(entry.$1, row) || entry.$1.id == row.id) {
          zipName = entry.$2;
          break;
        }
      }
      return {
        'id': row.id,
        'conversationId': row.conversationId,
        'tagId': row.tagId,
        'position': row.position,
        'tipo': row.tipo.index,
        'conteudoTexto': row.conteudoTexto,
        'arquivoPath': row.arquivoPath,
        'arquivoZipName': zipName,
        'arquivoNomeOriginal': row.arquivoNomeOriginal,
        'arquivoNomeExibicao': row.arquivoNomeExibicao,
        'arquivoMimeType': row.arquivoMimeType,
        'arquivoTamanhoBytes': row.arquivoTamanhoBytes,
        'data': row.data.toIso8601String(),
        'dataEditadaManualmente': row.dataEditadaManualmente,
      };
    }).toList();

    final manifest = {
      'format': backupFormat,
      'formatVersion': backupFormatVersion,
      'appSchema': db.schemaVersion,
      'createdAt': DateTime.now().toIso8601String(),
      'conversation': {
        'id': conv.id,
        'titulo': conv.titulo,
        'criadoEm': conv.criadoEm.toIso8601String(),
        'atualizadoEm': conv.atualizadoEm.toIso8601String(),
        'protegidoPorSenha': conv.protegidoPorSenha,
        'senhaHash': conv.senhaHash,
        'salt': conv.salt,
        'rascunho': conv.rascunho,
      },
      'tags': tags
          .map(
            (row) => {
              'id': row.id,
              'conversationId': row.conversationId,
              'nome': row.nome,
              'cor': row.cor,
            },
          )
          .toList(),
      'messages': manifestMessages,
      'missingFiles': missingFiles,
    };

    try {
      final manifestFile = File(p.join(sessionDir.path, 'manifest.json'));
      await manifestFile.writeAsString(jsonEncode(manifest), flush: true);

      final encoder = ZipFileEncoder();
      encoder.create(zipFile.path, level: ZipFileEncoder.gzip);
      await encoder.addFile(manifestFile, 'manifest.json', ZipFileEncoder.gzip);
      for (var i = 0; i < mediaEntries.length; i++) {
        final entry = mediaEntries[i];
        onProgress(i + 1, mediaEntries.length);
        if (isCancelled()) throw const BackupCancelled();
        await encoder.addFile(
          entry.$3,
          'media/${entry.$2}',
          ZipFileEncoder.store,
        );
      }
      await encoder.close();

      return await shield.run(
        () => SharePlus.instance.share(
          ShareParams(
            files: [XFile(zipFile.path, mimeType: 'application/zip')],
            text: 'Backup da conversa',
          ),
        ),
      );
    } finally {
      if (await sessionDir.exists()) {
        await sessionDir.delete(recursive: true);
      }
    }
  }

  Future<String> restoreBackup(File zip) async {
    final cache = await getApplicationCacheDirectory();
    final restoreDir = Directory(p.join(cache.path, _restoreTmp, _uuid.v4()));
    await restoreDir.create(recursive: true);

    try {
      await _ensureRestoreSpace(await zip.length() * 2);

      final input = InputFileStream(zip.path);
      final archive = ZipDecoder().decodeStream(input);
      await input.close();

      final manifestEntry = archive.findFile('manifest.json');
      if (manifestEntry == null) {
        throw const FormatException('manifest.json não encontrado.');
      }

      final manifestBytes = manifestEntry.readBytes();
      if (manifestBytes == null) {
        throw const FormatException('manifest.json vazio ou ilegível.');
      }
      final manifest = validateBackupManifest(
        decodeManifestBytes(Uint8List.fromList(manifestBytes)),
        appSchema: db.schemaVersion,
      );

      final extractedMedia = <String, File>{};
      for (final entry in archive.files) {
        final name = entry.name;
        if (!isSafeEntryName(name)) {
          throw FormatException('Entrada ZIP insegura: $name');
        }
        if (name == 'manifest.json') continue;
        if (!name.startsWith('media/')) continue;
        final bytes = entry.readBytes();
        if (bytes == null) continue;
        final dest = File(p.join(restoreDir.path, p.basename(name)));
        await dest.writeAsBytes(bytes, flush: true);
        extractedMedia[p.basename(name)] = dest;
      }

      final mapped = remapBackupIds(manifest, _uuid.v4);
      final tags = (manifest['tags'] as List)
          .map((raw) => Map<String, dynamic>.from(raw as Map))
          .toList();
      final messages = (manifest['messages'] as List)
          .map((raw) => Map<String, dynamic>.from(raw as Map))
          .toList();
      final missingFiles = (manifest['missingFiles'] as List)
          .cast<String>()
          .toSet()
          .toList();

      final restoredId = await repo.restoreBackup(
        conversation: Map<String, dynamic>.from(
          manifest['conversation'] as Map,
        ),
        tags: tags,
        messages: messages,
        missingFiles: missingFiles,
        conversationIds: mapped.conversations,
        tagIds: mapped.tags,
        messageIds: mapped.messages,
        extractedMedia: extractedMedia,
      );
      return restoredId;
    } finally {
      if (await restoreDir.exists()) {
        await restoreDir.delete(recursive: true);
      }
    }
  }

  Future<void> cleanupOrphans() async {
    final base = await getApplicationDocumentsDirectory();
    final shareDir = Directory(p.join(base.path, _shareTmp));
    if (await shareDir.exists()) {
      await shareDir.delete(recursive: true);
    }
    final cache = await getApplicationCacheDirectory();
    final restoreDir = Directory(p.join(cache.path, _restoreTmp));
    if (await restoreDir.exists()) {
      await restoreDir.delete(recursive: true);
    }
  }
}
