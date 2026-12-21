import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/security/password_crypto.dart';
import 'package:simple_notes/storage/media_storage.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late MediaStorage storage;
  late ConversationRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('backup_restore_test');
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

  test(
    'restored protected attachment retains encrypted MIME metadata',
    () async {
      const password = 'backup password';
      final salt = PasswordCrypto.newSaltBase64();
      final key = await PasswordCrypto.deriveKey(
        password: password,
        saltBase64: salt,
      );
      final encryptedMime = await PasswordCrypto.encryptField(
        'application/pdf',
        key,
      );
      final encryptedName = await PasswordCrypto.encryptField(
        'arquivo.pdf',
        key,
      );
      final encryptedDisplayName = await PasswordCrypto.encryptField(
        'documento.pdf',
        key,
      );
      final passwordHash = await PasswordCrypto.hashKey(key);

      final source = File('${tempDir.path}\\backup.pdf');
      await source.writeAsBytes([1, 2, 3]);

      final restoredId = await repo.restoreBackup(
        conversation: {
          'id': 'old-conversation',
          'titulo': 'Protegida',
          'criadoEm': DateTime(2026, 1, 1).toIso8601String(),
          'atualizadoEm': DateTime(2026, 1, 2).toIso8601String(),
          'protegidoPorSenha': true,
          'senhaHash': passwordHash,
          'salt': salt,
          'rascunho': '',
        },
        tags: const [],
        messages: [
          {
            'id': 'old-message',
            'tagId': null,
            'position': 1000,
            'tipo': 4,
            'conteudoTexto': null,
            'arquivoZipName': 'backup.pdf',
            'arquivoNomeOriginal': encryptedName,
            'arquivoNomeExibicao': encryptedDisplayName,
            'arquivoMimeType': encryptedMime,
            'arquivoTamanhoBytes': 3,
            'data': DateTime(2026, 1, 2).toIso8601String(),
            'dataEditadaManualmente': false,
          },
        ],
        missingFiles: const [],
        conversationIds: const {'old-conversation': 'new-conversation'},
        tagIds: const {},
        messageIds: const {'old-message': 'new-message'},
        extractedMedia: {'backup.pdf': source},
        onProgress: null,
      );

      expect(
        await repo.verifyConversationPassword(restoredId, password),
        isNotNull,
      );
      final attachments = await repo.getAttachmentMessages(restoredId);
      expect(attachments.single.arquivoMimeType, 'application/pdf');
      expect(attachments.single.arquivoNomeOriginal, 'arquivo.pdf');
      expect(attachments.single.arquivoNomeExibicao, 'documento.pdf');
    },
  );
}
