import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../backup/backup_manifest.dart';
import '../backup/backup_preflight.dart';
import '../backup/zip_note_plan.dart';
import '../backup/zip_reader.dart';
import '../backup/zip_writer.dart';
import '../database/app_database.dart';
import '../database/tables.dart' show MessageType;
import '../repositories/conversation_repository.dart';
import '../repositories/new_message.dart';
import '../security/app_lock_shield.dart';
import '../security/media_crypto.dart';
import '../security/password_crypto.dart';
import '../storage/media_storage.dart';
import '../utils/format.dart';
import 'attachment_service.dart';

class BackupCancelled implements Exception {
  const BackupCancelled();
}

/// Erro de exportação com mensagem pronta para o usuário (em
/// português, traduzida na tela por fragmentos). Existe para a
/// mensagem não nascer como `StateError` aninhado — era daí que
/// vinha o "Bad state: Falha ao gerar o backup: Bad state: ..."
/// da foto: cada camada embrulhava a anterior com o `toString()`
/// dela. `toString()` aqui devolve só a mensagem.
class BackupExportException implements Exception {
  final String message;

  const BackupExportException(this.message);

  @override
  String toString() => message;
}

/// O modo com arquivo temporário bateu no limite de espaço/cota
/// do aplicativo: o ZIP temporário precisa do tamanho da nota
/// dentro do armazenamento do app, e o Android informa a cota
/// restante do app — não o espaço livre do aparelho. Hoje só
/// compartilhar chega aqui (salvar grava direto de primeira);
/// quem chama avisa e oferece salvar direto ou em partes.
class BackupSpaceLimitException extends BackupExportException {
  final int requiredBytes;

  /// Espaço que o sistema informou ao aplicativo; -1 = não lido
  /// (falha de escrita no meio, sem conferência prévia).
  final int freeBytes;

  BackupSpaceLimitException({
    required this.requiredBytes,
    required this.freeBytes,
  }) : super(
          'Espaço insuficiente no armazenamento do aplicativo para '
          'gerar o backup temporário: são necessários '
          'aproximadamente ${formatBytes(requiredBytes)}'
          '${freeBytes >= 0 ? ' e há ${formatBytes(freeBytes)} livres para o aplicativo' : ''}.',
        );
}

/// A escrita direta no destino escolhido também falhou (destino
/// sem espaço, provedor recusou, erro de escrita). O parcial no
/// destino é apagado (best-effort) antes deste erro subir.
class BackupDirectWriteException extends BackupExportException {
  /// Causa crua, sem o prefixo: quem repassa o erro entre isolates
  /// usa esta, para a mensagem final não duplicar o prefixo.
  final String cause;

  /// Verdadeiro quando a causa é falta de espaço/cota no destino:
  /// quem conhece os tamanhos (a isolate principal) remonta a
  /// causa com números via [backupDirectSpaceCause], em vez de o
  /// aviso carregar o "write failed: ENOSPC" cru do sistema.
  final bool isSpace;

  /// Verdadeiro quando o destino nem abriu (provedor recusou
  /// abrir, destino direto indisponível): nenhum byte útil foi
  /// gravado e o documento escolhido continua existindo, então
  /// quem exporta pode cair para o temporário como reserva.
  /// Depois de aberto, o arquivo antigo já foi truncado e o
  /// parcial é apagado — reserva no mesmo destino não existe;
  /// tentar de novo gera de novo.
  final bool beforeAnyBytes;

  BackupDirectWriteException(this.cause, {this.beforeAnyBytes = false})
    : isSpace = false,
      super(
        'Não foi possível gravar o backup direto no destino '
        'escolhido: $cause. O arquivo parcial foi apagado.',
      );

  BackupDirectWriteException.space({
    required int requiredBytes,
    required int allocatableBytes,
  }) : beforeAnyBytes = false,
       cause = backupDirectSpaceCause(
         requiredBytes: requiredBytes,
         allocatableBytes: allocatableBytes,
       ),
       isSpace = true,
       super(
         'Não foi possível gravar o backup direto no destino '
         'escolhido: ${backupDirectSpaceCause(requiredBytes: requiredBytes, allocatableBytes: allocatableBytes)}. '
         'O arquivo parcial foi apagado.',
       );
}

/// Causa nomeada da falta de espaço na escrita direta, com os
/// tamanhos e o caminho prático — nunca o erro cru do sistema
/// ("write failed: ENOSPC"). A cota do Android por aplicativo
/// também morde a escrita via SAF no armazenamento interno
/// compartilhado: mesmo com dezenas de GB livres no aparelho, o
/// sistema pode liberar bem menos para o aplicativo neste volume.
/// [allocatableBytes] negativo = o sistema não informou quanto
/// libera; a causa diz isso sem inventar número.
String backupDirectSpaceCause({
  required int requiredBytes,
  required int allocatableBytes,
}) {
  const caminho =
      'Escolha um destino em outro volume (cartão SD, se houver), '
      'libere espaço no aparelho ou faça o backup de uma nota menor';
  if (allocatableBytes < 0) {
    return 'o Android não liberou espaço suficiente para o '
        'aplicativo gravar o backup inteiro neste volume, e ele '
        'precisa de aproximadamente ${formatBytes(requiredBytes)}. '
        '$caminho';
  }
  return 'o Android libera aproximadamente '
      '${formatBytes(allocatableBytes)} para o aplicativo neste '
      'volume e o backup precisa de aproximadamente '
      '${formatBytes(requiredBytes)}. $caminho';
}

/// Resultado do pedido de alocação ao Android
/// (`StorageManager.getAllocatableBytes`/`allocateBytes` e, se
/// faltar, a tela do sistema `ACTION_MANAGE_STORAGE`): concedido
/// ou não, e quanto o sistema libera para o aplicativo no volume.
/// [allocatableBytes] negativo = não informado (API indisponível
/// no aparelho ou destino em outro volume).
class BackupAllocationResult {
  final bool granted;
  final int allocatableBytes;

  const BackupAllocationResult({
    required this.granted,
    required this.allocatableBytes,
  });
}

/// Uma parte do backup em lote: subconjunto de anotações cujo
/// tamanho estimado cabe no orçamento derivado do espaço que o
/// Android libera para o aplicativo no momento (com margem).
/// [oversizedNames] nomeia anotações únicas maiores que o
/// orçamento inteiro: elas formam uma parte sozinhas e são
/// declaradas, sem travar o resto do lote.
class BackupBatchPart {
  final int index;
  final int total;
  final Set<String> messageIds;
  final int estimatedBytes;
  final List<String> oversizedNames;

  const BackupBatchPart({
    required this.index,
    required this.total,
    required this.messageIds,
    required this.estimatedBytes,
    required this.oversizedNames,
  });

  String get fileName => 'nota-parte-$index-de-$total.zip';
}

/// Plano do backup em lote/partes, caminho quando a escrita
/// direta inteira não cabe na cota do aplicativo:
/// a nota é dividida em partes numeradas, cada uma um ZIP de
/// backup válido e restaurável, geradas uma por vez com pausa
/// entre elas para mover/compartilhar a parte e liberar a cota
/// antes da próxima.
///
/// Mecanismo de recomposição: todas as partes do mesmo lote
/// carregam o mesmo [batchId] e o mesmo [restoreConversationId];
/// na restauração, os ids de anotações/tags/marcações são
/// derivados de forma estável de `batchId + id original`, então
/// as partes podem ser restauradas em qualquer ordem, uma por
/// vez, recompondo a mesma nota — e restaurar a mesma parte de
/// novo não duplica nada.
class BackupBatchPlan {
  final String batchId;
  final String restoreConversationId;
  final List<BackupBatchPart> parts;

  /// Orçamento de tamanho por parte, derivado do espaço que o
  /// Android libera para o aplicativo no momento, com margem —
  /// nunca um teto fixo arbitrário.
  final int budgetBytes;

  /// Quanto o sistema informou liberar para o aplicativo quando
  /// o plano foi montado; negativo = não informado.
  final int allocatableBytes;

  const BackupBatchPlan({
    required this.batchId,
    required this.restoreConversationId,
    required this.parts,
    required this.budgetBytes,
    required this.allocatableBytes,
  });

  int get totalEstimatedBytes =>
      parts.fold(0, (sum, part) => sum + part.estimatedBytes);
}

/// Falha de escrita direta dentro da isolate de geração (abrir o
/// destino ou gravar um bloco). Viaja estruturada para a isolate
/// principal virar [BackupDirectWriteException], sem jargão.
class _DirectWriteFailure implements Exception {
  final String message;

  /// Falta de espaço/cota: a isolate principal remonta o aviso
  /// com tamanhos, sem o erro cru do sistema.
  final bool isSpace;

  const _DirectWriteFailure(this.message, {this.isSpace = false});

  @override
  String toString() => message;
}

/// Verdadeiro quando o erro é falta de espaço na escrita (cota do
/// aplicativo ou disco cheio): vira sinal nomeado de limite, em
/// vez de erro cru ou parcial fingindo sucesso.
bool _isSpaceError(Object error) {
  if (error is! FileSystemException) return false;
  if (error.osError?.errorCode == 28) return true; // ENOSPC
  final text = error.toString().toLowerCase();
  return text.contains('no space left') ||
      text.contains('not enough space') ||
      text.contains('espaço insuficiente');
}

/// Limpa o prefixo de jargão de um erro vindo da isolate
/// ("Bad state: ...", "FileSystemException: ...") para a mensagem
/// ao usuário ficar só com a causa.
String _cleanErrorMessage(String message) {
  var out = message.trim();
  for (final prefix in const ['Bad state: ', 'FileSystemException: ']) {
    if (out.startsWith(prefix)) out = out.substring(prefix.length);
  }
  return out;
}

/// Verdadeiro quando um erro vindo do lado nativo é falta de
/// espaço no destino: o canal devolve o código nomeado
/// `no_space`, e a mensagem crua do sistema ("write failed:
/// ENOSPC (No space left on device)") também é reconhecida para
/// nunca chegar ao usuário — ela vira causa nomeada com tamanhos.
bool _isNativeSpaceError(PlatformException e) {
  if (e.code == 'no_space') return true;
  final text = (e.message ?? '').toLowerCase();
  return text.contains('enospc') ||
      text.contains('no space left') ||
      text.contains('write failed');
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

/// ZIP escolhido para restaurar, aberto em fluxo pelo documento
/// do sistema (SAF): [file] aponta para o descritor aberto
/// (`/proc/self/fd/<fd>`), e a leitura/extracão anda mídia por
/// mídia sobre o arquivo original — sem copiar o ZIP inteiro para
/// o cache do aplicativo, que era o ENOSPC do file_picker ao
/// escolher um backup gigante. Só quando ler pelo descritor não
/// funciona no aparelho é que [file] é uma cópia em fluxo no cache,
/// feita depois do preflight de espaço ([copiedToCache]).
/// [close] libera o descritor e apaga a cópia, se houver.
class PickedZip {
  final File file;
  final String name;
  final int sizeBytes;
  final bool copiedToCache;
  final Future<void> Function() _close;

  const PickedZip({
    required this.file,
    required this.name,
    required this.sizeBytes,
    required this.copiedToCache,
    required Future<void> Function() close,
  }) : _close = close;

  Future<void> close() => _close();
}

/// Falta de espaço nomeada na restauração, decidida no preflight
/// antes de extrair qualquer byte de mídia.
class BackupRestoreSpaceException extends BackupExportException {
  final int requiredBytes;
  final int allocatableBytes;

  BackupRestoreSpaceException({
    required this.requiredBytes,
    required this.allocatableBytes,
  }) : super(
          'Não há espaço liberado para restaurar este ZIP inteiro '
          'de uma vez: ele precisa de aproximadamente '
          '${formatBytes(requiredBytes)}'
          '${allocatableBytes >= 0 ? ' e o Android libera aproximadamente ${formatBytes(allocatableBytes)} para o aplicativo neste volume' : ''}. '
          'Restaure as partes do lote uma por vez, libere espaço '
          'no aparelho ou mova o ZIP para outro volume (cartão SD, '
          'se houver) e tente de novo. Nada foi extraído.',
        );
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
      if ((normalizeBackupEntryName(entry.name) == 'manifest.json' ||
              normalizeBackupEntryName(entry.name) ==
                  protectedBackupManifestName) &&
          entry.size > maxManifestBytes) {
        throw const FormatException(
          'O manifesto do backup é grande demais para ser processado.',
        );
      }
      usable.add(entry);
    }

    final manifestEntries = usable
        .where(
          (entry) =>
              normalizeBackupEntryName(entry.name) == 'manifest.json' ||
              normalizeBackupEntryName(entry.name) ==
                  protectedBackupManifestName,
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
    var headerWritten = false;
    if (manifestPath.isNotEmpty) {
      final headers = entries
          .where(
            (entry) =>
                normalizeBackupEntryName(entry.name) ==
                    protectedBackupHeaderName &&
                entry.isFile &&
                !entry.isSymbolicLink,
          )
          .toList();
      if (headers.length == 1 && headers.single.size <= 1024 * 1024) {
        try {
          await reader.extractTo(
            headers.single,
            File('$manifestPath.header'),
            maxOutputBytes: 1024 * 1024,
          );
          headerWritten = true;
        } catch (_) {
          headerWritten = false;
        }
      }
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
      'headerWritten': headerWritten,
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

/// Sink da escrita direta dentro da isolate de geração: acumula
/// os bytes do ZIP em blocos de ~1 MB e manda cada bloco para a
/// isolate principal, que grava no documento escolhido (SAF) pelo
/// canal nativo e confirma. Um bloco por vez (confirmação antes
/// do próximo) = contrapressão: nada do ZIP fica em memória além
/// do bloco, qualquer que seja o tamanho do backup.
class _ChunkSink implements ZipByteSink {
  final SendPort _sendPort;
  final Future<Map<dynamic, dynamic>> Function() _nextAck;
  final bool Function() _isCancelled;
  final BytesBuilder _buffer = BytesBuilder(copy: false);

  static const _chunkBytes = 1024 * 1024;

  _ChunkSink(this._sendPort, this._nextAck, this._isCancelled);

  @override
  Future<void> write(List<int> bytes) async {
    _buffer.add(bytes);
    if (_buffer.length >= _chunkBytes) await _sendBuffer();
  }

  Future<void> _sendBuffer() async {
    if (_buffer.isEmpty) return;
    final chunk = _buffer.takeBytes();
    // TransferableTypedData: o bloco de ~1 MB muda de isolate
    // sem cópia na thread principal.
    _sendPort.send({
      'type': 'chunk',
      'bytes': TransferableTypedData.fromList([chunk]),
    });
    final ack = await _nextAck();
    if (_isCancelled()) throw const ZipWriteCancelled();
    if (ack['ok'] != true) {
      if (ack['code'] == 'cancelled') throw const ZipWriteCancelled();
      throw _DirectWriteFailure(
        _cleanErrorMessage('${ack['message'] ?? 'erro de escrita'}'),
        isSpace: ack['space'] == true,
      );
    }
  }

  @override
  Future<void> flush() => _sendBuffer();

  @override
  Future<void> close() => _sendBuffer();

  @override
  Future<void> abort() async {
    // Nada a fechar aqui: quem apaga o parcial no destino é a
    // isolate principal (abortDirect no canal nativo).
    _buffer.clear();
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
/// Dois modos de escrita, mesma geração:
/// - `temp` (compartilhar, ou reserva se o provedor recusar
///   abrir o destino direto): ZIP num arquivo
///   temporário dentro do armazenamento do aplicativo. O espaço
///   é conferido por handshake antes de escrever qualquer byte.
///   Se a conferência recusar OU a escrita falhar por espaço no
///   meio (cota do aplicativo), o sinal é `spaceLimit` — quem
///   chama avisa com a causa e oferece salvar direto/em partes.
///   Nenhum parcial
///   é compartilhado/salvo: a sessão temporária é apagada.
/// - `direct`: os bytes do ZIP vão em blocos para a isolate
///   principal gravar direto no documento escolhido (SAF), sem
///   cópia temporária dentro do app. Falha de abertura/escrita no
///   destino é `directError`, com a causa nomeada.
///
/// Progresso é limitado por percentual (no máximo ~100 avisos por
/// fase), nunca um por anotação/arquivo. Cancelamento entre
/// itens/blocos, nos dois modos.
Future<void> _prepareAndWriteBackupZip(Map<String, Object> args) async {
  final sendPort = args['sendPort']! as SendPort;
  final direct = args['mode'] == 'direct';
  final zipPath = args['zipPath']! as String;
  final basePath = args['basePath']! as String;
  final messages = (args['messages']! as List).cast<Map<dynamic, dynamic>>();
  final control = ReceivePort();
  var cancelled = false;
  final spaceReply = Completer<Map<dynamic, dynamic>>();
  final ackQueue = <Completer<Map<dynamic, dynamic>>>[];
  final sub = control.listen((message) {
    if (message == true) {
      cancelled = true;
    } else if (message is Map && message['type'] == 'chunkAck') {
      if (ackQueue.isNotEmpty) {
        ackQueue.removeAt(0).complete(message);
      }
    } else if (message is Map && !spaceReply.isCompleted) {
      spaceReply.complete(message);
    }
  });
  sendPort.send({'type': 'ready', 'controlPort': control.sendPort});
  StreamingZipWriter? writer;
  var requiredBytes = 0;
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
        throw BackupExportException(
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
        throw BackupExportException(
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
    // Backup novo é sempre formato 4, protegido ou comum: mídia,
    // tags, marcações e título em claro, só o texto cifrado
    // (cifragem de mídia revertida em 2026-12-28 por peso).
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
      // Backup em lote: parte i de N, lote e nota de destino da
      // restauração. Backup comum não tem o campo e restaura
      // como sempre.
      if (args['part'] != null) 'part': args['part'],
    };
    final manifestBytes = utf8.encode(jsonEncode(manifest));

    // Tamanho aproximado do ZIP: mídia + manifesto + diretório
    // central + margem. No modo temporário é o que a conferência
    // de espaço compara com a cota do aplicativo; no direto, é o
    // total do progresso de gravação no destino.
    requiredBytes =
        mediaBytes +
        manifestBytes.length +
        mediaEntries.length * 256 +
        1024 * 1024;
    sendPort.send({
      'type': 'prepared',
      'requiredBytes': requiredBytes,
      'mediaCount': mediaEntries.length,
      'mediaBytes': mediaBytes,
      'manifestBytes': manifestBytes.length,
    });
    final reply = await spaceReply.future;
    if (cancelled) {
      sendPort.send({'type': 'cancelled'});
      return;
    }
    if (reply['allow'] != true) {
      if (direct) {
        // Nem abrir o destino deu: escrita direta impossível,
        // com a causa que o lado nativo devolveu.
        throw _DirectWriteFailure(
          _cleanErrorMessage(
            '${reply['directError'] ?? 'destino não aceita gravação'}',
          ),
          isSpace: reply['directSpace'] == true,
        );
      }
      // Conferência prévia recusou: limite de espaço/cota antes
      // de qualquer byte. Sinal estruturado, não erro genérico.
      sendPort.send({
        'type': 'spaceLimit',
        'requiredBytes': requiredBytes,
        'freeBytes': reply['free'] as int? ?? -1,
      });
      return;
    }

    // ---- Escrita do ZIP em streaming (temporário ou direta).
    writer = direct
        ? StreamingZipWriter.toSink(
            _ChunkSink(sendPort, () {
              final ack = Completer<Map<dynamic, dynamic>>();
              ackQueue.add(ack);
              return ack.future;
            }, () => cancelled),
          )
        : await StreamingZipWriter.create(File(zipPath));
    await writer.addBytes(manifestBytes, 'manifest.json');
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
      } on _DirectWriteFailure {
        rethrow;
      } catch (error) {
        // Falta de espaço escrevendo o temporário não é arquivo
        // ilegível: é o limite que dispara a escrita direta.
        if (!direct && _isSpaceError(error)) rethrow;
        // Arquivo sumido/ilegível/mudando no meio: erro claro
        // nomeando o arquivo, nunca morte silenciosa do processo.
        throw BackupExportException(
          'Não foi possível ler o arquivo "${entry[2]}" '
          'da anotação ${i + 1} de ${mediaEntries.length}: '
          '${_cleanErrorMessage(error.toString())}',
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
    if (!direct) {
      final size = await File(zipPath).length();
      if (size <= 0) {
        throw const BackupExportException('O backup gerado ficou vazio.');
      }
      sendPort.send({'type': 'done', 'size': size});
    } else {
      sendPort.send({'type': 'done', 'size': requiredBytes});
    }
  } on ZipWriteCancelled {
    sendPort.send({'type': 'cancelled'});
  } on _DirectWriteFailure catch (error) {
    sendPort.send({
      'type': 'directError',
      'message': error.message,
      'space': error.isSpace,
    });
  } catch (error, stackTrace) {
    if (!direct && _isSpaceError(error)) {
      // Escrita do temporário bateu no limite no meio: mesmo
      // sinal da conferência prévia. O parcial é apagado por quem
      // chama; nada finge sucesso.
      sendPort.send({
        'type': 'spaceLimit',
        'requiredBytes': requiredBytes,
        'freeBytes': -1,
      });
      return;
    }
    sendPort.send({
      'type': 'error',
      'message': _cleanErrorMessage(error.toString()),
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

/// Resultado de uma tentativa de geração do ZIP do backup.
class _BackupIsolateResult {
  final bool spaceLimited;
  final int requiredBytes;
  final int freeBytes;

  const _BackupIsolateResult.done()
    : spaceLimited = false,
      requiredBytes = 0,
      freeBytes = -1;

  const _BackupIsolateResult.spaceLimit({
    required this.requiredBytes,
    required this.freeBytes,
  }) : spaceLimited = true;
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

  /// Sinal ativo de cancelamento da isolate de geração em curso:
  /// o toque em Cancelar entrega o sinal na hora, sem esperar a
  /// próxima mensagem de progresso (limitada por percentual — num
  /// arquivo gigante o percentual demora a mudar e o cancelamento
  /// ficava preso, com a trava de backup em andamento nunca
  /// liberando em tempo útil).
  void Function()? _activeExportCancel;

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
  Future<String?> pickSaveDestination({String? fileName}) {
    // Dentro do escudo: o seletor SAF põe o app em background e,
    // sem escudo, o LockOnBackground limpa a chave da nota
    // protegida recém-desbloqueada — a exportação então recusava
    // pedindo desbloqueio que a tela já tinha feito e não pedia
    // de novo (relato 2026-12-28). A folha de compartilhar já
    // rodava no escudo; o seletor de destino, não.
    return shield.run(
      () => _saveChannel.invokeMethod<String>('pick', {
        'fileName': fileName ?? backupFileName,
        'mimeType': 'application/zip',
      }),
    );
  }

  /// Escolhe o ZIP para restaurar pelo gerenciador padrão
  /// (ACTION_OPEN_DOCUMENT) e devolve o documento aberto em fluxo,
  /// sem copiar o arquivo inteiro para o cache. Null = cancelou.
  /// Erro vira [BackupExportException] nomeada, nunca
  /// PlatformException crua.
  Future<PickedZip?> pickZipForImport({
    void Function(int bytesDone, int bytesTotal)? onCopyProgress,
  }) async {
    final Map<dynamic, dynamic>? reply;
    try {
      // Escudo idem: seletor em background não pode re-bloquear
      // nota protegida aberta atrás dele.
      reply = await shield.run(
        () => _saveChannel.invokeMethod<Map<dynamic, dynamic>>('pickZip'),
      );
    } on MissingPluginException {
      throw const BackupExportException(
        'O seletor de arquivos não está disponível neste aparelho.',
      );
    } on PlatformException catch (e) {
      throw BackupExportException(
        e.code == 'no_space'
            ? 'Não há espaço liberado para abrir este ZIP neste '
                  'volume. Libere espaço ou mova o ZIP para outro '
                  'volume (cartão SD, se houver).'
            : 'Não foi possível abrir o seletor de arquivos: '
                  '${_cleanErrorMessage(e.message ?? e.code)}',
      );
    }
    if (reply == null) return null;
    final token = reply['token'] as String? ?? '';
    final name = reply['name'] as String? ?? backupFileName;
    final size = (reply['size'] as num?)?.toInt() ?? -1;
    final fdPath = reply['fdPath'] as String? ?? '';

    Future<void> closeNative() async {
      try {
        await _saveChannel
            .invokeMethod<void>('closePickedZip', {'token': token})
            .timeout(const Duration(seconds: 5));
      } catch (_) {
        // Best-effort: o descritor morre com o processo.
      }
    }

    // Caminho principal: ler direto do descritor aberto, com seek
    // no arquivo original. Confere abertura, tamanho e seek antes
    // de entregar; se o aparelho recusar, cai para a cópia em
    // fluxo com preflight — nunca para a cópia opaca do picker.
    if (fdPath.isNotEmpty) {
      try {
        final file = File(fdPath);
        final raf = await file.open();
        try {
          final length = await raf.length();
          if (length <= 0) throw const FileSystemException('vazio');
          await raf.setPosition(length - 1);
          await raf.readByte();
          await raf.setPosition(0);
        } finally {
          await raf.close();
        }
        return PickedZip(
          file: file,
          name: name,
          sizeBytes: size > 0 ? size : await file.length(),
          copiedToCache: false,
          close: closeNative,
        );
      } catch (_) {
        // Descritor não legível como arquivo neste aparelho:
        // cópia em fluxo abaixo, com preflight.
      }
    }

    // Reserva: copiar em fluxo para o cache, só depois de conferir
    // que cabe no espaço liberado (com pedido de alocação uma vez).
    if (size > 0) {
      final allocation = await requestAllocation(size);
      if (!allocation.granted) {
        await closeNative();
        throw BackupRestoreSpaceException(
          requiredBytes: size,
          allocatableBytes: allocation.allocatableBytes,
        );
      }
    }
    final cache = await getApplicationCacheDirectory();
    final copyDir = Directory(p.join(cache.path, _restoreTmp, _uuid.v4()));
    await copyDir.create(recursive: true);
    final copyFile = File(p.join(copyDir.path, 'import.zip'));
    _saveChannel.setMethodCallHandler((call) async {
      if (call.method == 'onCopyProgress') {
        final args = call.arguments as Map;
        onCopyProgress?.call(
          args['bytesDone'] as int,
          args['bytesTotal'] as int,
        );
      }
      return null;
    });
    try {
      await _saveChannel.invokeMethod<void>('copyPickedZip', {
        'token': token,
        'path': copyFile.path,
      });
    } on PlatformException catch (e) {
      await closeNative();
      try {
        await copyDir.delete(recursive: true);
      } catch (_) {}
      throw BackupExportException(
        e.code == 'no_space'
            ? 'Não há espaço liberado para copiar este ZIP para o '
                  'aplicativo. Restaure as partes do lote uma por '
                  'vez, libere espaço ou mova o ZIP para outro '
                  'volume (cartão SD, se houver).'
            : 'Não foi possível ler o ZIP escolhido: '
                  '${_cleanErrorMessage(e.message ?? e.code)}',
      );
    } finally {
      _saveChannel.setMethodCallHandler(null);
    }
    return PickedZip(
      file: copyFile,
      name: name,
      sizeBytes: size > 0 ? size : await copyFile.length(),
      copiedToCache: true,
      close: () async {
        await closeNative();
        try {
          await copyDir.delete(recursive: true);
        } catch (_) {}
      },
    );
  }

  /// Preflight de restauração: soma os tamanhos declarados das
  /// entradas e decide antes de extrair qualquer byte de mídia.
  /// Pede alocação ao Android uma vez quando aplicável; não
  /// cabendo, [BackupRestoreSpaceException] com tamanhos e
  /// caminho — nada é extraído para falhar no meio.
  Future<void> restoreSpacePreflight(
    Iterable<ZipEntryDescriptor> entries,
  ) async {
    var total = 0;
    for (final entry in entries) {
      if (entry.isFile && entry.size > 0) total += entry.size;
    }
    if (total <= 0) return;
    const margin = 64 * 1024 * 1024;
    final allocation = await requestAllocation(total + margin);
    if (!allocation.granted) {
      throw BackupRestoreSpaceException(
        requiredBytes: total,
        allocatableBytes: allocation.allocatableBytes,
      );
    }
    final free = await availableBytes();
    if (free != null && free < total + margin) {
      throw BackupRestoreSpaceException(
        requiredBytes: total,
        allocatableBytes: free,
      );
    }
  }

  /// Cancela o backup em andamento no ato: sinaliza a isolate de
  /// geração (temporária ou direta) imediatamente e para a
  /// gravação nativa no destino, se houver.
  Future<void> cancelActiveBackup() async {
    _activeExportCancel?.call();
    await cancelSaveToDevice();
  }

  /// Pede o cancelamento da gravação em andamento no destino.
  Future<void> cancelSaveToDevice() async {
    try {
      await _saveChannel
          .invokeMethod<void>('cancelWrite')
          .timeout(const Duration(seconds: 5));
    } on MissingPluginException {
      // Sem lado nativo não há gravação para cancelar.
    } on PlatformException {
      // Idem: o cancelamento é best-effort, o isCancelled decide.
    } on TimeoutException {
      // Canal sem resposta não pode pendurar o cancelamento.
    }
  }

  /// Apaga o documento vazio que o seletor do sistema criou na
  /// escolha do destino, quando a geração falha/cancela antes da
  /// gravação: arquivo vazio no destino fingindo backup é retorno
  /// silencioso. Só apaga se estiver vazio (arquivo preexistente
  /// escolhido para sobrescrever fica intacto). Best-effort.
  /// Descarta o documento vazio criado pelo seletor quando o
  /// preflight decide outro caminho (partes) antes de gravar:
  /// arquivo vazio no destino fingindo backup é retorno
  /// silencioso. Só apaga se estiver vazio.
  Future<void> discardPickedDestination(String uri) =>
      _deleteEmptyDestination(uri);

  Future<void> _deleteEmptyDestination(String uri) async {
    try {
      await _saveChannel
          .invokeMethod<void>('deleteIfEmpty', {'uri': uri})
          .timeout(const Duration(seconds: 10));
    } on MissingPluginException {
      // Sem lado nativo não há documento para limpar.
    } on PlatformException {
      // Best-effort: o erro original é o que o usuário vê.
    } on TimeoutException {
      // Best-effort também no tempo: descartar o documento vazio
      // nunca pode pendurar o fim do fluxo de backup.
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
      if (_isNativeSpaceError(e)) {
        // Espaço/cota na cópia para o destino: mesmo tipo nomeado
        // da escrita direta, para a tela oferecer o backup em
        // partes em vez de só mostrar o aviso.
        throw BackupDirectWriteException.space(
          requiredBytes: await zipFile.length(),
          allocatableBytes: -1,
        );
      }
      throw BackupExportException(
        'Não foi possível salvar o backup no destino escolhido: '
        '${_cleanErrorMessage(e.message ?? e.code)}',
      );
    } finally {
      _saveChannel.setMethodCallHandler(null);
    }
    if (isCancelled()) throw const BackupCancelled();
  }
  /// Abre o documento escolhido para a escrita direta: o lado
  /// nativo mantém o fluxo aberto e cada bloco do ZIP é gravado
  /// nele, sem arquivo temporário dentro do aplicativo.
  /// Pede alocação ao Android para gravar [requiredBytes] neste
  /// volume, uma vez por tentativa de backup: o lado nativo lê
  /// `getAllocatableBytes` do volume do armazenamento do app,
  /// chama `allocateBytes` quando cabe (o sistema pode apagar
  /// cache de outros aplicativos para abrir espaço) e, quando
  /// não cabe, abre a tela do sistema de liberar espaço
  /// (`ACTION_MANAGE_STORAGE`) e relê o valor ao voltar. Destino
  /// em outro volume (cartão SD) não passa pela cota interna e
  /// volta concedido. Sem lado nativo ou com erro do pedido, o
  /// resultado é concedido sem número: a escrita tenta como
  /// antes e um ENOSPC no meio vira aviso nomeado — o pedido
  /// nunca trava nem repete em loop.
  Future<BackupAllocationResult> requestAllocation(
    int requiredBytes, {
    String? uri,
  }) async {
    try {
      // Escudo: a tela do sistema de liberar espaço também põe o
      // app em background; sem escudo ela re-bloqueava a nota
      // protegida no meio do backup.
      final call = shield.run(
        () => _saveChannel.invokeMethod<Map<dynamic, dynamic>>(
          'requestAllocation',
          {'bytes': requiredBytes, 'uri': uri},
        ),
      );
      // Leitura pura (preflight) não pode pendurar o fluxo; pedido
      // com possível tela do sistema espera o usuário, sem timeout.
      final reply = requiredBytes <= 0
          ? await call.timeout(const Duration(seconds: 10))
          : await call;
      if (reply == null) {
        return const BackupAllocationResult(
          granted: true,
          allocatableBytes: -1,
        );
      }
      return BackupAllocationResult(
        granted: reply['granted'] == true,
        allocatableBytes: (reply['allocatableBytes'] as num?)?.toInt() ?? -1,
      );
    } on MissingPluginException {
      return const BackupAllocationResult(
        granted: true,
        allocatableBytes: -1,
      );
    } on PlatformException {
      return const BackupAllocationResult(
        granted: true,
        allocatableBytes: -1,
      );
    } on TimeoutException {
      return const BackupAllocationResult(
        granted: true,
        allocatableBytes: -1,
      );
    }
  }

  Future<void> _openDirectDestination(String uri) async {
    try {
      await _saveChannel.invokeMethod<void>('openDirect', {'uri': uri});
    } on PlatformException catch (e) {
      if (_isNativeSpaceError(e)) {
        throw BackupDirectWriteException.space(
          requiredBytes: 0,
          allocatableBytes: -1,
        );
      }
      throw BackupDirectWriteException(
        _cleanErrorMessage(e.message ?? e.code),
      );
    } on MissingPluginException {
      throw BackupDirectWriteException(
        'o destino direto não está disponível neste aparelho',
      );
    }
  }

  Future<void> _writeDirectChunk(Uint8List bytes) async {
    try {
      await _saveChannel.invokeMethod<void>('writeChunk', {
        'bytes': bytes,
      });
    } on PlatformException catch (e) {
      if (e.code == 'cancelled') throw const BackupCancelled();
      if (_isNativeSpaceError(e)) {
        throw BackupDirectWriteException.space(
          requiredBytes: 0,
          allocatableBytes: -1,
        );
      }
      throw BackupDirectWriteException(
        _cleanErrorMessage(e.message ?? e.code),
      );
    } on MissingPluginException {
      throw BackupDirectWriteException(
        'o destino direto não está disponível neste aparelho',
      );
    }
  }

  /// Fecha o fluxo direto com flush. Erro aqui (destino cheio no
  /// fechamento, provedor recusou) apaga o parcial no lado nativo
  /// e sobe como [BackupDirectWriteException].
  Future<void> _closeDirectDestination() async {
    try {
      await _saveChannel.invokeMethod<void>('closeDirect');
    } on PlatformException catch (e) {
      if (e.code == 'cancelled') throw const BackupCancelled();
      if (_isNativeSpaceError(e)) {
        throw BackupDirectWriteException.space(
          requiredBytes: 0,
          allocatableBytes: -1,
        );
      }
      throw BackupDirectWriteException(
        _cleanErrorMessage(e.message ?? e.code),
      );
    } on MissingPluginException {
      throw BackupDirectWriteException(
        'o destino direto não está disponível neste aparelho',
      );
    }
  }

  /// Aborta a escrita direta: fecha o fluxo e apaga o documento
  /// parcial no destino (best-effort — provedor pode recusar
  /// apagar, e aí o erro original é o que o usuário vê).
  Future<void> _abortDirectDestination() async {
    try {
      await _saveChannel.invokeMethod<void>('abortDirect');
    } on MissingPluginException {
      // Sem lado nativo não há fluxo para abortar.
    } on PlatformException {
      // Best-effort: o erro/cancelamento original vale.
    }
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

  /// Preflight instantâneo do backup: estima o tamanho do ZIP
  /// somando os tamanhos já registrados no banco — sem stat em
  /// cada arquivo e sem gravar byte nenhum —, consulta a cota
  /// restante e o alocável ao Android e decide o caminho de
  /// primeira (escrita direta, temporário do compartilhar ou partes),
  /// tentar, gravar gigabytes, bater na cota e só então adaptar.
  ///
  /// Anexo sem tamanho registrado entra como zero e é contado
  /// em [BackupPreflight.unknownSizeCount]: declarado, nunca
  /// varredura lenta silenciosa para descobrir. A margem da
  /// estimativa é a mesma da conferência dentro da isolate
  /// (manifesto aproximado por anotação + 1 MB), e o erro no
  /// meio continua como rede de segurança.
  Future<BackupPreflight> preflight(
    String conversationId, {
    required BackupDestination destination,
    String? saveUri,
  }) async {
    final messages = await repo.getMessageRowsRaw(conversationId);
    var estimated = 1024 * 1024;
    var unknownSizeCount = 0;
    for (final message in messages) {
      estimated += utf8.encode(message.conteudoTexto ?? '').length + 1024;
      if (message.arquivoPath != null) {
        final size = message.arquivoTamanhoBytes;
        if (size == null) {
          unknownSizeCount++;
        } else {
          estimated += size;
        }
      }
    }
    final free = await availableBytes();
    // requestAllocation(0) só lê o alocável, sem abrir a tela do
    // sistema: o pedido de verdade acontece na escrita direta.
    final allocation = await requestAllocation(0, uri: saveUri);
    final allocatable = allocation.allocatableBytes < 0
        ? null
        : allocation.allocatableBytes;
    return BackupPreflight(
      path: decideBackupPath(
        estimatedBytes: estimated,
        freeBytes: free,
        allocatableBytes: allocatable,
        saveToDevice: destination == BackupDestination.saveToDevice,
      ),
      estimatedBytes: estimated,
      freeBytes: free,
      allocatableBytes: allocatable,
      unknownSizeCount: unknownSizeCount,
    );
  }

  /// Monta o plano do backup em lote/partes: orçamento por parte
  /// derivado do espaço que o Android libera para o aplicativo
  /// neste momento — o menor entre a cota restante informada
  /// (`getAvailableBytes`) e o alocável (`getAllocatableBytes`),
  /// com margem de 20% para manifesto e variação —, nunca um
  /// teto fixo. Anotações entram na ordem da nota; envelopes
  /// ancestrais acompanham a anotação na mesma parte (a
  /// restauração deduplica). Anotação única maior que o
  /// orçamento forma uma parte sozinha e é nomeada em
  /// [BackupBatchPart.oversizedNames], sem travar o resto.
  Future<BackupBatchPlan> planBatchExport(
    String conversationId, {
    int? freeBytes,
    int? allocatableBytes,
  }) async {
    final messages = await repo.getMessageRowsRaw(conversationId);
    // Números do preflight quando quem chama já os tem: montar o
    // plano não consulta o Android de novo à toa. Sem eles,
    // consulta instantânea (requestAllocation(0) não abre tela).
    final allocationBytes =
        allocatableBytes ?? (await requestAllocation(0)).allocatableBytes;
    final free = freeBytes ?? await availableBytes();
    final budget = batchBudgetBytes(
      freeBytes: free,
      allocatableBytes: allocationBytes < 0 ? null : allocationBytes,
    );
    if (budget == null) {
      throw const BackupExportException(
        'Não foi possível saber quanto espaço o Android libera '
        'para o aplicativo, então não dá para montar as partes '
        'do backup em lote. Libere espaço no aparelho e tente '
        'de novo.',
      );
    }

    final byId = {for (final message in messages) message.id: message};
    int sizeOf(String id) {
      final message = byId[id]!;
      final mediaSize = message.arquivoTamanhoBytes ?? 0;
      return mediaSize +
          utf8.encode(message.conteudoTexto ?? '').length +
          1024;
    }

    List<String> ancestorsOf(String id) {
      final chain = <String>[];
      var parent = byId[id]?.envelopeId;
      while (parent != null && byId.containsKey(parent)) {
        chain.add(parent);
        parent = byId[parent]?.envelopeId;
      }
      return chain;
    }

    final groups = <({Set<String> ids, int bytes, List<String> oversized})>[];
    var currentIds = <String>{};
    var currentBytes = 0;
    var currentOversized = <String>[];
    void closeGroup() {
      if (currentIds.isEmpty) return;
      groups.add((
        ids: currentIds,
        bytes: currentBytes,
        oversized: currentOversized,
      ));
      currentIds = <String>{};
      currentBytes = 0;
      currentOversized = <String>[];
    }

    for (final message in messages) {
      if (currentIds.contains(message.id)) continue;
      final needed = <String>[
        message.id,
        ...ancestorsOf(message.id).where((id) => !currentIds.contains(id)),
      ];
      final neededBytes = needed.fold(0, (sum, id) => sum + sizeOf(id));
      if (currentIds.isNotEmpty && currentBytes + neededBytes > budget) {
        closeGroup();
      }
      // Recalcular depois de fechar: ancestrais podem já estar
      // na parte nova ou precisar entrar nela.
      for (final id in [message.id, ...ancestorsOf(message.id)]) {
        if (currentIds.add(id)) currentBytes += sizeOf(id);
      }
      if (sizeOf(message.id) > budget) {
        currentOversized.add(
          message.arquivoNomeExibicao ??
              message.arquivoNomeOriginal ??
              'anotação sem nome',
        );
        closeGroup();
      }
    }
    closeGroup();
    if (groups.isEmpty) {
      groups.add((ids: <String>{}, bytes: 0, oversized: <String>[]));
    }

    return BackupBatchPlan(
      batchId: _uuid.v4(),
      restoreConversationId: _uuid.v4(),
      budgetBytes: budget,
      allocatableBytes: allocationBytes,
      parts: [
        for (var i = 0; i < groups.length; i++)
          BackupBatchPart(
            index: i + 1,
            total: groups.length,
            messageIds: groups[i].ids,
            estimatedBytes: groups[i].bytes,
            oversizedNames: groups[i].oversized,
          ),
      ],
    );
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
  ///
  /// Estratégia de escrita: prioridade à abordagem direta
  /// (2026-12-28). Salvando no dispositivo, o destino já é
  /// conhecido antes de gerar, então grava direto nele de
  /// primeira — uma leitura e uma escrita, sem o processo
  /// dobrado gerar o ZIP dentro do app e copiar depois, e sem
  /// exigir o dobro da cota. O temporário vira reserva: só se o
  /// provedor recusar abrir o destino antes de qualquer byte
  /// útil ([BackupDirectWriteException.beforeAnyBytes], fora
  /// falta de espaço), com [onTemporaryFallback] avisando a
  /// troca — nunca em silêncio. Falha depois de aberto apaga o
  /// parcial e sobe com a causa: não há ZIP reaproveitável,
  /// tentar de novo gera de novo. Compartilhar continua
  /// temporário (a folha do sistema exige arquivo pronto) e o
  /// limite sobe como [BackupSpaceLimitException] para a tela
  /// avisar e oferecer salvar direto. [onDirectWrite] avisa a
  /// fase direta no diálogo. [directOnly] desliga até a reserva:
  /// parte de lote, cuja orçamento não comporta o dobro.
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
    void Function()? onDirectWrite,
    void Function(String cause)? onTemporaryFallback,
    bool directOnly = false,
    BackupBatchPlan? batchPlan,
    int? batchPartIndex,
  }) async {
    final conv = await repo.getConversationRowRaw(conversationId);
    if (conv == null) {
      throw const BackupExportException('A nota não existe mais.');
    }
    if (conv.protegidoPorSenha && !repo.isUnlocked(conversationId)) {
      throw const BackupExportException(
        'Desbloqueie a nota antes de fazer o backup.',
      );
    }
    if (directOnly && destination != BackupDestination.saveToDevice) {
      throw const BackupExportException(
        'A escrita direta só existe salvando no dispositivo.',
      );
    }

    // Backup novo vai em claro (só o texto cifrado). Legado
    // ainda cifrado decifra antes de qualquer byte do ZIP; se
    // algo continuar cifrado, recusar em vez de gerar backup
    // formato 4 com mídia ilegível sem a DEK.
    if (conv.protegidoPorSenha) {
      final remaining = await repo.decryptLegacyProtectedContent(
        conversationId,
        repo.unlockedKeyOrNull(conversationId)!,
      );
      if (remaining > 0) {
        throw const BackupExportException(
          'Ainda há mídia antiga cifrada nesta nota que não '
          'pôde ser decifrada, então o backup não foi gerado.',
        );
      }
    }

    final tags = await repo.getTagRowsRaw(conversationId);
    var messages = await repo.getMessageRowsRaw(conversationId);
    var calendarMarks = await (db.select(db.calendarMarks)
          ..where((mark) => mark.conversationId.equals(conversationId)))
        .get();
    BackupBatchPart? batchPart;
    if (batchPlan != null && batchPartIndex != null) {
      batchPart = batchPlan.parts[batchPartIndex - 1];
      final partIds = batchPart.messageIds;
      messages = messages.where((m) => partIds.contains(m.id)).toList();
      // Marcação viaja na parte da anotação dela (sem anotação,
      // na primeira): restaurar uma parte nunca referencia
      // anotação que ainda não chegou.
      calendarMarks = calendarMarks
          .where(
            (mark) => mark.messageId == null
                ? batchPart!.index == 1
                : partIds.contains(mark.messageId),
          )
          .toList();
    }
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
    final zipFile = File(
      p.join(sessionDir.path, batchPart?.fileName ?? backupFileName),
    );
    var saveCompleted = false;

    // Progresso monotônico mesmo caindo da escrita direta para
    // a reserva temporária: a segunda tentativa revarre a nota, mas o
    // contador/bytes exibidos nunca andam para trás.
    var shownCurrent = 0;
    var shownTotal = 0;
    void progressClamped(int current, int total) {
      if (total > shownTotal) shownTotal = total;
      if (current > shownCurrent) shownCurrent = current;
      onProgress(
        shownCurrent > shownTotal ? shownTotal : shownCurrent,
        shownTotal,
      );
    }

    var shownBytesDone = 0;
    var shownBytesTotal = 0;
    void byteProgressClamped(int done, int total) {
      if (total > shownBytesTotal) shownBytesTotal = total;
      if (done > shownBytesDone) shownBytesDone = done;
      onByteProgress?.call(
        shownBytesDone > shownBytesTotal
            ? shownBytesTotal
            : shownBytesDone,
        shownBytesTotal,
      );
    }

    try {
      if (isCancelled()) throw const BackupCancelled();
      // Varredura, manifesto, JSON e escrita do ZIP rodam na
      // isolate: aqui na thread principal só ficam as consultas ao
      // banco e a conversão das linhas para mapas simples. Numa
      // nota com milhares de anotações, fazer isso na thread
      // principal congelava a interface por segundos e o processo
      // podia morrer sem mensagem.
      // Conversão das linhas para mapas em fatias com respiro:
      // nota com milhares de anotações não pode ocupar a thread
      // principal de uma vez antes de a isolate assumir.
      final messageMaps = <Map<String, Object?>>[];
      for (var i = 0; i < messages.length; i++) {
        final row = messages[i];
        messageMaps.add({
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
        });
        if (i % 500 == 499) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      final isolateArgs = <String, Object>{
        'zipPath': zipFile.path,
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
        'messages': messageMaps,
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
        if (batchPlan != null && batchPart != null)
          'part': {
            'index': batchPart.index,
            'total': batchPart.total,
            'batchId': batchPlan.batchId,
            'restoreConversationId': batchPlan.restoreConversationId,
          },
      };

      Future<_BackupIsolateResult> runAttempt(String mode) {
        return _runBackupIsolate(
          args: {...isolateArgs, 'mode': mode},
          onProgress: progressClamped,
          onByteProgress: byteProgressClamped,
          onFinalizing: onFinalizing,
          isCancelled: isCancelled,
          directUri: mode == 'direct' ? saveUri : null,
          onSaveProgress: onSaveProgress,
        );
      }

      if (destination == BackupDestination.saveToDevice &&
          saveUri != null) {
        // Direto primeiro: destino conhecido, uma escrita só.
        onDirectWrite?.call();
        try {
          await runAttempt('direct');
          if (isCancelled()) throw const BackupCancelled();
          saveCompleted = true;
          return BackupExportOutcome.savedToDevice;
        } on BackupDirectWriteException catch (e) {
          // Reserva temporária só quando o destino nem abriu e
          // não é falta de espaço (temporário pediria o dobro da
          // cota, pior ainda) nem parte de lote/directOnly.
          // Depois de aberto, o parcial já foi apagado e o erro
          // sobe com a causa — sem fingir reaproveitamento.
          if (directOnly ||
              batchPart != null ||
              e.isSpace ||
              !e.beforeAnyBytes ||
              isCancelled()) {
            rethrow;
          }
          onTemporaryFallback?.call(e.cause);
        }
      } else if (directOnly) {
        throw const BackupExportException(
          'Nenhum destino foi escolhido para salvar.',
        );
      }

      // Temporário: compartilhar, ou reserva depois de o
      // provedor recusar abrir o destino direto.
      var attempt = await runAttempt('temp');
      if (attempt.spaceLimited &&
          destination != BackupDestination.saveToDevice) {
        // Compartilhar não tem escrita direta, mas tem o pedido
        // de alocação: uma vez, pelo tamanho do backup. Se o
        // Android conceder (apagando cache de outros aplicativos
        // ou depois da tela de liberar espaço), o temporário é
        // tentado de novo uma única vez; se ainda assim bater no
        // limite, o aviso de sempre oferece salvar direto ou em
        // partes. Salvando, o pedido acontece antes da escrita
        // direta, no handshake dela — nunca duas vezes.
        final allocation = await requestAllocation(attempt.requiredBytes);
        if (allocation.granted && !isCancelled()) {
          if (await zipFile.exists()) await zipFile.delete();
          attempt = await runAttempt('temp');
        }
      }
      if (attempt.spaceLimited) {
        if (destination == BackupDestination.saveToDevice) {
          // Reserva temporária bateu na cota (o direto nem abriu
          // e o temporário pede o dobro): sobe como falta de
          // espaço nomeada para a tela oferecer o lote.
          throw BackupDirectWriteException.space(
            requiredBytes: attempt.requiredBytes,
            allocatableBytes: attempt.freeBytes,
          );
        }
        // Compartilhar precisa de arquivo pronto: escrita
        // direta não existe para a folha do sistema. O limite
        // sobe nomeado para a tela avisar e oferecer salvar
        // direto — nunca trocar de destino sem o usuário saber.
        throw BackupSpaceLimitException(
          requiredBytes: attempt.requiredBytes,
          freeBytes: attempt.freeBytes,
        );
      }
      if (!await zipFile.exists() || await zipFile.length() <= 0) {
        throw const BackupExportException('O backup gerado ficou vazio.');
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
          throw const BackupExportException(
            'Nenhum destino foi escolhido para salvar.',
          );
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
        throw const BackupExportException(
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
        // Best-effort fora do caminho do retorno: apagar o
        // documento vazio não pode segurar o fim do fluxo (e a
        // trava da tela) esperando o canal nativo.
        unawaited(_deleteEmptyDestination(saveUri));
      }
      rethrow;
    } finally {
      // Limpeza best-effort fora do caminho do retorno: apagar o
      // temporário não pode pendurar um backup já finalizado nem
      // segurar a trava da tela — nem o exists() antes do delete
      // com teto. O que sobrar é limpo na inicialização.
      unawaited(() async {
        try {
          if (await sessionDir.exists()) {
            await sessionDir
                .delete(recursive: true)
                .timeout(const Duration(seconds: 30));
          }
        } catch (_) {
          // Temporário órfão é varrido na inicialização.
        }
      }());
    }
  }

  /// Roda [_prepareAndWriteBackupZip] e traduz as mensagens dela:
  /// progresso (já limitado por percentual), handshake de espaço
  /// livre/abertura do destino direto, blocos da escrita direta
  /// gravados no documento escolhido com confirmação por bloco,
  /// cancelamento e erro nomeado. Morte da isolate sem mensagem
  /// vira erro visível, nunca retorno silencioso.
  Future<_BackupIsolateResult> _runBackupIsolate({
    required Map<String, Object> args,
    required void Function(int current, int total) onProgress,
    required bool Function() isCancelled,
    void Function(int bytesDone, int bytesTotal)? onByteProgress,
    void Function()? onFinalizing,
    String? directUri,
    void Function(int bytesDone, int bytesTotal)? onSaveProgress,
  }) async {
    final direct = args['mode'] == 'direct';
    final messagePort = ReceivePort();
    final errors = ReceivePort();
    final exit = ReceivePort();
    final result = Completer<_BackupIsolateResult>();
    SendPort? controlPort;
    var directOpened = false;
    var directDone = false;
    var directBytesDone = 0;
    var directBytesTotal = 0;
    var directAllocatable = -1;
    // Blocos gravados em sequência, um por vez: a confirmação de
    // cada bloco só volta depois de gravado no destino.
    var chunkChain = Future<void>.value();

    // Cancelamento ativo: quem chama cancelActiveBackup entrega
    // o sinal à isolate neste instante, em qualquer fase.
    void cancelSignal() => controlPort?.send(true);
    _activeExportCancel = cancelSignal;

    void ackChunk(Map<String, Object?> ack) {
      controlPort?.send({'type': 'chunkAck', ...ack});
      if (isCancelled()) controlPort?.send(true);
    }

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
          directBytesTotal = required;
          unawaited(() async {
            if (direct) {
              // Escrita direta: abrir o documento escolhido é o
              // handshake. Se nem abrir der, a isolate recebe a
              // causa e devolve directError — aviso claro, sem
              // parcial fingindo sucesso.
              final uri = directUri;
              if (uri == null) {
                controlPort?.send({
                  'allow': false,
                  'directError': 'nenhum destino foi escolhido',
                });
                return;
              }
              // Antes de abrir o destino, pede alocação ao
              // Android pelo tamanho do backup, uma vez nesta
              // tentativa: a cota por aplicativo também morde a
              // escrita via SAF no volume interno, e sem o pedido
              // a gravação morria no meio com ENOSPC mesmo com
              // dezenas de GB livres no aparelho. Concedido (ou
              // destino em outro volume), abre e grava; recusado,
              // nem abre: o aviso nomeia tamanhos e caminho, e
              // quem chama pode oferecer o backup em partes.
              final allocation = await requestAllocation(
                required,
                uri: uri,
              );
              directAllocatable = allocation.allocatableBytes;
              if (!allocation.granted) {
                controlPort?.send({
                  'allow': false,
                  'directError': backupDirectSpaceCause(
                    requiredBytes: required,
                    allocatableBytes: allocation.allocatableBytes,
                  ),
                  'directSpace': true,
                });
                if (isCancelled()) controlPort?.send(true);
                return;
              }
              try {
                await _openDirectDestination(uri);
                directOpened = true;
                controlPort?.send({'allow': true});
              } on BackupDirectWriteException catch (e) {
                controlPort?.send({
                  'allow': false,
                  'directError': e.isSpace
                      ? backupDirectSpaceCause(
                          requiredBytes: required,
                          allocatableBytes: directAllocatable,
                        )
                      : e.cause,
                  'directSpace': e.isSpace,
                });
              }
            } else {
              final free = await availableBytes();
              controlPort?.send({
                'allow': free == null || free >= required,
                'free': free ?? -1,
              });
            }
            if (isCancelled()) controlPort?.send(true);
          }());
        case 'chunk':
          final bytes = (message['bytes'] as TransferableTypedData)
              .materialize()
              .asUint8List();
          chunkChain = chunkChain.then((_) async {
            try {
              if (isCancelled()) throw const BackupCancelled();
              await _writeDirectChunk(bytes);
              directBytesDone += bytes.length;
              onSaveProgress?.call(
                directBytesDone > directBytesTotal
                    ? directBytesTotal
                    : directBytesDone,
                directBytesTotal,
              );
              ackChunk({'ok': true});
            } on BackupCancelled {
              ackChunk({'ok': false, 'code': 'cancelled'});
            } on BackupDirectWriteException catch (e) {
              ackChunk({
                'ok': false,
                'message': e.isSpace
                    ? backupDirectSpaceCause(
                        requiredBytes: directBytesTotal,
                        allocatableBytes: directAllocatable,
                      )
                    : e.cause,
                'space': e.isSpace,
              });
            } catch (e) {
              ackChunk({
                'ok': false,
                'message': _cleanErrorMessage(e.toString()),
              });
            }
          });
        case 'finalizing':
          onFinalizing?.call();
        case 'spaceLimit':
          if (!result.isCompleted) {
            result.complete(
              _BackupIsolateResult.spaceLimit(
                requiredBytes: message['requiredBytes'] as int? ?? 0,
                freeBytes: message['freeBytes'] as int? ?? -1,
              ),
            );
          }
        case 'directError':
          if (!result.isCompleted) {
            result.completeError(
              message['space'] == true
                  ? BackupDirectWriteException.space(
                      requiredBytes: directBytesTotal,
                      allocatableBytes: directAllocatable,
                    )
                  : BackupDirectWriteException(
                      _cleanErrorMessage('${message['message']}'),
                      // Nem abriu: reserva temporária ainda é
                      // possível no mesmo destino.
                      beforeAnyBytes: !directOpened,
                    ),
            );
          }
        case 'cancelled':
          if (!result.isCompleted) {
            result.completeError(const BackupCancelled());
          }
        case 'done':
          if (!result.isCompleted) {
            result.complete(const _BackupIsolateResult.done());
          }
        case 'error':
          if (!result.isCompleted) {
            result.completeError(
              BackupExportException(
                'Falha ao gerar o backup: '
                '${_cleanErrorMessage('${message['message']}')}',
              ),
            );
          }
      }
    });
    errors.listen((error) {
      if (!result.isCompleted) {
        result.completeError(
          BackupExportException(
            'Falha ao gerar o backup: '
            '${_cleanErrorMessage('$error')}',
          ),
        );
      }
    });
    exit.listen((_) {
      if (!result.isCompleted) {
        result.completeError(
          const BackupExportException(
            'A geração do backup foi interrompida.',
          ),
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
      final outcome = await result.future;
      // Espera o último bloco confirmar antes de fechar o fluxo:
      // 'done' da isolate só vem depois da confirmação do bloco
      // final, mas a cadeia garante a ordem mesmo assim.
      await chunkChain;
      if (direct && directOpened) {
        try {
          await _closeDirectDestination();
        } on BackupDirectWriteException catch (e) {
          if (!e.isSpace) rethrow;
          throw BackupDirectWriteException.space(
            requiredBytes: directBytesTotal,
            allocatableBytes: directAllocatable,
          );
        }
        directDone = true;
        onSaveProgress?.call(directBytesTotal, directBytesTotal);
      }
      return outcome;
    } finally {
      // Só limpa o próprio sinal: uma tentativa nova que tomou a
      // trava não perde o cancelamento dela para o encerramento
      // tardio desta.
      if (identical(_activeExportCancel, cancelSignal)) {
        _activeExportCancel = null;
      }
      messagePort.close();
      errors.close();
      exit.close();
      if (direct && directOpened && !directDone) {
        // Erro/cancelamento no meio da escrita direta: fecha o
        // fluxo e apaga o parcial no destino.
        await _abortDirectDestination();
      }
    }
  }

  ({
    Map<String, String> conversations,
    Map<String, String> tags,
    Map<String, String> messages,
    Map<String, String> calendarMarks,
    Map<String, String> markReminders,
  })
  _stablePartIds(
    Map<String, dynamic> manifest,
    Map<String, dynamic> part,
  ) {
    final batchId = part['batchId'] as String;
    String stable(String kind, String oldId) => 'lote:$batchId:$kind:$oldId';
    Map<String, String> mapOf(String key, String kind) => {
      for (final raw in (manifest[key] as List? ?? const []))
        (raw as Map)['id'] as String: stable(
          kind,
          (raw)['id'] as String,
        ),
    };
    final conversation = Map<String, dynamic>.from(
      manifest['conversation'] as Map,
    );
    return (
      conversations: {
        conversation['id'] as String:
            part['restoreConversationId'] as String,
      },
      tags: mapOf('tags', 'tag'),
      messages: mapOf('messages', 'msg'),
      calendarMarks: mapOf('calendarMarks', 'mark'),
      markReminders: mapOf('markReminders', 'reminder'),
    );
  }

  /// Decifra o conteúdo legado de um backup formato 5 já
  /// extraído para o temporário: tags/marcações do manifesto e
  /// mídia ENVM1, usando a chave da senha conferida e a DEK
  /// embrulhada que viaja no manifesto. A mídia decifra no
  /// próprio temporário (descartável), sem dobrar o espaço de
  /// arquivo gigante. Remove a DEK do manifesto para ela não
  /// voltar ao disco da nota restaurada.
  Future<void> _decryptLegacyBackupContent({
    required Map<String, dynamic> manifest,
    required Map<String, File> extractedMedia,
    required List<int> passwordKey,
    required void Function(BackupRestoreProgress progress) onProgress,
    bool Function()? isCancelled,
  }) async {
    Future<String?> decodeField(Object? value) async {
      if (value is! String ||
          !PasswordCrypto.looksEncrypted(value)) {
        return value as String?;
      }
      return PasswordCrypto.decryptField(value, passwordKey);
    }

    for (final raw in manifest['tags'] as List) {
      final tag = raw as Map;
      tag['nome'] = await decodeField(tag['nome']);
      tag['cor'] = await decodeField(tag['cor']);
    }
    for (final raw in (manifest['calendarMarks'] as List? ?? const [])) {
      final mark = raw as Map;
      mark['titulo'] = await decodeField(mark['titulo']);
      mark['descricao'] = await decodeField(mark['descricao']);
    }

    final conversation = manifest['conversation'] as Map;
    final wrapped = conversation.remove('chaveMidiaCifrada') as String?;
    final extractedFiles = extractedMedia.values.toList();
    final encryptedFlags =
        await MediaCrypto.scanEncryptedInBackground([
          for (final file in extractedFiles) file.path,
        ]);
    final encrypted = <File>[
      for (var i = 0; i < extractedFiles.length; i++)
        if (encryptedFlags[i]) extractedFiles[i],
    ];
    if (encrypted.isEmpty) return;
    if (wrapped == null || wrapped.isEmpty) {
      throw const BackupExportException(
        'Este backup protegido está incompleto e não pode '
        'ser restaurado.',
      );
    }
    final dek = base64Decode(
      await PasswordCrypto.decryptField(wrapped, passwordKey),
    );
    // Decifragem em isolate: AES-GCM em Dart puro na thread
    // principal travava a interface (ANR 2026-12-28). Cancelar
    // mata a isolate; o parcial é temporário descartável.
    onProgress(
      BackupRestoreProgress(
        message: 'Decifrando mídia do backup protegido...',
        current: 0,
        total: encrypted.length,
      ),
    );
    final List<String?> errors;
    try {
      errors = await MediaCrypto.decryptFilesInBackground(
        jobs: [
          for (final file in encrypted)
            (source: file.path, destination: file.path, inPlace: true),
        ],
        key: dek,
        isCancelled: isCancelled,
        onFileProgress: (done, total) => onProgress(
          BackupRestoreProgress(
            message: 'Decifrando mídia do backup protegido...',
            current: done,
            total: total,
          ),
        ),
      );
    } on MediaCryptoCancelled {
      throw const BackupCancelled();
    }
    for (final error in errors) {
      if (error != null) {
        throw BackupExportException(
          'Não foi possível decifrar a mídia deste backup '
          'protegido: ${_cleanErrorMessage(error)}',
        );
      }
    }
  }

  Future<String> restoreBackup(
    File zip, {
    required void Function(BackupRestoreProgress progress) onProgress,
    bool Function()? isCancelled,
    List<int>? manifestKey,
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
      Isolate? extractIsolate;
      void cancelExtraction() {
        if (result.isCompleted) return;
        extractIsolate?.kill(priority: Isolate.immediate);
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
                if (isCancelled?.call() == true) {
                  throw const BackupCancelled();
                }
                final allocation = await requestAllocation(
                  declaredBytes + margin,
                );
                if (!allocation.granted) {
                  throw BackupRestoreSpaceException(
                    requiredBytes: declaredBytes,
                    allocatableBytes: allocation.allocatableBytes,
                  );
                }
                final free = await availableBytes();
                if (free != null && free < declaredBytes + margin) {
                  throw BackupRestoreSpaceException(
                    requiredBytes: declaredBytes,
                    allocatableBytes: free,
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
          result.completeError(
            BackupExportException(
              'Falha ao ler o ZIP: ${_cleanErrorMessage(error.toString())}',
            ),
          );
        }
      });
      exit.listen((_) {
        if (!result.isCompleted) {
          result.completeError(
            const BackupExportException(
            'O processamento do ZIP foi interrompido.',
          ),
          );
        }
      });

      List<String> fileNames;
      try {
        extractIsolate = await Isolate.spawn(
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
      if (isCancelled?.call() == true) {
        throw const BackupCancelled();
      }
      var manifestBytes = await manifestFile.readAsBytes();
      if (manifestKey != null) {
        // Manifesto cifrado do backup protegido: decifra só com
        // a chave da senha conferida antes da extração.
        manifestBytes = await MediaCrypto.decryptBytesInBackground(
          manifestBytes,
          manifestKey,
        );
      }
      final manifest = validateBackupManifest(
        decodeManifestBytes(manifestBytes),
        appSchema: db.schemaVersion,
      );

      final extractedMedia = <String, File>{};
      for (final name in fileNames) {
        extractedMedia[name] = File(p.join(mediaDir.path, name));
      }

      if (manifestKey != null) {
        // Backup protegido legado (formato 5): decifra tags,
        // marcações e mídia extraída antes de gravar, para a
        // nota nascer protegida com mídia em claro e sem DEK.
        // Falha aqui não cria nota nenhuma (temporário apagado
        // no finally).
        await _decryptLegacyBackupContent(
          manifest: manifest,
          extractedMedia: extractedMedia,
          passwordKey: manifestKey,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
      }

      // Parte de backup em lote: ids derivados de forma estável
      // de lote + id original, e a nota de destino é a mesma em
      // todas as partes — restaurar em qualquer ordem, uma por
      // vez, recompõe a mesma nota; repetir uma parte não
      // duplica (o repositório pula o que já existe). Backup
      // comum ganha ids novos, como sempre.
      final partRaw = manifest['part'];
      final isPart = partRaw is Map;
      final mapped = isPart
          ? _stablePartIds(manifest, Map<String, dynamic>.from(partRaw))
          : remapBackupIds(manifest, _uuid.v4);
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
        mergePart: isPart,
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
    bool Function()? isCancelled,
    String? zipName,
    Future<String?> Function()? askBackupPassword,
  }) async {
    onProgress(
      const BackupRestoreProgress(message: 'Lendo estrutura do ZIP...'),
    );
    final cache = await getApplicationCacheDirectory();
    final inspectDir = Directory(p.join(cache.path, _restoreTmp, _uuid.v4()));
    await inspectDir.create(recursive: true);
    try {
      final manifestFile = File(p.join(inspectDir.path, 'manifest.json'));
      final (entries, manifestWritten, protectedHeader) =
          await _inspectZipFile(
        zip,
        manifestFile: manifestFile,
      );
      if (isCancelled?.call() == true) {
        throw const BackupCancelled();
      }
      // Preflight antes de extrair qualquer byte de mídia: só a
      // estrutura/manifesto foram lidos até aqui.
      onProgress(
        const BackupRestoreProgress(
          message: 'Verificando espaço livre...',
        ),
      );
      await restoreSpacePreflight(entries);
      if (isCancelled?.call() == true) {
        throw const BackupCancelled();
      }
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
      // Backup protegido legado (formato 5, não mais gerado):
      // cabeçalho público + manifesto cifrado + mídia cifrada.
      // Pede a senha da nota de origem ANTES de extrair mídia;
      // senha errada ou cancelamento não extrai nem cria nada.
      if (protectedHeader != null &&
          protectedHeader['protected'] == true &&
          names.contains(protectedBackupManifestName) &&
          !unsafe &&
          names.length == usable.length &&
          usable.every(
            (entry) => entry.isFile && isSafeEntryName(entry.name),
          )) {
        final salt = protectedHeader['salt'] as String?;
        final expectedHash = protectedHeader['senhaHash'] as String?;
        if (salt == null || expectedHash == null) {
          throw const BackupExportException(
            'Este backup protegido está incompleto e não pode '
            'ser restaurado.',
          );
        }
        final password = await askBackupPassword?.call();
        if (password == null) {
          return const ZipImportResult(ZipImportOutcome.cancelled);
        }
        final key = await PasswordCrypto.deriveKeyInIsolate(
          password: password,
          saltBase64: salt,
        );
        final actualHash = await PasswordCrypto.hashKey(key);
        if (!PasswordCrypto.constantTimeEquals(
          actualHash,
          expectedHash,
        )) {
          throw const BackupExportException(
            'Senha incorreta para este backup protegido. '
            'Nada foi extraído.',
          );
        }
        final id = await restoreBackup(
          zip,
          onProgress: onProgress,
          isCancelled: isCancelled,
          manifestKey: key,
        );
        return ZipImportResult(ZipImportOutcome.restoredBackup, id);
      }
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
          final id = await restoreBackup(
            zip,
            onProgress: onProgress,
            isCancelled: isCancelled,
          );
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
        isCancelled: isCancelled,
        spacePreflightDone: true,
        zipName: zipName,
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
    bool Function()? isCancelled,
    bool spacePreflightDone = false,
    String? zipName,
  }) async {
    onProgress(
      const BackupRestoreProgress(message: 'Lendo estrutura do ZIP...'),
    );
    final (entries, _, _) = await _inspectZipFile(zip);
    final plan = buildZipNotePlan(entries);
    if (plan.isEmpty) {
      throw const FormatException(
        'O ZIP não contém arquivos nem pastas para criar uma nota.',
      );
    }
    if (isCancelled?.call() == true) throw const BackupCancelled();
    if (!spacePreflightDone) {
      onProgress(
        const BackupRestoreProgress(
          message: 'Verificando espaço livre...',
        ),
      );
      await restoreSpacePreflight(entries);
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
        isCancelled: isCancelled,
      );

      final conversation = await repo.create(
        titulo: zipNoteTitle(
          zipName ?? p.basename(zip.path),
          fallbackTitle,
        ),
      );
      try {
        await _insertZipPlan(
          conversationId: conversation.id,
          envelopeId: null,
          plan: plan,
          filesDir: filesDir,
          progressMessage: 'Criando nota a partir do ZIP...',
          onProgress: onProgress,
          isCancelled: isCancelled,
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
    final (entries, _, _) = await _inspectZipFile(zip);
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

  Future<(List<ZipEntryDescriptor>, bool, Map<String, dynamic>?)>
  _inspectZipFile(
    File zip, {
    File? manifestFile,
  }) async {
    final messagePort = ReceivePort();
    final errors = ReceivePort();
    final exit = ReceivePort();
    final result =
        Completer<(List<ZipEntryDescriptor>, bool, Map<String, dynamic>?)>();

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
            result.complete((
              entries,
              message['manifestWritten'] as bool,
              message['headerWritten'] == true
                  ? const <String, dynamic>{'present': true}
                  : null,
            ));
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
        result.completeError(
          BackupExportException(
            'Falha ao ler o ZIP: ${_cleanErrorMessage(error.toString())}',
          ),
        );
      }
    });
    exit.listen((_) {
      if (!result.isCompleted) {
        result.completeError(
          const BackupExportException(
            'O processamento do ZIP foi interrompido.',
          ),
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
      final inspected = await result.future;
      Map<String, dynamic>? header;
      if (inspected.$3 != null && manifestFile != null) {
        try {
          final decoded = jsonDecode(
            await File('${manifestFile.path}.header').readAsString(),
          );
          if (decoded is Map) {
            header = Map<String, dynamic>.from(decoded);
          }
        } catch (_) {
          header = null;
        }
      }
      return (inspected.$1, inspected.$2, header);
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
                throw BackupRestoreSpaceException(
                  requiredBytes: declaredBytes,
                  allocatableBytes: free,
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
        result.completeError(
          BackupExportException(
            'Falha ao ler o ZIP: ${_cleanErrorMessage(error.toString())}',
          ),
        );
      }
    });
    exit.listen((_) {
      if (!result.isCompleted) {
        result.completeError(
          const BackupExportException(
            'O processamento do ZIP foi interrompido.',
          ),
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
    // Cache decifrado legado não sobrevive à reabertura do
    // app (sessão nova, notas bloqueadas).
    await storage.clearDecryptedCache();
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
