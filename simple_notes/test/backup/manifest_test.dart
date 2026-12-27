import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/backup/backup_manifest.dart';
import 'package:simple_notes/services/backup_service.dart';

void main() {
  test('sem teto de mídia; só o manifesto tem limite técnico', () {
    // Manifesto é JSON parseado na memória: limite alto e documentado.
    expect(
      BackupService.maxManifestBytes,
      greaterThanOrEqualTo(128 * 1024 * 1024),
    );
  });

  test('aceita nomes seguros e rejeita zip-slip', () {
    expect(isSafeEntryName('manifest.json'), isTrue);
    expect(isSafeEntryName('media/foto.jpg'), isTrue);
    expect(isSafeEntryName('../arquivo.zip'), isFalse);
    expect(isSafeEntryName(r'..\arquivo.zip'), isFalse);
    expect(isSafeEntryName('/tmp/arquivo.zip'), isFalse);
    expect(isSafeEntryName(r'C:\tmp\arquivo.zip'), isFalse);
    expect(isSafeEntryName('media/../foto.jpg'), isFalse);
    // Prefixo `./` de alguns compactadores é normalizado, sem
    // abrir brecha para traversal.
    expect(isSafeEntryName('./manifest.json'), isTrue);
    expect(isSafeEntryName('./media/foto.jpg'), isTrue);
    expect(isSafeEntryName('./../fora.txt'), isFalse);
    expect(normalizeBackupEntryName('././media/foto.jpg'), 'media/foto.jpg');
    // Nome físico real pode ter caractere legal no Android.
    expect(isSafeEntryName('media/uuid.b?c'), isTrue);
  });

  test('pasta vazia e lixo de compactador são ignoráveis', () {
    bool ignorable(String name, {bool isFile = false, bool link = false}) =>
        isIgnorableBackupEntry(name, isFile: isFile, isSymbolicLink: link);
    // O caso do backup recompactado no gerenciador de arquivos.
    expect(ignorable('media/'), isTrue);
    expect(ignorable('./media/'), isTrue);
    expect(ignorable('__MACOSX/', isFile: false), isTrue);
    expect(ignorable('__MACOSX/._manifest.json', isFile: true), isTrue);
    expect(ignorable('.DS_Store', isFile: true), isTrue);
    expect(ignorable('media/.DS_Store', isFile: true), isTrue);
    // Arquivo de verdade e caminho perigoso nunca são ignorados.
    expect(ignorable('manifest.json', isFile: true), isFalse);
    expect(ignorable('media/foto.jpg', isFile: true), isFalse);
    expect(ignorable('../'), isFalse);
    expect(ignorable('/media/'), isFalse);
    expect(ignorable(r'media\', isFile: false), isFalse);
    expect(ignorable('media/', link: true), isFalse);
  });

  test('valida formato e schema', () {
    final manifest = {
      'format': 'arquivo-backup',
      'formatVersion': 1,
      'appSchema': 4,
      'conversation': {
        'id': 'c1',
        'titulo': 'Nota',
        'criadoEm': '2026-01-01T00:00:00.000',
        'atualizadoEm': '2026-01-01T00:00:00.000',
        'protegidoPorSenha': false,
      },
      'tags': <dynamic>[],
      'messages': <dynamic>[],
      'missingFiles': <dynamic>[],
    };
    expect(validateBackupManifest(manifest, appSchema: 4), equals(manifest));
    expect(
      validateBackupManifest({
        ...manifest,
        'formatVersion': 2,
      }, appSchema: 5)['formatVersion'],
      2,
    );
    expect(
      validateBackupManifest({
        ...manifest,
        'formatVersion': 3,
        'calendarMarks': <dynamic>[],
        'markReminders': <dynamic>[],
      }, appSchema: 6)['formatVersion'],
      3,
    );
    expect(
      () => validateBackupManifest({
        ...manifest,
        'format': 'outro',
      }, appSchema: 4),
      throwsFormatException,
    );
    expect(
      () => validateBackupManifest({...manifest, 'appSchema': 5}, appSchema: 4),
      throwsFormatException,
    );
    expect(
      validateBackupManifest({
        ...manifest,
        'formatVersion': 4,
        'calendarMarks': <dynamic>[],
        'markReminders': <dynamic>[],
      }, appSchema: 7)['formatVersion'],
      4,
    );
    expect(
      () => validateBackupManifest({...manifest, 'formatVersion': 5}, appSchema: 7),
      throwsFormatException,
    );
    expect(
      () => validateBackupManifest({
        ...manifest,
        'formatVersion': 3,
        'calendarMarks': <dynamic>[],
      }, appSchema: 6),
      throwsFormatException,
    );
  });

  test('rejeita conteúdo forjado ou corrompido', () {
    Map<String, dynamic> base() => {
      'format': 'arquivo-backup',
      'formatVersion': 4,
      'appSchema': 7,
      'conversation': {
        'id': 'c1',
        'titulo': 'Nota',
        'criadoEm': '2026-01-01T00:00:00.000',
        'atualizadoEm': '2026-01-01T00:00:00.000',
        'protegidoPorSenha': false,
      },
      'tags': <dynamic>[],
      'messages': <dynamic>[],
      'calendarMarks': <dynamic>[],
      'markReminders': <dynamic>[],
      'missingFiles': <dynamic>[],
    };

    // Protegida sem salt/hash válidos viraria nota trancada para sempre.
    final protectedBroken = base();
    (protectedBroken['conversation'] as Map)['protegidoPorSenha'] = true;
    expect(
      () => validateBackupManifest(protectedBroken, appSchema: 7),
      throwsFormatException,
    );

    // Tipo de anotação fora da faixa estourava o enum no restore.
    final badType = base();
    badType['messages'] = [
      {'id': 'm1', 'tipo': 99, 'position': 0, 'data': '2026-01-01'},
    ];
    expect(
      () => validateBackupManifest(badType, appSchema: 7),
      throwsFormatException,
    );

    // Ids duplicados colidiam na inserção.
    final duplicated = base();
    duplicated['messages'] = [
      {'id': 'm1', 'tipo': 0, 'position': 0, 'data': '2026-01-01'},
      {'id': 'm1', 'tipo': 0, 'position': 1, 'data': '2026-01-01'},
    ];
    expect(
      () => validateBackupManifest(duplicated, appSchema: 7),
      throwsFormatException,
    );
  });

  test('remapeia ids de nota, tags e anotações', () {
    final manifest = {
      'conversation': {'id': 'old-conv'},
      'tags': [
        {'id': 'old-tag'},
      ],
      'messages': [
        {'id': 'old-msg'},
      ],
      'calendarMarks': [
        {'id': 'old-mark'},
      ],
      'markReminders': [
        {'id': 'old-reminder'},
      ],
    };
    var i = 0;
    final mapped = remapBackupIds(manifest, () => 'new-${++i}');
    expect(mapped.conversations['old-conv'], 'new-1');
    expect(mapped.tags['old-tag'], 'new-2');
    expect(mapped.messages['old-msg'], 'new-3');
    expect(mapped.calendarMarks['old-mark'], 'new-4');
    expect(mapped.markReminders['old-reminder'], 'new-5');
  });

  test('decodifica manifest JSON', () {
    final bytes = utf8.encode('{"format":"arquivo-backup"}');
    expect(decodeManifestBytes(bytes)['format'], 'arquivo-backup');
  });
}
