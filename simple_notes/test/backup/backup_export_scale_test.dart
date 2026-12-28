import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/security/app_lock_shield.dart';
import 'package:simple_notes/services/backup_service.dart';
import 'package:simple_notes/storage/media_storage.dart';

/// Regressão do backup de nota grande (1869 anotações + arquivo
/// gigante): a preparação (varredura, manifesto, JSON) roda fora da
/// thread principal e o progresso é limitado por percentual — antes
/// era um aviso/rebuild por anotação na thread principal, a
/// interface congelava por segundos e o processo podia morrer sem
/// mensagem ("não acontece e volta para a aplicação").
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;
  late BackupService service;
  late File savedZip;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('backup_scale_test');
    savedZip = File('${tempDir.path}/salvo.zip');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    // Destino "salvar no dispositivo": prioridade direta — o
    // lado nativo grava os blocos no Uri escolhido; aqui acumula
    // num arquivo de verdade para o teste poder restaurar dele.
    // 'write' (cópia do temporário) não pode aparecer.
    messenger.setMockMethodCallHandler(
      const MethodChannel('simple_notes/save_document'),
      (call) async {
        switch (call.method) {
          case 'openDirect':
            await savedZip.writeAsBytes(const [], flush: true);
          case 'writeChunk':
            final args = call.arguments as Map;
            await savedZip.writeAsBytes(
              args['bytes'] as Uint8List,
              mode: FileMode.append,
              flush: true,
            );
          case 'write':
            throw StateError('cópia temporária não era esperada');
        }
        return null;
      },
    );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    final storage = MediaStorage.withBaseDir(() async => tempDir);
    service = BackupService(
      db: db,
      repo: ConversationRepository(db, storage),
      storage: storage,
      shield: AppLockShield(),
    );
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('simple_notes/save_document'),
      null,
    );
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('nota com milhares de anotações exporta e restaura, '
      'com progresso limitado por percentual', () async {
    const total = 2000;
    final now = DateTime(2026, 12, 26);
    await db
        .into(db.conversations)
        .insert(
          ConversationsCompanion.insert(
            id: 'nota-grande',
            titulo: 'Nota grande',
            criadoEm: now,
            atualizadoEm: now,
          ),
        );
    final mediaDir = Directory('${tempDir.path}/media/nota-grande');
    await mediaDir.create(recursive: true);
    await db.batch((batch) {
      for (var i = 0; i < total; i++) {
        final isAttachment = i.isOdd;
        batch.insert(
          db.messages,
          MessagesCompanion.insert(
            id: 'msg-$i',
            conversationId: 'nota-grande',
            position: i,
            data: now,
            tipo: Value(
              isAttachment ? MessageType.documento : MessageType.texto,
            ),
            conteudoTexto: Value(isAttachment ? null : 'anotação $i'),
            arquivoPath: Value(
              isAttachment ? 'media/nota-grande/arq-$i.bin' : null,
            ),
            arquivoNomeOriginal: Value(isAttachment ? 'arq-$i.bin' : null),
            arquivoTamanhoBytes: Value(isAttachment ? 4 : null),
          ),
        );
      }
    });
    for (var i = 1; i < total; i += 2) {
      await File(
        '${mediaDir.path}/arq-$i.bin',
      ).writeAsBytes([1, 2, 3, i % 256]);
    }

    var progressCalls = 0;
    var byteCalls = 0;
    final outcome = await service.exportConversation(
      'nota-grande',
      onProgress: (current, totalProgress) {
        progressCalls++;
        expect(current, lessThanOrEqualTo(totalProgress));
      },
      onByteProgress: (done, totalBytes) => byteCalls++,
      isCancelled: () => false,
      destination: BackupDestination.saveToDevice,
      saveUri: 'content://destino/salvo.zip',
    );

    expect(outcome, BackupExportOutcome.savedToDevice);
    expect(await savedZip.exists(), isTrue);
    expect(await savedZip.length(), greaterThan(0));
    // Percentual, não um aviso por anotação: ordens de magnitude
    // abaixo das 2000 anotações.
    expect(progressCalls, lessThan(400));
    expect(byteCalls, lessThan(400));

    // O ZIP gerado restaura direto, sem pergunta.
    final result = await service.importZip(
      savedZip,
      onProgress: (_) {},
      confirmCreateNote: (problem) async => false,
      fallbackTitle: 'Não deveria usar',
    );
    expect(result.outcome, ZipImportOutcome.restoredBackup);
    final restored = await (db.select(
      db.messages,
    )..where((m) => m.conversationId.equals(result.conversationId!))).get();
    expect(restored.length, total);
  });

  test('nota inexistente falha com erro nomeado, não em silêncio', () async {
    await expectLater(
      service.exportConversation(
        'nao-existe',
        onProgress: (_, _) {},
        isCancelled: () => false,
      ),
      throwsA(isA<BackupExportException>()),
    );
  });
}
