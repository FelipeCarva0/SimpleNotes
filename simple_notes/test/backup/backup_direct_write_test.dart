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

/// Estratégia de backup pedida depois da recusa por cota: tenta o
/// temporário; batendo no limite de espaço do aplicativo, salvar
/// cai para a escrita direta no destino (sem cópia temporária) e
/// compartilhar sobe o limite nomeado para a tela avisar e
/// oferecer salvar direto. Escrita direta que falha avisa com a
/// causa e aborta o parcial.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;
  late BackupService service;
  late File savedZip;
  late List<String> directCalls;
  var failDirectWrite = false;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('backup_direct_test');
    savedZip = File('${tempDir.path}/salvo.zip');
    directCalls = [];
    failDirectWrite = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    // Cota do aplicativo zerada: a conferência prévia do modo
    // temporário recusa qualquer backup, como na nota de 23 GB.
    messenger.setMockMethodCallHandler(
      const MethodChannel('simple_notes/storage'),
      (call) async => call.method == 'getAvailableBytes' ? 0 : null,
    );
    // Destino direto simulado: acumula os blocos num arquivo de
    // verdade para o teste restaurar dele.
    messenger.setMockMethodCallHandler(
      const MethodChannel('simple_notes/save_document'),
      (call) async {
        directCalls.add(call.method);
        switch (call.method) {
          case 'openDirect':
            await savedZip.writeAsBytes(const [], flush: true);
          case 'writeChunk':
            if (failDirectWrite) {
              throw PlatformException(
                code: 'io',
                message: 'destino sem espaço',
              );
            }
            final args = call.arguments as Map;
            final bytes = args['bytes'] as Uint8List;
            await savedZip.writeAsBytes(
              bytes,
              mode: FileMode.append,
              flush: true,
            );
          case 'abortDirect':
            if (await savedZip.exists()) await savedZip.delete();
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
    final mediaDir = Directory('${tempDir.path}/media/nota');
    await mediaDir.create(recursive: true);
    await File('${mediaDir.path}/arq.bin').writeAsBytes(
      List<int>.generate(4096, (i) => i % 251),
    );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: 'msg-texto',
            conversationId: 'nota',
            position: 0,
            data: now,
            tipo: const Value(MessageType.texto),
            conteudoTexto: const Value('olá'),
          ),
        );
    await db
        .into(db.messages)
        .insert(
          MessagesCompanion.insert(
            id: 'msg-arquivo',
            conversationId: 'nota',
            position: 1,
            data: now,
            tipo: const Value(MessageType.documento),
            arquivoPath: const Value('media/nota/arq.bin'),
            arquivoNomeOriginal: const Value('arq.bin'),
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

  test('salvar bate no limite e cai para a escrita direta, '
      'restaurando do destino', () async {
    var directAnnounced = false;
    final outcome = await service.exportConversation(
      'nota',
      onProgress: (_, _) {},
      isCancelled: () => false,
      destination: BackupDestination.saveToDevice,
      saveUri: 'content://destino/salvo.zip',
      onDirectWrite: () => directAnnounced = true,
    );

    expect(outcome, BackupExportOutcome.savedToDevice);
    expect(directAnnounced, isTrue);
    expect(directCalls.first, 'openDirect');
    expect(directCalls, contains('writeChunk'));
    expect(directCalls.last, 'closeDirect');
    expect(await savedZip.length(), greaterThan(4096));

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
    expect(restored.length, 2);
  });

  test('compartilhar bate no limite e sobe o limite nomeado, '
      'sem jargão na mensagem', () async {
    await expectLater(
      service.exportConversation(
        'nota',
        onProgress: (_, _) {},
        isCancelled: () => false,
      ),
      throwsA(
        isA<BackupSpaceLimitException>()
            .having((e) => e.requiredBytes, 'requiredBytes', greaterThan(0))
            .having((e) => e.freeBytes, 'freeBytes', 0)
            .having(
              (e) => e.toString(),
              'mensagem',
              isNot(contains('Bad state')),
            ),
      ),
    );
    // Nada foi gravado direto: compartilhar não troca de destino
    // sem o usuário aceitar na tela. Só o pedido de alocação ao
    // Android aconteceu (uma vez, antes da nova tentativa do
    // temporário).
    expect(directCalls, ['requestAllocation']);
  });

  test('escrita direta que falha avisa com a causa e aborta '
      'o parcial', () async {
    failDirectWrite = true;
    await expectLater(
      service.exportConversation(
        'nota',
        onProgress: (_, _) {},
        isCancelled: () => false,
        destination: BackupDestination.saveToDevice,
        saveUri: 'content://destino/salvo.zip',
      ),
      throwsA(
        isA<BackupDirectWriteException>().having(
          (e) => e.toString(),
          'mensagem',
          contains('destino sem espaço'),
        ),
      ),
    );
    expect(directCalls, contains('abortDirect'));
    expect(await savedZip.exists(), isFalse);
  });

  test('cancelar no meio encerra na hora e o próximo backup '
      'não fica preso na trava', () async {
    var cancelled = false;
    final running = service.exportConversation(
      'nota',
      onProgress: (_, _) {},
      isCancelled: () => cancelled,
      destination: BackupDestination.saveToDevice,
      saveUri: 'content://destino/salvo.zip',
    );
    // Sinal ativo no ato do toque, sem esperar próximo progresso.
    cancelled = true;
    await service.cancelActiveBackup();
    await expectLater(running, throwsA(isA<BackupCancelled>()));
    // Trava liberada: novo backup logo em seguida funciona.
    final outcome = await service.exportConversation(
      'nota',
      onProgress: (_, _) {},
      isCancelled: () => false,
      destination: BackupDestination.saveToDevice,
      saveUri: 'content://destino/salvo.zip',
    );
    expect(outcome, BackupExportOutcome.savedToDevice);
  });
}
