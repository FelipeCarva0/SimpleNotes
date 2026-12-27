import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/backup/zip_note_plan.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/security/app_lock_shield.dart';
import 'package:simple_notes/services/backup_service.dart';
import 'package:simple_notes/storage/media_storage.dart';

/// ZIP sintético montado à mão (entradas armazenadas, sem
/// compressão) para controlar nome bruto, data DOS e atributos
/// Unix (link simbólico) sem depender do codificador do pacote.
class _ZipEntry {
  final String name;
  final List<int> bytes;
  final DateTime date;
  final int externalAttrs;

  _ZipEntry.file(this.name, this.bytes, this.date)
    : externalAttrs = 0x81A4 << 16; // 0100644
  _ZipEntry.dir(this.name, this.date)
    : bytes = const [],
      externalAttrs = 0x41ED << 16; // 0040755
  _ZipEntry.symlink(this.name, String target, this.date)
    : bytes = utf8.encode(target),
      externalAttrs = 0xA1FF << 16; // 0120777
}

int _crc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}

List<int> _buildZip(List<_ZipEntry> entries) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  for (final entry in entries) {
    final nameBytes = utf8.encode(entry.name);
    final crc = _crc32(entry.bytes);
    final dosTime =
        (entry.date.hour << 11) |
        (entry.date.minute << 5) |
        (entry.date.second ~/ 2);
    final dosDate =
        ((entry.date.year - 1980) << 9) |
        (entry.date.month << 5) |
        entry.date.day;
    final localOffset = out.length;

    final local = ByteData(30)
      ..setUint32(0, 0x04034B50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 0x0800, Endian.little) // nomes em UTF-8
      ..setUint16(8, 0, Endian.little) // armazenado
      ..setUint16(10, dosTime, Endian.little)
      ..setUint16(12, dosDate, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, entry.bytes.length, Endian.little)
      ..setUint32(22, entry.bytes.length, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);
    out.add(local.buffer.asUint8List());
    out.add(nameBytes);
    out.add(entry.bytes);

    final header = ByteData(46)
      ..setUint32(0, 0x02014B50, Endian.little)
      ..setUint16(4, (3 << 8) | 20, Endian.little) // Unix
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, 0x0800, Endian.little)
      ..setUint16(10, 0, Endian.little)
      ..setUint16(12, dosTime, Endian.little)
      ..setUint16(14, dosDate, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, entry.bytes.length, Endian.little)
      ..setUint32(24, entry.bytes.length, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint32(38, entry.externalAttrs, Endian.little)
      ..setUint32(42, localOffset, Endian.little);
    central.add(header.buffer.asUint8List());
    central.add(nameBytes);
  }
  final centralBytes = central.toBytes();
  final end = ByteData(22)
    ..setUint32(0, 0x06054B50, Endian.little)
    ..setUint16(8, entries.length, Endian.little)
    ..setUint16(10, entries.length, Endian.little)
    ..setUint32(12, centralBytes.length, Endian.little)
    ..setUint32(16, out.length, Endian.little);
  out.add(centralBytes);
  out.add(end.buffer.asUint8List());
  return out.toBytes();
}

void main() {
  group('plano do ZIP (puro)', () {
    test('sanitiza traversal/absoluto/unidade e detecta inseguro', () {
      expect(sanitizeZipEntrySegments('../fora.txt'), ['fora.txt']);
      expect(sanitizeZipEntrySegments('/abs/caminho.txt'), [
        'abs',
        'caminho.txt',
      ]);
      expect(sanitizeZipEntrySegments(r'C:\pasta\arq.txt'), [
        'pasta',
        'arq.txt',
      ]);
      expect(sanitizeZipEntrySegments('../../'), isEmpty);
      expect(isUnsafeZipEntryName('../fora.txt'), isTrue);
      expect(isUnsafeZipEntryName('/abs.txt'), isTrue);
      expect(isUnsafeZipEntryName(r'pasta\arq.txt'), isTrue);
      expect(isUnsafeZipEntryName('pasta/'), isFalse);
      expect(isUnsafeZipEntryName('pasta/arq.txt'), isFalse);
    });

    test('pastas viram envelopes aninhados na ordem das entradas', () {
      final plan = buildZipNotePlan(const [
        ZipEntryDescriptor(name: 'b.txt', isFile: true, size: 1),
        ZipEntryDescriptor(name: 'pasta/sub/a.txt', isFile: true, size: 2),
        ZipEntryDescriptor(name: 'pasta/c.txt', isFile: true, size: 3),
        ZipEntryDescriptor(name: 'vazia/', isFile: false),
        ZipEntryDescriptor(
          name: 'link.txt',
          isFile: true,
          isSymbolicLink: true,
        ),
        ZipEntryDescriptor(name: 'outra/a.txt', isFile: true, size: 4),
      ]);
      expect(plan.roots.map((n) => n.name), [
        'b.txt',
        'pasta',
        'vazia',
        'outra',
      ]);
      final pasta = plan.roots[1];
      expect(pasta.children.map((n) => n.name), ['sub', 'c.txt']);
      expect(pasta.children.first.children.single.name, 'a.txt');
      // Pasta vazia = envelope vazio; duplicado em outra pasta entra.
      expect(plan.roots[2].children, isEmpty);
      expect(plan.roots[3].children.single.name, 'a.txt');
      expect(plan.fileCount, 4);
      expect(plan.envelopeCount, 4);
      expect(plan.skippedCount, 1);
      expect(plan.fileEntryIndexes, [0, 1, 2, 5]);
    });

    test('recorte por pasta rebaseia e preserva o índice central', () {
      const entries = [
        ZipEntryDescriptor(name: 'raiz.txt', isFile: true, size: 1),
        ZipEntryDescriptor(name: 'fotos/', isFile: false),
        ZipEntryDescriptor(name: 'fotos/gato.jpg', isFile: true, size: 2),
        ZipEntryDescriptor(
          name: 'fotos/sub/cao.jpg',
          isFile: true,
          size: 3,
        ),
        ZipEntryDescriptor(name: 'fotos2/fora.jpg', isFile: true, size: 4),
        ZipEntryDescriptor(
          name: 'fotos/link.jpg',
          isFile: true,
          isSymbolicLink: true,
        ),
      ];
      final cut = zipEntriesUnderFolder(entries, 'fotos/');
      expect(cut.map((e) => e.name), [
        'gato.jpg',
        'sub/cao.jpg',
        'link.jpg',
      ]);
      expect(cut.map((e) => e.sourceIndex), [2, 3, 5]);

      final plan = buildZipNotePlan(cut);
      expect(plan.roots.map((n) => n.name), ['gato.jpg', 'sub']);
      expect(plan.fileEntryIndexes, [2, 3]);
      expect(plan.skippedCount, 1);

      // Raiz = tudo, normalizado como o explorador mostra.
      final root = zipEntriesUnderFolder(const [
        ZipEntryDescriptor(name: '../fora.txt', isFile: true),
        ZipEntryDescriptor(name: 'a/../b.txt', isFile: true),
      ], '');
      expect(root.map((e) => e.name), ['fora.txt', 'b.txt']);

      // Pasta vazia/inexistente recorta nada.
      expect(zipEntriesUnderFolder(entries, 'nada/'), isEmpty);
    });

    test('título vem do nome do ZIP sem extensão', () {
      expect(zipNoteTitle('Meu Pacote.zip', 'Nota do ZIP'), 'Meu Pacote');
      expect(zipNoteTitle('.zip', 'Nota do ZIP'), 'Nota do ZIP');
      expect(zipNoteTitle('sem-extensao', 'Nota do ZIP'), 'sem-extensao');
    });
  });

  group('serviço (ZIP sintético, sem device)', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;
    late BackupService service;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tempDir = await Directory.systemTemp.createTemp('zip_note_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tempDir.path,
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
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    Future<File> writeZip(String name, List<_ZipEntry> entries) async {
      final file = File('${tempDir.path}/$name');
      await file.writeAsBytes(_buildZip(entries), flush: true);
      return file;
    }

    test(
      'ZIP inseguro confirmado cria nota: ordem, envelopes, datas, tipos',
      () async {
        final zip = await writeZip('meu-pacote.zip', [
          _ZipEntry.file('raiz.txt', utf8.encode('oi'), DateTime(2023, 3, 4)),
          _ZipEntry.file('fotos/gato.jpg', [1, 2, 3], DateTime(2022, 1, 2)),
          _ZipEntry.file(
            'fotos/sub/desenho.folha',
            [4, 5],
            DateTime(2021, 6, 7),
          ),
          _ZipEntry.file('docs/gato.jpg', [6], DateTime(2024, 12, 25)),
          _ZipEntry.dir('vazia/', DateTime(2020, 5, 6)),
          _ZipEntry.file('../fora.txt', utf8.encode('x'), DateTime(2019, 8, 9)),
          _ZipEntry.symlink('link.txt', '/etc/passwd', DateTime(2019, 1, 1)),
          _ZipEntry.file('audio.mp3', [7, 8], DateTime(2025, 2, 3)),
        ]);

        ZipImportProblem? asked;
        final result = await service.importZip(
          zip,
          onProgress: (_) {},
          fallbackTitle: 'Nota do ZIP',
          confirmCreateNote: (problem) async {
            asked = problem;
            return true;
          },
        );
        expect(asked, ZipImportProblem.unsafeEntries);
        expect(result.outcome, ZipImportOutcome.createdNote);

        final conversation = await repo.getById(result.conversationId!);
        expect(conversation!.titulo, 'meu-pacote');

        final rows = await repo.getMessageRowsRaw(result.conversationId!);
        expect(rows.length, 10);
        expect(
          rows.any((r) => r.arquivoNomeOriginal == 'link.txt'),
          isFalse,
        );

        List<MessageRow> childrenOf(String? envelopeId) =>
            rows.where((r) => r.envelopeId == envelopeId).toList()
              ..sort((a, b) => a.position.compareTo(b.position));
        String label(MessageRow r) =>
            r.conteudoTexto ?? r.arquivoNomeOriginal ?? '';

        final roots = childrenOf(null);
        expect(roots.map(label), [
          'raiz.txt',
          'fotos',
          'docs',
          'vazia',
          'fora.txt',
          'audio.mp3',
        ]);
        expect(roots.map((r) => r.tipo), [
          MessageType.documento,
          MessageType.envelope,
          MessageType.envelope,
          MessageType.envelope,
          MessageType.documento,
          MessageType.audio,
        ]);
        // Datas preservadas (envelope sem entrada própria usa a
        // mais antiga dos filhos; pasta vazia usa a dela).
        expect(roots[0].data, DateTime(2023, 3, 4));
        expect(roots[1].data, DateTime(2021, 6, 7));
        expect(roots[3].data, DateTime(2020, 5, 6));
        expect(roots[4].data, DateTime(2019, 8, 9));

        final fotos = childrenOf(roots[1].id);
        expect(fotos.map(label), ['gato.jpg', 'sub']);
        expect(fotos.first.tipo, MessageType.imagem);
        expect(fotos.first.data, DateTime(2022, 1, 2));
        final sub = childrenOf(fotos[1].id);
        expect(sub.single.arquivoNomeOriginal, 'desenho.folha');
        expect(sub.single.tipo, MessageType.folha);

        // Nome duplicado em outra pasta também entrou.
        final docs = childrenOf(roots[2].id);
        expect(docs.single.arquivoNomeOriginal, 'gato.jpg');
        expect(docs.single.data, DateTime(2024, 12, 25));

        // Arquivos físicos dentro da biblioteca da nota.
        for (final row in rows.where((r) => r.arquivoPath != null)) {
          expect(
            File('${tempDir.path}/${row.arquivoPath}').existsSync(),
            isTrue,
            reason: row.arquivoPath,
          );
        }
      },
    );

    test('ZIP qualquer cancelado não cria nada', () async {
      final zip = await writeZip('qualquer.zip', [
        _ZipEntry.file('a.txt', utf8.encode('a'), DateTime(2024, 1, 1)),
      ]);
      ZipImportProblem? asked;
      final result = await service.importZip(
        zip,
        onProgress: (_) {},
        fallbackTitle: 'Nota do ZIP',
        confirmCreateNote: (problem) async {
          asked = problem;
          return false;
        },
      );
      expect(asked, ZipImportProblem.notValidBackup);
      expect(result.outcome, ZipImportOutcome.cancelled);
      expect(await db.select(db.conversations).get(), isEmpty);
    });

    test('backup válido restaura sem pergunta', () async {
      final manifest = {
        'format': 'arquivo-backup',
        'formatVersion': 4,
        'appSchema': db.schemaVersion,
        'createdAt': DateTime(2026, 1, 1).toIso8601String(),
        'conversation': {
          'id': 'c1',
          'titulo': 'Original',
          'criadoEm': DateTime(2026, 1, 1).toIso8601String(),
          'atualizadoEm': DateTime(2026, 1, 2).toIso8601String(),
          'protegidoPorSenha': false,
          'senhaHash': null,
          'salt': null,
          'rascunho': '',
          'modoVisualizacao': null,
          'ocultarNomesMidia': null,
        },
        'tags': <dynamic>[],
        'messages': [
          {
            'id': 'm1',
            'conversationId': 'c1',
            'envelopeId': null,
            'tagId': null,
            'position': 1000,
            'tipo': MessageType.imagem.index,
            'conteudoTexto': null,
            'arquivoPath': null,
            'arquivoZipName': 'foto.jpg',
            'arquivoNomeOriginal': 'foto.jpg',
            'arquivoNomeExibicao': 'foto.jpg',
            'arquivoMimeType': 'image/jpeg',
            'arquivoTamanhoBytes': 3,
            'data': DateTime(2026, 1, 2).toIso8601String(),
            'dataEditadaManualmente': false,
          },
        ],
        'calendarMarks': <dynamic>[],
        'markReminders': <dynamic>[],
        'missingFiles': <dynamic>[],
      };
      final zip = await writeZip('backup.zip', [
        _ZipEntry.file(
          'manifest.json',
          utf8.encode(jsonEncode(manifest)),
          DateTime(2026, 1, 2),
        ),
        _ZipEntry.file('media/foto.jpg', [1, 2, 3], DateTime(2026, 1, 2)),
      ]);

      final result = await service.importZip(
        zip,
        onProgress: (_) {},
        fallbackTitle: 'Nota do ZIP',
        confirmCreateNote: (_) async =>
            fail('backup válido não pode pedir confirmação'),
      );
      expect(result.outcome, ZipImportOutcome.restoredBackup);
      final conversation = await repo.getById(result.conversationId!);
      expect(conversation!.titulo, 'Original (restaurada)');
      final rows = await repo.getMessageRowsRaw(result.conversationId!);
      expect(rows.single.arquivoNomeOriginal, 'foto.jpg');
      expect(rows.single.tipo, MessageType.imagem);
    });

    test(
      'backup recompactado (pasta media/, lixo, prefixo ./) restaura '
      'sem pergunta',
      () async {
        Map<String, dynamic> manifest() => {
          'format': 'arquivo-backup',
          'formatVersion': 4,
          'appSchema': db.schemaVersion,
          'createdAt': DateTime(2026, 1, 1).toIso8601String(),
          'conversation': {
            'id': 'c1',
            'titulo': 'Recompactada',
            'criadoEm': DateTime(2026, 1, 1).toIso8601String(),
            'atualizadoEm': DateTime(2026, 1, 2).toIso8601String(),
            'protegidoPorSenha': false,
            'senhaHash': null,
            'salt': null,
            'rascunho': '',
            'modoVisualizacao': null,
            'ocultarNomesMidia': null,
          },
          'tags': <dynamic>[],
          'messages': [
            {
              'id': 'm1',
              'conversationId': 'c1',
              'envelopeId': null,
              'tagId': null,
              'position': 1000,
              'tipo': MessageType.imagem.index,
              'conteudoTexto': null,
              'arquivoPath': null,
              'arquivoZipName': 'foto.jpg',
              'arquivoNomeOriginal': 'foto.jpg',
              'arquivoNomeExibicao': 'foto.jpg',
              'arquivoMimeType': 'image/jpeg',
              'arquivoTamanhoBytes': 3,
              'data': DateTime(2026, 1, 2).toIso8601String(),
              'dataEditadaManualmente': false,
            },
          ],
          'calendarMarks': <dynamic>[],
          'markReminders': <dynamic>[],
          'missingFiles': <dynamic>[],
        };

        // Como um gerenciador de arquivos recompacta: entrada da
        // pasta media/ presente, mais lixo de compactador.
        final rezipped = await writeZip('backup-recompactado.zip', [
          _ZipEntry.file(
            'manifest.json',
            utf8.encode(jsonEncode(manifest())),
            DateTime(2026, 1, 2),
          ),
          _ZipEntry.dir('media/', DateTime(2026, 1, 2)),
          _ZipEntry.file('media/foto.jpg', [1, 2, 3], DateTime(2026, 1, 2)),
          _ZipEntry.file('.DS_Store', [0], DateTime(2026, 1, 2)),
          _ZipEntry.file(
            '__MACOSX/._manifest.json',
            [0],
            DateTime(2026, 1, 2),
          ),
        ]);
        final result = await service.importZip(
          rezipped,
          onProgress: (_) {},
          fallbackTitle: 'Nota do ZIP',
          confirmCreateNote: (_) async =>
              fail('backup legítimo não pode pedir confirmação'),
        );
        expect(result.outcome, ZipImportOutcome.restoredBackup);
        final conversation = await repo.getById(result.conversationId!);
        expect(conversation!.titulo, 'Recompactada (restaurada)');
        final rows = await repo.getMessageRowsRaw(result.conversationId!);
        expect(rows.single.arquivoNomeOriginal, 'foto.jpg');
        expect(
          File('${tempDir.path}/${rows.single.arquivoPath}').existsSync(),
          isTrue,
        );

        // Prefixo ./ em todas as entradas, como alguns
        // compactadores fazem.
        final dotted = await writeZip('backup-ponto.zip', [
          _ZipEntry.file(
            './manifest.json',
            utf8.encode(jsonEncode(manifest())),
            DateTime(2026, 1, 2),
          ),
          _ZipEntry.dir('./media/', DateTime(2026, 1, 2)),
          _ZipEntry.file(
            './media/foto.jpg',
            [1, 2, 3],
            DateTime(2026, 1, 2),
          ),
        ]);
        final dottedResult = await service.importZip(
          dotted,
          onProgress: (_) {},
          fallbackTitle: 'Nota do ZIP',
          confirmCreateNote: (_) async =>
              fail('backup legítimo não pode pedir confirmação'),
        );
        expect(dottedResult.outcome, ZipImportOutcome.restoredBackup);
      },
    );

    test(
      'extrair pasta na nota: mesmo nível do ZIP, ordem e datas',
      () async {
        final zip = await writeZip('pacote.zip', [
          _ZipEntry.file('raiz.txt', utf8.encode('r'), DateTime(2024, 1, 1)),
          _ZipEntry.file('fotos/gato.jpg', [1, 2], DateTime(2022, 1, 2)),
          _ZipEntry.dir('fotos/vazia/', DateTime(2020, 5, 6)),
          _ZipEntry.file('fotos/sub/cao.jpg', [3], DateTime(2021, 6, 7)),
          _ZipEntry.symlink('fotos/link.jpg', '/etc/passwd', DateTime(2019)),
          _ZipEntry.file('docs/a.txt', utf8.encode('a'), DateTime(2024, 2, 2)),
        ]);
        final conversation = await repo.create(titulo: 'Destino');
        final envelopeId = (await repo.appendMessages(conversation.id, [
          const NewMessage.envelope('Envelope do ZIP'),
        ])).single;

        ZipExtractSummary? asked;
        final result = await service.extractZipIntoNote(
          zip,
          conversationId: conversation.id,
          envelopeId: envelopeId,
          folder: 'fotos/',
          onProgress: (_) {},
          confirm: (summary) async {
            asked = summary;
            return true;
          },
        );
        expect(asked!.fileCount, 2);
        expect(asked!.envelopeCount, 2); // vazia + sub
        expect(asked!.skippedCount, 1);
        expect(result, isNotNull);

        final rows = await repo.getMessageRowsRaw(conversation.id);
        // Só o conteúdo de fotos/ entrou (raiz/docs fora), sob o
        // envelope onde o ZIP estava, na ordem das entradas.
        final extracted =
            rows.where((r) => r.envelopeId == envelopeId).toList()
              ..sort((a, b) => a.position.compareTo(b.position));
        String label(MessageRow r) =>
            r.conteudoTexto ?? r.arquivoNomeOriginal ?? '';
        expect(extracted.map(label), ['gato.jpg', 'vazia', 'sub']);
        expect(result!.firstAnnotationId, extracted.first.id);
        expect(extracted.first.data, DateTime(2022, 1, 2));
        expect(extracted[1].tipo, MessageType.envelope);
        expect(extracted[1].data, DateTime(2020, 5, 6));
        final sub = rows.where((r) => r.envelopeId == extracted[2].id);
        expect(sub.single.arquivoNomeOriginal, 'cao.jpg');
        expect(sub.single.data, DateTime(2021, 6, 7));
        expect(
          rows.any((r) => r.arquivoNomeOriginal == 'raiz.txt'),
          isFalse,
        );
        for (final row in rows.where((r) => r.arquivoPath != null)) {
          expect(
            File('${tempDir.path}/${row.arquivoPath}').existsSync(),
            isTrue,
            reason: row.arquivoPath,
          );
        }
      },
    );

    test('extrair recusado ou pasta vazia não adiciona nada', () async {
      final zip = await writeZip('pacote2.zip', [
        _ZipEntry.file('a.txt', utf8.encode('a'), DateTime(2024, 1, 1)),
        _ZipEntry.dir('vazia/', DateTime(2024, 1, 1)),
      ]);
      final conversation = await repo.create(titulo: 'Destino');

      final refused = await service.extractZipIntoNote(
        zip,
        conversationId: conversation.id,
        onProgress: (_) {},
        confirm: (_) async => false,
      );
      expect(refused, isNull);
      expect(await repo.getMessageRowsRaw(conversation.id), isEmpty);

      await expectLater(
        service.extractZipIntoNote(
          zip,
          conversationId: conversation.id,
          folder: 'vazia/',
          onProgress: (_) {},
          confirm: (_) async => fail('pasta vazia não pede confirmação'),
        ),
        throwsA(isA<FormatException>()),
      );
      expect(await repo.getMessageRowsRaw(conversation.id), isEmpty);
    });

    test('cancelar na gravação faz rollback do que já entrou', () async {
      final zip = await writeZip('pacote3.zip', [
        _ZipEntry.file(
          'pasta/dentro.txt',
          utf8.encode('x'),
          DateTime(2024, 1, 1),
        ),
      ]);
      final conversation = await repo.create(titulo: 'Destino');
      var cancelled = false;

      // A raiz (envelope pasta) entra e o progresso dela liga o
      // cancelamento; o filho não entra e a raiz sai no rollback.
      await expectLater(
        service.extractZipIntoNote(
          zip,
          conversationId: conversation.id,
          onProgress: (progress) {
            if (progress.message == 'Extraindo na nota...') {
              cancelled = true;
            }
          },
          confirm: (_) async => true,
          isCancelled: () => cancelled,
        ),
        throwsA(isA<BackupCancelled>()),
      );
      expect(await repo.getMessageRowsRaw(conversation.id), isEmpty);
    });

    test('criar nota de ZIP vazio é erro e não cria nota', () async {
      final zip = await writeZip('vazio.zip', const []);
      await expectLater(
        service.createNoteFromZip(
          zip,
          onProgress: (_) {},
          fallbackTitle: 'Nota do ZIP',
        ),
        throwsA(isA<FormatException>()),
      );
      expect(await db.select(db.conversations).get(), isEmpty);
    });
  });
}
