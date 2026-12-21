import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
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

class BackupRestoreProgress {
  final String message;
  final int current;
  final int total;

  const BackupRestoreProgress({
    required this.message,
    this.current = 0,
    this.total = 0,
  });

  double? get fraction => total <= 0 ? null : current / total;
}

Future<void> _extractBackupZip(Map<String, Object> args) async {
  final sendPort = args['sendPort']! as SendPort;
  final inputPath = args['inputPath']! as String;
  final outputDir = args['outputDir']! as String;
  final manifestPath = args['manifestPath']! as String;
  final maxManifestBytes = args['maxManifestBytes']! as int;
  final input = InputFileStream(inputPath);
  try {
    final archive = ZipDecoder().decodeStream(input);
    final entries = archive.files;
    // Sem teto arbitrário de quantidade/tamanho: o limite é o espaço
    // livre do aparelho. Quem chama recebe os tamanhos declarados,
    // confere o espaço e devolve quantos bytes a extração pode
    // escrever; aqui conferimos também o tamanho REAL de cada
    // arquivo extraído contra o declarado (zip-bomb que mente no
    // cabeçalho é recusado no meio, e o temporário é apagado).
    for (final entry in entries) {
      if (!isSafeEntryName(entry.name)) {
        throw FormatException('Entrada ZIP insegura: ${entry.name}');
      }
      if (!entry.isFile) {
        throw FormatException('Entrada ZIP inesperada: ${entry.name}');
      }
      if (entry.name == 'manifest.json' && entry.size > maxManifestBytes) {
        throw const FormatException(
          'O manifesto do backup é grande demais para ser processado.',
        );
      }
    }

    final manifestEntries = entries
        .where((entry) => entry.name == 'manifest.json')
        .toList();
    if (manifestEntries.length != 1) {
      throw const FormatException(
        'O ZIP deve conter exatamente um manifest.json.',
      );
    }
    final mediaEntries = entries
        .where((entry) => entry.name.startsWith('media/'))
        .toList();
    final duplicateNames = mediaEntries
        .map((entry) => entry.name.substring('media/'.length))
        .toSet();
    if (duplicateNames.length != mediaEntries.length) {
      throw const FormatException('O ZIP contém nomes de mídia duplicados.');
    }

    final mediaBytes = mediaEntries.fold<int>(
      0,
      (total, entry) => total + entry.size,
    );
    final manifestSize = manifestEntries.single.size;

    final control = ReceivePort();
    sendPort.send({
      'type': 'started',
      'mediaCount': mediaEntries.length,
      'entryCount': entries.length,
      'mediaBytes': mediaBytes,
      'manifestBytes': manifestSize,
      'controlPort': control.sendPort,
    });
    final allowExtraction = await control.first;
    control.close();
    if (allowExtraction is! int) {
      throw const FileSystemException(
        'Espaço insuficiente para restaurar o backup.',
      );
    }
    final maxExtractBytes = allowExtraction;
    var writtenBytes = 0;
    void accountWritten(File file, int declaredSize) {
      final actual = file.lengthSync();
      if (actual != declaredSize) {
        throw FormatException(
          'Arquivo do backup com tamanho divergente do declarado: '
          '${file.path}',
        );
      }
      writtenBytes += actual;
      if (writtenBytes > maxExtractBytes) {
        throw const FileSystemException(
          'Espaço insuficiente para restaurar o backup.',
        );
      }
    }

    final manifestOut = OutputFileStream(manifestPath);
    manifestEntries.single.writeContent(manifestOut);
    manifestOut.closeSync();
    accountWritten(File(manifestPath), manifestSize);

    for (var i = 0; i < mediaEntries.length; i++) {
      final entry = mediaEntries[i];
      final fileName = entry.name.substring('media/'.length);
      final dest = File(p.join(outputDir, fileName));
      final out = OutputFileStream(dest.path);
      entry.writeContent(out);
      out.closeSync();
      accountWritten(dest, entry.size);
      sendPort.send({
        'type': 'progress',
        'current': i + 1,
        'total': mediaEntries.length,
      });
    }

    sendPort.send({
      'type': 'done',
      'files': mediaEntries
          .map((entry) => entry.name.substring('media/'.length))
          .toList(),
    });
  } catch (error, stackTrace) {
    sendPort.send({
      'type': 'error',
      'message': error.toString(),
      'stackTrace': stackTrace.toString(),
    });
  } finally {
    input.closeSync();
  }
}

/// Escreve o ZIP do backup fora da isolate principal: com uma nota
/// de vários GB, a escrita no isolate da UI travava a tela (e o
/// Android podia matar o processo por não responder). Progresso por
/// arquivo e cancelamento entre arquivos, como antes; em
/// cancelamento/erro quem chama apaga a sessão temporária inteira,
/// então nenhum ZIP parcial é compartilhado.
Future<void> _writeBackupZip(Map<String, Object> args) async {
  final sendPort = args['sendPort']! as SendPort;
  final zipPath = args['zipPath']! as String;
  final manifestPath = args['manifestPath']! as String;
  final manifestJson = args['manifestJson']! as String;
  final media = (args['media']! as List).cast<List>();
  final control = ReceivePort();
  var cancelled = false;
  final sub = control.listen((message) {
    if (message == true) cancelled = true;
  });
  sendPort.send({'type': 'ready', 'controlPort': control.sendPort});
  ZipFileEncoder? encoder;
  try {
    await File(manifestPath).writeAsString(manifestJson, flush: true);
    encoder = ZipFileEncoder();
    encoder.create(zipPath, level: ZipFileEncoder.gzip);
    await encoder.addFile(
      File(manifestPath),
      'manifest.json',
      ZipFileEncoder.gzip,
    );
    for (var i = 0; i < media.length; i++) {
      if (cancelled) {
        sendPort.send({'type': 'cancelled'});
        return;
      }
      final entry = media[i];
      await encoder.addFile(
        File(entry[0] as String),
        'media/${entry[1] as String}',
        ZipFileEncoder.store,
      );
      sendPort.send({
        'type': 'progress',
        'current': i + 1,
        'total': media.length,
      });
    }
    if (cancelled) {
      sendPort.send({'type': 'cancelled'});
      return;
    }
    await encoder.close();
    encoder = null;
    final size = await File(zipPath).length();
    if (size <= 0) {
      throw const FileSystemException('O backup gerado ficou vazio.');
    }
    sendPort.send({'type': 'done', 'size': size});
  } catch (error, stackTrace) {
    sendPort.send({
      'type': 'error',
      'message': error.toString(),
      'stackTrace': stackTrace.toString(),
    });
  } finally {
    await sub.cancel();
    control.close();
    try {
      await encoder?.close();
    } catch (_) {}
  }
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
  // Único teto técnico restante: o manifesto é JSON parseado inteiro
  // na memória, então ele precisa de um limite seguro. 128 MB de
  // manifesto corresponde a uma nota com centenas de milhares de
  // anotações — muito além de qualquer uso real. Mídia e quantidade
  // de arquivos NÃO têm teto: o limite é o espaço livre do aparelho.
  static const maxManifestBytes = 128 * 1024 * 1024;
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


  /// [onPrepared] é chamado quando o ZIP está pronto, ANTES de abrir
  /// a folha do sistema: quem mostra diálogo/pílula de progresso
  /// fecha ali — esperar o usuário na folha não é carregamento.
  Future<ShareResult> exportConversation(
    String conversationId, {
    required void Function(int current, int total) onProgress,
    required bool Function() isCancelled,
    void Function()? onPrepared,
  }) async {
    final conv = await repo.getConversationRowRaw(conversationId);
    if (conv == null) throw StateError('A nota não existe mais.');
    if (conv.protegidoPorSenha && !repo.isUnlocked(conversationId)) {
      throw StateError('Desbloqueie a nota antes de fazer o backup.');
    }

    final tags = await repo.getTagRowsRaw(conversationId);
    final messages = await repo.getMessageRowsRaw(conversationId);
    final calendarMarks = await (db.select(db.calendarMarks)
          ..where((mark) => mark.conversationId.equals(conversationId)))
        .get();
    final markIds = calendarMarks.map((mark) => mark.id).toList();
    final markReminders = <MarkReminderRow>[];
    for (var start = 0; start < markIds.length; start += 500) {
      final end = start + 500 > markIds.length ? markIds.length : start + 500;
      markReminders.addAll(
        await (db.select(db.markReminders)
              ..where(
                (reminder) =>
                    reminder.markId.isIn(markIds.sublist(start, end)),
              ))
            .get(),
      );
    }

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

    await _ensureExportSpace(
      mediaBytes + messages.length * 2048 + 1024 * 1024,
    );

    final base = await getApplicationDocumentsDirectory();
    final sessionId = _uuid.v4();
    final sessionDir = Directory(p.join(base.path, _shareTmp, sessionId));
    await sessionDir.create(recursive: true);
    final zipFile = File(p.join(sessionDir.path, 'nota.zip'));

    final zipNameByMessageId = {
      for (final entry in mediaEntries) entry.$1.id: entry.$2,
    };
    final manifestMessages = messages.map((row) {
      final zipName = zipNameByMessageId[row.id];
      return {
        'id': row.id,
        'conversationId': row.conversationId,
        'envelopeId': row.envelopeId,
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
        // Sprint 21 — formato 4. `fixadaEm` NÃO entra no backup
        // (organização do aparelho).
        'modoVisualizacao': conv.modoVisualizacao,
        'ocultarNomesMidia': conv.ocultarNomesMidia,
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
      'calendarMarks': calendarMarks
          .map(
            (mark) => {
              'id': mark.id,
              'titulo': mark.titulo,
              'descricao': mark.descricao,
              'data': mark.data.toIso8601String(),
              'horaMinutos': mark.horaMinutos,
              'conversationId': mark.conversationId,
              'messageId': mark.messageId,
              'recurrenciaTipo': mark.recurrenciaTipo,
              'recurrenciaIntervalo': mark.recurrenciaIntervalo,
              'recurrenciaDias': mark.recurrenciaDias,
              'recurrenciaAte': mark.recurrenciaAte?.toIso8601String(),
              'recurrenciaCount': mark.recurrenciaCount,
              'excecoes': mark.excecoes,
              'criadoEm': mark.criadoEm.toIso8601String(),
            },
          )
          .toList(),
      'markReminders': markReminders
          .map(
            (reminder) => {
              'id': reminder.id,
              'markId': reminder.markId,
              'offsetMinutos': reminder.offsetMinutos,
            },
          )
          .toList(),
      'missingFiles': missingFiles,
    };

    try {
      if (isCancelled()) throw const BackupCancelled();
      final manifestFile = File(p.join(sessionDir.path, 'manifest.json'));
      await _writeZipInIsolate(
        zipFile: zipFile,
        manifestFile: manifestFile,
        manifestJson: jsonEncode(manifest),
        mediaEntries: mediaEntries,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
      if (!await zipFile.exists() || await zipFile.length() <= 0) {
        throw StateError('O backup gerado ficou vazio.');
      }

      onPrepared?.call();
      return await shield.run(
        () => SharePlus.instance.share(
          ShareParams(
            files: [XFile(zipFile.path, mimeType: 'application/zip')],
            text: 'Backup da nota',
          ),
        ),
      );
    } finally {
      if (await sessionDir.exists()) {
        await sessionDir.delete(recursive: true);
      }
    }
  }

  Future<void> _writeZipInIsolate({
    required File zipFile,
    required File manifestFile,
    required String manifestJson,
    required List<(MessageRow, String, File)> mediaEntries,
    required void Function(int current, int total) onProgress,
    required bool Function() isCancelled,
  }) async {
    final messagePort = ReceivePort();
    final errors = ReceivePort();
    final exit = ReceivePort();
    final result = Completer<void>();
    SendPort? controlPort;

    messagePort.listen((message) {
      if (message is! Map) return;
      switch (message['type']) {
        case 'ready':
          controlPort = message['controlPort'] as SendPort;
          if (isCancelled()) controlPort?.send(true);
        case 'progress':
          onProgress(message['current'] as int, message['total'] as int);
          if (isCancelled()) controlPort?.send(true);
        case 'cancelled':
          if (!result.isCompleted) {
            result.completeError(const BackupCancelled());
          }
        case 'done':
          if (!result.isCompleted) result.complete();
        case 'error':
          if (!result.isCompleted) {
            result.completeError(
              StateError('Falha ao gerar o backup: ${message['message']}'),
            );
          }
      }
    });
    errors.listen((error) {
      if (!result.isCompleted) {
        result.completeError(StateError('Falha ao gerar o backup: $error'));
      }
    });
    exit.listen((_) {
      if (!result.isCompleted) {
        result.completeError(
          StateError('A geração do backup foi interrompida.'),
        );
      }
    });

    try {
      await Isolate.spawn(
        _writeBackupZip,
        {
          'sendPort': messagePort.sendPort,
          'zipPath': zipFile.path,
          'manifestPath': manifestFile.path,
          'manifestJson': manifestJson,
          'media': [
            for (final entry in mediaEntries) [entry.$3.path, entry.$2],
          ],
        },
        onError: errors.sendPort,
        onExit: exit.sendPort,
      );
      await result.future;
    } finally {
      messagePort.close();
      errors.close();
      exit.close();
    }
  }

  Future<String> restoreBackup(
    File zip, {
    required void Function(BackupRestoreProgress progress) onProgress,
  }) async {
    final cache = await getApplicationCacheDirectory();
    final restoreDir = Directory(p.join(cache.path, _restoreTmp, _uuid.v4()));
    await restoreDir.create(recursive: true);

    try {
      onProgress(
        const BackupRestoreProgress(message: 'Verificando espaço livre...'),
      );
      onProgress(
        const BackupRestoreProgress(message: 'Lendo estrutura do backup...'),
      );

      final manifestFile = File(p.join(restoreDir.path, 'manifest.json'));
      final mediaDir = Directory(p.join(restoreDir.path, 'media'));
      await mediaDir.create(recursive: true);
      final messagePort = ReceivePort();
      final errors = ReceivePort();
      final exit = ReceivePort();
      final result = Completer<List<String>>();

      messagePort.listen((message) {
        if (message is! Map) return;
        switch (message['type']) {
          case 'started':
            final controlPort = message['controlPort'] as SendPort;
            unawaited(() async {
              try {
                // A mídia extraída é MOVIDA para a biblioteca (não
                // copiada): espaço = mídia + manifesto + margem.
                // Sem teto de tamanho/quantidade: recusa só se não
                // couber no espaço livre. Devolve ao isolate quantos
                // bytes ele pode escrever (proteção proporcional
                // contra zip-bomb); sem leitura de espaço livre, o
                // limite é o próprio tamanho declarado.
                const margin = 64 * 1024 * 1024;
                final declaredBytes =
                    (message['mediaBytes'] as int) +
                    (message['manifestBytes'] as int);
                final free = await availableBytes();
                if (free != null && free < declaredBytes + margin) {
                  throw Exception(
                    'Espaço insuficiente para restaurar o backup.',
                  );
                }
                onProgress(
                  BackupRestoreProgress(
                    message: 'Extraindo arquivos do backup...',
                    total: message['mediaCount'] as int,
                  ),
                );
                controlPort.send(
                  free == null ? declaredBytes : free - margin,
                );
              } catch (error) {
                controlPort.send(false);
                if (!result.isCompleted) result.completeError(error);
              }
            }());
          case 'progress':
            onProgress(
              BackupRestoreProgress(
                message: 'Extraindo arquivos do backup...',
                current: message['current'] as int,
                total: message['total'] as int,
              ),
            );
          case 'done':
            if (!result.isCompleted) {
              result.complete((message['files'] as List).cast<String>());
            }
          case 'error':
            if (!result.isCompleted) {
              result.completeError(
                FormatException(message['message'] as String),
              );
            }
        }
      });
      errors.listen((error) {
        if (!result.isCompleted) {
          result.completeError(StateError('Falha ao ler o ZIP: $error'));
        }
      });
      exit.listen((_) {
        if (!result.isCompleted) {
          result.completeError(
            StateError('O processamento do ZIP foi interrompido.'),
          );
        }
      });

      List<String> fileNames;
      try {
        await Isolate.spawn(
          _extractBackupZip,
          {
            'sendPort': messagePort.sendPort,
            'inputPath': zip.path,
            'outputDir': mediaDir.path,
            'manifestPath': manifestFile.path,
            'maxManifestBytes': maxManifestBytes,
          },
          onError: errors.sendPort,
          onExit: exit.sendPort,
        );
        fileNames = await result.future;
      } finally {
        messagePort.close();
        errors.close();
        exit.close();
      }

      if (await manifestFile.length() > maxManifestBytes) {
        throw const FormatException(
          'O manifesto do backup é grande demais para ser processado.',
        );
      }
      final manifestBytes = await manifestFile.readAsBytes();
      final manifest = validateBackupManifest(
        decodeManifestBytes(manifestBytes),
        appSchema: db.schemaVersion,
      );

      final extractedMedia = <String, File>{};
      for (final name in fileNames) {
        extractedMedia[name] = File(p.join(mediaDir.path, name));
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
      final calendarMarks = (manifest['calendarMarks'] as List? ?? const [])
          .map((raw) => Map<String, dynamic>.from(raw as Map))
          .toList();
      final markReminders = (manifest['markReminders'] as List? ?? const [])
          .map((raw) => Map<String, dynamic>.from(raw as Map))
          .toList();

      onProgress(
        BackupRestoreProgress(
          message: 'Gravando nota e movendo mídia...',
          total: extractedMedia.length,
        ),
      );
      final restoredId = await repo.restoreBackup(
        conversation: Map<String, dynamic>.from(
          manifest['conversation'] as Map,
        ),
        tags: tags,
        messages: messages,
        calendarMarks: calendarMarks,
        markReminders: markReminders,
        missingFiles: missingFiles,
        conversationIds: mapped.conversations,
        tagIds: mapped.tags,
        messageIds: mapped.messages,
        calendarMarkIds: mapped.calendarMarks,
        markReminderIds: mapped.markReminders,
        extractedMedia: extractedMedia,
        onProgress: (current, total) {
          onProgress(
            BackupRestoreProgress(
              message: 'Movendo mídia para a biblioteca...',
              current: current,
              total: total,
            ),
          );
        },
      );
      onProgress(
        const BackupRestoreProgress(
          message: 'Finalizando restauração...',
          current: 1,
          total: 1,
        ),
      );
      return restoredId;
    } finally {
      if (await restoreDir.exists()) {
        await restoreDir.delete(recursive: true);
      }
    }
  }

  /// Apaga sessões temporárias antigas (mais de 1 h). Sessões recentes
  /// podem estar em andamento (share/export/restore começados logo após
  /// a abertura) e não podem sumir no meio da operação.
  Future<void> cleanupOrphans() async {
    final base = await getApplicationDocumentsDirectory();
    await _deleteOldSessions(Directory(p.join(base.path, _shareTmp)));
    final cache = await getApplicationCacheDirectory();
    await _deleteOldSessions(Directory(p.join(cache.path, _restoreTmp)));
  }

  static Future<void> _deleteOldSessions(Directory dir) async {
    if (!await dir.exists()) return;
    final cutoff = DateTime.now().subtract(const Duration(hours: 1));
    await for (final entity in dir.list()) {
      try {
        final stat = await entity.stat();
        if (stat.modified.isBefore(cutoff)) {
          await entity.delete(recursive: true);
        }
      } catch (_) {
        // Best-effort.
      }
    }
  }
}
