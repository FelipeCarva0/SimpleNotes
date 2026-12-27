import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Rascunho da folha lido do store: manifesto + bytes das imagens
/// embutidas (por nome de arquivo dentro do ZIP).
typedef FolhaDraft = ({
  String manifest,
  Map<String, Uint8List> images,
});

/// Sprint 23 (RF27 — Folha I) — rascunho do editor de folha.
/// Sprint 24 (RF27 — Folha II) — o rascunho passa a guardar também os
/// bytes das imagens embutidas, senão uma folha com imagens perderia
/// as imagens ao fechar o editor sem salvar.
///
/// Mesmo papel do `EditDraftStore` (Sprint 11) para o editor de texto:
/// guarda o manifesto da folha em edição para recuperá-lo se o editor
/// fechar sem salvar.
///
/// Invariante 67: em nota protegida, o rascunho **não é gravado em
/// disco** — fica só em memória (mapa estático) e se perde com a morte
/// do processo. Em nota não protegida, também vai para disco
/// (`<support>/folha_drafts/<chave>/manifest.json` +
/// `<support>/folha_drafts/<chave>/images/<nome>`), então sobrevive ao
/// fechamento do app.
class FolhaDraftStore {
  static final Map<String, String> _memory = {};
  static final Map<String, Map<String, Uint8List>> _memoryImages = {};

  static Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory(p.join(base.path, 'folha_drafts'));
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  static String _safeKey(String key) =>
      key.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

  /// Nome de arquivo de imagem seguro dentro da pasta do rascunho
  /// (nomes são gerados pelo editor, mas nunca se confia neles para
  /// montar caminho).
  static String _safeImageName(String name) {
    final base = p.basename(name);
    return base.isEmpty ? 'imagem' : base;
  }

  /// Pasta do rascunho [key]: `manifest.json` + `images/<nome>`.
  /// (Antes da Sprint 24 o manifesto ficava num único arquivo
  /// `<chave>.draft`; esse arquivo legado ainda é lido como fallback
  /// e apagado no [delete].)
  static Future<Directory> _draftDir(String key) async =>
      Directory(p.join((await _dir()).path, _safeKey(key)));

  static Future<File> _legacyFile(String key) async =>
      File(p.join((await _dir()).path, '${_safeKey(key)}.draft'));

  /// Guarda o manifesto JSON e os bytes das imagens. [persistToDisk]
  /// é false em nota protegida (invariante 67).
  static Future<void> save(
    String key,
    String manifestJson, {
    required bool persistToDisk,
    Map<String, Uint8List> images = const {},
  }) async {
    _memory[key] = manifestJson;
    _memoryImages[key] = Map.of(images);
    if (!persistToDisk) return;
    try {
      final dir = await _draftDir(key);
      final imagesDir = Directory(p.join(dir.path, 'images'));
      await imagesDir.create(recursive: true);
      await File(
        p.join(dir.path, 'manifest.json'),
      ).writeAsString(manifestJson, flush: true);
      // Remove imagens que saíram do rascunho.
      for (final entry in await imagesDir.list().toList()) {
        if (entry is File &&
            !images.keys
                .map(_safeImageName)
                .contains(p.basename(entry.path))) {
          await entry.delete();
        }
      }
      for (final entry in images.entries) {
        await File(
          p.join(imagesDir.path, _safeImageName(entry.key)),
        ).writeAsBytes(entry.value, flush: true);
      }
    } catch (e) {
      debugPrint('FolhaDraftStore.save: $e');
    }
  }

  /// Lê o rascunho com as imagens: memória primeiro, disco depois
  /// (só se [allowDisk]).
  static Future<FolhaDraft?> readWithImages(
    String key, {
    required bool allowDisk,
  }) async {
    final inMemory = _memory[key];
    if (inMemory != null) {
      return (
        manifest: inMemory,
        images: Map<String, Uint8List>.of(
          _memoryImages[key] ?? const <String, Uint8List>{},
        ),
      );
    }
    if (!allowDisk) return null;
    try {
      final dir = await _draftDir(key);
      final manifestFile = File(p.join(dir.path, 'manifest.json'));
      if (await manifestFile.exists()) {
        // Mesmos tetos do arquivo .folha: rascunho corrompido/
        // gigante não é carregado inteiro para a memória.
        if (await manifestFile.length() > 16 * 1024 * 1024) return null;
        final manifest = await manifestFile.readAsString();
        final images = <String, Uint8List>{};
        final imagesDir = Directory(p.join(dir.path, 'images'));
        if (await imagesDir.exists()) {
          await for (final entry in imagesDir.list()) {
            if (entry is File &&
                await entry.length() <= 32 * 1024 * 1024) {
              images[p.basename(entry.path)] = await entry.readAsBytes();
            }
          }
        }
        return (manifest: manifest, images: images);
      }
      // Fallback: rascunho legado pré-Sprint 24 (só manifesto).
      final legacy = await _legacyFile(key);
      if (await legacy.exists() &&
          await legacy.length() <= 16 * 1024 * 1024) {
        return (
          manifest: await legacy.readAsString(),
          images: const <String, Uint8List>{},
        );
      }
      return null;
    } catch (e) {
      debugPrint('FolhaDraftStore.read: $e');
      return null;
    }
  }

  /// Lê só o manifesto do rascunho (sem as imagens).
  static Future<String?> read(String key, {required bool allowDisk}) async {
    final draft = await readWithImages(key, allowDisk: allowDisk);
    return draft?.manifest;
  }

  static Future<void> delete(String key) async {
    _memory.remove(key);
    _memoryImages.remove(key);
    try {
      final dir = await _draftDir(key);
      if (await dir.exists()) await dir.delete(recursive: true);
      final legacy = await _legacyFile(key);
      if (await legacy.exists()) await legacy.delete();
    } catch (_) {/* best-effort */}
  }

  /// Apaga os rascunhos em disco cujas chaves começam com [keyPrefix]
  /// (ex.: `new:<conversationId>:` ao proteger a nota: rascunho de
  /// folha nova criado enquanto ela estava aberta não pode ficar em
  /// texto puro no disco).
  static Future<void> deleteByKeyPrefix(String keyPrefix) async {
    final safePrefix = _safeKey(keyPrefix);
    _memory.removeWhere((k, _) => k.startsWith(keyPrefix));
    _memoryImages.removeWhere((k, _) => k.startsWith(keyPrefix));
    try {
      final dir = await _dir();
      await for (final entry in dir.list()) {
        if (p.basename(entry.path).startsWith(safePrefix)) {
          await entry.delete(recursive: true);
        }
      }
    } catch (_) {/* best-effort */}
  }

  @visibleForTesting
  static void clearMemory() {
    _memory.clear();
    _memoryImages.clear();
  }
}
