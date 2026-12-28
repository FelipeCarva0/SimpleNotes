import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/backup/backup_manifest.dart';
import 'package:simple_notes/backup/zip_writer.dart';
import 'package:simple_notes/calendar/calendar_mark.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/repositories/calendar_repository.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/repositories/tag_repository.dart';
import 'package:simple_notes/security/app_lock_shield.dart';
import 'package:simple_notes/security/media_crypto.dart';
import 'package:simple_notes/security/password_crypto.dart';
import 'package:simple_notes/services/backup_service.dart';
import 'package:simple_notes/storage/media_storage.dart';

/// Reversão da cifragem de mídia (2026-12-28, por peso): só o
/// texto é cifrado; mídia, tags e marcações ficam em claro e o
/// backup novo é formato 4. O que a versão revertida já cifrou
/// — em disco e no backup formato 5 — decifra sem perda.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const marker = 'CONTEUDO-DA-MIDIA';
  late Directory tempDir;
  late AppDatabase db;
  late MediaStorage storage;
  late ConversationRepository repo;
  late BackupService service;
  late File savedZip;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('prot_enc_test');
    savedZip = File('${tempDir.path}/salvo.zip');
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
          case 'requestAllocation':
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
    storage = MediaStorage.withBaseDir(() async => tempDir);
    repo = ConversationRepository(db, storage);
    service = BackupService(
      db: db,
      repo: repo,
      storage: storage,
      shield: AppLockShield(),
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

  /// Reproduz o arquivo ENVM1 que a versão revertida gravava,
  /// para montar o legado em disco e o backup formato 5.
  Future<Uint8List> legacyEncryptedBytes(
    List<int> plain,
    List<int> dek,
  ) async {
    final aes = AesGcm.with256bits();
    final prefix = List<int>.generate(8, (i) => i + 1);
    final out = BytesBuilder(copy: false);
    final header = Uint8List(MediaCrypto.headerBytes);
    header.setRange(0, 8, const [0x45, 0x4e, 0x56, 0x4d, 0x31, 0, 0, 0]);
    header.setRange(8, 16, prefix);
    final data = ByteData.sublistView(header);
    data.setInt64(16, plain.length, Endian.little);
    data.setInt32(24, MediaCrypto.chunkBytes, Endian.little);
    out.add(header);
    var counter = 0;
    var offset = 0;
    while (offset < plain.length || (plain.isEmpty && counter == 0)) {
      final end = offset + MediaCrypto.chunkBytes > plain.length
          ? plain.length
          : offset + MediaCrypto.chunkBytes;
      final nonce = Uint8List(12);
      nonce.setRange(0, 8, prefix);
      ByteData.sublistView(nonce).setUint32(8, counter, Endian.big);
      final box = await aes.encrypt(
        plain.sublist(offset, end),
        secretKey: SecretKey(dek),
        nonce: nonce,
      );
      counter++;
      final len = Uint8List(4);
      ByteData.sublistView(len).setInt32(0, box.cipherText.length, Endian.little);
      out.add(len);
      out.add(box.cipherText);
      out.add(box.mac.bytes);
      offset = end;
      if (plain.isEmpty) break;
    }
    return out.toBytes();
  }

  Future<void> writeLegacyEncrypted(
    File source,
    File destination,
    List<int> dek,
  ) async {
    await destination.writeAsBytes(
      await legacyEncryptedBytes(await source.readAsBytes(), dek),
      flush: true,
    );
  }

  test(
    'mídia/tags/marcações em claro; legado e formato 5 decifram',
    () async {
      final conv = await repo.create(titulo: 'Titulo em claro');
      final source = File('${tempDir.path}/foto.txt');
      // Arquivo maior que um bloco do formato legado.
      await source.writeAsString(marker * 70000, flush: true);
      final ids = await repo.appendMessages(conv.id, [
        NewMessage.arquivo(
          tipo: MessageType.documento,
          arquivo: source,
          nomeOriginal: 'foto.txt',
        ),
      ]);
      final tagRepo = TagRepository(db)
        ..keyProvider = (id) => repo.unlockedKeyOrNull(id);
      final tag = await tagRepo.createOrGet(
        conversationId: conv.id,
        nome: 'TAGVISIVEL',
        cor: '#FF0000',
      );
      await (db.update(db.messages)..where((m) => m.id.equals(ids.single)))
          .write(MessagesCompanion(tagId: Value(tag.id)));
      final calendarRepo = CalendarRepository(db)
        ..keyProvider = (id) => repo.unlockedKeyOrNull(id);
      await calendarRepo.create(
        CalendarMarkDraft(
          title: 'MARCACAOVISIVEL',
          description: 'detalhe visível',
          date: DateTime(2026, 12, 30),
          conversationId: conv.id,
          messageId: ids.single,
        ),
      );

      await repo.protectConversation(conv.id, 'senha123');

      // Mídia nova entrando em nota protegida também fica em claro.
      final second = File('${tempDir.path}/outro.txt');
      await second.writeAsString('segundo $marker', flush: true);
      final secondIds = await repo.appendMessages(conv.id, [
        NewMessage.arquivo(
          tipo: MessageType.documento,
          arquivo: second,
          nomeOriginal: 'outro.txt',
        ),
      ]);
      final rows = await repo.getMessageRowsRaw(conv.id);
      for (final row in rows) {
        final stored = await storage.resolveStored(row.arquivoPath!);
        expect(await MediaCrypto.isEncryptedFile(stored), isFalse);
        expect(await stored.readAsString(), contains(marker));
      }
      expect(secondIds.single, isNot(ids.single));
      final tagRow = (await db.select(db.tags).get()).single;
      expect(tagRow.nome, 'TAGVISIVEL');
      final markRow = (await db.select(db.calendarMarks).get()).single;
      expect(markRow.titulo, 'MARCACAOVISIVEL');

      // Bloqueada: tag e marcação em claro continuam visíveis.
      repo.lockAll();
      expect(
        (await tagRepo.watchByConversation(conv.id).first).single.nome,
        'TAGVISIVEL',
      );
      expect((await calendarRepo.getAll()).single.title, 'MARCACAOVISIVEL');
      await repo.verifyConversationPassword(conv.id, 'senha123');

      // Backup novo de nota protegida: formato 4, tudo em claro
      // menos o texto.
      await service.exportConversation(
        conv.id,
        onProgress: (_, _) {},
        isCancelled: () => false,
        destination: BackupDestination.saveToDevice,
        saveUri: 'content://destino/salvo.zip',
      );
      final zipText = latin1.decode(
        await savedZip.readAsBytes(),
        allowInvalid: true,
      );
      expect(zipText, contains(marker));
      expect(zipText, contains('TAGVISIVEL'));
      expect(zipText, contains('MARCACAOVISIVEL'));
      expect(zipText, contains('manifest.json'));
      expect(zipText, contains('"formatVersion":4'));
      expect(zipText, isNot(contains('backup-protegido.json')));
      expect(zipText, isNot(contains('manifest.enc')));

      // Legado em disco: cifra mídia/tag/marcação como a versão
      // revertida fazia, com DEK embrulhada e cache decifrado.
      final key = repo.unlockedKeyOrNull(conv.id)!;
      final dek = List<int>.generate(32, (i) => i + 7);
      final firstRow = rows.firstWhere((row) => row.id == ids.single);
      final stored = await storage.resolveStored(firstRow.arquivoPath!);
      final encryptedTmp = File('${stored.path}.legado.tmp');
      await writeLegacyEncrypted(stored, encryptedTmp, dek);
      await encryptedTmp.rename(stored.path);
      final keyFile = File(
        '${tempDir.path}/media/${conv.id}/.chave-midia',
      );
      await keyFile.writeAsString(
        await PasswordCrypto.encryptField(base64Encode(dek), key),
        flush: true,
      );
      await (db.update(db.tags)..where((t) => t.id.equals(tag.id))).write(
        TagsCompanion(
          nome: Value(await PasswordCrypto.encryptField('TAGVISIVEL', key)),
          cor: Value(await PasswordCrypto.encryptField('#FF0000', key)),
        ),
      );
      await (db.update(db.calendarMarks)
            ..where((m) => m.id.equals(markRow.id)))
          .write(
            CalendarMarksCompanion(
              titulo: Value(
                await PasswordCrypto.encryptField('MARCACAOVISIVEL', key),
              ),
              descricao: Value(
                await PasswordCrypto.encryptField('detalhe visível', key),
              ),
            ),
          );
      final cacheDir = Directory(
        '${tempDir.path}/decrypted_cache/${conv.id}',
      );
      await cacheDir.create(recursive: true);
      await File('${cacheDir.path}/sobra.txt').writeAsString('cache');

      repo.lockAll();
      expect(await tagRepo.watchByConversation(conv.id).first, isEmpty);
      expect((await calendarRepo.getAll()).single.title, isNull);

      // Desbloquear decifra o legado e apaga DEK e cache.
      await repo.verifyConversationPassword(conv.id, 'senha123');
      expect(await MediaCrypto.isEncryptedFile(stored), isFalse);
      expect(await stored.readAsString(), contains(marker));
      expect(
        (await tagRepo.watchByConversation(conv.id).first).single.nome,
        'TAGVISIVEL',
      );
      expect((await calendarRepo.getAll()).single.title, 'MARCACAOVISIVEL');
      expect(await keyFile.exists(), isFalse);
      expect(await cacheDir.exists(), isFalse);

      // Backup formato 5 montado como a versão revertida gerava.
      final convRow = await repo.getConversationRowRaw(conv.id);
      final currentKey = repo.unlockedKeyOrNull(conv.id)!;
      final dek5 = List<int>.generate(32, (i) => 200 - i);
      final wrapped5 = await PasswordCrypto.encryptField(
        base64Encode(dek5),
        currentKey,
      );
      final encryptedMedia = File('${tempDir.path}/midia-legada.bin');
      await writeLegacyEncrypted(stored, encryptedMedia, dek5);
      final manifest = {
        'format': backupFormat,
        'formatVersion': protectedBackupFormatVersion,
        'appSchema': db.schemaVersion,
        'createdAt': DateTime.now().toIso8601String(),
        'conversation': {
          'id': convRow!.id,
          'titulo': convRow.titulo,
          'criadoEm': convRow.criadoEm.toIso8601String(),
          'atualizadoEm': convRow.atualizadoEm.toIso8601String(),
          'protegidoPorSenha': true,
          'senhaHash': convRow.senhaHash,
          'salt': convRow.salt,
          'rascunho': convRow.rascunho,
          'modoVisualizacao': convRow.modoVisualizacao,
          'ocultarNomesMidia': convRow.ocultarNomesMidia,
          'tituloAutomatico': convRow.tituloAutomatico,
          'chaveMidiaCifrada': wrapped5,
        },
        'tags': [
          {
            'id': tag.id,
            'conversationId': conv.id,
            'nome': await PasswordCrypto.encryptField(
              'TAGVISIVEL',
              currentKey,
            ),
            'cor': await PasswordCrypto.encryptField('#FF0000', currentKey),
          },
        ],
        'messages': [
          {
            'id': firstRow.id,
            'conversationId': conv.id,
            'envelopeId': firstRow.envelopeId,
            'tagId': tag.id,
            'position': firstRow.position,
            'tipo': firstRow.tipo.index,
            'conteudoTexto': firstRow.conteudoTexto,
            'arquivoPath': firstRow.arquivoPath,
            'arquivoNomeOriginal': firstRow.arquivoNomeOriginal,
            'arquivoNomeExibicao': firstRow.arquivoNomeExibicao,
            'arquivoMimeType': firstRow.arquivoMimeType,
            'arquivoTamanhoBytes': firstRow.arquivoTamanhoBytes,
            'data': firstRow.data.toIso8601String(),
            'dataEditadaManualmente': firstRow.dataEditadaManualmente,
            'arquivoZipName': '${firstRow.id}.bin',
          },
        ],
        'calendarMarks': [
          {
            'id': markRow.id,
            'titulo': await PasswordCrypto.encryptField(
              'MARCACAOVISIVEL',
              currentKey,
            ),
            'descricao': await PasswordCrypto.encryptField(
              'detalhe visível',
              currentKey,
            ),
            'data': markRow.data.toIso8601String(),
            'horaMinutos': markRow.horaMinutos,
            'conversationId': conv.id,
            'messageId': firstRow.id,
            'recurrenciaTipo': markRow.recurrenciaTipo,
            'recurrenciaIntervalo': markRow.recurrenciaIntervalo,
            'recurrenciaDias': markRow.recurrenciaDias,
            'recurrenciaAte': markRow.recurrenciaAte?.toIso8601String(),
            'recurrenciaCount': markRow.recurrenciaCount,
            'excecoes': markRow.excecoes,
            'criadoEm': markRow.criadoEm.toIso8601String(),
          },
        ],
        'markReminders': <Object>[],
        'missingFiles': <Object>[],
      };
      final legacyZip = File('${tempDir.path}/formato5.zip');
      final writer = await StreamingZipWriter.create(legacyZip);
      await writer.addBytes(
        utf8.encode(
          jsonEncode({
            'format': backupFormat,
            'formatVersion': protectedBackupFormatVersion,
            'protected': true,
            'salt': convRow.salt,
            'senhaHash': convRow.senhaHash,
            'chaveMidiaCifrada': wrapped5,
          }),
        ),
        protectedBackupHeaderName,
      );
      await writer.addBytes(
        await legacyEncryptedBytes(
          utf8.encode(jsonEncode(manifest)),
          currentKey,
        ),
        protectedBackupManifestName,
      );
      await writer.addFile(encryptedMedia, 'media/${firstRow.id}.bin');
      await writer.close();

      // Senha errada: erro nomeado, nada restaurado.
      final before = (await db.select(db.conversations).get()).length;
      await expectLater(
        service.importZip(
          legacyZip,
          onProgress: (_) {},
          confirmCreateNote: (_) async => false,
          fallbackTitle: 'Nota do ZIP',
          askBackupPassword: () async => 'errada123',
        ),
        throwsA(isA<BackupExportException>()),
      );
      expect((await db.select(db.conversations).get()).length, before);

      // Senha certa: nasce protegida, mídia/tag/marcação em
      // claro e sem DEK em disco.
      final result = await service.importZip(
        legacyZip,
        onProgress: (_) {},
        confirmCreateNote: (_) async => false,
        fallbackTitle: 'Nota do ZIP',
        askBackupPassword: () async => 'senha123',
      );
      expect(result.outcome, ZipImportOutcome.restoredBackup);
      final restored = await repo.getConversationRowRaw(
        result.conversationId!,
      );
      expect(restored!.protegidoPorSenha, isTrue);
      final restoredRows = await repo.getMessageRowsRaw(
        result.conversationId!,
      );
      final restoredFile = await storage.resolveStored(
        restoredRows.single.arquivoPath!,
      );
      expect(await MediaCrypto.isEncryptedFile(restoredFile), isFalse);
      expect(await restoredFile.readAsString(), contains(marker));
      final restoredTag = (await db.select(db.tags).get()).firstWhere(
        (t) => t.conversationId == result.conversationId,
      );
      expect(restoredTag.nome, 'TAGVISIVEL');
      final restoredMark = (await db.select(db.calendarMarks).get())
          .firstWhere((m) => m.conversationId == result.conversationId);
      expect(restoredMark.titulo, 'MARCACAOVISIVEL');
      expect(
        await File(
          '${tempDir.path}/media/${result.conversationId}/.chave-midia',
        ).exists(),
        isFalse,
      );
    },
  );

  test(
    'decifragem do legado em isolate: varredura, cópia e no lugar',
    () async {
      final dek = List<int>.generate(32, (i) => i + 3);
      final plain = List<int>.generate(1500000, (i) => i % 251);
      final encrypted = File('${tempDir.path}/legado.bin');
      await encrypted.writeAsBytes(
        await legacyEncryptedBytes(plain, dek),
        flush: true,
      );
      final clear = File('${tempDir.path}/claro.bin');
      await clear.writeAsBytes(plain, flush: true);

      final flags = await MediaCrypto.scanEncryptedInBackground([
        encrypted.path,
        clear.path,
        '${tempDir.path}/inexistente.bin',
      ]);
      expect(flags, [true, false, false]);

      final destination = File('${tempDir.path}/decifrado.bin');
      var progressCalls = 0;
      final errors = await MediaCrypto.decryptFilesInBackground(
        jobs: [
          (
            source: encrypted.path,
            destination: destination.path,
            inPlace: false,
          ),
          (
            source: clear.path,
            destination: '${tempDir.path}/nunca.bin',
            inPlace: false,
          ),
        ],
        key: dek,
        onFileProgress: (done, total) => progressCalls++,
      );
      expect(errors.first, isNull);
      expect(errors.last, isNotNull);
      expect(progressCalls, 2);
      expect(await destination.readAsBytes(), plain);

      final inPlaceErrors = await MediaCrypto.decryptFilesInBackground(
        jobs: [
          (
            source: encrypted.path,
            destination: encrypted.path,
            inPlace: true,
          ),
        ],
        key: dek,
      );
      expect(inPlaceErrors, [null]);
      expect(await encrypted.readAsBytes(), plain);
    },
  );
}
