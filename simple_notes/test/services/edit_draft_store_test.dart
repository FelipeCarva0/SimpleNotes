import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/services/edit_draft_store.dart';
import 'package:simple_notes/storage/media_storage.dart';

AnnotationEditDraft _draft({
  String messageId = 'm-rascunho',
  String conversationId = 'c-rascunho',
  AnnotationEditKind kind = AnnotationEditKind.text,
  String baseText = 'Texto original',
  String draftText = 'Texto parcial',
}) => AnnotationEditDraft(
  messageId: messageId,
  conversationId: conversationId,
  kind: kind,
  baseText: baseText,
  draftText: draftText,
  updatedAt: DateTime(2026, 12, 26, 21),
);

void main() {
  tearDown(() => EditDraftStore.clearAnnotationMemory());

  group('AnnotationEditDraft', () {
    test('encode/tryDecode preserva todos os campos', () {
      final draft = _draft(kind: AnnotationEditKind.checklist);
      final decoded = AnnotationEditDraft.tryDecode(draft.encode());
      expect(decoded, isNotNull);
      expect(decoded!.messageId, draft.messageId);
      expect(decoded.conversationId, draft.conversationId);
      expect(decoded.envelopeId, isNull);
      expect(decoded.kind, AnnotationEditKind.checklist);
      expect(decoded.baseText, draft.baseText);
      expect(decoded.draftText, draft.draftText);
      expect(decoded.updatedAt, draft.updatedAt);
      expect(decoded.isDirty, isTrue);
    });

    test('tryDecode devolve null para payload inválido', () {
      expect(AnnotationEditDraft.tryDecode('não é json'), isNull);
      expect(AnnotationEditDraft.tryDecode('{"messageId": 1}'), isNull);
      expect(AnnotationEditDraft.tryDecode('[]'), isNull);
    });
  });

  group('memória da sessão', () {
    test('remember/load/forget por nota', () async {
      EditDraftStore.rememberAnnotation(_draft());
      EditDraftStore.rememberAnnotation(
        _draft(messageId: 'm-outra', conversationId: 'c-outra'),
      );

      final drafts = await EditDraftStore.loadAnnotationDrafts(
        'c-rascunho',
        decode: (stored) async => stored,
      );
      expect(drafts.map((d) => d.messageId), ['m-rascunho']);

      await EditDraftStore.forgetAnnotation('m-rascunho');
      expect(EditDraftStore.annotationInMemory('m-rascunho'), isNull);
      // A outra nota não é tocada.
      expect(EditDraftStore.annotationInMemory('m-outra'), isNotNull);

      EditDraftStore.clearAnnotationMemory('c-outra');
      expect(EditDraftStore.annotationInMemory('m-outra'), isNull);
    });

    test('persistAnnotation sem forma segura não grava, mas lembra',
        () async {
      // Nota protegida sem chave na sessão: encodedPayload null.
      await EditDraftStore.persistAnnotation(_draft(), null);
      expect(
        EditDraftStore.annotationInMemory('m-rascunho')?.draftText,
        'Texto parcial',
      );
    });
  });

  group('nota protegida: payload cifrado com a chave da sessão', () {
    late Directory tempDir;
    late AppDatabase db;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('edit_draft');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = ConversationRepository(
        db,
        MediaStorage.withBaseDir(() async => tempDir),
      );
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('cifra, decifra e bloqueado não grava nem lê texto puro',
        () async {
      final conversation = await repo.create(titulo: 'Protegida');
      await repo.appendMessages(conversation.id, [
        const NewMessage.texto('Texto original'),
      ]);
      await repo.protectConversation(conversation.id, 'senha123');

      final plain = _draft(conversationId: conversation.id).encode();
      final encoded = await repo.encodeEditDraftPayload(
        conversation.id,
        plain,
      );
      expect(encoded, isNotNull);
      expect(encoded, isNot(contains('Texto parcial')));
      expect(
        await repo.decodeEditDraftPayload(conversation.id, encoded!),
        plain,
      );

      // Payload em texto puro dentro de nota protegida não é lido.
      expect(
        await repo.decodeEditDraftPayload(conversation.id, plain),
        isNull,
      );

      // Bloqueou: sem chave, nada é gravado nem decifrado.
      repo.lockAll();
      expect(
        await repo.encodeEditDraftPayload(conversation.id, plain),
        isNull,
      );
      expect(
        await repo.decodeEditDraftPayload(conversation.id, encoded),
        isNull,
      );

      // Desbloqueou de novo: o rascunho cifrado volta a ser legível.
      await repo.verifyConversationPassword(conversation.id, 'senha123');
      expect(
        await repo.decodeEditDraftPayload(conversation.id, encoded),
        plain,
      );
    });

    test('nota comum grava o JSON como está', () async {
      final conversation = await repo.create(titulo: 'Comum');
      final plain = _draft(conversationId: conversation.id).encode();
      expect(
        await repo.encodeEditDraftPayload(conversation.id, plain),
        plain,
      );
      expect(
        await repo.decodeEditDraftPayload(conversation.id, plain),
        plain,
      );
    });
  });
}
