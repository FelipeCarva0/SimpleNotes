import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';
import '../folha/folha_thumbnail.dart';
import '../providers/conversation_providers.dart' show mediaStorageProvider;
import '../database/tables.dart' show MessageType;
import '../models/message.dart';
import '../storage/media_storage.dart';

/// Sprint 7 (7.5) — compartilhamento para outros apps via share sheet do
/// sistema (share_plus).
///
/// Estratégia:
/// - Copia cada arquivo de origem para `share_tmp/<uuid>/` com o **nome de
///   exibição** (o disco tem `<uuid>.<ext>`), resolvendo colisões
///   (`nome (2).ext`) e sanitizando caracteres proibidos.
/// - **Folha (Sprint 25):** em vez do `.folha`, exporta um **PNG da área
///   com conteúdo**, com o lado maior limitado a
///   [folhaExportMaxDimension] px (teto de resolução) e o nome de
///   exibição com extensão `.png`. Se a renderização falhar (folha vazia
///   ou arquivo inválido), cai no fluxo comum e compartilha o próprio
///   `.folha`. Não há exportação em PDF: o projeto não tem dependência
///   de geração de PDF e a Sprint 25 não acrescenta dependência nova.
/// - Junta os textos das anotações (na ordem de `position`) e passa como
///   `text` para o share. Cada app de destino decide o que fazer (legenda,
///   etc.).
/// - `Share.shareXFiles` fora do `AppLockShield` — quem chama deve envolver
///   em `shield.run(...)`. Explicação: o `AppLockShield` é específico do
///   app; aqui a regra fica explícita no chamador (`ChatScreen`).
/// - `finally`: apaga a pasta `share_tmp/<uuid>/` inteira.
///
/// **Preparar ≠ compartilhar:** [ShareService.prepareShare] faz só o
/// trabalho (materializar arquivos, exportar Folha) e devolve uma
/// [PreparedShare]; [ShareService.sharePrepared] abre a folha do
/// sistema e espera o usuário. Quem mostra aviso de carregamento
/// ("Preparando compartilhamento...") envolve SÓ a preparação — a
/// espera na folha não é carregamento e, no Android, o resultado do
/// share_plus pode demorar a voltar, o que deixava a pílula travada
/// na tela mesmo depois de o usuário cancelar.
///
/// Nenhum arquivo é compartilhado por referência; cópia é descartada.
/// A varredura de abertura (`cleanupOrphans`) cobre o caso de o app ter
/// sido morto no meio do share.
class ShareService {
  final MediaStorage storage;

  /// Base dos temporários (documentos do app; injetável em testes).
  final Future<Directory> Function() _baseDirProvider;

  /// Abertura da folha do sistema (injetável em testes).
  final Future<ShareResult> Function(ShareParams params) _shareFn;

  /// Espaço livre para a cópia temporária (injetável em testes).
  final Future<int?> Function() _availableBytesProvider;

  ShareService(
    this.storage, {
    Future<Directory> Function()? baseDirProvider,
    Future<ShareResult> Function(ShareParams params)? shareFn,
    Future<int?> Function()? availableBytesProvider,
  }) : _baseDirProvider = baseDirProvider ?? getApplicationDocumentsDirectory,
       _shareFn = shareFn ?? SharePlus.instance.share,
       _availableBytesProvider =
           availableBytesProvider ?? storage.availableBytes;

  static const _tmpFolder = 'share_tmp';
  final _uuid = const Uuid();

  /// Quantos arquivos a preparação vai materializar (anexos com
  /// caminho; texto não conta). É o total do progresso da pílula.
  static int shareFileCount(List<Message> messages) => messages
      .where((m) => m.tipo != MessageType.texto && m.arquivoPath != null)
      .length;

  /// Resolve os arquivos físicos das [messages] de anexo. Devolve pares
  /// (arquivo, nomeOriginal) já renomeados para o nome de exibição.
  /// [onProgress] é chamado após cada arquivo processado (copiado,
  /// exportado ou pulado por indisponível), com (concluídos, total).
  Future<List<_ShareFile>> _materialize(
    List<Message> messages,
    Directory dir, {
    void Function(int done, int total)? onProgress,
    void Function(int bytesDone, int bytesTotal)? onByteProgress,
  }) async {
    final total = shareFileCount(messages);
    var done = 0;
    void tick() {
      done++;
      onProgress?.call(done, total);
    }

    // Varredura primeiro: tamanhos para o precheck de espaço e
    // para o progresso por bytes. Arquivo sumido do disco é
    // pulado (conta no progresso), como sempre foi.
    final pending = <(Message, File, int)>[];
    var totalBytes = 0;
    for (final m in messages) {
      if (m.tipo == MessageType.texto) continue;
      final relPath = m.arquivoPath;
      if (relPath == null) continue;
      final src = await storage.resolve(relPath);
      if (!await src.exists()) {
        tick();
        continue;
      }
      final size = await src.length();
      pending.add((m, src, size));
      totalBytes += size;
    }

    // Compartilhar duplica o arquivo no temporário: sem espaço
    // para a cópia, recusa ANTES com mensagem clara — antes a
    // cópia falhava no meio, o arquivo sumia do share em silêncio
    // e o usuário compartilhava sem ele (ou nada).
    if (totalBytes > 0) {
      final free = await _availableBytesProvider();
      if (free != null && free < totalBytes) {
        throw Exception(
          'Espaço insuficiente para compartilhar: os arquivos '
          'somam ${(totalBytes / (1024 * 1024)).toStringAsFixed(0)} MB '
          'e há ${(free / (1024 * 1024)).toStringAsFixed(0)} MB livres.',
        );
      }
    }

    final used = <String>{};
    final out = <_ShareFile>[];
    var copiedBytes = 0;
    for (final (m, src, size) in pending) {
      try {
        // Sprint 25: a folha é compartilhada como PNG exportado (área
        // com conteúdo, com teto de resolução), não como `.folha`. Se a
        // exportação falhar, cai no fluxo comum abaixo e compartilha o
        // próprio `.folha`.
        if (m.tipo == MessageType.folha) {
          var exported = false;
          final png = await renderFolhaExportPng(storage, m);
          if (png != null) {
            final safe = _sanitize(folhaExportFileName(m));
            final uniqueName = _uniqueName(safe, used);
            used.add(uniqueName);
            final dest = File(p.join(dir.path, uniqueName));
            try {
              await dest.writeAsBytes(png, flush: true);
              out.add(_ShareFile(file: dest, displayName: uniqueName));
              exported = true;
            } catch (_) {
              // Falha ao gravar o PNG: segue para o fluxo comum abaixo.
              if (await dest.exists()) {
                try {
                  await dest.delete();
                } catch (_) {}
              }
            }
          }
          if (exported) {
            copiedBytes += size;
            onByteProgress?.call(copiedBytes, totalBytes);
            continue;
          }
        }

        final display = m.arquivoNomeExibicao?.trim().isNotEmpty == true
            ? m.arquivoNomeExibicao!.trim()
            : m.arquivoNomeOriginal?.trim().isNotEmpty == true
                ? m.arquivoNomeOriginal!.trim()
                : p.basename(src.path);

        final safe = _sanitize(display);
        final uniqueName = _uniqueName(safe, used);
        used.add(uniqueName);

        final dest = File(p.join(dir.path, uniqueName));
        try {
          // Cópia em streaming com progresso por bytes: arquivo
          // único de vários GB avança a pílula em vez de ficar
          // parada na contagem (e nada é lido inteiro em memória).
          final baseBytes = copiedBytes;
          await MediaStorage.copyStreaming(src, dest, size, (fileDone, _) {
            onByteProgress?.call(baseBytes + fileDone, totalBytes);
          });
          if (await dest.length() != size) {
            throw FileSystemException(
              'Cópia incompleta para compartilhar',
              src.path,
            );
          }
          out.add(_ShareFile(file: dest, displayName: uniqueName));
        } catch (e) {
          // Falha de cópia NÃO é arquivo indisponível: compartilhar
          // sem ele em silêncio é pior que não compartilhar.
          // Parcial apagado e erro claro nomeando o arquivo.
          try {
            if (await dest.exists()) await dest.delete();
          } catch (_) {}
          throw Exception(
            'Não foi possível preparar o arquivo "$display" '
            'para compartilhar: $e',
          );
        }
        copiedBytes += size;
        onByteProgress?.call(copiedBytes, totalBytes);
      } finally {
        tick();
      }
    }

    return out;
  }

  /// Sanitiza nome de exibição. Mantém a extensão; proíbe `/`, `\0`,
  /// `/`, `\` (Windows/Linux/Android) e controla tamanho em 120 chars.
  String _sanitize(String name) {
    var base = name.replaceAll(RegExp(r'[\\/\x00-\x1F]'), '_');
    if (base.length > 120) {
      final ext = p.extension(base);
      final stem = base.substring(0, base.length - ext.length);
      base = stem.substring(0, 120 - ext.length) + ext;
    }
    return base.isEmpty ? 'arquivo' : base;
  }

  /// Resolve colisões `nome (2).ext`, `nome (3).ext` etc.
  String _uniqueName(String name, Set<String> used) {
    if (!used.contains(name)) return name;
    final ext = p.extension(name);
    final stem = p.basenameWithoutExtension(name);
    var i = 2;
    while (true) {
      final candidate = '$stem ($i)$ext';
      if (!used.contains(candidate)) return candidate;
      i++;
    }
  }

  /// Prepara o compartilhamento: junta os textos (ordem de `position`,
  /// uma linha em branco entre eles) e materializa os arquivos em
  /// `share_tmp/<uuid>/`. NÃO abre a folha do sistema.
  ///
  /// É esta fase — e só ela — que o aviso "Preparando
  /// compartilhamento..." deve cobrir, com [onProgress] alimentando a
  /// barra arquivo a arquivo. Quem chama deve depois passar o
  /// resultado a [sharePrepared] (que limpa a pasta ao fim) ou chamar
  /// [PreparedShare.dispose] se desistir.
  Future<PreparedShare> prepareShare(
    List<Message> messages, {
    void Function(int done, int total)? onProgress,
    void Function(int bytesDone, int bytesTotal)? onByteProgress,
  }) async {
    final texts = <String>[];
    for (final m in messages) {
      if (m.tipo == MessageType.texto) {
        final t = m.conteudoTexto;
        if (t != null && t.trim().isNotEmpty) texts.add(t);
      }
    }
    final joinedText = texts.isEmpty ? null : texts.join('\n\n');

    final base = await _baseDirProvider();
    final dir = Directory(p.join(base.path, _tmpFolder, _uuid.v4()));
    await dir.create(recursive: true);
    try {
      final files = await _materialize(
        messages,
        dir,
        onProgress: onProgress,
        onByteProgress: onByteProgress,
      );
      return PreparedShare._(
        text: joinedText,
        files: files.map((f) => f.file).toList(),
        dir: dir,
      );
    } catch (_) {
      // Preparação falhou: não deixa temporário órfão.
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
      rethrow;
    }
  }

  /// Abre a folha do sistema com o que [prepareShare] materializou e
  /// espera o usuário escolher/cancelar. A pasta temporária só é
  /// apagada DEPOIS que a folha fecha (o app destino ainda pode estar
  /// lendo os arquivos), no `finally`.
  ///
  /// Devolve o `ShareResult` do share_plus. Cancelar não é erro.
  /// Sessão vazia (sem arquivo e sem texto) não abre folha vazia.
  Future<ShareResult> sharePrepared(PreparedShare prepared) async {
    try {
      if (prepared.isEmpty) {
        return const ShareResult('', ShareResultStatus.dismissed);
      }
      if (prepared.files.isEmpty) {
        return await _shareFn(ShareParams(text: prepared.text!));
      }
      return await _shareFn(
        ShareParams(
          files: prepared.files.map((f) => XFile(f.path)).toList(),
          text: prepared.text,
        ),
      );
    } finally {
      await prepared.dispose();
    }
  }

  /// Atalho preparar + compartilhar, sem aviso de carregamento.
  /// Quem quer a pílula de preparação usa [prepareShare] +
  /// [sharePrepared] separados (ver doc da classe).
  Future<ShareResult> shareMessages(List<Message> messages) async {
    final prepared = await prepareShare(messages);
    return sharePrepared(prepared);
  }

  /// Sprint 7 (7.5) — varre `share_tmp/` na abertura do app e apaga as
  /// sessões antigas (mais de 1 h). Cobre o caso de o processo ter
  /// morrido durante o share (invariante 19) sem apagar um share
  /// começado logo após a abertura.
  Future<void> cleanupOrphans() async {
    final base = await _baseDirProvider();
    final dir = Directory(p.join(base.path, _tmpFolder));
    if (!await dir.exists()) return;
    final cutoff = DateTime.now().subtract(const Duration(hours: 1));
    await for (final entity in dir.list()) {
      try {
        final stat = await entity.stat();
        if (!stat.modified.isBefore(cutoff)) continue;
        await entity.delete(recursive: true);
      } catch (_) {
        // Best-effort.
      }
    }
  }
}

/// Compartilhamento já materializado, aguardando a folha do sistema.
/// A pasta temporária vive até [dispose] (chamado por
/// [ShareService.sharePrepared] ao fechar a folha).
class PreparedShare {
  /// Textos juntados, ou null se nenhum.
  final String? text;

  /// Arquivos copiados para `share_tmp/<uuid>/`, com nome de exibição.
  final List<File> files;

  final Directory _dir;
  bool _disposed = false;

  PreparedShare._({required this.text, required this.files, required Directory dir})
      : _dir = dir;

  bool get isEmpty => files.isEmpty && text == null;

  /// Apaga a pasta temporária. Idempotente, best-effort (a varredura
  /// de abertura cobre o que sobrar).
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      if (await _dir.exists()) await _dir.delete(recursive: true);
    } catch (_) {
      // Best-effort: se falhar, a varredura de abertura cobre depois.
    }
  }
}

class _ShareFile {
  final File file;
  final String displayName;
  const _ShareFile({required this.file, required this.displayName});
}

/// Provider do [ShareService]. Depende do `MediaStorage` já fornecido.
final shareServiceProvider = Provider<ShareService>(
  (ref) => ShareService(ref.watch(mediaStorageProvider)),
);
