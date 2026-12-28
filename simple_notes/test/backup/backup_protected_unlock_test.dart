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

/// Backup de nota protegida salvando no dispositivo (relato
/// 2026-12-28): a tela desbloqueava, o seletor SAF punha o app em
/// background sem escudo, o re-bloqueio limpava a chave e a
/// exportação recusava sem a tela pedir a senha de novo. O seletor
/// (e a tela de alocação) agora rodam dentro do AppLockShield, e a
/// Home reconfere o desbloqueio depois do seletor e de cada parte
/// do lote.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late AppDatabase db;
  late ConversationRepository repo;
  late AppLockShield shield;
  late BackupService service;
  late File savedZip;
  var shieldDuringPick = false;
  var shieldDuringAllocation = false;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('backup_prot_test');
    savedZip = File('${tempDir.path}/salvo.zip');
    shieldDuringPick = false;
    shieldDuringAllocation = false;
    shield = AppLockShield();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('simple_notes/storage'),
      (call) async => call.method == 'getAvailableBytes' ? 1 << 30 : null,
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('simple_notes/save_document'),
      (call) async {
        switch (call.method) {
          case 'pick':
            shieldDuringPick = shield.isProtecting;
            return 'content://destino/salvo.zip';
          case 'requestAllocation':
            shieldDuringAllocation = shield.isProtecting;
            return {'granted': true, 'allocatableBytes': 1 << 30};
          case 'openDirect':
            await savedZip.writeAsBytes(const [], flush: true);
          case 'writeChunk':
            final args = call.arguments as Map;
            await savedZip.writeAsBytes(
              args['bytes'] as Uint8List,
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
    repo = ConversationRepository(db, storage);
    service = BackupService(
      db: db,
      repo: repo,
      storage: storage,
      shield: shield,
    );

    final now = DateTime(2026, 12, 28);
    await db
        .into(db.conversations)
        .insert(
          ConversationsCompanion.insert(
            id: 'nota',
            titulo: 'Nota protegida',
            criadoEm: now,
            atualizadoEm: now,
          ),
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
            conteudoTexto: const Value('segredo'),
          ),
        );
    await repo.protectConversation('nota', 'senha123');
    // Proteger não deixa a chave na sessão para o backup: o
    // estado de partida é bloqueado, como ao abrir o app.
    repo.lockAll();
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

  test('seletor de destino e alocação rodam dentro do escudo, '
      'sem re-bloquear a nota', () async {
    final uri = await service.pickSaveDestination();
    expect(uri, 'content://destino/salvo.zip');
    expect(shieldDuringPick, isTrue);

    await service.requestAllocation(1024, uri: uri);
    expect(shieldDuringAllocation, isTrue);
  });

  test('protegida bloqueada recusa nomeado sem gravar; '
      'desbloqueada salva direto no dispositivo', () async {
    expect(repo.isUnlocked('nota'), isFalse);
    await expectLater(
      service.exportConversation(
        'nota',
        onProgress: (_, _) {},
        isCancelled: () => false,
        destination: BackupDestination.saveToDevice,
        saveUri: 'content://destino/salvo.zip',
      ),
      throwsA(
        isA<BackupExportException>().having(
          (e) => e.toString(),
          'mensagem',
          contains('Desbloqueie a nota'),
        ),
      ),
    );
    expect(await savedZip.exists(), isFalse);

    final key = await repo.verifyConversationPassword('nota', 'senha123');
    expect(key, isNotNull);
    expect(repo.isUnlocked('nota'), isTrue);

    final outcome = await service.exportConversation(
      'nota',
      onProgress: (_, _) {},
      isCancelled: () => false,
      destination: BackupDestination.saveToDevice,
      saveUri: 'content://destino/salvo.zip',
    );
    expect(outcome, BackupExportOutcome.savedToDevice);
    expect(await savedZip.length(), greaterThan(0));
  });
}
