import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../backup/backup_manifest.dart';
import '../backup/zip_note_plan.dart';
import '../backup/zip_reader.dart';
import '../backup/zip_writer.dart';
import '../database/app_database.dart';
import '../database/tables.dart' show MessageType;
import '../repositories/conversation_repository.dart';
import '../repositories/new_message.dart';
import '../security/app_lock_shield.dart';
import '../storage/media_storage.dart';
import 'attachment_service.dart';

class BackupCancelled implements Exception {
  const BackupCancelled();
}

class BackupRestoreProgress {
  final String message;
  final int current;
  final int total;

  /// Bytes da fase atual (extração/movimentação), quando conhecidos:
  /// arquivo único gigante avança a barra por bytes, não só na
  /// contagem de arquivos. Zero = fase sem medida de bytes.
  final int bytesDone;
  final int bytesTotal;

  /// Fração 0..1 da operação inteira quando a contagem de itens
  /// não anda (arquivo único gigante extraindo por bytes): quem
  /// emite combina bytes da fase com o peso dela no total.
  final double? fractionOverride;

  const BackupRestoreProgress({
    required this.message,
    this.current = 0,
    this.total = 0,
    this.bytesDone = 0,
    this.bytesTotal = 0,
    this.fractionOverride,
  });

  double? get fraction =>
      fractionOverride ?? (total <= 0 ? null : current / total);
}

/// Por que um ZIP escolhido para restaurar não pôde ser restaurado
/// como backup e a criação de uma nota a partir dele precisa de
/// confirmação.
enum ZipImportProblem {
  /// Sem manifesto válido do app (ZIP qualquer, manifesto
  /// corrompido/de outra versão, entradas fora do formato).
  notValidBackup,

  /// Contém caminhos que escapam da pasta de destino ou links
  /// simbólicos. Mesmo confirmado, nada é escrito fora da
  /// biblioteca: caminhos são sanitizados e links ignorados.
  unsafeEntries,
}

enum ZipImportOutcome { restoredBackup, createdNote, cancelled }

class ZipImportResult {
  final ZipImportOutcome outcome;
  final String? conversationId;

  const ZipImportResult(this.outcome, [this.conversationId]);
}

/// O que "Extrair na nota" vai adicionar, para a confirmação
/// mostrar contagens antes de qualquer byte ser extraído.
class ZipExtractSummary {
  /// Pasta navegada no ZIP (`''` = raiz, o ZIP inteiro).
  final String folder;
  final int fileCount;
  final int envelopeCount;

  /// Entradas ignoradas (links simbólicos, nomes sem proveito).
  final int skippedCount;
  final int totalBytes;

  const ZipExtractSummary({
    required this.folder,
    required this.fileCount,
    required this.envelopeCount,
    required this.skippedCount,
    required this.totalBytes,
  });

  int get annotationCount => fileCount + envelopeCount;
}

class ZipExtractResult {
  final ZipExtractSummary summary;

  /// Primeira anotação extraída (para a nota rolar até ela).
  final String firstAnnotationId;

  const ZipExtractResult({
    required this.summary,
    required this.firstAnnotationId,
  });
}

Future<void> _extractBackupZip(Map<String, Object> args) async {
  final sendPort = args['sendPort']! as SendPort;
  final inputPath = args['inputPath']! as String;
  final outputDir = args['outputDir']! as String;
  final manifestPath = args['manifestPath']! as String;
  final maxManifestBytes = args['maxManifestBytes']! as int;
  try {
    // Leitor próprio em streaming (zip_reader.dart): nada da
    // entrada gigante é segurado em memória, o progresso é por
    // bytes e o teto de saída é conferido durante a extração.
    final reader = await StreamingZipReader.open(File(inputPath));
    final entries = reader.entries;
    // Sem teto arbitrário de quantidade/tamanho: o limite é o espaço
    // livre do aparelho. Quem chama recebe os tamanhos declarados,
    // confere o espaço e devolve quantos bytes a extração pode
    // escrever; aqui conferimos também o tamanho REAL de cada
    // arquivo extraído contra o declarado (zip-bomb que mente no
    // cabeçalho é recusado no meio, e o temporário é apagado).
    // Entrada de pasta (`media/`, acrescentada ao recompactar o
    // backup num gerenciador de arquivos) e lixo de compactador
    // não invalidam o backup: são ignorados, nunca extraídos.
    // O nome efetivo remove prefixo `./` de alguns compactadores.
    final usable = <ZipEntryInfo>[];
    for (final entry in entries) {
      if (isIgnorableBackupEntry(
        entry.name,
        isFile: entry.isFile,
        isSymbolicLink: entry.isSymbolicLink,
      )) {
        continue;
      }
      if (!isSafeEntryName(entry.name) || entry.isSymbolicLink) {
        throw FormatException('Entrada ZIP insegura: ${entry.name}');
      }
      if (!entry.isFile) {
        throw FormatException('Entrada ZIP inesperada: ${entry.name}');
      }
      if (normalizeBackupEntryName(entry.name) == 'manifest.json' &&
          entry.size > maxManifestBytes) {
        throw const FormatException(
          'O manifesto do backup é grande demais para ser processado.',
        );
      }
      usable.add(entry);
    }

    final manifestEntries = usable
        .where(
          (entry) => normalizeBackupEntryName(entry.name) == 'manifest.json',
        )
        .toList();
    if (manifestEntries.length != 1) {
      throw const FormatException(
        'O ZIP deve conter exatamente um manifest.json.',
      );
    }
    final mediaEntries = usable
        .where(
          (entry) =>
              normalizeBackupEntryName(entry.name).startsWith('media/'),
        )
        .toList();
    final duplicateNames = mediaEntries
        .map(
          (entry) => normalizeBackupEntryName(
            entry.name,
          ).substring('media/'.length),
        )
        .toSet();
    if (duplicateNames.length != mediaEntries.length) {
      throw const FormatException('O ZIP contém nomes de mídia duplicados.');
    }

    final mediaBytes = mediaEntries.fold<int>(
      0,
      (total, entry) => total + entry.size,
    );
    final manifestSize = manifestEntries.single.size;
    final totalBytes = mediaBytes + manifestSize;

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

    Future<void> extract(
      ZipEntryInfo entry,
      File dest, {
      required int current,
      int? capBytes,
    }) async {
      final remaining = maxExtractBytes - writtenBytes;
      final cap = capBytes == null || capBytes > remaining
          ? remaining
          : capBytes;
      final base = writtenBytes;
      final written = await reader.extractTo(
        entry,
        dest,
        maxOutputBytes: cap,
        onBytes: (entryBytes) {
          sendPort.send({
            'type': 'bytes',
            'done': base + entryBytes,
            'total': totalBytes,
            'current': current,
            'count': mediaEntries.length,
          });
        },
      );
      writtenBytes += written;
      if (writtenBytes > maxExtractBytes) {
        throw const FileSystemException(
          'Espaço insuficiente para restaurar o backup.',
        );
      }
    }

    await extract(
      manifestEntries.single,
      File(manifestPath),
      current: 0,
      capBytes: maxManifestBytes,
    );

    for (var i = 0; i < mediaEntries.length; i++) {
      final entry = mediaEntries[i];
      final fileName = normalizeBackupEntryName(
        entry.name,
      ).substring('media/'.length);
      await extract(entry, File(p.join(outputDir, fileName)), current: i);
      sendPort.send({
        'type': 'progress',
        'current': i + 1,
        'total': mediaEntries.length,
        'bytesDone': writtenBytes,
        'bytesTotal': totalBytes,
      });
    }

    sendPort.send({
      'type': 'done',
      'files': mediaEntries
          .map(
            (entry) => normalizeBackupEntryName(
              entry.name,
            ).substring('media/'.length),
          )
          .toList(),
    });
  } catch (error, stackTrace) {
    sendPort.send({
      'type': 'error',
      'message': error.toString(),
      'stackTrace': stackTrace.toString(),
    });
  }
}


/// Lê só a estrutura do ZIP (diretório central) fora da isolate
/// principal e, se houver exatamente um `manifest.json` de tamanho
/// processável, extrai ele em streaming para [manifestPath] para
/// quem chama validar sem carregar o ZIP inteiro. Nenhum outro
/// conteúdo é extraído aqui. Manifesto que não extrai íntegro
/// (CRC, método, senha) conta como "sem manifesto válido" — quem
/// chama decide perguntar antes de criar nota do ZIP.
Future<void> _inspectZip(Map<String, Object> args) async {
  final sendPort = args['sendPort']! as SendPort;
  final inputPath = args['inputPath']! as String;
  final manifestPath = args['manifestPath']! as String;
  final maxManifestBytes = args['maxManifestBytes']! as int;
  try {
    final reader = await StreamingZipReader.open(File(inputPath));
    final entries = reader.entries;
    var manifestWritten = false;
    if (manifestPath.isNotEmpty) {
      final manifests = entries
          .where(
            (entry) =>
                normalizeBackupEntryName(entry.name) == 'manifest.json' &&
                entry.isFile,
          )
          .toList();
      if (manifests.length == 1 &&
          manifests.single.size <= maxManifestBytes &&
          !manifests.single.isSymbolicLink) {
        try {
          await reader.extractTo(
            manifests.single,
            File(manifestPath),
            maxOutputBytes: maxManifestBytes,
          );
          manifestWritten = true;
        } catch (_) {
          manifestWritten = false;
        }
      }
    }
    sendPort.send({
      'type': 'done',
      'manifestWritten': manifestWritten,
      'entries': [
        for (final entry in entries)
          [
            entry.name,
            entry.isFile,
            entry.isSymbolicLink,
            entry.size,
            entry.modified?.toIso8601String() ?? '',
          ],
      ],
    });
  } catch (error, stackTrace) {
    sendPort.send({
      'type': 'error',
      'message': error.toString(),
      'stackTrace': stackTrace.toString(),
    });
  }
}

/// Extrai as entradas de arquivo pedidas (por índice, na ordem do
/// ZIP) para arquivos temporários planos `<índice><ext>` dentro de
/// [outputDir] — nome físico nunca vem do ZIP, então duplicado,
/// traversal e nome estranho não colidem nem escapam. Streaming
/// pelo leitor próprio, com o mesmo handshake de espaço,
/// conferência de tamanho real/CRC durante a extração e progresso
/// por bytes da restauração de backup.
Future<void> _extractZipEntries(Map<String, Object> args) async {
  final sendPort = args['sendPort']! as SendPort;
  final inputPath = args['inputPath']! as String;
  final outputDir = args['outputDir']! as String;
  final indexes = (args['indexes']! as List).cast<int>();
  final fileNames = (args['fileNames']! as List).cast<String>();
  try {
    final reader = await StreamingZipReader.open(File(inputPath));
    final entries = reader.entries;
    var declaredBytes = 0;
    for (final index in indexes) {
      final entry = entries[index];
      if (!entry.isFile || entry.isSymbolicLink) {
        throw FormatException('Entrada ZIP inesperada: ${entry.name}');
      }
      declaredBytes += entry.size;
    }

    final control = ReceivePort();
    sendPort.send({
      'type': 'started',
      'totalBytes': declaredBytes,
      'fileCount': indexes.length,
      'controlPort': control.sendPort,
    });
    final allowExtraction = await control.first;
    control.close();
    if (allowExtraction is! int) {
      throw const FileSystemException(
        'Espaço insuficiente para criar a nota a partir do ZIP.',
      );
    }
    final maxExtractBytes = allowExtraction;
    var writtenBytes = 0;
    for (var i = 0; i < indexes.length; i++) {
      final entry = entries[indexes[i]];
      final dest = File(p.join(outputDir, fileNames[i]));
      final base = writtenBytes;
      final written = await reader.extractTo(
        entry,
        dest,
        maxOutputBytes: maxExtractBytes - writtenBytes,
        onBytes: (entryBytes) {
          sendPort.send({
            'type': 'bytes',
            'done': base + entryBytes,
            'total': declaredBytes,
            'current': i,
            'count': indexes.length,
          });
        },
      );
      writtenBytes += written;
      if (writtenBytes > maxExtractBytes) {
        throw const FileSystemException(
          'Espaço insuficiente para criar a nota a partir do ZIP.',
        );
      }
      sendPort.send({
        'type': 'progress',
        'current': i + 1,
        'total': indexes.length,
        'bytesDone': writtenBytes,
        'bytesTotal': declaredBytes,
      });
    }
    sendPort.send({'type': 'done'});
  } catch (error, stackTrace) {
    sendPort.send({
      'type': 'error',
      'message': error.toString(),
      'stackTrace': stackTrace.toString(),
    });
  }
}

/// Prepara e escreve o ZIP do backup fora da isolate principal:
/// varredura dos anexos (stat de milhares de arquivos), montagem
/// do manifesto, `jsonEncode` e escrita em streaming
/// ([StreamingZipWriter]) acontecem aqui dentro. Antes a varredura
/// e o manifesto rodavam na thread principal, com um rebuild do
/// diálogo por anotação: numa nota com milhares de anotações a
/// interface congelava por segundos ("Skipped frames"), o Android
/// podia matar o processo e o usuário só via o app voltar, sem
/// backup e sem mensagem.
///
/// Progresso é limitado por percentual (no máximo ~100 avisos por
/// fase), nunca um por anotação/arquivo. O espaço livre é
/// conferido por handshake antes de escrever qualquer byte: quem
/// chama responde se cabe. Cancelamento entre itens/blocos; em
/// cancelamento/erro quem chama apaga a sessão temporária inteira,
/// então nenhum ZIP parcial é compartilhado/salvo.
Future<void> _prepareAndWriteBackupZip(Map<String, Object> args) async {
  final sendPort = args['sendPort']! as SendPort;
  final zipPath = args['zipPath']! as String;
  final manifestPath = args['manifestPath']! as String;
  final basePath = args['basePath']! as String;
  final messages = (args['messages']! as List).cast<Map<dynamic, dynamic>>();
  final control = ReceivePort();
  var cancelled = false;
  final spaceReply = Completer<Map<dynamic, dynamic>>();
  final sub = control.listen((message) {
    if (message == true) {
      cancelled = true;
    } else if (message is Map && !spaceReply.isCompleted) {
      spaceReply.complete(message);
    }
  });
  sendPort.send({'type': 'ready', 'controlPort': control.sendPort});
  StreamingZipWriter? writer;
  try {
    // ---- Varredura dos anexos (stat síncrono aqui é seguro: esta
    // isolate não desenha interface).
    final attachmentCount = messages
        .where((message) => message['arquivoPath'] != null)
        .length;
    final progressTotal = messages.length + attachmentCount;
    var mediaBytes = 0;
    final mediaEntries = <List<Object>>[];
    final missingFiles = <String>[];
    final zipNameByMessageId = <String, String>{};
    var lastScanPercent = -1;
    for (var i = 0; i < messages.length; i++) {
      if (cancelled) {
        sendPort.send({'type': 'cancelled'});
        return;
      }
      final percent = progressTotal == 0
          ? 100
          : ((i + 1) * 100) ~/ progressTotal;
      if (percent != lastScanPercent || i == messages.length - 1) {
        lastScanPercent = percent;
        sendPort.send({
          'type': 'progress',
          'current': i + 1,
          'total': progressTotal,
        });
      }
      final message = messages[i];
      final rel = message['arquivoPath'] as String?;
      if (rel == null) continue;
      final resolved = p.normalize(p.join(basePath, rel));
      if (!p.isWithin(basePath, resolved)) {
        throw StateError(
          'Caminho de mídia inválido na anotação ${message['id']}.',
        );
      }
      final file = File(resolved);
      final stat = file.statSync();
      if (stat.type == FileSystemEntityType.notFound) {
        missingFiles.add(message['id'] as String);
        continue;
      }
      if (stat.type != FileSystemEntityType.file) {
        throw StateError(
          'O anexo da anotação ${i + 1} não é um arquivo legível.',
        );
      }
      // A extensão vem do nome físico, que pode trazer caractere
      // estranho do arquivo original; no ZIP ela vai sanitizada
      // para o backup nunca nascer com nome que a restauração
      // reprove. O nome original viaja nos metadados do manifesto.
      final ext = p
          .extension(resolved)
          .replaceAll(RegExp(r'[<>:"|?*/\\\x00-\x1F\x7F]'), '_');
      final zipName = '${message['id']}$ext';
      zipNameByMessageId[message['id'] as String] = zipName;
      mediaBytes += stat.size;
      mediaEntries.add([
        resolved,
        zipName,
        message['arquivoNomeExibicao'] ??
            message['arquivoNomeOriginal'] ??
            zipName,
        stat.size,
      ]);
    }

    // ---- Manifesto (montagem + JSON aqui, não na thread principal).
    final manifest = {
      'format': backupFormat,
      'formatVersion': backupFormatVersion,
      'appSchema': args['schemaVersion'],
      'createdAt': args['createdAt'],
      'conversation': args['conversation'],
      'tags': args['tags'],
      'messages': [
        for (final message in messages)
          {...message, 'arquivoZipName': zipNameByMessageId[message['id']]},
      ],
      'calendarMarks': args['calendarMarks'],
      'markReminders': args['markReminders'],
      'missingFiles': missingFiles,
    };
    final manifestJson = jsonEncode(manifest);
    final manifestBytes = utf8.encode(manifestJson).length;

    // Espaço conferido com o manifesto REAL antes de escrever
    // qualquer byte, sem parcial: mídia + manifesto + diretório
    // central + margem. Quem chama conhece o espaço livre.
    final requiredBytes =
        mediaBytes + manifestBytes + mediaEntries.length * 256 + 1024 * 1024;
    sendPort.send({
      'type': 'prepared',
      'requiredBytes': requiredBytes,
      'mediaCount': mediaEntries.length,
      'mediaBytes': mediaBytes,
    });
    final reply = await spaceReply.future;
    if (cancelled) {
      sendPort.send({'type': 'cancelled'});
      return;
    }
    if (reply['allow'] != true) {
      final free = reply['free'] as int? ?? -1;
      throw StateError(
        'Espaço insuficiente para gerar o backup: são necessários '
        'aproximadamente ${requiredBytes ~/ (1024 * 1024)} MB'
        '${free >= 0 ? ' e há ${free ~/ (1024 * 1024)} MB livres' : ''}.',
      );
    }

    // ---- Escrita do ZIP em streaming.
    await File(manifestPath).writeAsString(manifestJson, flush: true);
    writer = await StreamingZipWriter.create(File(zipPath));
    await writer.addFile(
      File(manifestPath),
      'manifest.json',
      isCancelled: () => cancelled,
    );
    var completedBytes = 0;
    var lastCountPercent = -1;
    var lastBytesPercent = -1;
    void sendBytes(int done) {
      if (mediaBytes == 0) return;
      final percent = (done * 100) ~/ mediaBytes;
      if (percent == lastBytesPercent && done < mediaBytes) return;
      lastBytesPercent = percent;
      sendPort.send({'type': 'bytes', 'done': done, 'total': mediaBytes});
    }

    for (var i = 0; i < mediaEntries.length; i++) {
      if (cancelled) {
        sendPort.send({'type': 'cancelled'});
        return;
      }
      final entry = mediaEntries[i];
      final fileSize = entry[3] as int;
      try {
        await writer.addFile(
          File(entry[0] as String),
          'media/${entry[1]}',
          isCancelled: () => cancelled,
          onProgress: (fraction) =>
              sendBytes(completedBytes + (fraction * fileSize).round()),
        );
      } on ZipWriteCancelled {
        sendPort.send({'type': 'cancelled'});
        return;
      } catch (error) {
        // Arquivo sumido/ilegível/mudando no meio: erro claro
        // nomeando o arquivo, nunca morte silenciosa do processo.
        throw StateError(
          'Não foi possível ler o arquivo "${entry[2]}" '
          'da anotação ${i + 1} de ${mediaEntries.length}: $error',
        );
      }
      completedBytes += fileSize;
      final countPercent = mediaEntries.isEmpty
          ? 100
          : ((i + 1) * 100) ~/ mediaEntries.length;
      if (countPercent != lastCountPercent ||
          i == mediaEntries.length - 1) {
        lastCountPercent = countPercent;
        sendPort.send({
          'type': 'progress',
          'current': messages.length + i + 1,
          'total': messages.length + mediaEntries.length,
        });
      }
      sendBytes(completedBytes);
    }
    if (cancelled) {
      sendPort.send({'type': 'cancelled'});
      return;
    }
    // Fechamento (diretório central + flush) pode demorar com
    // milhares de entradas: avisar para não parecer travado no
    // último número.
    sendPort.send({'type': 'finalizing'});
    await writer.close();
    writer = null;
    final size = await File(zipPath).length();
    if (size <= 0) {
      throw const FileSystemException('O backup gerado ficou vazio.');
    }
    sendPort.send({'type': 'done', 'size': size});
  } on ZipWriteCancelled {
    sendPort.send({'type': 'cancelled'});
  } catch (error, stackTrace) {
    sendPort.send({
      'type': 'error',
      'message': error.toString(),
      'stackTrace': stackTrace.toString(),
    });
  } finally {
    await sub.cancel();
    control.close();
    await writer?.abort();
  }
}

/// Para onde o ZIP do backup vai depois de gerado.
enum BackupDestination {
  /// Folha de compartilhamento do sistema, como sempre foi.
  share,

  /// Arquivo gravado no destino que o usuário escolheu no
  /// gerenciador de arquivos padrão do Android (SAF).
  saveToDevice,
}

/// Como o backup terminou, para a tela avisar a verdade: folha do
/// sistema fechada sem enviar NÃO é "Backup criado.".
enum BackupExportOutcome { shared, shareDismissed, savedToDevice }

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
  static const _saveChannel = MethodChannel('simple_notes/save_document');

  /// Nome sugerido do ZIP, o mesmo de sempre.
  static const backupFileName = 'nota.zip';

  /// Abre o gerenciador de arquivos padrão do Android
  /// (ACTION_CREATE_DOCUMENT) para o usuário escolher pasta e nome
  /// do backup. Devolve o Uri do destino, ou null se ele cancelar.
  ///
  /// Não usa o `saveFile` do file_picker (8.3.7 fixado): no Android
  /// ele exige os bytes inteiros em memória, e backup pode ter
  /// qualquer tamanho. O caminho nativo grava em streaming do
  /// arquivo temporário para o Uri escolhido.
  Future<String?> pickSaveDestination() async {
    return _saveChannel.invokeMethod<String>('pick', {
      'fileName': backupFileName,
      'mimeType': 'application/zip',
    });
  }

  /// Pede o cancelamento da gravação em andamento no destino.
  Future<void> cancelSaveToDevice() async {
    try {
      await _saveChannel.invokeMethod<void>('cancelWrite');
    } on MissingPluginException {
      // Sem lado nativo não há gravação para cancelar.
    } on PlatformException {
      // Idem: o cancelamento é best-effort, o isCancelled decide.
    }
  }

  /// Apaga o documento vazio que o seletor do sistema criou na
  /// escolha do destino, quando a geração falha/cancela antes da
  /// gravação: arquivo vazio no destino fingindo backup é retorno
  /// silencioso. Só apaga se estiver vazio (arquivo preexistente
  /// escolhido para sobrescrever fica intacto). Best-effort.
  Future<void> _deleteEmptyDestination(String uri) async {
    try {
      await _saveChannel.invokeMethod<void>('deleteIfEmpty', {'uri': uri});
    } on MissingPluginException {
      // Sem lado nativo não há documento para limpar.
    } on PlatformException {
      // Best-effort: o erro original é o que o usuário vê.
    }
  }

  Future<void> _writeToDestination(
    File zipFile,
    String uri, {
    required void Function(int bytesDone, int bytesTotal) onProgress,
    required bool Function() isCancelled,
  }) async {
    _saveChannel.setMethodCallHandler((call) async {
      if (call.method == 'onWriteProgress') {
        final args = call.arguments as Map;
        onProgress(args['bytesDone'] as int, args['bytesTotal'] as int);
      }
      return null;
    });
    try {
      await _saveChannel.invokeMethod<void>('write', {
        'path': zipFile.path,
        'uri': uri,
      });
    } on PlatformException catch (e) {
      if (e.code == 'cancelled' || isCancelled()) {
        throw const BackupCancelled();
      }
      throw StateError(
        'Não foi possível salvar o backup no destino escolhido: '
        '${e.message ?? e.code}',
      );
    } finally {
      _saveChannel.setMethodCallHandler(null);
    }
    if (isCancelled()) throw const BackupCancelled();
  }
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

  /// [onPrepared] é chamado quando o ZIP está pronto, ANTES de abrir
  /// a folha do sistema: quem mostra diálogo/pílula de progresso
  /// fecha ali — esperar o usuário na folha não é carregamento. No
  /// destino [BackupDestination.saveToDevice] o diálogo continua:
  /// [onPrepared] marca a virada para a fase de gravação, cujo
  /// progresso por bytes vem em [onSaveProgress].
  ///
  /// O destino é escolhido ANTES de gerar o ZIP (ver
  /// [pickSaveDestination]): cancelar o seletor do sistema não gera
  /// arquivo à toa, e entre gerar e gravar não há espera sem aviso.
  Future<BackupExportOutcome> exportConversation(
    String conversationId, {
    required void Function(int current, int total) onProgress,
    required bool Function() isCancelled,
    void Function()? onPrepared,
    BackupDestination destination = BackupDestination.share,
    String? saveUri,
    void Function(int bytesDone, int bytesTotal)? onSaveProgress,
    void Function(int bytesDone, int bytesTotal)? onByteProgress,
    void Function()? onFinalizing,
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

    final base = await getApplicationDocumentsDirectory();
    final sessionId = _uuid.v4();
    final sessionDir = Directory(p.join(base.path, _shareTmp, sessionId));
    await sessionDir.create(recursive: true);
    final zipFile = File(p.join(sessionDir.path, backupFileName));
    var saveCompleted = false;

    try {
      if (isCancelled()) throw const BackupCancelled();
      // Varredura, manifesto, JSON e escrita do ZIP rodam na
      // isolate: aqui na thread principal só ficam as consultas ao
      // banco e a conversão das linhas para mapas simples. Numa
      // nota com milhares de anotações, fazer isso na thread
      // principal congelava a interface por segundos e o processo
      // podia morrer sem mensagem.
      await _runBackupIsolate(
        args: {
          'zipPath': zipFile.path,
          'manifestPath': p.join(sessionDir.path, 'manifest.json'),
          'basePath': base.path,
          'schemaVersion': db.schemaVersion,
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
            // Título automático é marcador, não nome do usuário:
            // viaja para a restauração saber que pode exibir no
            // idioma atual. Backup antigo não tem o campo e
            // restaura como antes (título gravado, concreto).
            'tituloAutomatico': conv.tituloAutomatico,
          },
          'tags': [
            for (final row in tags)
              {
                'id': row.id,
                'conversationId': row.conversationId,
                'nome': row.nome,
                'cor': row.cor,
              },
          ],
          'messages': [
            for (final row in messages)
              {
                'id': row.id,
                'conversationId': row.conversationId,
                'envelopeId': row.envelopeId,
                'tagId': row.tagId,
                'position': row.position,
                'tipo': row.tipo.index,
                'conteudoTexto': row.conteudoTexto,
                'arquivoPath': row.arquivoPath,
                'arquivoNomeOriginal': row.arquivoNomeOriginal,
                'arquivoNomeExibicao': row.arquivoNomeExibicao,
                'arquivoMimeType': row.arquivoMimeType,
                'arquivoTamanhoBytes': row.arquivoTamanhoBytes,
                'data': row.data.toIso8601String(),
                'dataEditadaManualmente': row.dataEditadaManualmente,
              },
          ],
          'calendarMarks': [
            for (final mark in calendarMarks)
              {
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
          ],
          'markReminders': [
            for (final reminder in markReminders)
              {
                'id': reminder.id,
                'markId': reminder.markId,
                'offsetMinutos': reminder.offsetMinutos,
              },
          ],
        },
        onProgress: onProgress,
        onByteProgress: onByteProgress,
        onFinalizing: onFinalizing,
        isCancelled: isCancelled,
      );
      if (!await zipFile.exists() || await zipFile.length() <= 0) {
        throw StateError('O backup gerado ficou vazio.');
      }
      // Cancelar durante o último arquivo pode chegar depois da
      // última checagem da isolate: sem isto, a folha do sistema
      // abria mesmo com o usuário tendo cancelado (diálogo já
      // fechado). O finally apaga a sessão.
      if (isCancelled()) throw const BackupCancelled();

      onPrepared?.call();
      if (destination == BackupDestination.saveToDevice) {
        final uri = saveUri;
        if (uri == null) {
          throw StateError('Nenhum destino foi escolhido para salvar.');
        }
        await _writeToDestination(
          zipFile,
          uri,
          onProgress: onSaveProgress ?? (_, _) {},
          isCancelled: isCancelled,
        );
        saveCompleted = true;
        return BackupExportOutcome.savedToDevice;
      }
      final result = await shield.run(
        () => SharePlus.instance.share(
          ShareParams(
            files: [XFile(zipFile.path, mimeType: 'application/zip')],
            text: 'Backup da nota',
          ),
        ),
      );
      // Folha fechada sem enviar não é sucesso: quem chama avisa
      // que nada foi enviado, em vez de "Backup criado.".
      if (result.status == ShareResultStatus.dismissed) {
        return BackupExportOutcome.shareDismissed;
      }
      if (result.status == ShareResultStatus.unavailable) {
        throw StateError(
          'Nenhum aplicativo disponível para receber o backup.',
        );
      }
      return BackupExportOutcome.shared;
    } catch (_) {
      // Geração/gravação falhou ou cancelou: o documento vazio que
      // o seletor criou não fica no destino. O erro segue para a
      // tela avisar com a causa.
      if (destination == BackupDestination.saveToDevice &&
          !saveCompleted &&
          saveUri != null) {
        await _deleteEmptyDestination(saveUri);
      }
      rethrow;
    } finally {
      if (await sessionDir.exists()) {
        await sessionDir.delete(recursive: true);
      }
    }
  }

  /// Roda [_prepareAndWriteBackupZip] e traduz as mensagens dela:
  /// progresso (já limitado por percentual), handshake de espaço
  /// livre, cancelamento e erro nomeado. Morte da isolate sem
  /// mensagem vira erro visível, nunca retorno silencioso.
  Future<void> _runBackupIsolate({
    required Map<String, Object> args,
    required void Function(int current, int total) onProgress,
    required bool Function() isCancelled,
    void Function(int bytesDone, int bytesTotal)? onByteProgress,
    void Function()? onFinalizing,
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
        case 'bytes':
          onByteProgress?.call(
            message['done'] as int,
            message['total'] as int,
          );
          if (isCancelled()) controlPort?.send(true);
        case 'prepared':
          final required = message['requiredBytes'] as int;
          unawaited(() async {
            final free = await availableBytes();
            controlPort?.send({
              'allow': free == null || free >= required,
              'free': free ?? -1,
            });
            if (isCancelled()) controlPort?.send(true);
          }());
        case 'finalizing':
          onFinalizing?.call();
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
        _prepareAndWriteBackupZip,
        {'sendPort': messagePort.sendPort, ...args},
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
          case 'bytes':
            onProgress(
              BackupRestoreProgress(
                message: 'Extraindo arquivos do backup...',
                current: message['current'] as int,
                total: message['count'] as int,
                bytesDone: message['done'] as int,
                bytesTotal: message['total'] as int,
              ),
            );
          case 'progress':
            onProgress(
              BackupRestoreProgress(
                message: 'Extraindo arquivos do backup...',
                current: message['current'] as int,
                total: message['total'] as int,
                bytesDone: message['bytesDone'] as int? ?? 0,
                bytesTotal: message['bytesTotal'] as int? ?? 0,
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
        onByteProgress: (bytesDone, bytesTotal) {
          onProgress(
            BackupRestoreProgress(
              message: 'Movendo mídia para a biblioteca...',
              bytesDone: bytesDone,
              bytesTotal: bytesTotal,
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


  /// Ponto de entrada da restauração: backup válido restaura como
  /// sempre, SEM pergunta extra. ZIP que não é backup válido do
  /// app ou que contém entradas inseguras só vira nota se
  /// [confirmCreateNote] aprovar; cancelar não cria nada.
  /// ZIP corrompido/ilegível continua sendo erro (não há o que
  /// recuperar dele), assim como falta de espaço numa restauração
  /// válida.
  Future<ZipImportResult> importZip(
    File zip, {
    required void Function(BackupRestoreProgress progress) onProgress,
    required Future<bool> Function(ZipImportProblem problem)
    confirmCreateNote,
    required String fallbackTitle,
  }) async {
    onProgress(
      const BackupRestoreProgress(message: 'Lendo estrutura do ZIP...'),
    );
    final cache = await getApplicationCacheDirectory();
    final inspectDir = Directory(p.join(cache.path, _restoreTmp, _uuid.v4()));
    await inspectDir.create(recursive: true);
    try {
      final manifestFile = File(p.join(inspectDir.path, 'manifest.json'));
      final (entries, manifestWritten) = await _inspectZipFile(
        zip,
        manifestFile: manifestFile,
      );
      if (buildZipNotePlan(entries).isEmpty) {
        throw const FormatException(
          'O ZIP não contém arquivos nem pastas para criar uma nota.',
        );
      }
      // Pasta vazia (`media/` ao recompactar o backup) e lixo de
      // compactador não reprovam um backup legítimo; prefixo `./`
      // é normalizado antes de julgar. Traversal e link simbólico
      // continuam inseguros.
      bool ignorable(ZipEntryDescriptor entry) => isIgnorableBackupEntry(
        entry.name,
        isFile: entry.isFile,
        isSymbolicLink: entry.isSymbolicLink,
      );
      final unsafe = entries.any(
        (entry) =>
            !ignorable(entry) &&
            (entry.isSymbolicLink ||
                isUnsafeZipEntryName(
                  normalizeBackupEntryName(entry.name),
                )),
      );
      final usable = entries.where((entry) => !ignorable(entry)).toList();
      final names = usable
          .map((entry) => normalizeBackupEntryName(entry.name))
          .toSet();
      final structureOk =
          !unsafe &&
          manifestWritten &&
          names.length == usable.length &&
          usable.every(
            (entry) => entry.isFile && isSafeEntryName(entry.name),
          );
      if (structureOk) {
        var manifestValid = true;
        try {
          validateBackupManifest(
            decodeManifestBytes(await manifestFile.readAsBytes()),
            appSchema: db.schemaVersion,
          );
        } catch (_) {
          manifestValid = false;
        }
        if (manifestValid) {
          final id = await restoreBackup(zip, onProgress: onProgress);
          return ZipImportResult(ZipImportOutcome.restoredBackup, id);
        }
      }
      final problem = unsafe
          ? ZipImportProblem.unsafeEntries
          : ZipImportProblem.notValidBackup;
      if (!await confirmCreateNote(problem)) {
        return const ZipImportResult(ZipImportOutcome.cancelled);
      }
      final id = await createNoteFromZip(
        zip,
        onProgress: onProgress,
        fallbackTitle: fallbackTitle,
      );
      return ZipImportResult(ZipImportOutcome.createdNote, id);
    } finally {
      if (await inspectDir.exists()) {
        await inspectDir.delete(recursive: true);
      }
    }
  }

  /// Cria uma nota nova de qualquer ZIP: arquivos viram anotações
  /// na ordem das entradas, pastas viram envelopes aninhados
  /// (pasta vazia = envelope vazio) e a data de cada arquivo no
  /// ZIP vira a data da anotação. Título = nome do ZIP sem
  /// extensão ([fallbackTitle] se sobrar nada). Falha no meio
  /// apaga a nota criada (rollback), nunca deixa nota pela metade.
  Future<String> createNoteFromZip(
    File zip, {
    required void Function(BackupRestoreProgress progress) onProgress,
    required String fallbackTitle,
  }) async {
    onProgress(
      const BackupRestoreProgress(message: 'Lendo estrutura do ZIP...'),
    );
    final (entries, _) = await _inspectZipFile(zip);
    final plan = buildZipNotePlan(entries);
    if (plan.isEmpty) {
      throw const FormatException(
        'O ZIP não contém arquivos nem pastas para criar uma nota.',
      );
    }

    final cache = await getApplicationCacheDirectory();
    final sessionDir = Directory(p.join(cache.path, _restoreTmp, _uuid.v4()));
    final filesDir = Directory(p.join(sessionDir.path, 'files'));
    await filesDir.create(recursive: true);
    // Progresso único e monotônico: extrair N arquivos e depois
    // gravar as anotações contam na mesma barra.
    final overallTotal = plan.fileCount + plan.annotationCount;
    try {
      await _extractZipFiles(
        zip,
        plan,
        filesDir,
        onProgress: (current, bytesDone, bytesTotal) => onProgress(
          _zipExtractProgress(
            plan,
            current: current,
            bytesDone: bytesDone,
            bytesTotal: bytesTotal,
          ),
        ),
      );

      final conversation = await repo.create(
        titulo: zipNoteTitle(p.basename(zip.path), fallbackTitle),
      );
      try {
        await _insertZipPlan(
          conversationId: conversation.id,
          envelopeId: null,
          plan: plan,
          filesDir: filesDir,
          progressMessage: 'Criando nota a partir do ZIP...',
          onProgress: onProgress,
          insertedRootIds: <String>[],
        );
      } catch (_) {
        // Rollback: a nota recém-criada (e a mídia já movida para
        // a biblioteca dela) some; o temporário é apagado no
        // finally. Nada pela metade fica para trás.
        try {
          await repo.delete(conversation.id);
        } catch (_) {}
        rethrow;
      }
      onProgress(
        BackupRestoreProgress(
          message: 'Finalizando criação da nota...',
          current: overallTotal,
          total: overallTotal,
        ),
      );
      return conversation.id;
    } finally {
      if (await sessionDir.exists()) {
        await sessionDir.delete(recursive: true);
      }
    }
  }

  /// "Extrair na nota": extrai o conteúdo da pasta navegada do ZIP
  /// ([folder], `''` = ZIP inteiro) para a nota de onde ele foi
  /// aberto, no mesmo nível do ZIP ([envelopeId] dele), como
  /// anotações no fim desse nível: arquivos na ordem das entradas,
  /// pastas como envelopes aninhados (vazia = envelope vazio),
  /// datas do ZIP preservadas. Mesmo plano, mesma extração em
  /// fluxo, mesma sanitização (traversal ajustado, link simbólico
  /// ignorado) e mesmo precheck de espaço da criação de nota.
  ///
  /// [confirm] recebe o resumo e decide antes de extrair qualquer
  /// byte; recusar devolve `null` sem tocar na nota. Cancelar via
  /// [isCancelled] (durante a extração em fluxo ou a gravação) ou
  /// qualquer falha no meio faz rollback: as anotações já
  /// inseridas desta extração somem (com a mídia movida) e o erro
  /// sobe — nunca fica extração pela metade na nota.
  Future<ZipExtractResult?> extractZipIntoNote(
    File zip, {
    required String conversationId,
    String? envelopeId,
    String folder = '',
    required void Function(BackupRestoreProgress progress) onProgress,
    required Future<bool> Function(ZipExtractSummary summary) confirm,
    bool Function()? isCancelled,
  }) async {
    onProgress(
      const BackupRestoreProgress(message: 'Lendo estrutura do ZIP...'),
    );
    final (entries, _) = await _inspectZipFile(zip);
    if (isCancelled?.call() == true) throw const BackupCancelled();
    final plan = buildZipNotePlan(zipEntriesUnderFolder(entries, folder));
    if (plan.isEmpty) {
      throw FormatException(
        folder.isEmpty
            ? 'O ZIP não contém arquivos nem pastas para extrair.'
            : 'Esta pasta do ZIP não contém arquivos nem pastas '
                  'para extrair.',
      );
    }
    final summary = ZipExtractSummary(
      folder: folder,
      fileCount: plan.fileCount,
      envelopeCount: plan.envelopeCount,
      skippedCount: plan.skippedCount,
      totalBytes: plan.totalBytes,
    );
    if (!await confirm(summary)) return null;
    if (isCancelled?.call() == true) throw const BackupCancelled();

    final cache = await getApplicationCacheDirectory();
    final sessionDir = Directory(p.join(cache.path, _restoreTmp, _uuid.v4()));
    final filesDir = Directory(p.join(sessionDir.path, 'files'));
    await filesDir.create(recursive: true);
    final overallTotal = plan.fileCount + plan.annotationCount;
    final insertedRootIds = <String>[];
    try {
      await _extractZipFiles(
        zip,
        plan,
        filesDir,
        isCancelled: isCancelled,
        onProgress: (current, bytesDone, bytesTotal) => onProgress(
          _zipExtractProgress(
            plan,
            current: current,
            bytesDone: bytesDone,
            bytesTotal: bytesTotal,
          ),
        ),
      );
      await _insertZipPlan(
        conversationId: conversationId,
        envelopeId: envelopeId,
        plan: plan,
        filesDir: filesDir,
        progressMessage: 'Extraindo na nota...',
        onProgress: onProgress,
        isCancelled: isCancelled,
        insertedRootIds: insertedRootIds,
      );
      onProgress(
        BackupRestoreProgress(
          message: 'Extraindo na nota...',
          current: overallTotal,
          total: overallTotal,
        ),
      );
      return ZipExtractResult(
        summary: summary,
        firstAnnotationId: insertedRootIds.first,
      );
    } catch (_) {
      // Rollback: só o que ESTA extração inseriu (raízes e tudo
      // dentro delas) sai da nota; o resto nem é tocado.
      if (insertedRootIds.isNotEmpty) {
        try {
          await repo.deleteMessagesMany(
            insertedRootIds,
            nestedLoading: true,
          );
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (await sessionDir.exists()) {
        await sessionDir.delete(recursive: true);
      }
    }
  }

  /// Progresso da fase de extração: contagem de arquivos mais a
  /// fração por bytes (arquivo único gigante anda a barra pelos
  /// bytes, ponderado pelo peso da extração no total).
  static BackupRestoreProgress _zipExtractProgress(
    ZipNotePlan plan, {
    required int current,
    required int bytesDone,
    required int bytesTotal,
  }) {
    final overallTotal = plan.fileCount + plan.annotationCount;
    return BackupRestoreProgress(
      message: 'Extraindo arquivos do ZIP...',
      current: current,
      total: overallTotal,
      bytesDone: bytesDone,
      bytesTotal: bytesTotal,
      fractionOverride: overallTotal <= 0
          ? 1
          : bytesTotal > 0
          ? (bytesDone / bytesTotal) * (plan.fileCount / overallTotal)
          : current / overallTotal,
    );
  }

  /// Grava o plano como anotações de [conversationId] sob
  /// [envelopeId], nível a nível na ordem do plano. As raízes
  /// inseridas vão para [insertedRootIds] assim que existem (é o
  /// que o rollback apaga). Cancelamento entre níveis ou dentro
  /// de um lote ([ConversationRepository.appendMessages] devolve
  /// lista vazia) vira [BackupCancelled].
  Future<void> _insertZipPlan({
    required String conversationId,
    required String? envelopeId,
    required ZipNotePlan plan,
    required Directory filesDir,
    required String progressMessage,
    required void Function(BackupRestoreProgress progress) onProgress,
    bool Function()? isCancelled,
    required List<String> insertedRootIds,
  }) async {
    final overallTotal = plan.fileCount + plan.annotationCount;
    var inserted = 0;
    Future<void> insertChildren(
      List<ZipNoteNode> nodes,
      String? parentEnvelopeId,
      bool isRoot,
    ) async {
      if (nodes.isEmpty) return;
      if (isCancelled?.call() == true) throw const BackupCancelled();
      final base = inserted;
      final items = <NewMessage>[
        for (final node in nodes)
          if (node.isEnvelope)
            NewMessage.envelope(
              node.name,
              envelopeId: parentEnvelopeId,
              data: node.effectiveModified,
            )
          else
            NewMessage.arquivo(
              tipo: _typeForZipEntry(node.name),
              arquivo: File(p.join(filesDir.path, _tempFileName(node))),
              nomeOriginal: node.name,
              envelopeId: parentEnvelopeId,
              data: node.modified,
              // Extraído é temporário do app: move para a
              // biblioteca, sem segunda cópia.
              arquivoTemporario: true,
            ),
      ];
      final ids = await repo.appendMessages(
        conversationId,
        items,
        envelopeId: parentEnvelopeId,
        isCancelled: isCancelled,
        nestedLoading: true,
        onProgress: (done) => onProgress(
          BackupRestoreProgress(
            message: progressMessage,
            current: plan.fileCount + base + done,
            total: overallTotal,
          ),
        ),
      );
      if (ids.length != nodes.length) {
        // Lote cancelado no meio: nada deste nível entrou.
        throw const BackupCancelled();
      }
      inserted += nodes.length;
      if (isRoot) insertedRootIds.addAll(ids);
      for (var i = 0; i < nodes.length; i++) {
        if (nodes[i].isEnvelope) {
          await insertChildren(nodes[i].children, ids[i], false);
        }
      }
    }

    await insertChildren(plan.roots, envelopeId, true);
  }

  /// Tipo como no envio normal (MIME pela extensão), com `.folha`
  /// virando folha.
  static MessageType _typeForZipEntry(String name) {
    if (p.extension(name).toLowerCase() == '.folha') {
      return MessageType.folha;
    }
    return AttachmentService.inferType(name);
  }

  /// Nome físico temporário da entrada: índice + extensão segura.
  /// O nome original vive só nos metadados da anotação.
  static String _tempFileName(ZipNoteNode node) {
    final ext = p.extension(node.name);
    final safeExt = RegExp(r'^\.[A-Za-z0-9]{1,16}$').hasMatch(ext)
        ? ext.toLowerCase()
        : '';
    return '${node.entryIndex}$safeExt';
  }

  Future<(List<ZipEntryDescriptor>, bool)> _inspectZipFile(
    File zip, {
    File? manifestFile,
  }) async {
    final messagePort = ReceivePort();
    final errors = ReceivePort();
    final exit = ReceivePort();
    final result = Completer<(List<ZipEntryDescriptor>, bool)>();

    messagePort.listen((message) {
      if (message is! Map) return;
      switch (message['type']) {
        case 'done':
          if (!result.isCompleted) {
            final entries = <ZipEntryDescriptor>[
              for (final raw in message['entries'] as List)
                () {
                  final fields = (raw as List).cast<Object?>();
                  final modifiedIso = fields[4] as String;
                  return ZipEntryDescriptor(
                    name: fields[0] as String,
                    isFile: fields[1] as bool,
                    isSymbolicLink: fields[2] as bool,
                    size: fields[3] as int,
                    modified: modifiedIso.isEmpty
                        ? null
                        : DateTime.tryParse(modifiedIso),
                  );
                }(),
            ];
            result.complete((entries, message['manifestWritten'] as bool));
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

    try {
      await Isolate.spawn(
        _inspectZip,
        {
          'sendPort': messagePort.sendPort,
          'inputPath': zip.path,
          'manifestPath': manifestFile?.path ?? '',
          'maxManifestBytes': maxManifestBytes,
        },
        onError: errors.sendPort,
        onExit: exit.sendPort,
      );
      return await result.future;
    } finally {
      messagePort.close();
      errors.close();
      exit.close();
    }
  }

  Future<void> _extractZipFiles(
    File zip,
    ZipNotePlan plan,
    Directory filesDir, {
    required void Function(int current, int bytesDone, int bytesTotal)
        onProgress,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() == true) throw const BackupCancelled();
    final indexes = plan.fileEntryIndexes;
    if (indexes.isEmpty) return;
    // Nome temporário por entrada, na mesma ordem dos índices.
    final nameByIndex = <int, String>{};
    void collect(List<ZipNoteNode> nodes) {
      for (final node in nodes) {
        if (node.isEnvelope) {
          collect(node.children);
        } else {
          nameByIndex[node.entryIndex] = _tempFileName(node);
        }
      }
    }

    collect(plan.roots);

    final messagePort = ReceivePort();
    final errors = ReceivePort();
    final exit = ReceivePort();
    final result = Completer<void>();
    Isolate? isolate;

    // Cancelar mata a isolate no meio do arquivo (o progresso por
    // bytes chega a cada ~1 MB, então a resposta é imediata mesmo
    // num arquivo gigante); o parcial some com a sessão
    // temporária de quem chamou. O exit que o kill dispara não
    // vira erro porque o resultado já está completo.
    void cancelExtraction() {
      if (result.isCompleted) return;
      isolate?.kill(priority: Isolate.immediate);
      result.completeError(const BackupCancelled());
    }

    messagePort.listen((message) {
      if (message is! Map) return;
      if (isCancelled?.call() == true &&
          message['type'] != 'started') {
        cancelExtraction();
        return;
      }
      switch (message['type']) {
        case 'started':
          final controlPort = message['controlPort'] as SendPort;
          unawaited(() async {
            try {
              if (isCancelled?.call() == true) {
                controlPort.send(false);
                cancelExtraction();
                return;
              }
              // Mesma regra da restauração: sem teto arbitrário,
              // recusa só se não couber no espaço livre, e o
              // isolate recebe quantos bytes pode escrever
              // (proteção proporcional contra zip-bomb).
              const margin = 64 * 1024 * 1024;
              final declaredBytes = message['totalBytes'] as int;
              final free = await availableBytes();
              if (isCancelled?.call() == true) {
                controlPort.send(false);
                cancelExtraction();
                return;
              }
              if (free != null && free < declaredBytes + margin) {
                throw Exception(
                  'Espaço insuficiente para criar a nota a partir '
                  'do ZIP.',
                );
              }
              controlPort.send(free == null ? declaredBytes : free - margin);
            } catch (error) {
              controlPort.send(false);
              if (!result.isCompleted) result.completeError(error);
            }
          }());
        case 'bytes':
          onProgress(
            message['current'] as int,
            message['done'] as int,
            message['total'] as int,
          );
        case 'progress':
          onProgress(
            message['current'] as int,
            message['bytesDone'] as int? ?? 0,
            message['bytesTotal'] as int? ?? 0,
          );
        case 'done':
          if (!result.isCompleted) result.complete();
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

    try {
      isolate = await Isolate.spawn(
        _extractZipEntries,
        {
          'sendPort': messagePort.sendPort,
          'inputPath': zip.path,
          'outputDir': filesDir.path,
          'indexes': indexes,
          'fileNames': [for (final index in indexes) nameByIndex[index]!],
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
