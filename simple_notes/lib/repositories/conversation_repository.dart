import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:uuid/uuid.dart';
import '../database/app_database.dart';
import '../database/tables.dart' show MessageType, Messages;
import '../models/conversation.dart';
import '../models/message.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../storage/media_storage.dart';
import '../security/media_crypto.dart';
import '../security/password_crypto.dart';
import 'new_message.dart';
import 'tag_repository.dart';
import '../folha/folha_draft_store.dart';
import '../services/edit_draft_store.dart';
import '../utils/envelope_tree.dart';
import '../utils/format.dart';
import '../folha/folha_document.dart' show folhaMimeType;
import '../utils/file_kind.dart' show createdTextDocumentMimeType;
import '../l10n/translations.dart';
import '../media/media_cache.dart';
import '../widgets/background_loading.dart';

class _DecryptedFields {
  final String? conteudoTexto;
  final String? arquivoNomeOriginal;
  final String? arquivoNomeExibicao;
  final String? arquivoMimeType;
  const _DecryptedFields({
    this.conteudoTexto,
    this.arquivoNomeOriginal,
    this.arquivoNomeExibicao,
    this.arquivoMimeType,
  });
}

class ConversationRepository {
  final AppDatabase db;
  final MediaStorage storage;
  final _uuid = const Uuid();

  /// Cache em memória das chaves derivadas, por `conversationId`. Nunca vai
  /// para disco. É o que permite os streams de anotações entregarem os campos já
  /// decifrados sem que a `ChatScreen` saiba de criptografia.
  final Map<String, List<int>> _unlockedKeys = {};

  /// Chaves de mídia legadas (DEK) das notas desbloqueadas.
  /// A cifragem de mídia foi revertida em 2026-12-28 por peso:
  /// mídia nova entra em claro e só o texto é cifrado. A DEK só
  /// existe para decifrar o que a versão revertida cifrou; ao
  /// fim da decifragem ela é apagada do disco.
  final Map<String, List<int>> _mediaKeys = {};
  final Map<String, _DecryptedFields> _plaintextCache = {};

  /// True se a nota está protegida e a chave está na sessão (ou seja,
  /// o usuário já desbloqueou nesta execução do app).
  bool isUnlocked(String conversationId) =>
      _unlockedKeys.containsKey(conversationId);

  /// Remove a chave da sessão (usado pelo "Bloquear" e ao fechar o app).
  void lockConversation(String conversationId) {
    _unlockedKeys.remove(conversationId);
    _mediaKeys.remove(conversationId);
    // Cache decifrado legado não sobrevive ao bloqueio.
    unawaited(storage.clearDecryptedCache(conversationId));
    _plaintextCache.removeWhere((_, _) => true);
    // Rascunho de edição decifrado é conteúdo da nota: sai da
    // memória junto com a chave (o arquivo cifrado fica em disco).
    EditDraftStore.clearAnnotationMemory(conversationId);
  }

  void lockAll() {
    _unlockedKeys.clear();
    _mediaKeys.clear();
    unawaited(storage.clearDecryptedCache());
    _plaintextCache.clear();
    EditDraftStore.clearAnnotationMemory();
  }

  ConversationRepository(this.db, this.storage) {
    storage.mediaKeyProvider = (conversationId) async {
      final cached = _mediaKeys[conversationId];
      if (cached != null) return cached;
      final passwordKey = _unlockedKeys[conversationId];
      if (passwordKey == null) return null;
      return _loadLegacyMediaKey(conversationId, passwordKey);
    };
  }

  Future<File> _mediaKeyFile(String conversationId) =>
      storage.resolveStored('media/$conversationId/.chave-midia');

  /// DEK legada guardada em disco, desembrulhada com a chave da
  /// senha. Nunca cria uma nova: sem arquivo, não há mídia
  /// legada para decifrar nesta nota.
  Future<List<int>?> _loadLegacyMediaKey(
    String conversationId,
    List<int> passwordKey,
  ) async {
    final cached = _mediaKeys[conversationId];
    if (cached != null) return cached;
    final file = await _mediaKeyFile(conversationId);
    if (!await file.exists()) return null;
    final wrapped = (await file.readAsString()).trim();
    final dek = base64Decode(
      await PasswordCrypto.decryptField(wrapped, passwordKey),
    );
    _mediaKeys[conversationId] = dek;
    return dek;
  }

  /// Decifra de volta o legado da versão revertida de
  /// 2026-12-28: tags/marcações cifradas voltam em claro e a
  /// mídia cifrada é decifrada em fluxo, arquivo a arquivo com
  /// troca atômica e pílula de progresso. Idempotente e
  /// interrompível sem corromper: o que já está em claro não é
  /// tocado e o resto completa no próximo desbloqueio.
  ///
  /// Devolve quantos arquivos continuam cifrados (sem DEK ou
  /// ilegíveis): eles ficam como estão, com a DEK preservada
  /// para nova tentativa — nunca apagados nem fingidos em
  /// claro. Quem vai remover/trocar a senha ou exportar backup
  /// precisa tratar esse resto antes de seguir.
  Future<int> decryptLegacyProtectedContent(
    String conversationId,
    List<int> passwordKey,
  ) async {
    await _transformTagsAndMarks(conversationId, (stored) async {
      if (!PasswordCrypto.looksEncrypted(stored)) return stored;
      try {
        return await PasswordCrypto.decryptField(stored, passwordKey);
      } catch (_) {
        // Valor em claro que só parece cifrado, ou corrompido:
        // fica como está, sem travar o desbloqueio.
        return stored;
      }
    });

    final rows = await getMessageRowsRaw(conversationId);
    // Varredura do legado fora da thread principal: abrir cada
    // anexo com await aqui, antes de cada backup/desbloqueio,
    // disputava a interface numa nota média (ANR 2026-12-28).
    final candidates = <String>[
      for (final row in rows)
        if (row.arquivoPath != null) row.arquivoPath!,
    ];
    final candidateFiles = <File>[
      for (final path in candidates) await storage.resolveStored(path),
    ];
    final encryptedFlags =
        await MediaCrypto.scanEncryptedInBackground([
          for (final file in candidateFiles) file.path,
        ]);
    final pending = <String>[
      for (var i = 0; i < candidates.length; i++)
        if (encryptedFlags[i]) candidates[i],
    ];

    var remaining = 0;
    if (pending.isNotEmpty) {
      List<int>? dek;
      try {
        dek = await _loadLegacyMediaKey(conversationId, passwordKey);
      } catch (_) {
        dek = null;
      }
      if (dek == null) {
        remaining = pending.length;
      } else {
        // Cópia final: `dek` é mutável e capturado pelo closure
        // abaixo, então o Dart não promove o não-nulo.
        final mediaKey = dek;
        // Decifragem em isolate: o AES-GCM em Dart puro na
        // thread principal era o ANR do backup de nota média
        // protegida. Aqui só a troca atômica por arquivo, com
        // respiro entre elas.
        final pendingFiles = <File>[
          for (final path in pending) await storage.resolveStored(path),
        ];
        await BackgroundLoading.run(
          tr('Decifrando mídia antiga da nota protegida...'),
          (task) async {
            final errors = await MediaCrypto.decryptFilesInBackground(
              jobs: [
                for (final file in pendingFiles)
                  (
                    source: file.path,
                    destination: '${file.path}.decifrando.tmp',
                    inPlace: false,
                  ),
              ],
              key: mediaKey,
              onFileProgress: (done, total) =>
                  task.update(current: done, total: total),
            );
            for (var i = 0; i < pending.length; i++) {
              final file = pendingFiles[i];
              final tmp = File('${file.path}.decifrando.tmp');
              if (errors[i] == null) {
                try {
                  await tmp.rename(file.path);
                  await storage.deleteThumbnail(pending[i]);
                } catch (_) {
                  remaining++;
                }
              } else {
                remaining++;
                try {
                  if (await tmp.exists()) await tmp.delete();
                } catch (_) {}
              }
              if (i % 50 == 49) {
                await Future<void>.delayed(Duration.zero);
              }
            }
          },
        );
      }
    }

    if (remaining == 0) {
      // Legado resolvido: DEK e cache decifrado somem.
      await storage.clearDecryptedCache(conversationId);
      _mediaKeys.remove(conversationId);
      final keyFile = await _mediaKeyFile(conversationId);
      if (await keyFile.exists()) await keyFile.delete();
    }
    return remaining;
  }

  /// Aplica [transform] a nome/cor das tags e título/descrição
  /// das marcações ligadas à nota. Usado só para decifrar o
  /// legado cifrado de volta ao claro; tag/marcação nova já
  /// nasce em claro.
  Future<void> _transformTagsAndMarks(
    String conversationId,
    Future<String> Function(String value) transform,
  ) async {
    final tags = await (db.select(
      db.tags,
    )..where((t) => t.conversationId.equals(conversationId))).get();
    for (final tag in tags) {
      final nome = await transform(tag.nome);
      final cor = await transform(tag.cor);
      if (nome == tag.nome && cor == tag.cor) continue;
      await (db.update(db.tags)..where((t) => t.id.equals(tag.id))).write(
        TagsCompanion(nome: Value(nome), cor: Value(cor)),
      );
    }
    final marks = await (db.select(
      db.calendarMarks,
    )..where((m) => m.conversationId.equals(conversationId))).get();
    for (final mark in marks) {
      final titulo = mark.titulo == null
          ? null
          : await transform(mark.titulo!);
      final descricao = mark.descricao == null
          ? null
          : await transform(mark.descricao!);
      if (titulo == mark.titulo && descricao == mark.descricao) {
        continue;
      }
      await (db.update(
        db.calendarMarks,
      )..where((m) => m.id.equals(mark.id))).write(
        CalendarMarksCompanion(
          titulo: mark.titulo == null
              ? const Value.absent()
              : Value(titulo),
          descricao: mark.descricao == null
              ? const Value.absent()
              : Value(descricao),
        ),
      );
    }
  }

  /// Troca de senha com legado ainda cifrado: reembrulha a DEK
  /// com a chave nova para a decifragem continuar possível.
  /// Sem DEK em disco, não faz nada.
  Future<void> _rewrapLegacyMediaKey(
    String conversationId,
    List<int> oldKey,
    List<int> newKey,
  ) async {
    final dek = await _loadLegacyMediaKey(conversationId, oldKey);
    if (dek == null) return;
    final file = await _mediaKeyFile(conversationId);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      await PasswordCrypto.encryptField(base64Encode(dek), newKey),
      flush: true,
    );
    _mediaKeys[conversationId] = dek;
  }

  Stream<List<Conversation>> watchAll() {
    final query = db.select(db.conversations)
      ..orderBy([(c) => OrderingTerm.desc(c.atualizadoEm)]);
    return query.watch().map((rows) => rows.map(_toModel).toList());
  }

  Stream<List<ConversationSummary>> watchSummaries() {
    return db
        .customSelect(
          // Colunas explícitas (sem senha_hash/salt, que a Home não usa)
          // e contagem num único LEFT JOIN + GROUP BY, em vez de uma
          // subconsulta de COUNT por nota.
          'SELECT c.id, c.titulo, c.criado_em, c.atualizado_em, '
          'c.protegido_por_senha, c.rascunho, c.fixada_em, '
          'c.modo_visualizacao, c.ocultar_nomes_midia, c.titulo_automatico, '
          'COUNT(m.id) AS message_count, '
          // Tamanho total: todas as anotações da nota, inclusive
          // dentro de envelopes (a contagem acima é só da raiz).
          '(SELECT COALESCE(SUM(CASE '
          ' WHEN a.arquivo_tamanho_bytes IS NOT NULL '
          ' THEN a.arquivo_tamanho_bytes '
          ' ELSE LENGTH(CAST(COALESCE(a.conteudo_texto, \'\') AS BLOB)) '
          ' END), 0) FROM messages a '
          ' WHERE a.conversation_id = c.id) AS total_bytes, '
          '(SELECT CASE p.tipo '
          ' WHEN 0 THEN p.conteudo_texto '
          ' WHEN 5 THEN COALESCE(\'Envelope: \' || p.conteudo_texto, \'Envelope\') '
          ' WHEN 1 THEN COALESCE(\'Foto: \' || p.arquivo_nome_exibicao, \'Foto: \' || p.arquivo_nome_original, \'Foto\') '
          ' WHEN 2 THEN COALESCE(\'Vídeo: \' || p.arquivo_nome_exibicao, \'Vídeo: \' || p.arquivo_nome_original, \'Vídeo\') '
          ' WHEN 3 THEN COALESCE(\'Áudio: \' || p.arquivo_nome_exibicao, \'Áudio: \' || p.arquivo_nome_original, \'Áudio\') '
          ' WHEN 4 THEN COALESCE(\'Documento: \' || p.arquivo_nome_exibicao, \'Documento: \' || p.arquivo_nome_original, \'Documento\') '
          ' WHEN 6 THEN COALESCE(\'Folha: \' || p.arquivo_nome_exibicao, \'Folha: \' || p.arquivo_nome_original, \'Folha\') '
          ' ELSE p.conteudo_texto END FROM messages p '
          ' WHERE p.conversation_id = c.id AND p.envelope_id IS NULL '
          ' ORDER BY p.position DESC, p.id DESC LIMIT 1) AS last_preview, '
          '(SELECT p.id FROM messages p WHERE p.conversation_id = c.id '
          ' AND p.envelope_id IS NULL ORDER BY p.position DESC, p.id DESC '
          ' LIMIT 1) AS last_id, '
          '(SELECT p.tipo FROM messages p WHERE p.conversation_id = c.id '
          ' AND p.envelope_id IS NULL ORDER BY p.position DESC, p.id DESC '
          ' LIMIT 1) AS last_tipo, '
          '(SELECT p.arquivo_path FROM messages p '
          ' WHERE p.conversation_id = c.id AND p.envelope_id IS NULL '
          ' ORDER BY p.position DESC, p.id DESC LIMIT 1) AS last_path, '
          '(SELECT COALESCE(p.arquivo_nome_exibicao, '
          ' p.arquivo_nome_original) FROM messages p '
          ' WHERE p.conversation_id = c.id AND p.envelope_id IS NULL '
          ' ORDER BY p.position DESC, p.id DESC LIMIT 1) AS last_name '
          'FROM conversations c '
          'LEFT JOIN messages m '
          ' ON m.conversation_id = c.id AND m.envelope_id IS NULL '
          'GROUP BY c.id',
          readsFrom: {db.conversations, db.messages},
        )
        .watch()
        .map((rows) {
          return rows.map((row) {
            final protected = row.read<int>('protegido_por_senha') == 1;
            final fixadaMillis = row.read<int?>('fixada_em');
            final modo = row.read<int?>('modo_visualizacao');
            final ocultar = row.read<int?>('ocultar_nomes_midia');
            final titleAutomatic = row.read<int>('titulo_automatico') == 1;
            // O Drift grava DateTime como segundos desde a época Unix, não
            // milissegundos. Ler o inteiro cru como milissegundos deslocava
            // todas as datas para janeiro de 1970 (ex.: 21/01/1970).
            final conversation = Conversation(
              id: row.read<String>('id'),
              titulo: row.read<String>('titulo'),
              criadoEm: DateTime.fromMillisecondsSinceEpoch(
                row.read<int>('criado_em') * 1000,
              ),
              atualizadoEm: DateTime.fromMillisecondsSinceEpoch(
                row.read<int>('atualizado_em') * 1000,
              ),
              protegidoPorSenha: protected,
              rascunho: row.read<String>('rascunho'),
              fixadaEm: fixadaMillis == null
                  ? null
                  : DateTime.fromMillisecondsSinceEpoch(fixadaMillis * 1000),
              modoVisualizacao: modo,
              ocultarNomesMidia: ocultar,
              tituloAutomatico: titleAutomatic,
            );
            final count = row.read<int>('message_count');
            final preview = protected
                ? null
                : row.read<String?>('last_preview');
            final lastId = protected ? null : row.read<String?>('last_id');
            return ConversationSummary(
              conversation: conversation,
              messageCount: count,
              totalBytes: row.read<int>('total_bytes'),
              lastPreview: preview,
              lastMessage: lastId == null
                  ? null
                  : Message(
                      id: lastId,
                      conversationId: conversation.id,
                      position: 0,
                      tipo: MessageType.values[row.read<int>('last_tipo')],
                      arquivoPath: row.read<String?>('last_path'),
                      arquivoNomeExibicao: row.read<String?>('last_name'),
                      data: conversation.atualizadoEm,
                    ),
            );
          }).toList();
        });
  }

  Future<void> togglePinned(String id, bool pinned) async {
    await (db.update(db.conversations)..where((c) => c.id.equals(id))).write(
      ConversationsCompanion(fixadaEm: Value(pinned ? DateTime.now() : null)),
    );
  }

  /// Sprint 21 (RF25) — modo de visualização desta nota.
  /// `null` = seguir o padrão global; `0` = Padrão; `1` = Caderno.
  /// Não toca em `atualizadoEm`: preferência de exibição não altera
  /// dados da nota (invariantes 62 e 66).
  Future<void> setModoVisualizacao(String id, int? modo) async {
    await (db.update(db.conversations)..where((c) => c.id.equals(id))).write(
      ConversationsCompanion(modoVisualizacao: Value(modo)),
    );
  }

  /// Sprint 21 (RF25) — ocultar nome de foto, vídeo, folha e áudio nesta nota.
  /// `null` = seguir o padrão global; `0` = mostrar; `1` = ocultar.
  /// Não toca em `atualizadoEm` (invariantes 62 e 66).
  Future<void> setOcultarNomesMidia(String id, int? ocultar) async {
    await (db.update(db.conversations)..where((c) => c.id.equals(id))).write(
      ConversationsCompanion(ocultarNomesMidia: Value(ocultar)),
    );
  }

  Future<void> discardIfEmptyAutoTitled(String id) async {
    final row = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
    if (row == null ||
        !row.tituloAutomatico ||
        row.rascunho.trim().isNotEmpty) {
      return;
    }
    // EXISTS em vez de COUNT(*): para na primeira anotação, sem
    // varrer a nota inteira só para saber se ela é vazia.
    final any =
        await (db.selectOnly(db.messages)
              ..addColumns([db.messages.id])
              ..where(db.messages.conversationId.equals(id))
              ..limit(1))
            .getSingleOrNull();
    if (any == null) await delete(id);
  }

  /// Varredura de abertura do app (Bug 1): descarta todas as notas
  /// com título automático que ficaram vazias, por exemplo quando o
  /// processo morreu com uma "Sem título" aberta e o descarte ao voltar
  /// para a Home nunca rodou. Devolve quantas foram descartadas.
  /// [keepId] nunca é descartada: é a nota de uma captura de câmera
  /// ainda pendente de recuperação — vazia justamente porque a foto/
  /// vídeo ainda não entrou nela.
  Future<int> discardAllEmptyAutoTitled({String? keepId}) async {
    // Uma consulta só: título automático, rascunho vazio e nenhuma
    // anotação. Antes eram 4 consultas sequenciais por nota
    // automática, disputando com a Home na abertura.
    final rows = await db
        .customSelect(
          'SELECT c.id FROM conversations c '
          'WHERE c.titulo_automatico = 1 AND trim(c.rascunho) = \'\' '
          'AND NOT EXISTS (SELECT 1 FROM messages m '
          ' WHERE m.conversation_id = c.id)',
          readsFrom: {db.conversations, db.messages},
        )
        .get();
    var discarded = 0;
    for (final row in rows) {
      final id = row.read<String>('id');
      if (id == keepId) continue;
      await delete(id);
      discarded++;
    }
    return discarded;
  }

  Future<void> renameAndRemoveAutomaticTitle(String id, String newTitle) async {
    // Bug 5: confirmar o diálogo sem mudar o título não pode limpar a
    // flag de título automático nem tocar em atualizadoEm.
    final current = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
    if (current == null || current.titulo == newTitle) return;
    await (db.update(db.conversations)..where((c) => c.id.equals(id))).write(
      ConversationsCompanion(
        titulo: Value(newTitle),
        tituloAutomatico: const Value(false),
        atualizadoEm: Value(DateTime.now()),
      ),
    );
  }

  Future<Conversation?> getById(String id) async {
    final row = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
    if (row == null) return null;
    final model = _toModel(row);
    if (!row.protegidoPorSenha || row.rascunho.isEmpty) return model;
    return Conversation(
      id: model.id,
      titulo: model.titulo,
      criadoEm: model.criadoEm,
      atualizadoEm: model.atualizadoEm,
      protegidoPorSenha: model.protegidoPorSenha,
      rascunho: await _draftPlaintext(row),
      fixadaEm: model.fixadaEm,
      modoVisualizacao: model.modoVisualizacao,
      ocultarNomesMidia: model.ocultarNomesMidia,
      tituloAutomatico: model.tituloAutomatico,
    );
  }

  /// Texto puro do rascunho gravado. Em nota protegida o rascunho é
  /// cifrado como os demais campos; rascunho antigo em texto puro
  /// (gravado antes dessa correção) é devolvido como está e passa a ser
  /// cifrado no próximo [saveDraft]. Sem chave na sessão, devolve ''
  /// (nunca o ciphertext para a UI).
  Future<String> _draftPlaintext(ConversationRow row) async {
    if (!row.protegidoPorSenha || row.rascunho.isEmpty) return row.rascunho;
    if (!PasswordCrypto.looksEncrypted(row.rascunho)) return row.rascunho;
    final key = _unlockedKeys[row.id];
    if (key == null) return '';
    try {
      return await PasswordCrypto.decryptField(row.rascunho, key);
    } catch (_) {
      return '';
    }
  }

  /// Leitura bruta para backup. Não decifra nem transforma os campos cifrados.
  Future<ConversationRow?> getConversationRowRaw(String id) async {
    return (db.select(
      db.conversations,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
  }

  Future<List<TagRow>> getTagRowsRaw(String conversationId) async {
    return (db.select(
      db.tags,
    )..where((t) => t.conversationId.equals(conversationId))).get();
  }

  Future<List<MessageRow>> getMessageRowsRaw(String conversationId) async {
    final query = db.select(db.messages)
      ..where((m) => m.conversationId.equals(conversationId))
      ..orderBy([
        (m) => OrderingTerm.asc(m.position),
        (m) => OrderingTerm.asc(m.id),
      ]);
    return query.get();
  }

  /// Restaura um manifest como uma nota totalmente nova.
  ///
  /// Gera novos ids, remapeia tags e anotações, copia os arquivos extraídos
  /// e grava notas, tags e anotações numa única transação.
  ///
  /// Com [mergePart] (parte de backup em lote), os ids já vêm
  /// estáveis do lote e a nota de destino é a mesma em todas as
  /// partes: a primeira parte cria a nota, as seguintes entram
  /// nela pulando anotações/tags/marcações que já existem —
  /// qualquer ordem, uma por vez, e repetir uma parte não
  /// duplica nada (nem move a mídia de novo).
  Future<String> restoreBackup({
    required Map<String, dynamic> conversation,
    required List<Map<String, dynamic>> tags,
    required List<Map<String, dynamic>> messages,
    List<Map<String, dynamic>> calendarMarks = const [],
    List<Map<String, dynamic>> markReminders = const [],
    required List<String> missingFiles,
    required Map<String, String> conversationIds,
    required Map<String, String> tagIds,
    required Map<String, String> messageIds,
    Map<String, String> calendarMarkIds = const {},
    Map<String, String> markReminderIds = const {},
    required Map<String, File> extractedMedia,
    bool mergePart = false,
    required void Function(int current, int total)? onProgress,
    void Function(int bytesDone, int bytesTotal)? onByteProgress,
  }) async {
    final oldConversationId = conversation['id'] as String;
    final newConversationId = conversationIds[oldConversationId] ?? _uuid.v4();

    // Parte de lote: o que já foi restaurado de outra parte (ou
    // desta mesma, repetida) é pulado por id estável.
    var conversationExists = false;
    var existingMessageIds = <String>{};
    var existingTagIds = <String>{};
    var existingMarkIds = <String>{};
    var existingReminderIds = <String>{};
    if (mergePart) {
      conversationExists =
          await (db.select(db.conversations)
                ..where((c) => c.id.equals(newConversationId)))
              .getSingleOrNull() !=
          null;
      if (conversationExists) {
        existingMessageIds = {
          for (final row
              in await (db.select(db.messages)
                    ..where(
                      (m) => m.conversationId.equals(newConversationId),
                    ))
                  .get())
            row.id,
        };
        existingTagIds = {
          for (final row
              in await (db.select(db.tags)
                    ..where(
                      (t) => t.conversationId.equals(newConversationId),
                    ))
                  .get())
            row.id,
        };
        existingMarkIds = {
          for (final row
              in await (db.select(db.calendarMarks)
                    ..where(
                      (m) => m.conversationId.equals(newConversationId),
                    ))
                  .get())
            row.id,
        };
        if (existingMarkIds.isNotEmpty) {
          existingReminderIds = {
            for (final row
                in await (db.select(db.markReminders)
                      ..where((r) => r.markId.isIn(existingMarkIds)))
                    .get())
              row.id,
          };
        }
      }
    }
    bool isNewMessage(Map<String, dynamic> raw) =>
        !existingMessageIds.contains(messageIds[raw['id'] as String]);
    final newMessages = mergePart
        ? messages.where(isNewMessage).toList()
        : messages;
    final newTags = mergePart
        ? tags
              .where(
                (raw) =>
                    !existingTagIds.contains(tagIds[raw['id'] as String]),
              )
              .toList()
        : tags;
    final newMarks = mergePart
        ? calendarMarks
              .where(
                (raw) => !existingMarkIds.contains(
                  calendarMarkIds[raw['id'] as String],
                ),
              )
              .toList()
        : calendarMarks;
    final newReminders = mergePart
        ? markReminders
              .where(
                (raw) => !existingReminderIds.contains(
                  markReminderIds[raw['id'] as String],
                ),
              )
              .toList()
        : markReminders;

    // Nota de título automático não tem nome do usuário: a
    // restaurada nasce com o "Sem título" do idioma atual. O
    // título restaurado é concreto (flag desligada, como
    // sempre), para não ser descartada como nota vazia nova.
    // Backup antigo, sem a flag, restaura o título gravado
    // como antes.
    final originalTitle = conversation['tituloAutomatico'] == true
        ? tr('Sem título')
        : conversation['titulo'] as String;
    final restored = tr('restaurada');
    var title = '$originalTitle ($restored)';
    var suffix = 2;
    while (await (db.select(
          db.conversations,
        )..where((c) => c.titulo.equals(title))).getSingleOrNull() !=
        null) {
      title = '$originalTitle ($restored $suffix)';
      suffix++;
    }

    // Legado: manifesto com DEK embrulhada (backup formato 5
    // restaurado por outro caminho, sem decifrar antes) volta
    // para o disco da nota restaurada, para a mídia ainda
    // cifrada decifrar no primeiro desbloqueio. O fluxo normal
    // de restauração já decifra e não traz a DEK até aqui.
    final wrappedMediaKey = conversation['chaveMidiaCifrada'] as String?;
    if (wrappedMediaKey != null && wrappedMediaKey.isNotEmpty) {
      final keyFile = await _mediaKeyFile(newConversationId);
      if (!await keyFile.exists()) {
        await keyFile.parent.create(recursive: true);
        await keyFile.writeAsString(wrappedMediaKey, flush: true);
      }
    }

    final copiedPaths = <String>[];
    final messageFiles = <String, StoredMedia>{};
    try {
      final fileCount = newMessages
          .where((raw) => raw['arquivoZipName'] is String)
          .length;
      var copiedCount = 0;
      // Bytes acumulados da movimentação: rename no mesmo volume é
      // instantâneo e não emite nada; cópia entre volumes de um
      // arquivo gigante avança por bytes em vez de travar a
      // contagem.
      var movedBytes = 0;
      var totalMoveBytes = 0;
      for (final raw in newMessages) {
        final zipName = raw['arquivoZipName'] as String?;
        final source = zipName == null ? null : extractedMedia[zipName];
        if (source != null && await source.exists()) {
          totalMoveBytes += await source.length();
        }
      }
      for (final raw in newMessages) {
        final messageId = raw['id'] as String;
        final zipName = raw['arquivoZipName'] as String?;
        if (zipName == null) continue;
        if (missingFiles.contains(messageId)) {
          onProgress?.call(++copiedCount, fileCount);
          continue;
        }
        final source = extractedMedia[zipName];
        if (source != null && await source.exists()) {
          // Mídia extraída é temporária do app: move, sem segunda cópia.
          final baseBytes = movedBytes;
          final stored = await storage.moveFile(
            source,
            newConversationId,
            onCopyProgress: (done, _) =>
                onByteProgress?.call(baseBytes + done, totalMoveBytes),
          );
          movedBytes += stored.sizeBytes;
          onByteProgress?.call(movedBytes, totalMoveBytes);
          copiedPaths.add(stored.relativePath);
          messageFiles[messageId] = stored;
        }
        onProgress?.call(++copiedCount, fileCount);
      }

      final newMessageOldIds = {
        for (final raw in newMessages) raw['id'] as String,
      };
      final byParent = <String?, List<Map<String, dynamic>>>{};
      for (final raw in newMessages) {
        var parentId = raw['envelopeId'] as String?;
        // Pai em outra parte (já restaurado ou ainda por vir):
        // entra como raiz nesta parte; o envelopeId gravado
        // continua apontando para o pai estável.
        if (parentId != null && !newMessageOldIds.contains(parentId)) {
          parentId = null;
        }
        (byParent[parentId] ??= []).add(raw);
      }
      final insertionOrder = <Map<String, dynamic>>[];
      final pending = <String?>[null];
      while (pending.isNotEmpty) {
        final parentId = pending.removeAt(0);
        for (final raw in byParent[parentId] ?? const []) {
          insertionOrder.add(raw);
          pending.add(raw['id'] as String);
        }
      }
      if (insertionOrder.length != newMessages.length) {
        throw const FormatException('O backup contém uma hierarquia inválida.');
      }

      await db.transaction(() async {
        // Parte seguinte do lote: a nota já existe, só entram as
        // anotações novas nela.
        if (!conversationExists) {
          await db
              .into(db.conversations)
              .insert(
              ConversationsCompanion.insert(
                id: newConversationId,
                titulo: title,
                criadoEm: DateTime.parse(conversation['criadoEm'] as String),
                atualizadoEm: DateTime.parse(
                  conversation['atualizadoEm'] as String,
                ),
                protegidoPorSenha: Value(
                  conversation['protegidoPorSenha'] as bool? ?? false,
                ),
                senhaHash: Value(conversation['senhaHash'] as String?),
                salt: Value(conversation['salt'] as String?),
                rascunho: Value(conversation['rascunho'] as String? ?? ''),
                // Sprint 21 — backup formato 4: modo de visualização e
                // ocultar nome viajam no backup (opcionais; formatos 1–3
                // não os têm e caem em `null` = seguir global).
                // `fixadaEm` NÃO entra no backup (organização do aparelho).
                modoVisualizacao: Value(
                  conversation['modoVisualizacao'] as int?,
                ),
                ocultarNomesMidia: Value(
                  conversation['ocultarNomesMidia'] as int?,
                ),
                tituloAutomatico: const Value(false),
              ),
              );
        }

        // Inserts em lote: restaurar nota grande eram milhares de
        // round-trips à isolate do banco, um por linha.
        await db.batch((batch) {
          batch.insertAll(db.tags, [
            for (final raw in newTags)
              TagsCompanion.insert(
                id: tagIds[raw['id'] as String]!,
                conversationId: newConversationId,
                nome: raw['nome'] as String,
                cor: raw['cor'] as String,
              ),
          ]);
        });

        await db.batch((batch) {
          batch.insertAll(db.messages, [
            for (final raw in insertionOrder)
              () {
                final oldId = raw['id'] as String;
                final oldTagId = raw['tagId'] as String?;
                final stored = messageFiles[oldId];
                final tipo = MessageType.values[raw['tipo'] as int];
                return MessagesCompanion.insert(
                id: messageIds[oldId]!,
                conversationId: newConversationId,
                envelopeId: Value(
                  (raw['envelopeId'] as String?) == null
                      ? null
                      : messageIds[raw['envelopeId']],
                ),
                tagId: Value(oldTagId == null ? null : tagIds[oldTagId]),
                position: raw['position'] as int,
                tipo: Value(tipo),
                conteudoTexto: Value(raw['conteudoTexto'] as String?),
                arquivoPath: Value(stored?.relativePath),
                arquivoNomeOriginal: Value(
                  raw['arquivoNomeOriginal'] as String?,
                ),
                arquivoNomeExibicao: Value(
                  raw['arquivoNomeExibicao'] as String?,
                ),
                // Os metadados de notas protegidas já estão cifrados
                // no manifest. Não substitua o MIME cifrado pelo inferido
                // do arquivo, que faria a descriptografia falhar ao abrir.
                arquivoMimeType: Value(raw['arquivoMimeType'] as String?),
                arquivoTamanhoBytes: Value(
                  stored?.sizeBytes ?? raw['arquivoTamanhoBytes'] as int?,
                ),
                data: DateTime.parse(raw['data'] as String),
                dataEditadaManualmente: Value(
                  raw['dataEditadaManualmente'] as bool? ?? false,
                ),
              );
              }(),
          ]);
        });

        final newMarkIds = <String, String>{
          for (final raw in calendarMarks)
            raw['id'] as String:
                calendarMarkIds[raw['id'] as String] ?? _uuid.v4(),
        };
        await db.batch((batch) {
          batch.insertAll(db.calendarMarks, [
            for (final raw in newMarks)
              () {
                final oldId = raw['id'] as String;
                final oldMessageId = raw['messageId'] as String?;
                return CalendarMarksCompanion.insert(
                  id: newMarkIds[oldId]!,
                  titulo: Value(raw['titulo'] as String?),
                  descricao: Value(raw['descricao'] as String?),
                  data: DateTime.parse(raw['data'] as String),
                  horaMinutos: Value(raw['horaMinutos'] as int?),
                  conversationId: Value(newConversationId),
                  messageId: Value(
                    oldMessageId == null ? null : messageIds[oldMessageId],
                  ),
                  recurrenciaTipo: Value(raw['recurrenciaTipo'] as int? ?? 0),
                  recurrenciaIntervalo: Value(
                    raw['recurrenciaIntervalo'] as int? ?? 1,
                  ),
                  recurrenciaDias: Value(raw['recurrenciaDias'] as int? ?? 0),
                  recurrenciaAte: Value(
                    (raw['recurrenciaAte'] as String?) == null
                        ? null
                        : DateTime.parse(raw['recurrenciaAte'] as String),
                  ),
                  recurrenciaCount: Value(raw['recurrenciaCount'] as int?),
                  excecoes: Value(raw['excecoes'] as String? ?? '[]'),
                  criadoEm: DateTime.parse(raw['criadoEm'] as String),
                );
              }(),
          ]);
          batch.insertAll(db.markReminders, [
            for (final raw in newReminders)
              if (newMarkIds[raw['markId'] as String] != null)
                MarkRemindersCompanion.insert(
                  id: markReminderIds[raw['id'] as String] ?? _uuid.v4(),
                  markId: newMarkIds[raw['markId'] as String]!,
                  offsetMinutos: raw['offsetMinutos'] as int,
                ),
          ]);
        });
      });

      return newConversationId;
    } catch (_) {
      for (final path in copiedPaths) {
        await storage.delete(path);
      }
      rethrow;
    }
  }

  Future<Conversation> create({
    required String titulo,
    bool tituloAutomatico = false,
  }) async {
    final id = _uuid.v4();
    final now = DateTime.now();
    await db
        .into(db.conversations)
        .insert(
          ConversationsCompanion.insert(
            id: id,
            titulo: titulo,
            criadoEm: now,
            atualizadoEm: now,
            tituloAutomatico: Value(tituloAutomatico),
          ),
        );
    return Conversation(
      id: id,
      titulo: titulo,
      criadoEm: now,
      atualizadoEm: now,
      tituloAutomatico: tituloAutomatico,
    );
  }

  Future<void> updateTitulo(String id, String novoTitulo) async {
    // Bug 5: mesmo título não pode limpar a flag nem tocar em atualizadoEm.
    final current = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
    if (current == null || current.titulo == novoTitulo) return;
    await (db.update(db.conversations)..where((c) => c.id.equals(id))).write(
      ConversationsCompanion(
        titulo: Value(novoTitulo),
        tituloAutomatico: const Value(false),
        atualizadoEm: Value(DateTime.now()),
      ),
    );
  }

  /// Exclui a Nota, suas Anotações e a pasta de mídia no filesystem.
  Future<void> delete(String id) =>
      BackgroundLoading.run(tr('Excluindo...'), (_) => _deleteImpl(id));

  Future<void> _deleteImpl(String id) async {
    _plaintextCache.clear();
    final allMessageIds = await getMessageIds(id, allContainers: true);
    final messageIds = await _collectSubtreeIds(allMessageIds);
    await db.transaction(() async {
      await (db.delete(
        db.calendarMarks,
      )..where((mark) => mark.conversationId.equals(id))).go();
      await (db.delete(
        db.messages,
      )..where((m) => m.conversationId.equals(id))).go();
      await (db.delete(
        db.tags,
      )..where((t) => t.conversationId.equals(id))).go();
      await (db.delete(db.conversations)..where((c) => c.id.equals(id))).go();
    });
    await storage.deleteConversationFolder(id);
    await EditDraftStore.deleteMany(messageIds);
  }

  Conversation _toModel(ConversationRow row) => Conversation(
    id: row.id,
    titulo: row.titulo,
    criadoEm: row.criadoEm,
    atualizadoEm: row.atualizadoEm,
    protegidoPorSenha: row.protegidoPorSenha,
    rascunho: row.rascunho,
    fixadaEm: row.fixadaEm,
    modoVisualizacao: row.modoVisualizacao,
    ocultarNomesMidia: row.ocultarNomesMidia,
    tituloAutomatico: row.tituloAutomatico,
  );

  /// Página "de chat": devolve as [limit] anotações MAIS RECENTES
  /// (maior `position`) começando a [offset] anotações do fim. A ordem
  /// devolvida é **crescente** (mais antigas primeiro).
  ///
  /// - `offset: 0` → as `limit` mais recentes.
  /// - `offset: 100` → as `limit` anteriores a essas.
  ///
  /// Usada pela `ChatScreen`. A `SearchResultsScreen` usa
  /// `watchAllMessages` (sem limite).
  Stream<List<Message>> watchMessagesPaginated(
    String conversationId, {
    int limit = 100,
    int offset = 0,
    String? envelopeId,
  }) {
    final query = db.select(db.messages)
      ..where(
        (m) =>
            m.conversationId.equals(conversationId) &
            _envelopeCondition(m, envelopeId),
      )
      ..orderBy([
        (m) => OrderingTerm.desc(m.position),
        (m) => OrderingTerm.desc(m.id),
      ])
      ..limit(limit, offset: offset);

    return query.watch().asyncMap((rows) async {
      final isProtected = await _isProtected(conversationId);
      if (!isProtected) {
        // Caminho rápido: sem decifrar, sem Future.wait, sem cache.
        return rows.map(_messageToModel).toList();
      }
      final key = _unlockedKeys[conversationId];
      return _decryptRows(rows, true, key);
    });
  }

  /// Sem paginação. Usado pela `SearchResultsScreen`
  /// para varrer a nota inteira (a paginação da `ChatScreen` não pode
  /// afetar a busca).
  Stream<List<Message>> watchAllMessages(String conversationId) =>
      (db.select(db.messages)
            ..where((m) => m.conversationId.equals(conversationId))
            ..orderBy([
              (m) => OrderingTerm.asc(m.position),
              (m) => OrderingTerm.asc(m.id),
            ]))
          .watch()
          .asyncMap((rows) async {
            final isProtected = await _isProtected(conversationId);
            return _decryptRows(
              rows,
              isProtected,
              _unlockedKeys[conversationId],
            );
          });

  /// Quantas anotações a nota tem. Usado pela `ChatScreen` para saber
  /// quando parar de paginar.
  Future<int> countMessages(String conversationId, {String? envelopeId}) async {
    final count = db.messages.id.count();
    final row =
        await (db.selectOnly(db.messages)
              ..addColumns([count])
              ..where(
                db.messages.conversationId.equals(conversationId) &
                    _envelopeCondition(db.messages, envelopeId),
              ))
            .getSingle();
    return row.read(count) ?? 0;
  }

  Future<int> countInEnvelope(String envelopeId) async {
    final count = db.messages.id.count();
    final row =
        await (db.selectOnly(db.messages)
              ..addColumns([count])
              ..where(db.messages.envelopeId.equals(envelopeId)))
            .getSingle();
    return row.read(count) ?? 0;
  }

  Stream<int> watchCountInEnvelope(String envelopeId) {
    final count = db.messages.id.count();
    final query = db.selectOnly(db.messages)
      ..addColumns([count])
      ..where(db.messages.envelopeId.equals(envelopeId));
    return query.watchSingle().map((row) => row.read(count) ?? 0);
  }

  Future<List<Message>> getEnvelopePath(
    String conversationId,
    String? envelopeId,
  ) async {
    if (envelopeId == null) return const [];
    // Sobe a cadeia por chave primária: antes lia (e decifrava) todos
    // os envelopes da nota para montar um caminho curto.
    final isProtected = await _isProtected(conversationId);
    final reversed = <Message>[];
    String? id = envelopeId;
    final seen = <String>{};
    while (id != null) {
      final currentId = id;
      if (!seen.add(currentId)) {
        throw StateError('Foi encontrada uma hierarquia cíclica de envelopes.');
      }
      final row = await (db.select(db.messages)
            ..where(
              (m) =>
                  m.id.equals(currentId) &
                  m.conversationId.equals(conversationId) &
                  m.tipo.equalsValue(MessageType.envelope),
            ))
          .getSingleOrNull();
      if (row == null) {
        throw StateError('O envelope não existe mais.');
      }
      final envelope = (await _decryptRows(
        [row],
        isProtected,
        _unlockedKeys[conversationId],
      )).single;
      reversed.add(envelope);
      id = envelope.envelopeId;
    }
    return reversed.reversed.toList();
  }

  /// Contagem de anotações da nota, ao vivo. Reage a qualquer
  /// inserção ou exclusão, venha de onde vier.
  Stream<int> watchMessageCount(String conversationId, {String? envelopeId}) {
    final count = db.messages.id.count();
    final query = db.selectOnly(db.messages)
      ..addColumns([count])
      ..where(
        db.messages.conversationId.equals(conversationId) &
            _envelopeCondition(db.messages, envelopeId),
      );
    return query.watchSingle().map((row) => row.read(count) ?? 0);
  }

  /// Consulta `protegidoPorSenha` da nota. Barato (índice implícito em
  /// `conversations.id`).
  Future<bool> _isProtected(String conversationId) async {
    final row = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(conversationId))).getSingleOrNull();
    return row?.protegidoPorSenha ?? false;
  }

  Expression<bool> _envelopeCondition(Messages table, String? envelopeId) =>
      envelopeId == null
      ? table.envelopeId.isNull()
      : table.envelopeId.equals(envelopeId);

  Future<void> _validateEnvelope(
    String conversationId,
    String? envelopeId,
  ) async {
    if (envelopeId == null) return;
    final parent = await (db.select(
      db.messages,
    )..where((m) => m.id.equals(envelopeId))).getSingleOrNull();
    if (parent == null ||
        parent.conversationId != conversationId ||
        parent.tipo != MessageType.envelope) {
      throw StateError('O envelope de destino não existe nesta nota.');
    }
  }

  Future<List<Message>> _decryptRows(
    List<MessageRow> rows,
    bool isProtected,
    List<int>? key,
  ) async {
    if (!isProtected) {
      return rows.map(_messageToModel).toList();
    }
    if (key == null) {
      return rows.map(_withPlaceholders).toList();
    }
    return Future.wait(
      rows.map((row) async {
        try {
          return await _decryptRow(row, key);
        } catch (e) {
          // Um campo corrompido (ou cifrado com chave velha) não pode
          // derrubar a nota inteira: a anotação vira placeholder e
          // o resto continua acessível, inclusive para excluir a ruim.
          debugPrint('Falha ao decifrar anotação ${row.id}: $e');
          return _withPlaceholders(row);
        }
      }),
    );
  }

  Future<Message> _decryptRow(MessageRow row, List<int> key) async {
    // 6.8: cache quente → re-render instantâneo.
    final cached = _plaintextCache[row.id];
    if (cached != null) {
      return _messageToModel(
        row,
        overrides: (
          conteudoTexto: cached.conteudoTexto,
          arquivoNomeOriginal: cached.arquivoNomeOriginal,
          arquivoNomeExibicao: cached.arquivoNomeExibicao,
          arquivoMimeType: cached.arquivoMimeType,
        ),
      );
    }

    _DecryptedFields fields;
    if (row.tipo == MessageType.texto || row.tipo == MessageType.envelope) {
      final raw = row.conteudoTexto;
      fields = _DecryptedFields(
        conteudoTexto: raw == null
            ? null
            : await PasswordCrypto.decryptField(raw, key),
        arquivoNomeOriginal: row.arquivoNomeOriginal,
        arquivoNomeExibicao: row.arquivoNomeExibicao,
        arquivoMimeType: row.arquivoMimeType,
      );
    } else {
      final rawOriginal = row.arquivoNomeOriginal;
      final rawExibicao = row.arquivoNomeExibicao;
      final rawMime = row.arquivoMimeType;
      fields = _DecryptedFields(
        conteudoTexto: row.conteudoTexto,
        arquivoNomeOriginal: rawOriginal == null
            ? null
            : await PasswordCrypto.decryptField(rawOriginal, key),
        arquivoNomeExibicao: rawExibicao == null
            ? null
            : await PasswordCrypto.decryptField(rawExibicao, key),
        arquivoMimeType: rawMime == null
            ? null
            : await PasswordCrypto.decryptField(rawMime, key),
      );
    }

    _plaintextCache[row.id] = fields;
    return _messageToModel(
      row,
      overrides: (
        conteudoTexto: fields.conteudoTexto,
        arquivoNomeOriginal: fields.arquivoNomeOriginal,
        arquivoNomeExibicao: fields.arquivoNomeExibicao,
        arquivoMimeType: fields.arquivoMimeType,
      ),
    );
  }

  Message _withPlaceholders(MessageRow row) => _messageToModel(
    row,
    overrides: (
      conteudoTexto: row.conteudoTexto == null ? null : '••••••',
      arquivoNomeOriginal: row.arquivoNomeOriginal == null ? null : '••••',
      arquivoNomeExibicao: row.arquivoNomeExibicao == null ? null : '••••',
      arquivoMimeType: row.arquivoMimeType == null ? null : '••••',
    ),
  );

  /// RF02.1 — salva o texto em composição sem atribuir data. Chamado a cada
  /// pausa de digitação; o debounce fica a cargo da UI (`ChatScreen`), não
  /// deste método.
  Future<void> saveDraft(String conversationId, String draft) async {
    // Em nota protegida o rascunho é cifrado com a chave da sessão,
    // como o texto das anotações — antes ele ia em texto puro para o
    // banco (e para o manifesto do backup). Se a sessão estiver
    // bloqueada, não grava nada: melhor manter o rascunho anterior do
    // que persistir texto puro.
    final String stored;
    try {
      stored = draft.isEmpty
          ? ''
          : await _encodeForStorage(conversationId, draft) ?? '';
    } on StateError {
      return;
    }
    await (db.update(db.conversations)
          ..where((c) => c.id.equals(conversationId)))
        .write(ConversationsCompanion(rascunho: Value(stored)));
  }

  /// RF02.2 — confirma o rascunho como UMA única Anotação de texto, mesmo
  /// que tenha quebras de linha internas (diferente da v4.0, que gerava uma
  /// Linha por quebra — aqui uma ação de envio = uma Anotação). A data é
  /// atribuída neste exato momento, nunca durante a digitação.
  ///
  /// Não faz nada se o rascunho estiver vazio (só espaços em branco).
  Future<void> sendDraft(String conversationId, {String? envelopeId}) async {
    _plaintextCache
        .clear(); // a nova Anotação vai invalidar o cache de todas as anteriores
    final conversation = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(conversationId))).getSingle();

    final content = (await _draftPlaintext(conversation)).trim();
    if (content.isEmpty) return;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    // Se a nota está protegida, cifra o conteúdo antes de gravar.
    // Se não está, `_encodeForStorage` devolve o texto como está.
    final storedContent = await _encodeForStorage(conversationId, content);

    await db.transaction(() async {
      await _validateEnvelope(conversationId, envelopeId);
      final position = await _nextPosition(conversationId, envelopeId);

      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              id: _uuid.v4(),
              conversationId: conversationId,
              envelopeId: Value(envelopeId),
              position: position,
              tipo: Value(MessageType.texto),
              conteudoTexto: Value(storedContent),
              data: today,
            ),
          );

      await (db.update(
        db.conversations,
      )..where((c) => c.id.equals(conversationId))).write(
        ConversationsCompanion(
          rascunho: const Value(''),
          atualizadoEm: Value(now),
        ),
      );
    });
  }

  /// RF02.4 / RF03 — reescreve o conteúdo de uma Anotação de texto já
  /// enviada SEM tocar em `data`. A imutabilidade da data é garantida por
  /// este método simplesmente nunca escrever a coluna `data` aqui — não há
  /// heurística de diff/similaridade envolvida (ver nota de RF03 na spec).
  Future<void> updateMessageContent(String messageId, String newContent) async {
    // Descobre a nota da anotação para saber se precisa cifrar.
    _plaintextCache.remove(messageId);
    final row = await (db.select(
      db.messages,
    )..where((m) => m.id.equals(messageId))).getSingleOrNull();
    if (row == null) return;

    final stored = await _encodeForStorage(row.conversationId, newContent);

    await (db.update(db.messages)..where((m) => m.id.equals(messageId))).write(
      MessagesCompanion(conteudoTexto: Value(stored)),
    );
  }

  /// RF02.5 — exclusão explícita e distinta de qualquer edição de conteúdo.
  Future<void> deleteMessage(String messageId) async {
    await deleteMessagesMany([messageId]);
  }

  /// RF02.6 / RF03 — sobrescrita manual da data de qualquer Anotação, a
  /// qualquer momento, independente do fluxo automático de envio.
  Future<void> setMessageDateManually(String messageId, DateTime date) async {
    final dateOnly = DateTime(date.year, date.month, date.day);
    await (db.update(db.messages)..where((m) => m.id.equals(messageId))).write(
      MessagesCompanion(
        data: Value(dateOnly),
        dataEditadaManualmente: const Value(true),
      ),
    );
  }

  /// Sprint 6: `position` passa a usar **gaps de 1000** para permitir
  /// inserções no meio sem renumerar em massa. Notas antigas têm
  /// `position` 0..N-1, que continua sendo uma sequência válida (o gap
  /// só é criado ao inserir novas).
  static const int _positionGap = 1000;
  static const int _sqlChunkSize = 500;

  Future<int> _nextPosition(String conversationId, [String? envelopeId]) async {
    final maxRow =
        await (db.selectOnly(db.messages)
              ..addColumns([db.messages.position.max()])
              ..where(
                db.messages.conversationId.equals(conversationId) &
                    _envelopeCondition(db.messages, envelopeId),
              ))
            .getSingleOrNull();
    final last = maxRow?.read(db.messages.position.max());
    return last == null ? _positionGap : last + _positionGap;
  }

  Message _messageToModel(
    MessageRow row, {
    ({
      String? conteudoTexto,
      String? arquivoNomeOriginal,
      String? arquivoNomeExibicao,
      String? arquivoMimeType,
    })?
    overrides,
  }) => Message(
    id: row.id,
    conversationId: row.conversationId,
    envelopeId: row.envelopeId,
    tagId: row.tagId,
    position: row.position,
    tipo: row.tipo,
    conteudoTexto: overrides?.conteudoTexto ?? row.conteudoTexto,
    arquivoPath: row.arquivoPath,
    arquivoNomeOriginal:
        overrides?.arquivoNomeOriginal ?? row.arquivoNomeOriginal,
    arquivoNomeExibicao:
        overrides?.arquivoNomeExibicao ?? row.arquivoNomeExibicao,
    arquivoMimeType: overrides?.arquivoMimeType ?? row.arquivoMimeType,
    arquivoTamanhoBytes: row.arquivoTamanhoBytes,
    data: row.data,
    dataEditadaManualmente: row.dataEditadaManualmente,
  );

  /// RF02.3 — copia o arquivo para o storage e cria uma Anotação de anexo
  /// com a data de hoje. Se o banco falhar, remove o arquivo copiado para
  /// não deixar órfão.
  Future<void> sendAttachment({
    required String conversationId,
    required MessageType tipo,
    required File file,
    required String nomeOriginal,
    String? envelopeId,
    String? mimeTypeOverride,
  }) async {
    assert(
      tipo != MessageType.texto && tipo != MessageType.envelope,
      'Use sendDraft/NewMessage.envelope for non-attachment messages',
    );
    await appendMessages(conversationId, [
      NewMessage.arquivo(
        tipo: tipo,
        arquivo: file,
        nomeOriginal: nomeOriginal,
        mimeTypeOverride: mimeTypeOverride,
        envelopeId: envelopeId,
      ),
    ], envelopeId: envelopeId);
  }

  /// Sprint 7 (7.1a) — insere N anotações de uma vez, em **duas fases**:
  ///
  /// **Fase 1 (fora da transação):** copia arquivos para o storage e cifra
  /// metadados (paralelo, via `Future.wait`). Se [isCancelled] retornar
  /// `true` entre arquivos, aborta a fase 1, apaga o que já foi copiado e
  /// devolve lista vazia (sem tocar no banco).
  ///
  /// **Fase 2 (uma transação):** calcula `_nextPosition` uma vez, atribui
  /// `base + i * _positionGap` para cada item, insere todas as linhas e
  /// atualiza `Conversations.atualizadoEm` — tudo ou nada.
  ///
  /// Se qualquer passo falhar, apaga **todos** os arquivos copiados nesta
  /// chamada (invariante 18 do `SPRINT_7_PLAN.md`) e relança o erro.
  ///
  /// Devolve a lista de `id`s criados, na mesma ordem de [items].
  /// Lista vazia → no-op (devolve `[]`).
  ///
  /// Notas:
  /// - **Não** valida tag contra a nota aqui — o chamador (encaminhar)
  ///   já resolveu via `TagRepository.createOrGet`. O `tagId` chega
  ///   pertencendo ao destino. Se quiser defesa em profundidade, o chamador
  ///   deve validar antes; aqui confiamos no contrato (S7-2: primitiva única).
  /// - **Não** faz commit por lote de 10 — a divisão em lotes é decisão do
  ///   chamador (S7-11), para que cada `appendMessages` seja atômico por si
  ///   só. Ver bloco 7.3.
  /// [onProgress]: chamado com quantos itens DESTA chamada já foram
  /// preparados (1..items.length), para o chamador que já abriu o
  /// aviso (envio em lotes, encaminhar, compartilhar recebido)
  /// alimentar a própria barra sem reiniciar a cada lote interno.
  /// Nesse caso passe também [nestedLoading] para não abrir uma
  /// segunda tarefa visível brigando pela pílula.
  Future<List<String>> appendMessages(
    String conversationId,
    List<NewMessage> items, {
    bool Function()? isCancelled,
    String? envelopeId,
    void Function(int done)? onProgress,
    void Function(double fraction, String? progressText)?
    onFractionProgress,
    bool nestedLoading = false,
  }) {
    final hasFiles = items.any(
      (i) => i.tipo != MessageType.texto && i.tipo != MessageType.envelope,
    );
    return BackgroundLoading.run(
      hasFiles ? tr('Importando arquivos...') : tr('Carregando...'),
      (task) => _appendMessagesImpl(
        conversationId,
        items,
        isCancelled: isCancelled,
        envelopeId: envelopeId,
        loadingTask: task,
        onProgress: onProgress,
        onFractionProgress: onFractionProgress,
      ),
      total: items.length,
      nested: nestedLoading,
    );
  }

  Future<List<String>> _appendMessagesImpl(
    String conversationId,
    List<NewMessage> items, {
    bool Function()? isCancelled,
    String? envelopeId,
    BackgroundLoadingTask? loadingTask,
    void Function(int done)? onProgress,
    void Function(double fraction, String? progressText)?
    onFractionProgress,
  }) async {
    if (items.isEmpty) return const [];

    // Validação barata e imediata (antes de copiar arquivo nenhum).
    for (var i = 0; i < items.length; i++) {
      final err = items[i].validate();
      if (err != null) {
        throw ArgumentError('appendMessages[$i]: $err');
      }
    }

    // Lê a nota uma vez: precisamos do estado de proteção para cifrar
    // e (no fim) atualizar `atualizadoEm`.
    final conversation = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(conversationId))).getSingleOrNull();
    if (conversation == null) {
      throw StateError('A nota não existe mais.');
    }
    final targetEnvelope = envelopeId ?? items.first.envelopeId;
    for (final item in items) {
      final itemEnvelope = item.envelopeId ?? targetEnvelope;
      if (itemEnvelope != targetEnvelope) {
        throw ArgumentError(
          'Uma operação appendMessages não pode misturar contêineres.',
        );
      }
    }
    await _validateEnvelope(conversationId, targetEnvelope);
    final isProtected = conversation.protegidoPorSenha;
    final key = _unlockedKeys[conversationId];
    if (isProtected && key == null) {
      throw StateError(
        'Nota protegida, mas a sessão não está desbloqueada. '
        'Desbloqueie antes de gravar.',
      );
    }

    // Espaço livre antes de copiar qualquer coisa: lote grande
    // (centenas de arquivos, vários GB) falha cedo e com mensagem
    // clara, sem copiar metade e desfazer. Arquivo temporário é
    // movido (rename no mesmo volume não pede espaço novo), então
    // só as cópias entram na conta. Sem resposta da plataforma
    // (null), segue como antes.
    var copyBytes = 0;
    for (final item in items) {
      final file = item.arquivo;
      if (file == null || item.arquivoTemporario) continue;
      try {
        copyBytes += await file.length();
      } catch (_) {
        // Origem ausente: a fase 1 lança o erro próprio dela.
      }
    }
    if (copyBytes > 0) {
      final free = await storage.availableBytes();
      if (free != null && free < copyBytes) {
        throw Exception(
          'Espaço insuficiente no aparelho: os arquivos somam '
          '${(copyBytes / (1024 * 1024)).toStringAsFixed(0)} MB e há '
          '${(free / (1024 * 1024)).toStringAsFixed(0)} MB livres.',
        );
      }
    }

    // ------------------------------------------------------------------
    // Fase 1 — cópia/move de arquivos + cifra de metadados (fora da transação)
    // ------------------------------------------------------------------

    // Estrutura intermediária: para cada item, o que vai para o banco.
    // `arquivoPath` já é o relativo (ou null em texto).
    final prepared = <_PreparedAppend>[];
    final copiedPaths = <String>[]; // para rollback da fase 1

    try {
      for (var i = 0; i < items.length; i++) {
        if (isCancelled != null && isCancelled()) {
          // Cancelado: limpa o que já copiou e devolve vazio (sem tocar no BD).
          for (final p in copiedPaths) {
            await storage.delete(p);
          }
          return const [];
        }

        final item = items[i];

        if (item.tipo == MessageType.texto ||
            item.tipo == MessageType.envelope) {
          final storedContent = isProtected
              ? await PasswordCrypto.encryptField(item.texto!, key!)
              : item.texto!;
          prepared.add(
            _PreparedAppend(
              tipo: item.tipo,
              conteudoTexto: storedContent,
              arquivoPath: null,
              nomeOriginal: null,
              nomeExibicao: null,
              mimeType: null,
              tamanhoBytes: null,
              data: _dateOnly(item.data ?? DateTime.now()),
              dataEditadaManualmente: item.dataEditadaManualmente,
              tagId: item.tagId,
              envelopeId: targetEnvelope,
            ),
          );
          // Progresso só depois do item pronto: a barra avança
          // conforme conclui e chega ao total no último.
          loadingTask?.update(current: i + 1, total: items.length);
          onProgress?.call(i + 1);
          continue;
        }

        // Não-texto: copia (ou move, se temporário do app) + cifra.
        // No move, um rollback posterior apaga o destino e a origem
        // temporária já não existe — ela era descartável por definição.
        // Progresso por bytes dentro do arquivo: a fração do lote
        // avança durante a cópia de um arquivo gigante (não só ao
        // concluir o item) e, no arquivo único, a pílula mostra
        // "X GB de Y GB". No move por rename não há cópia e nenhum
        // evento é emitido — a conclusão do item avança a barra.
        void copyProgress(int done, int total) {
          if (total <= 0) return;
          final fraction = (i + done / total) / items.length;
          final text = items.length == 1
              ? '${formatBytes(done)} ${tr('de')} ${formatBytes(total)}'
              : null;
          loadingTask?.update(fraction: fraction, progressText: text);
          onFractionProgress?.call(fraction, text);
        }

        final stored = item.arquivoTemporario
            ? await storage.moveFile(
                item.arquivo!,
                conversationId,
                onCopyProgress: copyProgress,
                isCancelled: isCancelled,
              )
            : await storage.saveFile(
                item.arquivo!,
                conversationId,
                onCopyProgress: copyProgress,
                isCancelled: isCancelled,
              );
        copiedPaths.add(stored.relativePath);

        final nomeExibicao = item.nomeExibicao ?? item.nomeOriginal!;
        final storedOriginal = isProtected
            ? await PasswordCrypto.encryptField(item.nomeOriginal!, key!)
            : item.nomeOriginal!;
        final storedExibicao = isProtected
            ? await PasswordCrypto.encryptField(nomeExibicao, key!)
            : nomeExibicao;
        final mimeType = item.mimeTypeOverride ?? stored.mimeType;
        final storedMime = mimeType == null
            ? null
            : (isProtected
                  ? await PasswordCrypto.encryptField(mimeType, key!)
                  : mimeType);

        prepared.add(
          _PreparedAppend(
            tipo: item.tipo,
            conteudoTexto: null,
            arquivoPath: stored.relativePath,
            nomeOriginal: storedOriginal,
            nomeExibicao: storedExibicao,
            mimeType: storedMime,
            tamanhoBytes: stored.sizeBytes,
            data: _dateOnly(item.data ?? DateTime.now()),
            dataEditadaManualmente: item.dataEditadaManualmente,
            tagId: item.tagId,
            envelopeId: targetEnvelope,
          ),
        );
        loadingTask?.update(current: i + 1, total: items.length);
        onProgress?.call(i + 1);
      }
    } on MediaCopyCancelled {
      // Cancelado no meio da cópia de um arquivo gigante: mesmo
      // desfecho do cancelamento entre itens — nada entra, o
      // parcial já foi apagado pelo storage e o resto do lote é
      // desfeito aqui.
      for (final p in copiedPaths) {
        await storage.delete(p);
      }
      return const [];
    } catch (_) {
      // Rollback da fase 1: apaga tudo o que copiou.
      for (final p in copiedPaths) {
        await storage.delete(p);
      }
      rethrow;
    }

    // ------------------------------------------------------------------
    // Fase 2 — uma transação, todas as linhas
    // ------------------------------------------------------------------

    final createdIds = <String>[];
    try {
      await db.transaction(() async {
        // Uma única consulta de `_nextPosition` para todos os itens.
        final base = await _nextPosition(conversationId, targetEnvelope);
        final now = DateTime.now();

        // Inserts em lote: 600 arquivos eram 600 round-trips.
        final companions = <MessagesCompanion>[];
        for (var i = 0; i < prepared.length; i++) {
          final p = prepared[i];
          final id = _uuid.v4();
          createdIds.add(id);
          companions.add(
                MessagesCompanion.insert(
                  id: id,
                  conversationId: conversationId,
                  envelopeId: Value(p.envelopeId),
                  position: base + i * _positionGap,
                  tipo: Value(p.tipo),
                  conteudoTexto: p.conteudoTexto == null
                      ? const Value.absent()
                      : Value(p.conteudoTexto),
                  arquivoPath: p.arquivoPath == null
                      ? const Value.absent()
                      : Value(p.arquivoPath),
                  arquivoNomeOriginal: p.nomeOriginal == null
                      ? const Value.absent()
                      : Value(p.nomeOriginal),
                  arquivoNomeExibicao: p.nomeExibicao == null
                      ? const Value.absent()
                      : Value(p.nomeExibicao),
                  arquivoMimeType: p.mimeType == null
                      ? const Value.absent()
                      : Value(p.mimeType),
                  arquivoTamanhoBytes: p.tamanhoBytes == null
                      ? const Value.absent()
                      : Value(p.tamanhoBytes),
                  data: p.data,
                  dataEditadaManualmente: Value(p.dataEditadaManualmente),
                  tagId: p.tagId == null
                      ? const Value.absent()
                      : Value(p.tagId),
                ),
          );
        }
        await db.batch((batch) {
          batch.insertAll(db.messages, companions);
        });

        // Uma única atualização de `atualizadoEm`.
        await (db.update(db.conversations)
              ..where((c) => c.id.equals(conversationId)))
            .write(ConversationsCompanion(atualizadoEm: Value(now)));
      });
    } catch (_) {
      // Rollback da fase 1 (a transação já desfez o BD).
      for (final p in copiedPaths) {
        await storage.delete(p);
      }
      rethrow;
    }

    // Cache de plaintext: as linhas novas ainda não têm cache; nada a
    // invalidar (o `_decryptRows` vai preencher na próxima leitura). Mas,
    // por consistência com os outros métodos de escrita (invariante 15 do
    // mapa), limpamos — é barato e evita surpresa se o `_nextPosition`
    // tiver mexido em algo fora do comum.
    // (O `sendDraft` faz `_plaintextCache.clear()` no início; aqui fazemos
    // no fim, o que é equivalente em efeito.)
    // Não limpamos por messageId porque não há ids antigos envolvidos.
    _plaintextCache.removeWhere((k, _) => false); // no-op; mantido por clareza

    return createdIds;
  }

  /// Encaminha as anotações de [messageIds] (todas da mesma origem) para
  /// [destinationConversationId]. Cada anotação gera um **novo** `id` e um
  /// **novo** arquivo físico no destino (S7-1: cópia física por anotação),
  /// então excluir a origem **não** afeta o destino.
  ///
  /// Origem e destino podem ser protegidos por senha, mas o destino precisa
  /// estar desbloqueado para que os metadados sejam cifrados.
  ///
  /// Opções:
  /// - [keepOriginalDate] → `true` preserva `data`/`dataEditadaManualmente`
  ///   de cada anotação; `false` (default) usa a data de hoje.
  /// - [carryTag] → `true` recria a tag da origem no destino
  ///   (`TagRepository.createOrGet` por nome normalizado + cor) e a aplica
  ///   na anotação encaminhada; `false` (default) não leva tag.
  ///
  /// Arquivo físico ausente (órfão) → a anotação é **pulada** e contada em
  /// [ForwardResult.skippedCount]. Demais anotações são encaminhadas
  /// normalmente. Não há falha total por causa de um arquivo faltante.
  ///
  /// Processa em **lotes de 10** via `appendMessages`, com
  /// [isCancelled] consultado entre lotes. Lotes já enviados permanecem
  /// mesmo em caso de cancelamento/falha.
  ///
  /// Devolve [ForwardResult] com ids criados, total e ignoradas.
  Future<ForwardResult> forwardMessages({
    required String destinationConversationId,
    required Iterable<String> messageIds,
    bool keepOriginalDate = false,
    bool carryTag = false,
    bool Function()? isCancelled,
    String? destinationEnvelopeId,
  }) {
    final ids = messageIds.toList();
    return BackgroundLoading.run(
      tr('Copiando...'),
      (task) => _forwardMessagesImpl(
        destinationConversationId: destinationConversationId,
        messageIds: ids,
        keepOriginalDate: keepOriginalDate,
        carryTag: carryTag,
        isCancelled: isCancelled,
        destinationEnvelopeId: destinationEnvelopeId,
        loadingTask: task,
      ),
      total: ids.length,
    );
  }

  Future<ForwardResult> _forwardMessagesImpl({
    required String destinationConversationId,
    required Iterable<String> messageIds,
    bool keepOriginalDate = false,
    bool carryTag = false,
    bool Function()? isCancelled,
    String? destinationEnvelopeId,
    BackgroundLoadingTask? loadingTask,
  }) async {
    final ids = messageIds.toSet().toList();
    if (ids.isEmpty) {
      return const ForwardResult(createdIds: [], skippedCount: 0, total: 0);
    }

    // Lê origem + destino para saber o estado de proteção.
    final source = await getMessagesByIds(ids);
    if (source.isEmpty) {
      return const ForwardResult(createdIds: [], skippedCount: 0, total: 0);
    }

    final destRow = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(destinationConversationId))).getSingleOrNull();
    if (destRow == null) {
      throw StateError('A nota de destino não existe mais.');
    }
    final destProtected = destRow.protegidoPorSenha;
    if (destProtected && _unlockedKeys[destinationConversationId] == null) {
      throw StateError(
        'A nota de destino está protegida, mas a sessão não está '
        'desbloqueada. Desbloqueie antes de encaminhar.',
      );
    }

    // Resolve tags no destino, se `carryTag`.
    final tagRepo = TagRepository(db);
    final tagMap = <String, String?>{}; // origem -> destino (null = falhou)
    if (carryTag) {
      final originTagIds = source
          .map((m) => m.tagId)
          .whereType<String>()
          .toSet();
      for (final originTagId in originTagIds) {
        final tag = await (db.select(
          db.tags,
        )..where((t) => t.id.equals(originTagId))).getSingleOrNull();
        if (tag == null) {
          tagMap[originTagId] = null;
          continue;
        }
        var tagNome = tag.nome;
        var tagCor = tag.cor;
        // Tag legada ainda cifrada: decifra com a chave da origem
        // se ela estiver desbloqueada; sem chave, não leva a tag
        // (nunca grava o ciphertext como se fosse nome em claro).
        final sourceKey = _unlockedKeys[tag.conversationId];
        if (PasswordCrypto.looksEncrypted(tagNome)) {
          if (sourceKey == null) {
            tagMap[originTagId] = null;
            continue;
          }
          try {
            tagNome = await PasswordCrypto.decryptField(tagNome, sourceKey);
            if (PasswordCrypto.looksEncrypted(tagCor)) {
              tagCor = await PasswordCrypto.decryptField(tagCor, sourceKey);
            }
          } catch (_) {
            tagMap[originTagId] = null;
            continue;
          }
        }
        final created = await tagRepo.createOrGet(
          conversationId: destinationConversationId,
          nome: tagNome,
          cor: tagCor,
        );
        tagMap[originTagId] = created.id;
      }
    }

    // Monta os NewMessage. Fase 1 do appendMessages fará a cópia física.
    // Arquivo ausente => pula a anotação.
    final items = <NewMessage>[];
    var skipped = 0;
    for (final m in source) {
      if (isCancelled != null && isCancelled()) break;

      if (m.tipo == MessageType.texto) {
        items.add(
          NewMessage.texto(
            m.conteudoTexto ?? '',
            data: keepOriginalDate ? m.data : null,
            dataEditadaManualmente: keepOriginalDate
                ? m.dataEditadaManualmente
                : false,
            tagId: carryTag && m.tagId != null ? tagMap[m.tagId] : null,
          ),
        );
        continue;
      }

      final relPath = m.arquivoPath;
      if (relPath == null) {
        skipped++;
        continue;
      }
      final physical = await storage.resolve(relPath);
      if (!await physical.exists()) {
        skipped++;
        continue;
      }

      items.add(
        NewMessage.arquivo(
          tipo: m.tipo,
          arquivo: physical,
          nomeOriginal: m.arquivoNomeOriginal ?? 'arquivo',
          nomeExibicao: m.arquivoNomeExibicao,
          mimeTypeOverride: m.arquivoMimeType == createdTextDocumentMimeType
              ? createdTextDocumentMimeType
              // Sprint 23: a folha guarda seu MIME próprio; sem isso o
              // encaminhamento perderia o tipo (o `lookupMimeType` de
              // `.folha` não devolve o MIME da folha).
              : m.arquivoMimeType == folhaMimeType
              ? folhaMimeType
              : null,
          data: keepOriginalDate ? m.data : null,
          dataEditadaManualmente: keepOriginalDate
              ? m.dataEditadaManualmente
              : false,
          tagId: carryTag && m.tagId != null ? tagMap[m.tagId] : null,
        ),
      );
    }

    if (items.isEmpty) {
      return ForwardResult(
        createdIds: const [],
        skippedCount: skipped,
        total: source.length,
      );
    }

    // Envio em lotes de 10.
    const batchSize = 10;
    final createdIds = <String>[];
    for (var start = 0; start < items.length; start += batchSize) {
      if (isCancelled != null && isCancelled()) break;
      final end = (start + batchSize) > items.length
          ? items.length
          : start + batchSize;
      final chunk = items.sublist(start, end);
      final base = createdIds.length;
      final created = await appendMessages(
        destinationConversationId,
        chunk,
        isCancelled: isCancelled,
        envelopeId: destinationEnvelopeId,
        nestedLoading: true,
        onProgress: (done) =>
            loadingTask?.update(current: base + done, total: ids.length),
        // Sem isto a fração por bytes ficava na tarefa aninhada
        // (invisível) e a pílula congelava na contagem durante a
        // cópia de um arquivo gigante.
        onFractionProgress: (fraction, text) => loadingTask?.update(
          fraction: ids.isEmpty
              ? null
              : (base + fraction * chunk.length) / ids.length,
          progressText: ids.length == 1 ? text : null,
        ),
      );
      createdIds.addAll(created);
    }
    // Itens pulados (arquivo ausente) também contam como concluídos
    // para a barra fechar em 100% ao terminar.
    loadingTask?.update(current: ids.length, total: ids.length);

    return ForwardResult(
      createdIds: createdIds,
      skippedCount: skipped,
      total: source.length,
    );
  }

  /// Sprint 7 (7.1b) — devolve as [Message] dos [ids] informados, **já
  /// decifradas**, ordenadas por `position` (não pela ordem de [ids]).
  ///
  /// Consulta em **blocos de 500** ids para respeitar o limite de variáveis
  /// do SQLite (invariante 20 do `SPRINT_7_PLAN.md`). Reusa `_decryptRows`
  /// e o cache de plaintext — em nota não protegida, caminho rápido.
  ///
  /// Ids inexistentes são **ignorados** (não é erro). Lista vazia devolve
  /// lista vazia. Duplicatas em [ids] não duplicam o resultado.
  ///
  /// Usado pela seleção (7.2), encaminhar (7.4) e compartilhar (7.5).
  Future<List<Message>> getMessagesByIds(Iterable<String> ids) async {
    final unique = ids.toSet().toList();
    if (unique.isEmpty) return const [];

    const chunkSize = 500;
    final rows = <MessageRow>[];
    for (var start = 0; start < unique.length; start += chunkSize) {
      final end = (start + chunkSize) > unique.length
          ? unique.length
          : start + chunkSize;
      final chunk = unique.sublist(start, end);
      final part = await (db.select(
        db.messages,
      )..where((m) => m.id.isIn(chunk))).get();
      rows.addAll(part);
    }
    if (rows.isEmpty) return const [];

    // Uma consulta de `protegidoPorSenha` por nota representada.
    // Como todas as anotações em [ids] vêm do mesmo contexto de uso
    // (seleção/encaminhamento de UMA nota), normalmente é 1 só.
    final convIds = rows.map((r) => r.conversationId).toSet();
    final protectedByConv = <String, bool>{};
    for (final convId in convIds) {
      protectedByConv[convId] = await _isProtected(convId);
    }

    // _decryptRows assume uma única nota; por segurança, agrupa.
    // (Na prática, ids vêm sempre de uma nota; o agrupamento evita
    // ambiguidade se o chamador misturar.)
    final result = <Message>[];
    final byConv = <String, List<MessageRow>>{};
    for (final r in rows) {
      (byConv[r.conversationId] ??= []).add(r);
    }
    for (final entry in byConv.entries) {
      final isProtected = protectedByConv[entry.key] ?? false;
      final key = _unlockedKeys[entry.key];
      final decrypted = await _decryptRows(entry.value, isProtected, key);
      result.addAll(decrypted);
    }

    result.sort((a, b) {
      final byPosition = a.position.compareTo(b.position);
      return byPosition != 0 ? byPosition : a.id.compareTo(b.id);
    });
    return result;
  }

  /// Sprint 7 (7.1b) — todos os ids de anotações da nota, ordenados por
  /// `position`. Não decifra nada (devolve só `id`s), então é barato mesmo
  /// em nota protegida e em nota grande.
  ///
  /// Usado por "Selecionar tudo" no modo seleção (7.2), sem carregar conteúdo.
  Future<List<String>> getMessageIds(
    String conversationId, {
    String? envelopeId,
    bool allContainers = false,
  }) async {
    final query = db.selectOnly(db.messages)
      ..addColumns([db.messages.id])
      ..where(
        allContainers
            ? db.messages.conversationId.equals(conversationId)
            : db.messages.conversationId.equals(conversationId) &
                  _envelopeCondition(db.messages, envelopeId),
      )
      ..orderBy([
        OrderingTerm.asc(db.messages.position),
        OrderingTerm.asc(db.messages.id),
      ]);
    final rows = await query.get();
    return rows.map((r) => r.read(db.messages.id)!).toList();
  }

  /// Anotações de anexo da nota, decifradas e em ordem
  /// de `position`. Não lê nem decifra anotações de texto. Usado pelo
  /// visualizador para o swipe entre mídias.
  Future<List<Message>> getAttachmentMessages(
    String conversationId, {
    String? envelopeId,
  }) async {
    final rows =
        await (db.select(db.messages)
              ..where(
                (m) =>
                    m.conversationId.equals(conversationId) &
                    _envelopeCondition(m, envelopeId) &
                    m.tipo.equalsValue(MessageType.texto).not() &
                    m.tipo.equalsValue(MessageType.envelope).not(),
              )
              ..orderBy([
                (m) => OrderingTerm.asc(m.position),
                (m) => OrderingTerm.asc(m.id),
              ]))
            .get();
    if (rows.isEmpty) return const [];
    final isProtected = await _isProtected(conversationId);
    return _decryptRows(rows, isProtected, _unlockedKeys[conversationId]);
  }

  /// Helper interno do [appendMessages] — o "shape" que vai para o banco,
  /// já cifrado e com arquivo copiado.
  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// RF02.4 — altera só o nome de exibição; `data` intocada.
  Future<void> renameAttachment(String messageId, String novoNome) async {
    _plaintextCache.remove(messageId);
    final row = await (db.select(
      db.messages,
    )..where((m) => m.id.equals(messageId))).getSingleOrNull();
    if (row == null) return;

    final stored = await _encodeForStorage(row.conversationId, novoNome);

    await (db.update(db.messages)..where((m) => m.id.equals(messageId))).write(
      MessagesCompanion(arquivoNomeExibicao: Value(stored)),
    );
  }

  /// Sprint 11 (RF15) — grava o conteúdo editado de um anexo de texto/código.
  /// Atualiza APENAS `arquivoTamanhoBytes`; `data`, `position`, `tagId` e
  /// `atualizadoEm` ficam intactos (invariante 48). Bytes em claro (D7):
  /// não mexe no `_plaintextCache`.
  Future<void> updateAttachmentContent(
    String messageId,
    Uint8List bytes,
  ) async {
    final row = await (db.select(
      db.messages,
    )..where((m) => m.id.equals(messageId))).getSingleOrNull();
    if (row == null) throw StateError('A anotação não existe mais.');
    final path = row.arquivoPath;
    if (path == null) throw StateError('A anotação não tem arquivo.');

    final size = await storage.overwrite(path, bytes);

    await (db.update(db.messages)..where((m) => m.id.equals(messageId))).write(
      MessagesCompanion(arquivoTamanhoBytes: Value(size)),
    );
    await _invalidateAttachmentCache(path);
  }

  /// Substitui o arquivo de um anexo pelo conteúdo de [file] (ex.:
  /// vídeo recortado), sem passar os bytes pela memória. Mesma regra
  /// de [updateAttachmentContent]: só `arquivoTamanhoBytes` muda;
  /// caminho, nome, `data`, `position` e `tagId` ficam intactos. A
  /// troca no disco é atômica (temporário + rename) e [file] é
  /// consumido; se falhar, o arquivo original continua no lugar.
  Future<void> updateAttachmentFile(String messageId, File file) async {
    final row = await (db.select(
      db.messages,
    )..where((m) => m.id.equals(messageId))).getSingleOrNull();
    if (row == null) throw StateError('A anotação não existe mais.');
    final path = row.arquivoPath;
    if (path == null) throw StateError('A anotação não tem arquivo.');

    final size = await storage.replaceWithFile(path, file);

    await (db.update(db.messages)..where((m) => m.id.equals(messageId))).write(
      MessagesCompanion(arquivoTamanhoBytes: Value(size)),
    );
    await _invalidateAttachmentCache(path);
  }

  /// O arquivo foi substituído no mesmo caminho (imagem editada,
  /// vídeo recortado, folha salva): invalida explicitamente as
  /// prévias do arquivo e da miniatura, para nenhuma tela continuar
  /// mostrando o conteúdo antigo do cache de imagens — sem depender
  /// de mtime/tamanho. A miniatura em disco já foi apagada pela
  /// troca; quem exibe vídeo/folha regenera ao ouvir o aviso.
  /// Best-effort: falhar aqui não desfaz o salvamento.
  Future<void> _invalidateAttachmentCache(String path) async {
    try {
      await invalidateMediaFile(await storage.resolve(path));
      await invalidateMediaFile(await storage.thumbnailFileFor(path));
    } catch (_) {
      // Prévia pode ficar antiga até reabrir; o arquivo está salvo.
    }
  }

  /// Dos [ids] informados, quais ainda existem (blocos de 500). Usado pela
  /// varredura de rascunhos de edição.
  Future<Set<String>> existingMessageIds(List<String> ids) async {
    final found = <String>{};
    for (var start = 0; start < ids.length; start += _sqlChunkSize) {
      final end = (start + _sqlChunkSize) > ids.length
          ? ids.length
          : start + _sqlChunkSize;
      final chunk = ids.sublist(start, end);
      final q = db.selectOnly(db.messages)
        ..addColumns([db.messages.id])
        ..where(db.messages.id.isIn(chunk));
      final rows = await q.get();
      found.addAll(rows.map((r) => r.read(db.messages.id)!));
    }
    return found;
  }

  /// RF04 — define, substitui ou remove (tagId == null) a Tag de uma
  /// Anotação. Cada Anotação tem no máximo uma Tag.
  ///
  /// Escreve APENAS `tag_id`: `data`, `dataEditadaManualmente` e o
  /// `atualizadoEm` da Nota permanecem intactos.
  Future<void> setMessageTag(String messageId, String? tagId) async {
    if (tagId != null) {
      final message = await (db.select(
        db.messages,
      )..where((m) => m.id.equals(messageId))).getSingleOrNull();
      if (message == null) return;

      final tag = await (db.select(
        db.tags,
      )..where((t) => t.id.equals(tagId))).getSingleOrNull();
      if (tag == null) {
        throw StateError('A tag selecionada não existe mais.');
      }
      if (tag.conversationId != message.conversationId) {
        throw StateError('Esta tag pertence a outra nota.');
      }
    }

    await (db.update(db.messages)..where((m) => m.id.equals(messageId))).write(
      MessagesCompanion(tagId: Value(tagId)),
    );
  }

  /// Move itens para [envelopeId] sem alterar posição ou metadados.
  /// Destino nulo representa a raiz da nota.
  Future<List<EnvelopeLocation>> moveToEnvelope(
    Iterable<String> messageIds,
    String? envelopeId,
  ) {
    final ids = messageIds.toList();
    return BackgroundLoading.run(
      tr('Movendo...'),
      (_) => _moveMessages(
        ids,
        envelopeId,
        appendAtEnd: false,
        resolvePositionCollisions: envelopeId == null,
      ),
    );
  }

  /// Move itens para o fim de [envelopeId], atribuindo posições consecutivas.
  /// Usado pela opção "Como próxima anotação".
  Future<List<EnvelopeLocation>> moveToEnvelopeEnd(
    Iterable<String> messageIds,
    String? envelopeId,
  ) {
    final ids = messageIds.toList();
    return BackgroundLoading.run(
      tr('Movendo...'),
      (_) => _moveMessages(
        ids,
        envelopeId,
        appendAtEnd: true,
        resolvePositionCollisions: false,
      ),
    );
  }

  Future<List<EnvelopeLocation>> _moveMessages(
    Iterable<String> messageIds,
    String? envelopeId, {
    required bool appendAtEnd,
    required bool resolvePositionCollisions,
  }) async {
    final ids = messageIds.toSet().toList();
    if (ids.isEmpty) return const [];

    return db.transaction(() async {
      final selected = <MessageRow>[];
      for (var start = 0; start < ids.length; start += _sqlChunkSize) {
        final end = (start + _sqlChunkSize) > ids.length
            ? ids.length
            : start + _sqlChunkSize;
        selected.addAll(
          await (db.select(
            db.messages,
          )..where((m) => m.id.isIn(ids.sublist(start, end)))).get(),
        );
      }
      if (selected.isEmpty) return const [];

      final conversationId = selected.first.conversationId;
      if (selected.any((row) => row.conversationId != conversationId)) {
        throw ArgumentError(
          'As anotações precisam pertencer à mesma nota.',
        );
      }
      await _validateEnvelope(conversationId, envelopeId);

      final changed =
          selected.where((row) => row.envelopeId != envelopeId).toList()
            ..sort((a, b) {
              final byPosition = a.position.compareTo(b.position);
              return byPosition != 0 ? byPosition : a.id.compareTo(b.id);
            });
      if (changed.isEmpty) return const [];

      final envelopeRows =
          await (db.select(db.messages)..where(
                (m) =>
                    m.conversationId.equals(conversationId) &
                    m.tipo.equalsValue(MessageType.envelope),
              ))
              .get();
      final parentById = {
        for (final row in envelopeRows) row.id: row.envelopeId,
      };
      for (final row in changed) {
        if (row.tipo == MessageType.envelope &&
            wouldCreateCycle(
              movingEnvelopeId: row.id,
              newParentId: envelopeId,
              parentById: parentById,
            )) {
          throw StateError(
            'Um envelope não pode ser movido para si mesmo ou para um descendente.',
          );
        }
      }

      final positions = <String, int>{};
      if (appendAtEnd) {
        var next = await _nextPosition(conversationId, envelopeId);
        for (final row in changed) {
          positions[row.id] = next;
          next += _positionGap;
        }
      } else if (resolvePositionCollisions) {
        final changedIds = changed.map((row) => row.id).toSet();
        final destinationRows =
            (await (db.select(db.messages)..where(
                      (m) =>
                          m.conversationId.equals(conversationId) &
                          _envelopeCondition(m, envelopeId),
                    ))
                    .get())
                .where((row) => !changedIds.contains(row.id))
                .map((row) => (row.id, row.position))
                .toList()
              ..sort(_comparePositionEntries);

        for (final row in changed) {
          final entry = (row.id, row.position);
          final index = _positionInsertIndex(destinationRows, entry);
          if (destinationRows.any((other) => other.$2 == row.position)) {
            final available = _positionBetween(destinationRows, index);
            if (available == null) {
              destinationRows.insert(index, entry);
              for (var i = 0; i < destinationRows.length; i++) {
                final position = (i + 1) * _positionGap;
                positions[destinationRows[i].$1] = position;
                destinationRows[i] = (destinationRows[i].$1, position);
              }
            } else {
              positions[row.id] = available;
              destinationRows.insert(index, (row.id, available));
            }
          } else {
            destinationRows.insert(index, entry);
          }
        }
      }

      final locations = changed
          .map(
            (row) => EnvelopeLocation(
              id: row.id,
              conversationId: row.conversationId,
              envelopeId: row.envelopeId,
              position: row.position,
            ),
          )
          .toList();

      for (var start = 0; start < changed.length; start += _sqlChunkSize) {
        final end = (start + _sqlChunkSize) > changed.length
            ? changed.length
            : start + _sqlChunkSize;
        await db.batch((batch) {
          for (final row in changed.sublist(start, end)) {
            batch.update(
              db.messages,
              MessagesCompanion(
                envelopeId: Value(envelopeId),
                position: positions.containsKey(row.id)
                    ? Value(positions[row.id]!)
                    : const Value.absent(),
              ),
              where: (message) => message.id.equals(row.id),
            );
          }
        });
      }
      final changedIds = changed.map((row) => row.id).toSet();
      final reorderedIds = positions.keys
          .where((id) => !changedIds.contains(id))
          .toList();
      for (var start = 0; start < reorderedIds.length; start += _sqlChunkSize) {
        final end = (start + _sqlChunkSize) > reorderedIds.length
            ? reorderedIds.length
            : start + _sqlChunkSize;
        await db.batch((batch) {
          for (final id in reorderedIds.sublist(start, end)) {
            batch.update(
              db.messages,
              MessagesCompanion(position: Value(positions[id]!)),
              where: (message) => message.id.equals(id),
            );
          }
        });
      }
      return locations;
    });
  }

  /// Restaura contêineres e posições anteriores para desfazer em memória.
  Future<void> restoreEnvelopeLocations(
    Iterable<EnvelopeLocation> locations,
  ) async {
    final byId = {for (final location in locations) location.id: location};
    if (byId.isEmpty) return;

    await db.transaction(() async {
      final rows = <MessageRow>[];
      for (var start = 0; start < byId.length; start += _sqlChunkSize) {
        final ids = byId.keys.toList();
        final end = (start + _sqlChunkSize) > ids.length
            ? ids.length
            : start + _sqlChunkSize;
        rows.addAll(
          await (db.select(
            db.messages,
          )..where((m) => m.id.isIn(ids.sublist(start, end)))).get(),
        );
      }
      if (rows.isEmpty) return;
      final conversationId = rows.first.conversationId;
      if (rows.any((row) => row.conversationId != conversationId) ||
          byId.values.any(
            (location) => location.conversationId != conversationId,
          )) {
        throw StateError('As anotações precisam pertencer à mesma nota.');
      }
      final envelopeRows =
          await (db.select(db.messages)..where(
                (m) =>
                    m.conversationId.equals(conversationId) &
                    m.tipo.equalsValue(MessageType.envelope),
              ))
              .get();
      final parentById = {
        for (final row in envelopeRows) row.id: row.envelopeId,
      };
      final destinationIds = byId.values
          .map((location) => location.envelopeId)
          .whereType<String>()
          .toSet();
      for (final destinationId in destinationIds) {
        await _validateEnvelope(conversationId, destinationId);
      }

      for (final row in rows) {
        final location = byId[row.id]!;
        if (row.tipo == MessageType.envelope &&
            wouldCreateCycle(
              movingEnvelopeId: row.id,
              newParentId: location.envelopeId,
              parentById: parentById,
            )) {
          throw StateError(
            'Não foi possível desfazer: a operação criaria um ciclo.',
          );
        }
      }

      for (var start = 0; start < rows.length; start += _sqlChunkSize) {
        final end = (start + _sqlChunkSize) > rows.length
            ? rows.length
            : start + _sqlChunkSize;
        await db.batch((batch) {
          for (final row in rows.sublist(start, end)) {
            final location = byId[row.id]!;
            batch.update(
              db.messages,
              MessagesCompanion(
                envelopeId: Value(location.envelopeId),
                position: Value(location.position),
              ),
              where: (message) => message.id.equals(row.id),
            );
          }
        });
      }
    });
  }

  int _comparePositionEntries((String, int) left, (String, int) right) {
    final byPosition = left.$2.compareTo(right.$2);
    return byPosition != 0 ? byPosition : left.$1.compareTo(right.$1);
  }

  int _positionInsertIndex(List<(String, int)> rows, (String, int) entry) {
    var low = 0;
    var high = rows.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (_comparePositionEntries(rows[middle], entry) < 0) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  int? _positionBetween(List<(String, int)> rows, int index) {
    if (rows.isEmpty) return _positionGap;
    if (index == 0) {
      final first = rows.first.$2;
      final position = first ~/ 2;
      return position == first ? first - _positionGap : position;
    }
    if (index == rows.length) return rows.last.$2 + _positionGap;

    final previous = rows[index - 1].$2;
    final next = rows[index].$2;
    if (next - previous <= 1) return null;
    return previous + (next - previous) ~/ 2;
  }

  /// Sprint 6: reordenar em nota grande passa a ser **O(1)** no caso
  /// comum. A `position` vira uma chave esparsa (gaps de 1000); mover
  /// calcula a nova posição como a **média entre os vizinhos**. Só quando o
  /// gap esgota (colisão) é que renumeramos toda a nota — o que é raro.
  ///
  /// Continua devolvendo o índice ANTERIOR (para o "Desfazer") ou null.
  Future<int?> reorderMessage(String messageId, int newIndex) {
    return db.transaction<int?>(() async {
      final row = await (db.select(
        db.messages,
      )..where((m) => m.id.equals(messageId))).getSingleOrNull();
      if (row == null) return null;

      final rows =
          await (db.select(db.messages)
                ..where(
                  (m) =>
                      m.conversationId.equals(row.conversationId) &
                      _envelopeCondition(m, row.envelopeId),
                )
                ..orderBy([
                  (m) => OrderingTerm.asc(m.position),
                  (m) => OrderingTerm.asc(m.id),
                ]))
              .get();
      final oldIndex = rows.indexWhere((m) => m.id == messageId);
      if (oldIndex < 0) return null;

      // Lista SEM a anotação movida, na ordem atual.
      final others = [...rows]..removeAt(oldIndex);
      final last = others.length;
      final target = newIndex < 0 ? 0 : (newIndex > last ? last : newIndex);

      // Se o índice final é o mesmo, nada a fazer.
      if (target == oldIndex) return null;

      // Calcula a nova `position` entre os vizinhos.
      int newPosition;
      if (others.isEmpty) {
        newPosition = _positionGap;
      } else if (target == 0) {
        // Antes do primeiro: metade, ou -gap se não houver espaço.
        final first = others.first.position;
        newPosition = first ~/ 2;
        if (newPosition == first) newPosition = first - _positionGap;
      } else if (target == last) {
        // Depois do último.
        newPosition = others.last.position + _positionGap;
      } else {
        final prev = others[target - 1].position;
        final next = others[target].position;
        newPosition = (prev + next) ~/ 2;
        if (newPosition == prev || newPosition == next) {
          // Gap esgotado: renumera a nota inteira em passos de 1000,
          // reposiciona a movida e retorna.
          final reordered = [...others]..insert(target, row);
          final updates = <(String, int)>[];
          for (var i = 0; i < reordered.length; i++) {
            updates.add((reordered[i].id, (i + 1) * _positionGap));
          }
          await db.batch((batch) {
            for (final u in updates) {
              batch.update(
                db.messages,
                MessagesCompanion(position: Value(u.$2)),
                where: (x) => x.id.equals(u.$1),
              );
            }
          });
          return oldIndex;
        }
      }

      await (db.update(db.messages)..where((m) => m.id.equals(messageId)))
          .write(MessagesCompanion(position: Value(newPosition)));
      return oldIndex;
    });
  }

  /// Define (ou remove, com [tagId] == null) a Tag de várias Anotações de
  /// uma vez. Valida que a Tag existe e pertence à mesma nota da
  /// primeira anotação antes de aplicar. Escreve **apenas `tag_id`**;
  /// `data`, `dataEditadaManualmente`, `position` e `atualizadoEm` da
  /// Nota ficam intactos. Operação idempotente (ids inexistentes são
  /// ignorados).
  Future<void> setMessageTagMany(
    Iterable<String> messageIds,
    String? tagId,
  ) async {
    final ids = messageIds.toSet().toList();
    if (ids.isEmpty) return;

    if (tagId != null) {
      // Descobre a nota a partir da primeira anotação existente e valida
      // que a Tag pertence a ela. (Mesma lógica de antes; usa o primeiro
      // bloco para não estourar com ids demais.)
      final head = ids.length <= _sqlChunkSize
          ? ids
          : ids.sublist(0, _sqlChunkSize);
      final first =
          await (db.select(db.messages)
                ..where((m) => m.id.isIn(head))
                ..limit(1))
              .getSingleOrNull();
      if (first == null) return;

      final tag = await (db.select(
        db.tags,
      )..where((t) => t.id.equals(tagId))).getSingleOrNull();
      if (tag == null) {
        throw StateError('A tag selecionada não existe mais.');
      }
      if (tag.conversationId != first.conversationId) {
        throw StateError('Esta tag pertence a outra nota.');
      }
    }

    await db.transaction(() async {
      for (var start = 0; start < ids.length; start += _sqlChunkSize) {
        final end = (start + _sqlChunkSize) > ids.length
            ? ids.length
            : start + _sqlChunkSize;
        final chunk = ids.sublist(start, end);
        await (db.update(db.messages)..where((m) => m.id.isIn(chunk))).write(
          MessagesCompanion(tagId: Value(tagId)),
        );
      }
    });
  }

  /// Sobrescreve manualmente a `data` de várias Anotações de uma vez
  /// (RF02.6/RF03). Marca `dataEditadaManualmente = true` em todas. Escreve
  /// **apenas `data` e `dataEditadaManualmente`**; `tagId`, `position` e
  /// `atualizadoEm` da Nota ficam intactos.
  Future<void> setMessageDateMany(
    Iterable<String> messageIds,
    DateTime date,
  ) async {
    final ids = messageIds.toSet().toList();
    if (ids.isEmpty) return;
    final dateOnly = DateTime(date.year, date.month, date.day);

    await db.transaction(() async {
      for (var start = 0; start < ids.length; start += _sqlChunkSize) {
        final end = (start + _sqlChunkSize) > ids.length
            ? ids.length
            : start + _sqlChunkSize;
        final chunk = ids.sublist(start, end);
        await (db.update(db.messages)..where((m) => m.id.isIn(chunk))).write(
          MessagesCompanion(
            data: Value(dateOnly),
            dataEditadaManualmente: const Value(true),
          ),
        );
      }
    });
  }

  /// Exclui várias Anotações de uma vez. Apaga os registros em transação e,
  /// depois, os arquivos físicos correspondentes do storage (se houver).
  /// Não altera `atualizadoEm` da Nota (a exclusão em si já é uma
  /// operação de conteúdo; o padrão vigente é o mesmo de `deleteMessage`).
  /// [nestedLoading]: a exclusão faz parte de outra operação que
  /// já abriu a pílula (rollback de extração de ZIP) e não abre
  /// uma segunda tarefa visível.
  Future<void> deleteMessagesMany(
    Iterable<String> messageIds, {
    bool nestedLoading = false,
  }) {
    final ids = messageIds.toList();
    return BackgroundLoading.run(
      tr('Excluindo...'),
      (task) => _deleteMessagesManyImpl(ids, loadingTask: task),
      nested: nestedLoading,
    );
  }

  Future<void> _deleteMessagesManyImpl(
    Iterable<String> messageIds, {
    BackgroundLoadingTask? loadingTask,
  }) async {
    _plaintextCache.clear();
    final selectedIds = messageIds.toSet().toList();
    if (selectedIds.isEmpty) return;
    final ids = await _collectSubtreeIds(selectedIds);
    if (ids.isEmpty) return;

    // Coleta os caminhos de arquivo ANTES do delete (depois não existem
    // mais nas rows).
    final pathsToDelete = <String>[];
    for (var start = 0; start < ids.length; start += _sqlChunkSize) {
      final end = (start + _sqlChunkSize) > ids.length
          ? ids.length
          : start + _sqlChunkSize;
      final chunk = ids.sublist(start, end);
      final rows = await (db.select(
        db.messages,
      )..where((m) => m.id.isIn(chunk))).get();
      for (final r in rows) {
        final p = r.arquivoPath;
        if (p != null) pathsToDelete.add(p);
      }
    }

    await db.transaction(() async {
      for (var start = 0; start < ids.length; start += _sqlChunkSize) {
        final end = (start + _sqlChunkSize) > ids.length
            ? ids.length
            : start + _sqlChunkSize;
        final chunk = ids.sublist(start, end);
        await (db.delete(
          db.calendarMarks,
        )..where((mark) => mark.messageId.isIn(chunk))).go();
        await (db.delete(db.messages)..where((m) => m.id.isIn(chunk))).go();
      }
    });

    if (pathsToDelete.length > 1) {
      loadingTask?.update(current: 0, total: pathsToDelete.length);
    }
    for (var i = 0; i < pathsToDelete.length; i++) {
      await storage.delete(pathsToDelete[i]);
      loadingTask?.update(
        current: i + 1,
        total: pathsToDelete.length,
      );
    }
    await EditDraftStore.deleteMany(ids);
  }

  Future<List<String>> _collectSubtreeIds(Iterable<String> roots) async {
    final rootIds = roots.toSet().toList();
    final result = <String>{};
    for (var start = 0; start < rootIds.length; start += _sqlChunkSize) {
      final end = (start + _sqlChunkSize) > rootIds.length
          ? rootIds.length
          : start + _sqlChunkSize;
      final chunk = rootIds.sublist(start, end);
      final placeholders = List.filled(chunk.length, '?').join(', ');
      final rows = await db
          .customSelect(
            'WITH RECURSIVE subtree(id) AS ('
            'SELECT id FROM messages WHERE id IN ($placeholders) '
            'UNION '
            'SELECT m.id FROM messages m '
            'JOIN subtree parent ON m.envelope_id = parent.id'
            ') SELECT id FROM subtree',
            variables: chunk.map((id) => Variable.withString(id)).toList(),
          )
          .get();
      result.addAll(rows.map((row) => row.read<String>('id')));
    }
    return result.toList();
  }

  Future<int> countMessagesToDelete(Iterable<String> messageIds) async =>
      (await _collectSubtreeIds(messageIds)).length;

  /// Ativa a proteção por senha: gera salt, deriva a chave, **cifra** os
  /// campos sensíveis de todas as anotações da nota e grava
  /// `senhaHash`/`salt`/`protegidoPorSenha = true` — tudo em transação.
  ///
  /// Se a nota já estiver protegida, lança [StateError]. Use
  /// [changeConversationPassword] nesse caso.
  Future<void> protectConversation(String id, String password) =>
      BackgroundLoading.run(
        tr('Processando...'),
        (_) => _protectConversationImpl(id, password),
      );

  Future<void> _protectConversationImpl(String id, String password) async {
    _plaintextCache.clear();
    final row = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
    if (row == null) {
      throw StateError('A nota não existe mais.');
    }
    if (row.protegidoPorSenha) {
      throw StateError('Esta nota já está protegida por senha.');
    }

    final salt = PasswordCrypto.newSaltBase64();
    final key = await PasswordCrypto.deriveKeyInIsolate(
      password: password,
      saltBase64: salt,
    );
    final hash = await PasswordCrypto.hashKey(key);

    await db.transaction(() async {
      // Cifra as anotações existentes.
      final messages = await (db.select(
        db.messages,
      )..where((m) => m.conversationId.equals(id))).get();

      // Fase 1: cifra todos os campos em paralelo.
      final encoded = await Future.wait(
        messages.map(
          (m) async => (
            id: m.id,
            conteudoTexto: m.conteudoTexto == null
                ? null
                : await PasswordCrypto.encryptField(m.conteudoTexto!, key),
            arquivoNomeOriginal: m.arquivoNomeOriginal == null
                ? null
                : await PasswordCrypto.encryptField(
                    m.arquivoNomeOriginal!,
                    key,
                  ),
            arquivoNomeExibicao: m.arquivoNomeExibicao == null
                ? null
                : await PasswordCrypto.encryptField(
                    m.arquivoNomeExibicao!,
                    key,
                  ),
            arquivoMimeType: m.arquivoMimeType == null
                ? null
                : await PasswordCrypto.encryptField(m.arquivoMimeType!, key),
          ),
        ),
      );

      // Fase 2: um único batch de UPDATEs.
      await db.batch((batch) {
        for (final e in encoded) {
          batch.update(
            db.messages,
            MessagesCompanion(
              conteudoTexto: e.conteudoTexto != null
                  ? Value(e.conteudoTexto!)
                  : const Value.absent(),
              arquivoNomeOriginal: e.arquivoNomeOriginal != null
                  ? Value(e.arquivoNomeOriginal!)
                  : const Value.absent(),
              arquivoNomeExibicao: e.arquivoNomeExibicao != null
                  ? Value(e.arquivoNomeExibicao!)
                  : const Value.absent(),
              arquivoMimeType: e.arquivoMimeType != null
                  ? Value(e.arquivoMimeType!)
                  : const Value.absent(),
            ),
            where: (x) => x.id.equals(e.id),
          );
        }
      });

      // Grava os metadados de senha na nota (e o rascunho cifrado).
      await (db.update(db.conversations)..where((c) => c.id.equals(id))).write(
        ConversationsCompanion(
          protegidoPorSenha: const Value(true),
          senhaHash: Value(hash),
          salt: Value(salt),
          rascunho: Value(
            row.rascunho.isEmpty
                ? ''
                : await PasswordCrypto.encryptField(row.rascunho, key),
          ),
        ),
      );
    });

    // Rascunhos criados enquanto a nota estava aberta estavam em
    // texto puro no disco: apaga (edição de arquivo, de anotação e
    // folha). Rascunhos criados já com a nota protegida nascem
    // cifrados e sobrevivem ao bloqueio.
    final messageIds = await getMessageIds(id, allContainers: true);
    await EditDraftStore.deleteMany(messageIds);
    for (final messageId in messageIds) {
      await FolhaDraftStore.delete(messageId);
    }
    await FolhaDraftStore.deleteByKeyPrefix('new:$id:');

    // Deixa a nota desbloqueada na sessão (usuário acabou de provar a
    // senha ao ativar).
    _unlockedKeys[id] = key;
    // Só o texto é cifrado: mídia, tags e marcações ficam em
    // claro (decisão de 2026-12-28, peso da cifragem de mídia).
  }

  /// Desativa a proteção: verifica a senha, **decifra** todas as anotações
  /// e limpa `senhaHash`/`salt`/`protegidoPorSenha = false` — tudo em
  /// transação.
  ///
  /// Lança [StateError] se a senha estiver errada ou a nota não estiver
  /// protegida.
  Future<void> unprotectConversation(String id, String password) =>
      BackgroundLoading.run(
        tr('Processando...'),
        (_) => _unprotectConversationImpl(id, password),
      );

  Future<void> _unprotectConversationImpl(String id, String password) async {
    _plaintextCache.clear();
    final row = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
    if (row == null) throw StateError('A nota não existe mais.');
    if (!row.protegidoPorSenha) {
      throw StateError('Esta nota não está protegida por senha.');
    }

    final salt = row.salt;
    final expectedHash = row.senhaHash;
    if (salt == null || expectedHash == null) {
      throw StateError('Metadados de senha inconsistentes.');
    }

    final key = await PasswordCrypto.deriveKeyInIsolate(
      password: password,
      saltBase64: salt,
    );
    final actualHash = await PasswordCrypto.hashKey(key);
    if (!PasswordCrypto.constantTimeEquals(actualHash, expectedHash)) {
      throw StateError('Senha incorreta.');
    }

    // Legado cifrado (mídia/tags/marcações da versão revertida)
    // decifra antes de o banco abrir a nota. Se algo continuar
    // cifrado, remover a senha perderia a chave dele: aborta
    // mantendo a nota protegida, sem perder dado.
    _unlockedKeys[id] = key;
    final remaining = await decryptLegacyProtectedContent(id, key);
    if (remaining > 0) {
      throw StateError(
        'Ainda há mídia antiga cifrada nesta nota que não pôde '
        'ser decifrada. A senha foi mantida para não perder '
        'esses arquivos.',
      );
    }

    await db.transaction(() async {
      final messages = await (db.select(
        db.messages,
      )..where((m) => m.conversationId.equals(id))).get();

      final decoded = await Future.wait(
        messages.map(
          (m) async => (
            id: m.id,
            conteudoTexto: m.conteudoTexto == null
                ? null
                : await PasswordCrypto.decryptField(m.conteudoTexto!, key),
            arquivoNomeOriginal: m.arquivoNomeOriginal == null
                ? null
                : await PasswordCrypto.decryptField(
                    m.arquivoNomeOriginal!,
                    key,
                  ),
            arquivoNomeExibicao: m.arquivoNomeExibicao == null
                ? null
                : await PasswordCrypto.decryptField(
                    m.arquivoNomeExibicao!,
                    key,
                  ),
            arquivoMimeType: m.arquivoMimeType == null
                ? null
                : await PasswordCrypto.decryptField(m.arquivoMimeType!, key),
          ),
        ),
      );

      await db.batch((batch) {
        for (final d in decoded) {
          batch.update(
            db.messages,
            MessagesCompanion(
              conteudoTexto: d.conteudoTexto != null
                  ? Value(d.conteudoTexto!)
                  : const Value.absent(),
              arquivoNomeOriginal: d.arquivoNomeOriginal != null
                  ? Value(d.arquivoNomeOriginal!)
                  : const Value.absent(),
              arquivoNomeExibicao: d.arquivoNomeExibicao != null
                  ? Value(d.arquivoNomeExibicao!)
                  : const Value.absent(),
              arquivoMimeType: d.arquivoMimeType != null
                  ? Value(d.arquivoMimeType!)
                  : const Value.absent(),
            ),
            where: (x) => x.id.equals(d.id),
          );
        }
      });

      await (db.update(db.conversations)..where((c) => c.id.equals(id))).write(
        ConversationsCompanion(
          protegidoPorSenha: const Value(false),
          senhaHash: const Value(null),
          salt: const Value(null),
          rascunho: Value(
            row.rascunho.isEmpty ||
                    !PasswordCrypto.looksEncrypted(row.rascunho)
                ? row.rascunho
                : await PasswordCrypto.decryptField(row.rascunho, key),
          ),
        ),
      );
    });

    // Rascunhos de edição estavam cifrados com a chave: voltam ao
    // JSON puro, como o resto da nota. O que não decifrar é apagado.
    await EditDraftStore.transformAnnotationPayloads(id, (stored) async {
      if (!PasswordCrypto.looksEncrypted(stored)) return stored;
      try {
        return await PasswordCrypto.decryptField(stored, key);
      } catch (_) {
        return null;
      }
    });

    _unlockedKeys.remove(id);
  }

  /// Troca a senha mantendo a nota protegida. Verifica a senha atual,
  /// deriva uma nova chave (novo salt), **re-cifra tudo** (decifra com a
  /// antiga, cifra com a nova) e atualiza `senhaHash`/`salt` — em transação.
  ///
  /// Lança [StateError] se a senha atual estiver errada.
  Future<void> changeConversationPassword(
    String id,
    String oldPassword,
    String newPassword,
  ) async {
    _plaintextCache.clear();
    final row = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
    if (row == null) throw StateError('A nota não existe mais.');
    if (!row.protegidoPorSenha) {
      throw StateError('Esta nota não está protegida por senha.');
    }

    final oldSalt = row.salt;
    final expectedHash = row.senhaHash;
    if (oldSalt == null || expectedHash == null) {
      throw StateError('Metadados de senha inconsistentes.');
    }

    final oldKey = await PasswordCrypto.deriveKeyInIsolate(
      password: oldPassword,
      saltBase64: oldSalt,
    );
    final actualHash = await PasswordCrypto.hashKey(oldKey);
    if (!PasswordCrypto.constantTimeEquals(actualHash, expectedHash)) {
      throw StateError('Senha atual incorreta.');
    }

    // Legado cifrado decifra com a chave antiga antes da troca;
    // o que restar cifrado mantém a DEK reembrulhada abaixo.
    _unlockedKeys[id] = oldKey;
    await decryptLegacyProtectedContent(id, oldKey);

    final newSalt = PasswordCrypto.newSaltBase64();
    final newKey = await PasswordCrypto.deriveKeyInIsolate(
      password: newPassword,
      saltBase64: newSalt,
    );
    final newHash = await PasswordCrypto.hashKey(newKey);

    await db.transaction(() async {
      final messages = await (db.select(
        db.messages,
      )..where((m) => m.conversationId.equals(id))).get();

      final reencoded = await Future.wait(
        messages.map(
          (m) async => (
            id: m.id,
            conteudoTexto: m.conteudoTexto == null
                ? null
                : await PasswordCrypto.encryptField(
                    await PasswordCrypto.decryptField(m.conteudoTexto!, oldKey),
                    newKey,
                  ),
            arquivoNomeOriginal: m.arquivoNomeOriginal == null
                ? null
                : await PasswordCrypto.encryptField(
                    await PasswordCrypto.decryptField(
                      m.arquivoNomeOriginal!,
                      oldKey,
                    ),
                    newKey,
                  ),
            arquivoNomeExibicao: m.arquivoNomeExibicao == null
                ? null
                : await PasswordCrypto.encryptField(
                    await PasswordCrypto.decryptField(
                      m.arquivoNomeExibicao!,
                      oldKey,
                    ),
                    newKey,
                  ),
            arquivoMimeType: m.arquivoMimeType == null
                ? null
                : await PasswordCrypto.encryptField(
                    await PasswordCrypto.decryptField(
                      m.arquivoMimeType!,
                      oldKey,
                    ),
                    newKey,
                  ),
          ),
        ),
      );

      await db.batch((batch) {
        for (final e in reencoded) {
          batch.update(
            db.messages,
            MessagesCompanion(
              conteudoTexto: e.conteudoTexto != null
                  ? Value(e.conteudoTexto!)
                  : const Value.absent(),
              arquivoNomeOriginal: e.arquivoNomeOriginal != null
                  ? Value(e.arquivoNomeOriginal!)
                  : const Value.absent(),
              arquivoNomeExibicao: e.arquivoNomeExibicao != null
                  ? Value(e.arquivoNomeExibicao!)
                  : const Value.absent(),
              arquivoMimeType: e.arquivoMimeType != null
                  ? Value(e.arquivoMimeType!)
                  : const Value.absent(),
            ),
            where: (x) => x.id.equals(e.id),
          );
        }
      });

      await (db.update(db.conversations)..where((c) => c.id.equals(id))).write(
        ConversationsCompanion(
          senhaHash: Value(newHash),
          salt: Value(newSalt),
          rascunho: Value(
            row.rascunho.isEmpty
                ? ''
                : await PasswordCrypto.encryptField(
                    PasswordCrypto.looksEncrypted(row.rascunho)
                        ? await PasswordCrypto.decryptField(
                            row.rascunho,
                            oldKey,
                          )
                        : row.rascunho,
                    newKey,
                  ),
          ),
        ),
      );
    });

    // Rascunhos de edição cifrados com a chave antiga são
    // re-cifrados com a nova (um payload em texto puro, que não
    // deveria existir em nota protegida, é cifrado agora). O que
    // não decifrar com a chave antiga é apagado.
    await EditDraftStore.transformAnnotationPayloads(id, (stored) async {
      try {
        final plain = PasswordCrypto.looksEncrypted(stored)
            ? await PasswordCrypto.decryptField(stored, oldKey)
            : stored;
        return await PasswordCrypto.encryptField(plain, newKey);
      } catch (_) {
        return null;
      }
    });

    // Tags/marcações já estão em claro; só a DEK legada, se
    // ainda houver mídia cifrada, reembrulha com a chave nova.
    await _rewrapLegacyMediaKey(id, oldKey, newKey);

    // Mantém a sessão desbloqueada com a nova chave.
    _unlockedKeys[id] = newKey;
  }

  /// Verifica a senha de uma nota protegida. Se correta, devolve a chave
  /// e, por padrão, guarda-a em cache na sessão. [cacheKey] pode ser false
  /// para fluxos que precisam da chave sem desbloquear a nota.
  Future<List<int>?> verifyConversationPassword(
    String id,
    String password, {
    bool cacheKey = true,
  }) async {
    final row = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(id))).getSingleOrNull();
    if (row == null || !row.protegidoPorSenha) return null;

    final salt = row.salt;
    final expectedHash = row.senhaHash;
    if (salt == null || expectedHash == null) return null;

    final key = await PasswordCrypto.deriveKeyInIsolate(
      password: password,
      saltBase64: salt,
    );
    final actualHash = await PasswordCrypto.hashKey(key);
    if (!PasswordCrypto.constantTimeEquals(actualHash, expectedHash)) {
      return null;
    }

    if (cacheKey) {
      _unlockedKeys[id] = key;
      await decryptLegacyProtectedContent(id, key);
    }
    return key;
  }

  /// Sprint 8 — coloca a chave na sessão depois de a biometria ter
  /// validado o usuário. A chave é conferida contra `senhaHash` antes
  /// de ser aceita: um enrolamento biométrico velho (senha trocada,
  /// nota restaurada/re-protegida) devolveria a chave antiga, e
  /// anotações novas seriam cifradas com ela — ilegíveis para a senha
  /// atual. Devolve `false` sem desbloquear se a chave não confere.
  Future<bool> unlockWithKey(String conversationId, List<int> key) async {
    final row = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(conversationId))).getSingleOrNull();
    final expectedHash = row?.senhaHash;
    if (row == null || !row.protegidoPorSenha || expectedHash == null) {
      return false;
    }
    final actualHash = await PasswordCrypto.hashKey(key);
    if (!PasswordCrypto.constantTimeEquals(actualHash, expectedHash)) {
      return false;
    }
    _unlockedKeys[conversationId] = key;
    await decryptLegacyProtectedContent(conversationId, key);
    return true;
  }

  /// Sprint 8 — chave da sessão atual, se houver. Usado por
  /// "Ativar biometria" para pegar a chave que o usuário acabou de
  /// provar com a senha (evita pedir de novo).
  List<int>? unlockedKeyOrNull(String conversationId) =>
      _unlockedKeys[conversationId];

  /// Forma de armazenamento do rascunho de edição de uma anotação
  /// (JSON de `AnnotationEditDraft`): nota comum devolve o próprio
  /// texto; nota protegida devolve o texto cifrado com a chave da
  /// sessão, como o conteúdo da anotação. Nota protegida SEM chave
  /// na sessão devolve `null` — quem chama não grava nada em disco
  /// (nunca texto puro de nota protegida) e mantém o rascunho só em
  /// memória.
  ///
  /// A chave é capturada antes da consulta ao banco: se a nota
  /// bloquear no meio da gravação (app em segundo plano), o rascunho
  /// ainda é cifrado com a chave que estava na sessão em vez de se
  /// perder.
  Future<String?> encodeEditDraftPayload(
    String conversationId,
    String plaintext,
  ) async {
    final key = _unlockedKeys[conversationId];
    final conv = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(conversationId))).getSingleOrNull();
    if (conv == null || !conv.protegidoPorSenha) return plaintext;
    if (key == null) return null;
    return PasswordCrypto.encryptField(plaintext, key);
  }

  /// Inverso de [encodeEditDraftPayload]. `null` quando o rascunho
  /// não pode ser lido agora: nota protegida sem chave na sessão,
  /// payload em texto puro dentro de nota protegida (não deveria
  /// existir — ativar a senha apaga os rascunhos; ler assim mesmo
  /// perpetuaria o vazamento) ou payload corrompido/chave errada.
  Future<String?> decodeEditDraftPayload(
    String conversationId,
    String stored,
  ) async {
    final key = _unlockedKeys[conversationId];
    final conv = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(conversationId))).getSingleOrNull();
    if (conv == null || !conv.protegidoPorSenha) return stored;
    if (key == null || !PasswordCrypto.looksEncrypted(stored)) return null;
    try {
      return await PasswordCrypto.decryptField(stored, key);
    } catch (_) {
      return null;
    }
  }

  /// Devolve o valor a ser gravado em [field], conforme o estado da nota:
  /// - Nota **não protegida** → devolve [plaintext] como está.
  /// - Nota **protegida + chave na sessão** → devolve o ciphertext
  ///   (`base64(nonce||ciphertext||tag)`).
  /// - Nota **protegida + SEM chave na sessão** → lança [StateError]
  ///   (não deveria acontecer: o gate da Home impede o envio sem chave;
  ///   falhar aqui é melhor do que gravar texto puro numa nota cifrada).
  ///
  /// [plaintext] nulo devolve nulo (preserva a semântica de campos opcionais).
  Future<String?> _encodeForStorage(
    String conversationId,
    String? plaintext,
  ) async {
    if (plaintext == null) return null;

    final conv = await (db.select(
      db.conversations,
    )..where((c) => c.id.equals(conversationId))).getSingleOrNull();
    if (conv == null || !conv.protegidoPorSenha) {
      return plaintext;
    }

    final key = _unlockedKeys[conversationId];
    if (key == null) {
      throw StateError(
        'Nota protegida, mas a sessão não está desbloqueada. '
        'Desbloqueie antes de gravar.',
      );
    }

    return PasswordCrypto.encryptField(plaintext, key);
  }
}

class EnvelopeLocation {
  final String id;
  final String conversationId;
  final String? envelopeId;
  final int position;

  const EnvelopeLocation({
    required this.id,
    required this.conversationId,
    required this.envelopeId,
    required this.position,
  });
}

/// Sprint 7 (7.1a) — saída da "fase 1" de [appendMessages]: já cifrado,
/// já com arquivo copiado, só falta atribuir `id`/`position` e inserir.
class _PreparedAppend {
  final MessageType tipo;
  final String? conteudoTexto;
  final String? arquivoPath;
  final String? nomeOriginal;
  final String? nomeExibicao;
  final String? mimeType;
  final int? tamanhoBytes;
  final DateTime data;
  final bool dataEditadaManualmente;
  final String? tagId;
  final String? envelopeId;

  const _PreparedAppend({
    required this.tipo,
    required this.conteudoTexto,
    required this.arquivoPath,
    required this.nomeOriginal,
    required this.nomeExibicao,
    required this.mimeType,
    required this.tamanhoBytes,
    required this.data,
    required this.dataEditadaManualmente,
    required this.tagId,
    required this.envelopeId,
  });
}

/// Sprint 7 (7.4) — resultado de [ConversationRepository.forwardMessages].
class ForwardResult {
  /// Ids criados no destino, na ordem em que foram gravados.
  final List<String> createdIds;

  /// Quantas anotações da origem foram ignoradas (arquivo físico ausente).
  final int skippedCount;

  /// Quantas anotações foram consideradas no total.
  final int total;

  const ForwardResult({
    required this.createdIds,
    required this.skippedCount,
    required this.total,
  });

  int get forwardedCount => createdIds.length;
}
