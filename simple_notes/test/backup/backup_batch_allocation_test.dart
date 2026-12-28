import 'dart:io';
import 'dart:typed_data';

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

/// Pedido de alocação ao Android antes da escrita direta e
/// backup em lote/partes: alocação recusada nem abre o destino e
/// avisa com tamanhos e caminho; ENOSPC no meio vira causa
/// nomeada, sem o erro cru do sistema; partes geradas uma por
/// vez recompõem a mesma nota ao restaurar em qualquer ordem, e
/// repetir uma parte não duplica.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;
  late BackupService service;
  late List<String> channelCalls;
  var allocationGranted = true;
  var allocationBytes = 10000;
  var failChunkWithEnospc = false;
  var freeBytes = 10000;
  File? directTarget;

  Future<void> addFileMessage(String id, int position, int size) async {
    final mediaDir = Directory('${tempDir.path}/media/nota');
    await mediaDir.create(recursive: true);
    await File('${mediaDir.path}/$id.bin').writeAsBytes(
      List<int>.generate(size, (i) => i % 251),
    );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: id,
            conversationId: 'nota',
            position: position,
            data: DateTime(2026, 12, 27),
            tipo: const Value(MessageType.documento),
            arquivoPath: Value('media/nota/$id.bin'),
            arquivoNomeOriginal: Value('$id.bin'),
            arquivoTamanhoBytes: Value(size),
          ),
        );
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('backup_batch_test');
    channelCalls = [];
    allocationGranted = true;
    allocationBytes = 10000;
    failChunkWithEnospc = false;
    freeBytes = 10000;
    directTarget = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    // Cota restante pequena: o temporário recusa e o orçamento
    // das partes deriva dela, como na nota de 23 GB.
    messenger.setMockMethodCallHandler(
      const MethodChannel('simple_notes/storage'),
      (call) async =>
          call.method == 'getAvailableBytes' ? freeBytes : null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('simple_notes/save_document'),
      (call) async {
        channelCalls.add(call.method);
        switch (call.method) {
          case 'requestAllocation':
            return {
              'granted': allocationGranted,
              'allocatableBytes': allocationBytes,
            };
          case 'openDirect':
            final args = call.arguments as Map;
            final name = (args['uri'] as String).split('/').last;
            directTarget = File('${tempDir.path}/$name');
            await directTarget!.writeAsBytes(const [], flush: true);
          case 'writeChunk':
            if (failChunkWithEnospc) {
              throw PlatformException(
                code: 'no_space',
                message: 'write failed: ENOSPC (No space left on device)',
              );
            }
            final args = call.arguments as Map;
            await directTarget!.writeAsBytes(
              args['bytes'] as Uint8List,
              mode: FileMode.append,
              flush: true,
            );
          case 'abortDirect':
            if (directTarget != null && await directTarget!.exists()) {
              await directTarget!.delete();
            }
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
    final now = DateTime(2026, 12, 27);
    await db
        .into(db.conversations)
        .insert(
          ConversationsCompanion.insert(
            id: 'nota',
            titulo: 'Nota',
            criadoEm: now,
            atualizadoEm: now,
          ),
        );
  });

  tearDown(() async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channel in const [
      'plugins.flutter.io/path_provider',
      'simple_notes/storage',
      'simple_notes/save_document',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), null);
    }
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('alocação recusada nem abre o destino e avisa com '
      'tamanhos e caminho, sem jargão', () async {
    await addFileMessage('arq1', 0, 4096);
    allocationGranted = false;
    allocationBytes = 1234567;

    await expectLater(
      service.exportConversation(
        'nota',
        onProgress: (_, _) {},
        isCancelled: () => false,
        destination: BackupDestination.saveToDevice,
        saveUri: 'content://destino/nota.zip',
      ),
      throwsA(
        isA<BackupDirectWriteException>()
            .having((e) => e.isSpace, 'isSpace', isTrue)
            .having(
              (e) => e.toString(),
              'mensagem',
              allOf(
                contains('o Android libera aproximadamente'),
                contains('cartão SD'),
                isNot(contains('ENOSPC')),
                isNot(contains('write failed')),
              ),
            ),
      ),
    );
    expect(channelCalls, contains('requestAllocation'));
    expect(channelCalls, isNot(contains('openDirect')));
  });

  test('ENOSPC gravando direto vira causa nomeada e aborta '
      'o parcial', () async {
    await addFileMessage('arq1', 0, 4096);
    failChunkWithEnospc = true;

    await expectLater(
      service.exportConversation(
        'nota',
        onProgress: (_, _) {},
        isCancelled: () => false,
        destination: BackupDestination.saveToDevice,
        saveUri: 'content://destino/nota.zip',
      ),
      throwsA(
        isA<BackupDirectWriteException>()
            .having((e) => e.isSpace, 'isSpace', isTrue)
            .having(
              (e) => e.toString(),
              'mensagem',
              allOf(
                contains('cartão SD'),
                isNot(contains('ENOSPC')),
                isNot(contains('write failed')),
              ),
            ),
      ),
    );
    expect(channelCalls, contains('abortDirect'));
  });

  test('partes recompõem a mesma nota em qualquer ordem e '
      'repetir uma parte não duplica', () async {
    for (var i = 0; i < 5; i++) {
      await addFileMessage('arq$i', i, 2000);
    }
    final plan = await service.planBatchExport('nota');
    expect(plan.budgetBytes, 8000);
    expect(plan.parts.length, greaterThan(1));

    final partFiles = <File>[];
    for (final part in plan.parts) {
      final outcome = await service.exportConversation(
        'nota',
        onProgress: (_, _) {},
        isCancelled: () => false,
        destination: BackupDestination.saveToDevice,
        saveUri: 'content://destino/${part.fileName}',
        batchPlan: plan,
        batchPartIndex: part.index,
      );
      expect(outcome, BackupExportOutcome.savedToDevice);
      partFiles.add(File('${tempDir.path}/${part.fileName}'));
      expect(await partFiles.last.length(), greaterThan(0));
    }

    // Restaurar de trás para frente, uma por vez. A cota sobe
    // porque a restauração confere espaço com margem própria.
    freeBytes = 100 * 1024 * 1024;
    String? restoredId;
    for (final file in partFiles.reversed) {
      final result = await service.importZip(
        file,
        onProgress: (_) {},
        confirmCreateNote: (problem) async => false,
        fallbackTitle: 'Não deveria usar',
      );
      expect(result.outcome, ZipImportOutcome.restoredBackup);
      restoredId = result.conversationId;
    }
    expect(restoredId, plan.restoreConversationId);
    var restored = await (db.select(
      db.messages,
    )..where((m) => m.conversationId.equals(restoredId!))).get();
    expect(restored.length, 5);

    // Repetir a primeira parte não duplica nada.
    final again = await service.importZip(
      partFiles.first,
      onProgress: (_) {},
      confirmCreateNote: (problem) async => false,
      fallbackTitle: 'Não deveria usar',
    );
    expect(again.conversationId, restoredId);
    restored = await (db.select(
      db.messages,
    )..where((m) => m.conversationId.equals(restoredId!))).get();
    expect(restored.length, 5);
  });

  test('anotação maior que o orçamento forma parte sozinha e '
      'é nomeada, sem travar o resto', () async {
    await addFileMessage('pequeno', 0, 1000);
    await addFileMessage('gigante', 1, 50000);
    await addFileMessage('outro', 2, 1000);

    final plan = await service.planBatchExport('nota');
    final oversized = [
      for (final part in plan.parts) ...part.oversizedNames,
    ];
    expect(oversized, ['gigante.bin']);
    final giantPart = plan.parts.firstWhere(
      (part) => part.oversizedNames.isNotEmpty,
    );
    expect(giantPart.messageIds.length, 1);
    expect(plan.parts.length, greaterThan(1));
  });
}
