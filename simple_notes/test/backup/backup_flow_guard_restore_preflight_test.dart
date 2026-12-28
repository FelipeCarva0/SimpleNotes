import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/backup/backup_flow_guard.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/security/app_lock_shield.dart';
import 'package:simple_notes/services/backup_service.dart';
import 'package:simple_notes/storage/media_storage.dart';

/// Trava do fluxo de backup liberando em todo desfecho (finalizar
/// e fazer outro em seguida; lote pausado não é rodando; fluxo
/// pendurado invisível não prende o próximo) e restauração em
/// fluxo com preflight: ZIP escolhido pelo documento do sistema,
/// sem cópia integral no cache, decisão de espaço antes de
/// extrair qualquer byte de mídia.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BackupFlowGuard', () {
    test('finalizar libera e o próximo backup abre', () {
      final guard = BackupFlowGuard();
      final first = guard.tryAcquire();
      expect(first, isNotNull);
      guard.setExportActive(true);
      expect(guard.tryAcquire(), isNull);
      guard.setExportActive(false);
      guard.release(first!);
      expect(guard.tryAcquire(), isNotNull);
    });

    test('lote pausado não é rodando: outro backup abre', () {
      final guard = BackupFlowGuard();
      final batch = guard.tryAcquire()!;
      guard.setExportActive(true);
      guard.setExportActive(false);
      // Pausar entre partes encerra o fluxo; o estado do lote fica
      // persistido, mas a trava libera.
      guard.release(batch);
      expect(guard.tryAcquire(), isNotNull);
    });

    test('fluxo pendurado invisível não prende o próximo', () {
      final guard = BackupFlowGuard(
        staleAfter: const Duration(seconds: 20),
      );
      final t0 = DateTime(2026, 12, 28);
      final hung = guard.tryAcquire(now: t0)!;
      // Sem exportação, sem diálogo, sem atividade: depois do
      // limiar, a nova tentativa toma a trava.
      final next = guard.tryAcquire(
        now: t0.add(const Duration(seconds: 21)),
      );
      expect(next, isNotNull);
      expect(guard.isCurrent(hung), isFalse);
      // O fluxo antigo retomando não libera a trava do novo.
      guard.release(hung);
      expect(guard.flowOpen, isTrue);
      expect(guard.isCurrent(next!), isTrue);
    });

    test('com diálogo na tela, o próximo é recusado', () {
      final guard = BackupFlowGuard(
        staleAfter: const Duration(seconds: 20),
      );
      final t0 = DateTime(2026, 12, 28);
      guard.tryAcquire(now: t0);
      guard.setExportActive(true, now: t0);
      guard.setDialogShown(true, now: t0);
      expect(
        guard.tryAcquire(now: t0.add(const Duration(minutes: 5))),
        isNull,
      );
    });

    test(
      'espera sem diálogo pendurada não prende: folha de '
      'compartilhar sem resultado libera o próximo',
      () {
        // Regressão 2026-12-28: backup terminado, mas a espera
        // depois do fim visível (resultado da folha, limpeza)
        // pendurou com exportActive ainda verdadeiro e a
        // recuperação exigia !exportActive — trava para sempre.
        final guard = BackupFlowGuard(
          staleAfter: const Duration(seconds: 20),
        );
        final t0 = DateTime(2026, 12, 28);
        final hung = guard.tryAcquire(now: t0)!;
        guard.setExportActive(true, now: t0);
        guard.setDialogShown(true, now: t0);
        // ZIP pronto: diálogo fecha, folha abre, resultado nunca
        // volta e nenhuma atividade acontece.
        guard.setDialogShown(false, now: t0);
        final next = guard.tryAcquire(
          now: t0.add(const Duration(seconds: 21)),
        );
        expect(next, isNotNull);
        expect(guard.isCurrent(hung), isFalse);
        guard.release(hung);
        expect(guard.isCurrent(next!), isTrue);
      },
    );

    test('cancelar libera na hora e o próximo abre', () {
      final guard = BackupFlowGuard();
      final cancelled = guard.tryAcquire()!;
      guard.setExportActive(true);
      guard.setDialogShown(true);
      // Toque em Cancelar: desfecho visível, release imediato sem
      // esperar a exportação encerrar nem prazo.
      guard.release(cancelled);
      final next = guard.tryAcquire();
      expect(next, isNotNull);
      // O finally da tentativa cancelada não libera o novo.
      guard.release(cancelled);
      expect(guard.isCurrent(next!), isTrue);
    });
  });

  group('restauração em fluxo com preflight', () {
    late Directory tempDir;
    late AppDatabase db;
    late BackupService service;
    late List<String> channelCalls;
    var allocationGranted = true;
    var freeBytes = 100 * 1024 * 1024;
    File? directTarget;
    String? pickedPath;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'restore_preflight_test',
      );
      channelCalls = [];
      allocationGranted = true;
      freeBytes = 100 * 1024 * 1024;
      directTarget = null;
      pickedPath = null;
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
          switch (call.method) {
            case 'requestAllocation':
              return {
                'granted': allocationGranted,
                'allocatableBytes': 1234567,
              };
            case 'openDirect':
              final args = call.arguments as Map;
              final name = (args['uri'] as String).split('/').last;
              directTarget = File('${tempDir.path}/$name');
              await directTarget!.writeAsBytes(const [], flush: true);
            case 'writeChunk':
              final args = call.arguments as Map;
              await directTarget!.writeAsBytes(
                args['bytes'] as Uint8List,
                mode: FileMode.append,
                flush: true,
              );
            case 'pickZip':
              if (pickedPath == null) return null;
              return {
                'token': 'token-1',
                'uri': 'content://documento/nota.zip',
                'name': 'nota.zip',
                'size': await File(pickedPath!).length(),
                'fdPath': pickedPath,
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
      final now = DateTime(2026, 12, 28);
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
      final mediaDir = Directory('${tempDir.path}/media/nota');
      await mediaDir.create(recursive: true);
      await File(
        '${mediaDir.path}/arq1.bin',
      ).writeAsBytes(List<int>.generate(4096, (i) => i % 251));
      await db
          .into(db.messages)
          .insert(
            MessagesCompanion.insert(
              id: 'arq1',
              conversationId: 'nota',
              position: 0,
              data: now,
              tipo: const Value(MessageType.documento),
              arquivoPath: const Value('media/nota/arq1.bin'),
              arquivoNomeOriginal: const Value('arq1.bin'),
              arquivoTamanhoBytes: const Value(4096),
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

    Future<File> exportZip() async {
      final outcome = await service.exportConversation(
        'nota',
        onProgress: (_, _) {},
        isCancelled: () => false,
        destination: BackupDestination.saveToDevice,
        saveUri: 'content://destino/nota.zip',
        directOnly: true,
      );
      expect(outcome, BackupExportOutcome.savedToDevice);
      return File('${tempDir.path}/nota.zip');
    }

    test('ZIP escolhido abre em fluxo, sem cópia integral, '
        'e restaura', () async {
      final zip = await exportZip();
      pickedPath = zip.path;
      final picked = await service.pickZipForImport();
      expect(picked, isNotNull);
      expect(picked!.copiedToCache, isFalse);
      expect(picked.file.path, zip.path);
      expect(channelCalls, isNot(contains('copyPickedZip')));

      final result = await service.importZip(
        picked.file,
        zipName: picked.name,
        onProgress: (_) {},
        confirmCreateNote: (problem) async => false,
        fallbackTitle: 'Não deveria usar',
      );
      expect(result.outcome, ZipImportOutcome.restoredBackup);
      await picked.close();
      expect(channelCalls, contains('closePickedZip'));
    });

    test('não cabe: preflight avisa sem extrair mídia', () async {
      final zip = await exportZip();
      allocationGranted = false;
      final conversationsBefore = await db.select(db.conversations).get();

      await expectLater(
        service.importZip(
          zip,
          onProgress: (_) {},
          confirmCreateNote: (problem) async => false,
          fallbackTitle: 'Não deveria usar',
        ),
        throwsA(
          isA<BackupRestoreSpaceException>().having(
            (e) => e.toString(),
            'mensagem',
            allOf(
              contains('partes do lote'),
              contains('Nada foi extraído'),
              isNot(contains('ENOSPC')),
              isNot(contains('PlatformException')),
            ),
          ),
        ),
      );
      final conversationsAfter = await db.select(db.conversations).get();
      expect(conversationsAfter.length, conversationsBefore.length);
    });

    test('cancelar antes de extrair não cria nota', () async {
      final zip = await exportZip();
      await expectLater(
        service.importZip(
          zip,
          onProgress: (_) {},
          confirmCreateNote: (problem) async => false,
          fallbackTitle: 'Não deveria usar',
          isCancelled: () => true,
        ),
        throwsA(isA<BackupCancelled>()),
      );
      final conversations = await db.select(db.conversations).get();
      expect(conversations.length, 1);
    });
  });
}
