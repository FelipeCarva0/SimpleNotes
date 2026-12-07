import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/repositories/tag_repository.dart';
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

  test('reorders a message upward by one position', () async {
    final conversation = await repo.create(titulo: 'Reordenar');
    final ids = await repo.appendMessages(conversation.id, [
      const NewMessage.texto('Primeira'),
      const NewMessage.texto('Segunda'),
      const NewMessage.texto('Terceira'),
    ]);

    final oldIndex = await repo.reorderMessage(ids[2], 1);

    expect(oldIndex, 2);
    expect(await repo.getMessageIds(conversation.id), [ids[0], ids[2], ids[1]]);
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

  test(
    'moves items without changing metadata and rejects envelope cycles',
    () async {
      final conversation = await repo.create(titulo: 'Mover');
      final parentId = (await repo.appendMessages(conversation.id, [
        const NewMessage.envelope('Pai'),
      ])).single;
      final childId = (await repo.appendMessages(conversation.id, [
        const NewMessage.envelope('Filho'),
      ], envelopeId: parentId)).single;
      final tag = await TagRepository(db).createOrGet(
        conversationId: conversation.id,
        nome: 'Importante',
        cor: '#FF5722',
      );
      final originalDate = DateTime(2024, 3, 5);
      final itemId = (await repo.appendMessages(conversation.id, [
        NewMessage.texto('Nota', data: originalDate, tagId: tag.id),
      ])).single;
      final itemBefore = (await repo.getMessagesByIds([itemId])).single;
      final conversationBefore = await repo.getById(conversation.id);

      final locations = await repo.moveToEnvelope([itemId], parentId);
      final moved = (await repo.getMessagesByIds([itemId])).single;
      expect(moved.envelopeId, parentId);
      expect(moved.position, itemBefore.position);
      expect(moved.data, originalDate);
      expect(moved.tagId, tag.id);
      expect(
        (await repo.getById(conversation.id))?.atualizadoEm,
        conversationBefore?.atualizadoEm,
      );
      expect(locations.single.envelopeId, isNull);

      await repo.restoreEnvelopeLocations(locations);
      expect((await repo.getMessagesByIds([itemId])).single.envelopeId, isNull);

      await expectLater(
        repo.moveToEnvelope([parentId], childId),
        throwsA(isA<StateError>()),
      );
      expect(
        (await repo.getMessagesByIds([parentId])).single.envelopeId,
        isNull,
      );
    },
  );

  test(
    'batches moves over 500 items and duplicates media into an envelope',
    () async {
      final conversation = await repo.create(titulo: 'Cópias');
      final envelopeId = (await repo.appendMessages(conversation.id, [
        const NewMessage.envelope('Destino'),
      ])).single;
      final manyIds = await repo.appendMessages(
        conversation.id,
        List.generate(501, (index) => NewMessage.texto('Item $index')),
      );

      final locations = await repo.moveToEnvelope(manyIds, envelopeId);
      expect(locations, hasLength(501));
      expect(await repo.countInEnvelope(envelopeId), 501);

      final source = File(p.join(tempDir.path, 'original.txt'));
      await source.writeAsString('conteúdo');
      final attachmentId = (await repo.appendMessages(conversation.id, [
        NewMessage.arquivo(
          tipo: MessageType.documento,
          arquivo: source,
          nomeOriginal: 'original.txt',
        ),
      ])).single;
      final original = (await repo.getMessagesByIds([attachmentId])).single;
      final originalFile = await storage.resolve(original.arquivoPath!);

      final copied = await repo.forwardMessages(
        destinationConversationId: conversation.id,
        messageIds: [attachmentId],
        keepOriginalDate: true,
        carryTag: true,
        destinationEnvelopeId: envelopeId,
      );
      final copy = (await repo.getMessagesByIds(copied.createdIds)).single;
      final copiedFile = await storage.resolve(copy.arquivoPath!);
      expect(copy.envelopeId, envelopeId);
      expect(copy.data, original.data);
      expect(copy.arquivoPath, isNot(original.arquivoPath));
      expect(await originalFile.exists(), isTrue);
      expect(await copiedFile.exists(), isTrue);
    },
  );

  test('returns items to origin while resolving position collisions', () async {
    final conversation = await repo.create(titulo: 'Origem');
    final envelopeId = (await repo.appendMessages(conversation.id, [
      const NewMessage.envelope('Envelope'),
    ])).single;
    final ids = await repo.appendMessages(conversation.id, [
      const NewMessage.texto('Mover'),
      const NewMessage.texto('Vizinho'),
    ]);
    final moving = (await repo.getMessagesByIds([ids.first])).single;
    await repo.moveToEnvelope([ids.first], envelopeId);
    await (db.update(db.messages)..where((m) => m.id.equals(ids.last))).write(
      MessagesCompanion(position: Value(moving.position)),
    );

    await repo.moveToEnvelope([ids.first], null);

    final restored = (await repo.getMessagesByIds([ids.first])).single;
    final neighbor = (await repo.getMessagesByIds([ids.last])).single;
    expect(restored.envelopeId, isNull);
    expect(restored.position, isNot(neighbor.position));
  });

  test('moves items to the next position in the parent container', () async {
    final conversation = await repo.create(titulo: 'Próximas');
    final envelopeId = (await repo.appendMessages(conversation.id, [
      const NewMessage.envelope('Envelope'),
    ])).single;
    final childId = (await repo.appendMessages(conversation.id, [
      const NewMessage.texto('Retirar'),
    ], envelopeId: envelopeId)).single;
    await repo.appendMessages(conversation.id, [
      const NewMessage.texto('Vizinho'),
    ]);

    await repo.moveToEnvelopeEnd([childId], null);

    final moved = (await repo.getMessagesByIds([childId])).single;
    final rootIds = await repo.getMessageIds(conversation.id);
    final rootMessages = await repo.getMessagesByIds(rootIds);
    expect(moved.envelopeId, isNull);
    expect(
      moved.position,
      rootMessages.map((m) => m.position).reduce((a, b) => a > b ? a : b),
    );
  });
}
