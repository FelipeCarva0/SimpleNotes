import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Sprint 11 (11.6) — rascunho de edição de arquivo. Nunca substitui o
/// arquivo original (invariante 49); só é lido para oferecer "Restaurar".
///
/// Mesma regra do rascunho da folha (invariante 67): em conversa
/// protegida o rascunho fica só em memória, nunca em disco em texto
/// puro — é justamente o conteúdo que a senha deveria proteger.
class EditDraftStore {
  static final Map<String, String> _memory = {};
  static Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory(p.join(base.path, 'edit_drafts'));
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  static Future<File> _file(String messageId) async =>
      File(p.join((await _dir()).path, '$messageId.draft'));

  static Future<void> save(
    String messageId,
    String text, {
    bool persistToDisk = true,
  }) async {
    _memory[messageId] = text;
    if (!persistToDisk) return;
    try {
      await (await _file(messageId)).writeAsString(text, flush: true);
    } catch (e) {
      debugPrint('EditDraftStore.save: $e');
    }
  }

  static Future<String?> read(
    String messageId, {
    bool allowDisk = true,
  }) async {
    final inMemory = _memory[messageId];
    if (inMemory != null) return inMemory;
    if (!allowDisk) return null;
    try {
      final f = await _file(messageId);
      return await f.exists() ? await f.readAsString() : null;
    } catch (e) {
      debugPrint('EditDraftStore.read: $e');
      return null;
    }
  }

  static Future<void> delete(String messageId) async {
    _memory.remove(messageId);
    try {
      final f = await _file(messageId);
      if (await f.exists()) await f.delete();
    } catch (_) {/* best-effort */}
  }

  static Future<void> deleteMany(Iterable<String> messageIds) async {
    for (final id in messageIds) {
      await delete(id);
    }
  }

  /// Varre na abertura: apaga rascunhos de mensagens que não existem mais.
  static Future<void> sweep(
    Future<Set<String>> Function(List<String> ids) existing,
  ) async {
    try {
      final dir = await _dir();
      final files = await dir
          .list()
          .where((e) => e is File && e.path.endsWith('.draft'))
          .cast<File>()
          .toList();
      if (files.isEmpty) return;
      final ids = files.map((f) => p.basenameWithoutExtension(f.path)).toList();
      final alive = await existing(ids);
      for (var i = 0; i < files.length; i++) {
        if (!alive.contains(ids[i])) {
          try {
            await files[i].delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('EditDraftStore.sweep: $e');
    }
  }
}