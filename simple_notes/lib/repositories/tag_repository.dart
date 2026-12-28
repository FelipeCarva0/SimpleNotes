import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';
import '../database/app_database.dart';
import '../models/tag.dart';
import '../security/password_crypto.dart';

/// Lançada ao renomear uma Tag para um nome que já pertence a outra
/// Tag da mesma Nota.
class DuplicateTagNameException implements Exception {
  final String nome;
  const DuplicateTagNameException(this.nome);
  @override
  String toString() => 'Já existe uma tag chamada "$nome" nesta nota.';
}

/// RF04 — CRUD de Tag, sempre no escopo de uma Nota. A unicidade de nome
/// vale dentro da Nota (não no schema): nome em MAIÚSCULAS, sem espaços
/// nas pontas e com espaços internos colapsados. Símbolos são permitidos.
class TagRepository {
  final AppDatabase db;
  final _uuid = const Uuid();

  /// Chave da sessão da nota (registrada pelo provider). Só
  /// serve para ler tag legada ainda cifrada (versão revertida
  /// de 2026-12-28) antes da decifragem no desbloqueio; tag
  /// nova nasce em claro, protegida ou não, e bloqueada a
  /// legada não aparece em lista nenhuma.
  List<int>? Function(String conversationId)? keyProvider;

  TagRepository(this.db);

  Future<Tag?> _decode(TagRow row) async {
    if (!PasswordCrypto.looksEncrypted(row.nome)) return _toModel(row);
    final key = keyProvider?.call(row.conversationId);
    if (key == null) return null;
    try {
      return Tag(
        id: row.id,
        conversationId: row.conversationId,
        nome: await PasswordCrypto.decryptField(row.nome, key),
        cor: PasswordCrypto.looksEncrypted(row.cor)
            ? await PasswordCrypto.decryptField(row.cor, key)
            : row.cor,
      );
    } catch (_) {
      return null;
    }
  }

  /// Regra única de normalização, usada em criar, renomear e (Sprint 4) buscar.
  static String normalizeName(String raw) =>
      raw.trim().replaceAll(RegExp(r'\s+'), ' ').toUpperCase();

  /// Tags de UMA Nota, em ordem alfabética, ao vivo.
  Stream<List<Tag>> watchByConversation(String conversationId) {
    final query = db.select(db.tags)
      ..where((t) => t.conversationId.equals(conversationId))
      ..orderBy([(t) => OrderingTerm.asc(t.nome)]);
    return query.watch().asyncMap((rows) async {
      final tags = <Tag>[];
      for (final row in rows) {
        final tag = await _decode(row);
        if (tag != null) tags.add(tag);
      }
      tags.sort((a, b) => a.nome.compareTo(b.nome));
      return tags;
    });
  }

  /// Cria a Tag na Nota, ou devolve a já existente se o nome normalizado
  /// repetir (nesse caso a cor existente é mantida).
  Future<Tag> createOrGet({
    required String conversationId,
    required String nome,
    required String cor,
  }) async {
    final normalized = normalizeName(nome);
    if (normalized.isEmpty) {
      throw ArgumentError('O nome da tag não pode ser vazio.');
    }

    return db.transaction(() async {
      final rows = await (db.select(
        db.tags,
      )..where((t) => t.conversationId.equals(conversationId))).get();
      for (final row in rows) {
        final decoded = await _decode(row);
        if (decoded != null && decoded.nome == normalized) return decoded;
      }

      final id = _uuid.v4();
      await db.into(db.tags).insert(
            TagsCompanion.insert(
              id: id,
              conversationId: conversationId,
              nome: normalized,
              cor: cor,
            ),
          );
      return Tag(
        id: id,
        conversationId: conversationId,
        nome: normalized,
        cor: cor,
      );
    });
  }

  /// Atualiza nome e/ou cor (vale para as anotações da Nota que usam a Tag).
  /// Lança [DuplicateTagNameException] se o novo nome já for de OUTRA Tag
  /// da mesma Nota.
  Future<void> update(String id, {String? nome, String? cor}) async {
    String? normalized;
    if (nome != null) {
      normalized = normalizeName(nome);
      if (normalized.isEmpty) {
        throw ArgumentError('O nome da tag não pode ser vazio.');
      }

      final row = await (db.select(db.tags)..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (row == null) throw StateError('A tag não existe mais.');

      final siblings = await (db.select(
        db.tags,
      )..where((t) => t.conversationId.equals(row.conversationId))).get();
      for (final sibling in siblings) {
        if (sibling.id == id) continue;
        final decoded = await _decode(sibling);
        if (decoded != null && decoded.nome == normalized) {
          throw DuplicateTagNameException(normalized);
        }
      }
    }

    final row = await (db.select(
      db.tags,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) throw StateError('A tag não existe mais.');
    await (db.update(db.tags)..where((t) => t.id.equals(id))).write(
      TagsCompanion(
        nome: normalized != null ? Value(normalized) : const Value.absent(),
        cor: cor != null ? Value(cor) : const Value.absent(),
      ),
    );
  }

  /// Exclui só a Tag; as anotações permanecem e apenas perdem a tag.
  Future<void> delete(String id) async {
    await db.transaction(() async {
      await (db.update(db.messages)..where((m) => m.tagId.equals(id)))
          .write(const MessagesCompanion(tagId: Value(null)));
      await (db.delete(db.tags)..where((t) => t.id.equals(id))).go();
    });
  }

  /// Quantas anotações usam a Tag (para o aviso de confirmação ao excluir).
  Future<int> countMessages(String tagId) async {
    final count = db.messages.id.count();
    final row = await (db.selectOnly(db.messages)
          ..addColumns([count])
          ..where(db.messages.tagId.equals(tagId)))
        .getSingle();
    return row.read(count) ?? 0;
  }

  Tag _toModel(TagRow row) => Tag(
        id: row.id,
        conversationId: row.conversationId,
        nome: row.nome,
        cor: row.cor,
      );
}