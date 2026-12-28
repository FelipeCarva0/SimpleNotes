import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_notes/backup/backup_batch_state.dart';
import 'package:simple_notes/backup/backup_preflight.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/security/app_lock_shield.dart';
import 'package:simple_notes/services/backup_service.dart';
import 'package:simple_notes/storage/media_storage.dart';

/// Preflight instantâneo + lote direto retomável: a decisão
/// direto/partes (salvar) e temporário/partes (compartilhar)
/// sai dos tamanhos do banco e dos
/// números do Android, sem gravar mídia; o estado do lote
/// persiste e a retomada não refaz parte concluída; parte
/// interrompida no meio retoma nela.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('decideBackupPath', () {
    test('salvando, cabendo uma vez já é direto (sem dobro)', () {
      expect(
        decideBackupPath(
          estimatedBytes: 100,
          freeBytes: 250,
          allocatableBytes: 250,
          saveToDevice: true,
        ),
        BackupPath.direct,
      );
      // Nem o dobro caberia: direto mesmo assim, uma escrita só.
      expect(
        decideBackupPath(
          estimatedBytes: 100,
          freeBytes: 150,
          allocatableBytes: 150,
          saveToDevice: true,
        ),
        BackupPath.direct,
      );
    });

    test('salvando, só uma vez no alocável é direto', () {
      expect(
        decideBackupPath(
          estimatedBytes: 100,
          freeBytes: 150,
          allocatableBytes: 120,
          saveToDevice: true,
        ),
        BackupPath.direct,
      );
    });

    test('salvando, nem direto cabe é partes', () {
      expect(
        decideBackupPath(
          estimatedBytes: 23000,
          freeBytes: 6200,
          allocatableBytes: 6200,
          saveToDevice: true,
        ),
        BackupPath.batch,
      );
    });

    test('compartilhando acima da cota é partes de imediato', () {
      expect(
        decideBackupPath(
          estimatedBytes: 23000,
          freeBytes: 6200,
          allocatableBytes: 6200,
          saveToDevice: false,
        ),
        BackupPath.batch,
      );
      expect(
        decideBackupPath(
          estimatedBytes: 100,
          freeBytes: 6200,
          allocatableBytes: 6200,
          saveToDevice: false,
        ),
        BackupPath.temporary,
      );
    });

    test('sem números do sistema, salvando é direto', () {
      expect(
        decideBackupPath(
          estimatedBytes: 23000,
          freeBytes: null,
          allocatableBytes: null,
          saveToDevice: true,
        ),
        BackupPath.direct,
      );
      expect(
        decideBackupPath(
          estimatedBytes: 23000,
          freeBytes: null,
          allocatableBytes: null,
          saveToDevice: false,
        ),
        BackupPath.temporary,
      );
    });

    test('orçamento da parte deriva do espaço liberado', () {
      expect(
        batchBudgetBytes(freeBytes: 10000, allocatableBytes: 20000),
        8000,
      );
      expect(batchBudgetBytes(freeBytes: null, allocatableBytes: null), null);
      expect(batchBudgetBytes(freeBytes: 0, allocatableBytes: 0), null);
    });
  });

  group('preflight do serviço e estado do lote', () {
    late Directory tempDir;
    late AppDatabase db;
    late BackupService service;
    late List<String> channelCalls;
    var freeBytes = 10000;
    var allocatableBytes = 10000;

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
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('backup_preflight');
      channelCalls = [];
      freeBytes = 10000;
      allocatableBytes = 10000;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('simple_notes/storage'),
        (call) async =>
            call.method == 'getAvailableBytes' ? freeBytes : null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('simple_notes/save_document'),
        (call) async {
          channelCalls.add(call.method);
          if (call.method == 'requestAllocation') {
            return {
              'granted': true,
              'allocatableBytes': allocatableBytes,
            };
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

    test('preflight decide partes sem gravar mídia nenhuma', () async {
      // Nota "grande" para a cota simulada: decisão sai do banco.
      await addFileMessage('arq1', 0, 4096);
      freeBytes = 2000;
      allocatableBytes = 2000;

      final preflight = await service.preflight(
        'nota',
        destination: BackupDestination.saveToDevice,
      );

      expect(preflight.path, BackupPath.batch);
      expect(preflight.estimatedBytes, greaterThan(4096));
      expect(preflight.unknownSizeCount, 0);
      // Só consulta de alocável: nenhum destino aberto, nenhum
      // bloco gravado, nenhum temporário gerado.
      expect(channelCalls, ['requestAllocation']);
      expect(
        await Directory('${tempDir.path}/share_tmp').exists(),
        isFalse,
      );
    });

    test('preflight de nota pequena: compartilhar temporário, '
        'salvar direto', () async {
      await addFileMessage('arq1', 0, 100);
      freeBytes = 100 * 1024 * 1024;
      allocatableBytes = 100 * 1024 * 1024;

      final share = await service.preflight(
        'nota',
        destination: BackupDestination.share,
      );
      expect(share.path, BackupPath.temporary);

      final save = await service.preflight(
        'nota',
        destination: BackupDestination.saveToDevice,
      );
      expect(save.path, BackupPath.direct);
    });

    test('estado do lote persiste e retomada pula parte pronta',
        () async {
      for (var i = 0; i < 5; i++) {
        await addFileMessage('arq$i', i, 2000);
      }
      final plan = await service.planBatchExport('nota');
      expect(plan.parts.length, greaterThan(1));

      const store = BackupBatchStateStore();
      var state = BackupBatchState.fromPlan(
        conversationId: 'nota',
        plan: plan,
      );
      await store.save(state);

      // Parte 1 gerada e conferida; aplicativo "fecha" aqui.
      state = state.copyWith(
        completedIndexes: {1},
        destinationKind: 'saveToDevice',
        lastDestinationUri: 'content://destino/nota-parte-1.zip',
      );
      await store.save(state);

      final resumed = await store.load('nota');
      expect(resumed, isNotNull);
      expect(resumed!.batchId, plan.batchId);
      expect(resumed.completedIndexes, {1});
      expect(resumed.isComplete, isFalse);
      // A retomada começa na parte 2: a pronta não é refeita.
      expect(resumed.nextPart!.index, 2);
      expect(resumed.toPlan().parts.length, plan.parts.length);
      expect(
        resumed.toPlan().parts.first.messageIds,
        plan.parts.first.messageIds,
      );

      // Parte interrompida no meio não entra nas concluídas: o
      // estado salvo continua apontando para ela.
      final interrupted = await store.load('nota');
      expect(interrupted!.nextPart!.index, 2);

      // Lote completo limpa o estado.
      final done = resumed.copyWith(
        completedIndexes: {
          for (final part in plan.parts) part.index,
        },
      );
      expect(done.isComplete, isTrue);
      expect(done.nextPart, isNull);
      await store.clear('nota');
      expect(await store.load('nota'), isNull);
    });
  });
}
