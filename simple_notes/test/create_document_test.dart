import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/utils/file_kind.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late ConversationRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('create_document_test');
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

  test('preserves the custom text-document type on an attached file', () async {
    final conversation = await repo.create(titulo: 'Anotações');
    final source = File(p.join(tempDir.path, 'rascunho.custom'));
    await source.writeAsString('Conteúdo inicial');

    final id = (await repo.appendMessages(conversation.id, [
      NewMessage.arquivo(
        tipo: MessageType.documento,
        arquivo: source,
        nomeOriginal: 'rascunho.custom',
        mimeTypeOverride: createdTextDocumentMimeType,
      ),
    ])).single;

    final message = (await repo.getMessagesByIds([id])).single;
    expect(message.arquivoMimeType, createdTextDocumentMimeType);
    expect(fileKindOf(message), FileKind.text);
    expect(isEditable(message), isTrue);

    final destination = await repo.create(titulo: 'Destino');
    final forwarded = await repo.forwardMessages(
      destinationConversationId: destination.id,
      messageIds: [id],
    );
    final copied = (await repo.getMessagesByIds(forwarded.createdIds)).single;
    expect(copied.arquivoMimeType, createdTextDocumentMimeType);
    expect(fileKindOf(copied), FileKind.text);
    expect(isEditable(copied), isTrue);
  });
}
