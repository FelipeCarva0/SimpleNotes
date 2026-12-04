import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/storage/media_storage.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late MediaStorage storage;
  late ConversationRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('envelope_repository_test');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    storage = MediaStorage.withBaseDir(() async => tempDir);
    repo = ConversationRepository(db, storage);
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('scopes messages and recursively deletes nested media', () async {
    final conversation = await repo.create(titulo: 'Árvore');
    final outerId = (await repo.appendMessages(conversation.id, [
      const NewMessage.envelope('Externo'),
    ])).single;
    final innerId = (await repo.appendMessages(conversation.id, [
      const NewMessage.envelope('Interno'),
    ], envelopeId: outerId)).single;

    final source = File(p.join(tempDir.path, 'nota.txt'));
    await source.writeAsString('conteúdo');
    final attachmentId = (await repo.appendMessages(conversation.id, [
      NewMessage.arquivo(
        tipo: MessageType.documento,
        arquivo: source,
        nomeOriginal: 'nota.txt',
      ),
    ], envelopeId: innerId)).single;
    final attachment = (await repo.getMessagesByIds([attachmentId])).single;
    final storedFile = await storage.resolve(attachment.arquivoPath!);

    expect(await repo.getMessageIds(conversation.id), [outerId]);
    expect(await repo.getMessageIds(conversation.id, envelopeId: outerId), [
      innerId,
    ]);
    expect(await repo.countInEnvelope(outerId), 1);
    expect(
      (await repo.getAttachmentMessages(
        conversation.id,
        envelopeId: innerId,
      )).map((message) => message.id),
      [attachmentId],
    );
    expect(await repo.getAttachmentMessages(conversation.id), isEmpty);
    expect(await repo.countMessagesToDelete([outerId]), 3);

    await repo.deleteMessage(outerId);

    expect(
      await repo.getMessagesByIds([outerId, innerId, attachmentId]),
      isEmpty,
    );
    expect(await storedFile.exists(), isFalse);
  });

  test(
    'stores protected envelope names encrypted and returns plaintext',
    () async {
      final conversation = await repo.create(titulo: 'Protegida');
      await repo.protectConversation(conversation.id, 'senha-envelope');
      final envelopeId = (await repo.appendMessages(conversation.id, [
        const NewMessage.envelope('Nome privado'),
      ])).single;

      final raw = (await repo.getMessageRowsRaw(conversation.id)).single;
      expect(raw.conteudoTexto, isNot('Nome privado'));
      expect(
        (await repo.getEnvelopePath(
          conversation.id,
          envelopeId,
        )).single.conteudoTexto,
        'Nome privado',
      );
    },
  );

  test('restores nested envelopes even when the child appears first', () async {
    final restoredId = await repo.restoreBackup(
      conversation: {
        'id': 'old-conversation',
        'titulo': 'Backup',
        'criadoEm': DateTime(2026, 1, 1).toIso8601String(),
        'atualizadoEm': DateTime(2026, 1, 2).toIso8601String(),
        'protegidoPorSenha': false,
        'senhaHash': null,
        'salt': null,
        'rascunho': '',
      },
      tags: const [],
      messages: [
        {
          'id': 'old-child',
          'envelopeId': 'old-parent',
          'position': 1000,
          'tipo': MessageType.envelope.index,
          'conteudoTexto': 'Filho',
          'data': DateTime(2026, 1, 2).toIso8601String(),
        },
        {
          'id': 'old-parent',
          'envelopeId': null,
          'position': 1000,
          'tipo': MessageType.envelope.index,
          'conteudoTexto': 'Pai',
          'data': DateTime(2026, 1, 2).toIso8601String(),
        },
      ],
      missingFiles: const [],
      conversationIds: const {'old-conversation': 'new-conversation'},
      tagIds: const {},
      messageIds: const {'old-parent': 'new-parent', 'old-child': 'new-child'},
      extractedMedia: const {},
      onProgress: null,
    );

    final path = await repo.getEnvelopePath(restoredId, 'new-child');
    expect(path.map((message) => message.conteudoTexto), ['Pai', 'Filho']);
  });
}
