import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Sprint 11 (11.6) — rascunho de edição de arquivo. Nunca substitui o
/// arquivo original (invariante 49); só é lido para oferecer "Restaurar".
///
/// Mesma regra do rascunho da folha (invariante 67): em nota
/// protegida o rascunho fica só em memória, nunca em disco em texto
/// puro — é justamente o conteúdo que a senha deveria proteger.
///
/// Além do rascunho de arquivo, guarda o rascunho de edição de
/// ANOTAÇÃO (texto, lista de tarefas e tabela editáveis na nota):
/// editar parcialmente e sair (voltar, trocar de nota/tela, fechar o
/// app) não perde a alteração — ao voltar, a anotação continua em
/// estado de alteração, podendo cancelar (volta ao original) ou
/// continuar de onde parou e salvar. Ver [AnnotationEditDraft].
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

  /// Apaga o rascunho de ARQUIVO da anotação. O rascunho de edição de
  /// anotação é outro arquivo: quem apaga os dois é [deleteMany] (a
  /// exclusão da anotação/nota e a ativação da senha passam por ele).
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
      await forgetAnnotation(id);
    }
  }

  /// Varre na abertura: apaga rascunhos de anotações que não existem mais.
  static Future<void> sweep(
    Future<Set<String>> Function(List<String> ids) existing,
  ) async {
    try {
      final dir = await _dir();
      final files = await dir
          .list()
          .where(
            (e) =>
                e is File &&
                (e.path.endsWith('.draft') ||
                    e.path.endsWith(_annotationSuffix)),
          )
          .cast<File>()
          .toList();
      if (files.isEmpty) return;
      final ids = files.map(_messageIdOfFile).toList();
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

  static String _messageIdOfFile(File file) {
    final name = p.basename(file.path);
    if (name.endsWith(_annotationSuffix)) {
      // `<conversationId>__<messageId>.annotation`
      final stem = name.substring(0, name.length - _annotationSuffix.length);
      final separator = stem.lastIndexOf('__');
      return separator < 0 ? stem : stem.substring(separator + 2);
    }
    return p.basenameWithoutExtension(file.path);
  }

  // -------------------------------------------------------------------
  // Rascunho de edição de anotação (texto / lista de tarefas / tabela)
  // -------------------------------------------------------------------
  //
  // Um arquivo por anotação, `<conversationId>__<messageId>.annotation`,
  // na mesma pasta dos rascunhos de arquivo. O conteúdo gravado é o
  // JSON de [AnnotationEditDraft] já na forma de armazenamento que o
  // repositório devolveu: em nota comum é o próprio JSON; em nota
  // protegida é o JSON cifrado com a chave da sessão (AES-256-GCM,
  // como o texto da anotação) — nunca texto puro em disco. Sem chave
  // na sessão o rascunho fica só em memória ([rememberAnnotation]) e
  // nada é gravado.
  //
  // A memória guarda o rascunho decifrado da sessão (é conteúdo
  // decifrado, como o resto da nota aberta): ao bloquear a nota, ela
  // é limpa ([clearAnnotationMemory]) e sobra só o arquivo cifrado.

  static const String _annotationSuffix = '.annotation';
  static final Map<String, AnnotationEditDraft> _annotationMemory = {};

  static String _annotationFileName(String conversationId, String messageId) =>
      '${conversationId}__$messageId$_annotationSuffix';

  /// Guarda o rascunho em memória já (síncrono): trocar de tela ou
  /// de anotação dentro da mesma sessão nunca perde a alteração,
  /// mesmo que a gravação em disco ainda não tenha acontecido.
  static void rememberAnnotation(AnnotationEditDraft draft) {
    _annotationMemory[draft.messageId] = draft;
  }

  /// Rascunho em memória da anotação, se houver.
  static AnnotationEditDraft? annotationInMemory(String messageId) =>
      _annotationMemory[messageId];

  /// Grava em disco a forma de armazenamento do rascunho
  /// ([encodedPayload]: JSON puro em nota comum, JSON cifrado em
  /// nota protegida). `null` = não há forma segura de gravar agora
  /// (nota protegida sem chave na sessão): não grava nada e NÃO apaga
  /// o arquivo que já existir — ele pode ser a última cópia cifrada.
  static Future<void> persistAnnotation(
    AnnotationEditDraft draft,
    String? encodedPayload,
  ) async {
    rememberAnnotation(draft);
    if (encodedPayload == null) return;
    try {
      final file = File(
        p.join(
          (await _dir()).path,
          _annotationFileName(draft.conversationId, draft.messageId),
        ),
      );
      await file.writeAsString(encodedPayload, flush: true);
    } catch (e) {
      debugPrint('EditDraftStore.persistAnnotation: $e');
    }
  }

  /// Rascunhos de edição pendentes de uma nota: os da memória mais os
  /// do disco, decodificados por [decode] (que decifra em nota
  /// protegida e devolve `null` quando não pode — sem chave, payload
  /// em texto puro numa nota protegida ou arquivo corrompido; nesses
  /// casos o arquivo fica como está, para uma próxima abertura com a
  /// chave conseguir ler). Em empate, a memória vence: é a alteração
  /// mais recente da sessão.
  static Future<List<AnnotationEditDraft>> loadAnnotationDrafts(
    String conversationId, {
    required Future<String?> Function(String stored) decode,
  }) async {
    final byId = <String, AnnotationEditDraft>{
      for (final draft in _annotationMemory.values)
        if (draft.conversationId == conversationId) draft.messageId: draft,
    };
    try {
      final dir = await _dir();
      final prefix = '${conversationId}__';
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.startsWith(prefix) || !name.endsWith(_annotationSuffix)) {
          continue;
        }
        final messageId = _messageIdOfFile(entity);
        if (byId.containsKey(messageId)) continue;
        try {
          final stored = await entity.readAsString();
          final plain = await decode(stored);
          if (plain == null) continue;
          final draft = AnnotationEditDraft.tryDecode(plain);
          if (draft == null || draft.conversationId != conversationId) {
            continue;
          }
          byId[draft.messageId] = draft;
          _annotationMemory[draft.messageId] = draft;
        } catch (e) {
          debugPrint('EditDraftStore.loadAnnotationDrafts: $e');
        }
      }
    } catch (e) {
      debugPrint('EditDraftStore.loadAnnotationDrafts: $e');
    }
    return byId.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  /// Descarta o rascunho de edição da anotação (salvou, cancelou ou a
  /// anotação/nota foi excluída): memória e disco.
  static Future<void> forgetAnnotation(String messageId) async {
    _annotationMemory.remove(messageId);
    try {
      final dir = await _dir();
      await for (final entity in dir.list()) {
        if (entity is File &&
            entity.path.endsWith(_annotationSuffix) &&
            _messageIdOfFile(entity) == messageId) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {/* best-effort */}
  }

  /// Limpa os rascunhos decifrados da memória (bloqueio da nota ou do
  /// app). Os arquivos cifrados continuam em disco. Sem
  /// [conversationId], limpa todos.
  static void clearAnnotationMemory([String? conversationId]) {
    if (conversationId == null) {
      _annotationMemory.clear();
    } else {
      _annotationMemory.removeWhere(
        (_, draft) => draft.conversationId == conversationId,
      );
    }
  }

  /// Reescreve os arquivos de rascunho de edição de uma nota passando
  /// cada payload gravado por [transform] (troca de senha: decifra
  /// com a chave antiga e cifra com a nova; desativar a senha:
  /// decifra para o JSON puro). `null` de [transform] apaga o
  /// arquivo — payload que não decifra com a chave esperada não pode
  /// ficar para trás nem em texto puro nem cifrado com chave morta.
  static Future<void> transformAnnotationPayloads(
    String conversationId,
    Future<String?> Function(String stored) transform,
  ) async {
    try {
      final dir = await _dir();
      final prefix = '${conversationId}__';
      final files = await dir
          .list()
          .where(
            (e) =>
                e is File &&
                p.basename(e.path).startsWith(prefix) &&
                e.path.endsWith(_annotationSuffix),
          )
          .cast<File>()
          .toList();
      for (final file in files) {
        try {
          final stored = await file.readAsString();
          final next = await transform(stored);
          if (next == null) {
            await file.delete();
            _annotationMemory.remove(_messageIdOfFile(file));
          } else if (next != stored) {
            await file.writeAsString(next, flush: true);
          }
        } catch (e) {
          debugPrint('EditDraftStore.transformAnnotationPayloads: $e');
        }
      }
    } catch (e) {
      debugPrint('EditDraftStore.transformAnnotationPayloads: $e');
    }
  }
}

/// Que editor estava aberto quando a alteração parcial foi feita.
enum AnnotationEditKind { text, checklist, table }

/// Rascunho de uma edição de anotação ainda não salva.
///
/// [draftText] é o texto COMPLETO da anotação com a alteração parcial
/// aplicada (para lista/tabela, o texto reescrito pelos editores, com
/// o resto da anotação preservado); [baseText] é o texto que estava
/// salvo quando a edição começou. Cancelar descarta o rascunho e o
/// original ([baseText], ou o conteúdo atual se ele mudou por outro
/// caminho) volta a aparecer; salvar grava [draftText] pelo caminho
/// de sempre (`updateMessageContent`).
class AnnotationEditDraft {
  final String messageId;
  final String conversationId;
  final String? envelopeId;
  final AnnotationEditKind kind;
  final String baseText;
  final String draftText;
  final DateTime updatedAt;

  const AnnotationEditDraft({
    required this.messageId,
    required this.conversationId,
    this.envelopeId,
    required this.kind,
    required this.baseText,
    required this.draftText,
    required this.updatedAt,
  });

  bool get isDirty => draftText != baseText;

  String encode() => jsonEncode({
    'v': 1,
    'messageId': messageId,
    'conversationId': conversationId,
    'envelopeId': envelopeId,
    'kind': kind.name,
    'baseText': baseText,
    'draftText': draftText,
    'updatedAt': updatedAt.toIso8601String(),
  });

  /// `null` se o JSON não é um rascunho válido (arquivo corrompido ou
  /// de uma versão futura): quem chama ignora, sem apagar o arquivo.
  static AnnotationEditDraft? tryDecode(String plain) {
    try {
      final map = jsonDecode(plain);
      if (map is! Map<String, dynamic>) return null;
      final messageId = map['messageId'];
      final conversationId = map['conversationId'];
      final baseText = map['baseText'];
      final draftText = map['draftText'];
      if (messageId is! String ||
          conversationId is! String ||
          baseText is! String ||
          draftText is! String) {
        return null;
      }
      final kind = AnnotationEditKind.values.firstWhere(
        (k) => k.name == map['kind'],
        orElse: () => AnnotationEditKind.text,
      );
      return AnnotationEditDraft(
        messageId: messageId,
        conversationId: conversationId,
        envelopeId: map['envelopeId'] is String
            ? map['envelopeId'] as String
            : null,
        kind: kind,
        baseText: baseText,
        draftText: draftText,
        updatedAt:
            DateTime.tryParse('${map['updatedAt']}') ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );
    } catch (_) {
      return null;
    }
  }
}
