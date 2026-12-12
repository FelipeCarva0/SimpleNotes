import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/folha/folha_document.dart';
import 'package:simple_notes/folha/folha_draft_store.dart';
import 'package:simple_notes/folha/folha_thumbnail.dart';
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/screens/folha_editor_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/widgets/message_bubble.dart';
import 'package:simple_notes/widgets/message_content_view.dart';
import 'package:simple_notes/widgets/notebook_entry.dart';

FolhaDocument _sampleDoc() => FolhaDocument(
  strokes: [
    FolhaStroke(
      points: [ui.Offset(0, 0), ui.Offset(10, 10)],
      color: 0xFF1565C0,
      width: 4,
    ),
  ],
  texts: [
    FolhaTextBox(
      position: ui.Offset(20, 20),
      text: 'Olá',
      fontSize: 24,
      color: 0xFFD32F2F,
    ),
  ],
);

Future<ui.Image> _decodePng(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  return frame.image;
}


/// Bomba um número fixo de quadros em vez de `pumpAndSettle`: nestes
/// testes a folha depende de trabalho async real (renderização da
/// miniatura com `toImage`, decodificação de `Image.file`, leitura do
/// rascunho no disco), que nem sempre assenta no relógio fake do
/// `flutter_test` — o spinner (`CircularProgressIndicator`) fica
/// girando e o `pumpAndSettle` trava até o timeout. Bombear quadros
/// com avanço de tempo deixa os futures completarem.
Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

const _pathProviderChannel = MethodChannel(
  'plugins.flutter.io/path_provider',
);

void main() {
  group('folha: miniatura (Sprint 25)', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint25_thumb');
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

    Future<Message> createFolha(
      String conversationId, {
      FolhaDocument? doc,
      String name = 'Folha 20261211-075938.folha',
    }) async {
      final source = File('${tempDir.path}/rascunho.folha');
      await source.writeAsBytes(encodeFolhaFile(doc ?? _sampleDoc()));
      final ids = await repo.appendMessages(conversationId, [
        NewMessage.arquivo(
          tipo: MessageType.folha,
          arquivo: source,
          nomeOriginal: name,
          mimeTypeOverride: folhaMimeType,
        ),
      ]);
      return (await repo.getMessagesByIds(ids)).single;
    }

    test('ensureFolhaThumbnail gera PNG válido e reutiliza o arquivo',
        () async {
      final conversation = await repo.create(titulo: 'Teste');
      final message = await createFolha(conversation.id);

      final thumb = await ensureFolhaThumbnail(storage, message);
      expect(thumb, isNotNull);
      expect(await thumb!.exists(), isTrue);
      final bytes = await thumb.readAsBytes();
      // Assinatura PNG.
      expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      final image = await _decodePng(bytes);
      expect(image.width, greaterThan(0));
      expect(image.height, greaterThan(0));
      image.dispose();

      // Segunda chamada devolve o mesmo arquivo (não regenera).
      final again = await ensureFolhaThumbnail(storage, message);
      expect(again?.path, thumb.path);
    });

    test('miniatura tem fundo branco de papel', () async {
      final png = await renderFolhaThumbnailPng(_sampleDoc());
      expect(png, isNotNull);
      final image = await _decodePng(png!);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      // `ByteData.buffer` pode ser maior que a vista: usa o
      // deslocamento e o tamanho da vista, senão os primeiros
      // bytes não são o pixel (0,0).
      final bytes = data!.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      // Os quatro cantos são borda branca do papel, longe de
      // qualquer traço ou texto do documento de exemplo.
      final w = image.width;
      final h = image.height;
      final corners = <int>[
        0,
        (w - 1) * 4,
        (h - 1) * w * 4,
        ((h - 1) * w + (w - 1)) * 4,
      ];
      for (final offset in corners) {
        expect(bytes.sublist(offset, offset + 3), [255, 255, 255]);
      }
      image.dispose();
    });

    test('ensureFolhaThumbnail devolve null sem arquivo', () async {
      final message = Message(
        id: 'f1',
        conversationId: 'c1',
        position: 1000,
        tipo: MessageType.folha,
        arquivoPath: 'media/c1/inexistente.folha',
        arquivoNomeExibicao: 'Folha.folha',
        data: DateTime(2026, 12, 11),
      );
      expect(await ensureFolhaThumbnail(storage, message), isNull);
    });

    test('ensureFolhaThumbnail devolve null para folha vazia', () async {
      final conversation = await repo.create(titulo: 'Teste');
      final message = await createFolha(
        conversation.id,
        doc: const FolhaDocument(),
      );
      expect(await ensureFolhaThumbnail(storage, message), isNull);
    });
  });

  group('folha: exportação PNG (Sprint 25)', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint25_export');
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

    Future<Message> createFolha(
      String conversationId, {
      FolhaDocument? doc,
      String name = 'Folha 20261211-075938.folha',
    }) async {
      final source = File('${tempDir.path}/rascunho.folha');
      await source.writeAsBytes(encodeFolhaFile(doc ?? _sampleDoc()));
      final ids = await repo.appendMessages(conversationId, [
        NewMessage.arquivo(
          tipo: MessageType.folha,
          arquivo: source,
          nomeOriginal: name,
          mimeTypeOverride: folhaMimeType,
        ),
      ]);
      return (await repo.getMessagesByIds(ids)).single;
    }

    test('renderFolhaExportPng respeita o teto de 2048 px', () async {
      final conversation = await repo.create(titulo: 'Teste');
      // Conteúdo largo (4000 px): o lado maior do PNG tem que ser 2048.
      final wide = FolhaDocument(
        strokes: [
          FolhaStroke(
            points: [ui.Offset(0, 0), ui.Offset(4000, 100)],
            color: 0xFF000000,
            width: 4,
          ),
        ],
      );
      final message = await createFolha(conversation.id, doc: wide);

      final png = await renderFolhaExportPng(storage, message);
      expect(png, isNotNull);
      final image = await _decodePng(png!);
      expect(image.width, folhaExportMaxDimension);
      expect(image.height, lessThanOrEqualTo(folhaExportMaxDimension));
      image.dispose();
    });

    test('folhaExportFileName troca a extensão por .png', () {
      final message = Message(
        id: 'f1',
        conversationId: 'c1',
        position: 1000,
        tipo: MessageType.folha,
        arquivoPath: 'media/c1/f.folha',
        arquivoNomeExibicao: 'Folha 20261211-075938.folha',
        data: DateTime(2026, 12, 11),
      );
      expect(
        folhaExportFileName(message),
        'Folha 20261211-075938.png',
      );

      final semNome = Message(
        id: 'f2',
        conversationId: 'c1',
        position: 2000,
        tipo: MessageType.folha,
        arquivoPath: 'media/c1/f.folha',
        data: DateTime(2026, 12, 11),
      );
      expect(folhaExportFileName(semNome), 'Folha.png');
    });

    test('renderFolhaExportPng devolve null sem arquivo', () async {
      final message = Message(
        id: 'f1',
        conversationId: 'c1',
        position: 1000,
        tipo: MessageType.folha,
        arquivoPath: 'media/c1/inexistente.folha',
        arquivoNomeExibicao: 'Folha.folha',
        data: DateTime(2026, 12, 11),
      );
      expect(await renderFolhaExportPng(storage, message), isNull);
    });
  });

  group('folha: encaminhar, duplicar e copiar (Sprint 25)', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint25_forward');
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

    Future<Message> createFolha(
      String conversationId, {
      FolhaDocument? doc,
      String name = 'Folha 20261211-075938.folha',
    }) async {
      final source = File(
        '${tempDir.path}/rascunho_${DateTime.now().microsecondsSinceEpoch}.folha',
      );
      await source.writeAsBytes(encodeFolhaFile(doc ?? _sampleDoc()));
      final ids = await repo.appendMessages(conversationId, [
        NewMessage.arquivo(
          tipo: MessageType.folha,
          arquivo: source,
          nomeOriginal: name,
          mimeTypeOverride: folhaMimeType,
        ),
      ]);
      return (await repo.getMessagesByIds(ids)).single;
    }

    test('encaminhar copia o arquivo e é independente da origem', () async {
      final origem = await repo.create(titulo: 'Origem');
      final destino = await repo.create(titulo: 'Destino');
      final folha = await createFolha(origem.id);

      final result = await repo.forwardMessages(
        destinationConversationId: destino.id,
        messageIds: [folha.id],
        keepOriginalDate: true,
      );
      expect(result.forwardedCount, 1);
      expect(result.skippedCount, 0);

      final copiada = (await repo.getMessagesByIds(result.createdIds)).single;
      expect(copiada.id, isNot(folha.id));
      expect(copiada.tipo, MessageType.folha);
      expect(copiada.arquivoPath, isNot(folha.arquivoPath));
      expect(copiada.arquivoMimeType, folhaMimeType);
      expect(
        copiada.arquivoNomeExibicao,
        folha.arquivoNomeExibicao,
      );
      expect(copiada.data, folha.data);

      // O conteúdo decodificado é idêntico...
      final bytes = await (await storage.resolve(
        copiada.arquivoPath!,
      )).readAsBytes();
      final doc = decodeFolhaFile(bytes);
      expect(doc.strokes.length, 1);
      expect(doc.texts.single.text, 'Olá');

      // ...e excluir a origem não afeta o destino (invariante 15/28).
      await repo.deleteMessagesMany([folha.id]);
      final destinoFile = await storage.resolve(copiada.arquivoPath!);
      expect(await destinoFile.exists(), isTrue);
      final aindaLa = decodeFolhaFile(await destinoFile.readAsBytes());
      expect(aindaLa.strokes.length, 1);
      expect(aindaLa.texts.single.text, 'Olá');
    });

    test('duplicar na mesma conversa cria cópia física independente',
        () async {
      final conversation = await repo.create(titulo: 'Teste');
      final folha = await createFolha(conversation.id);

      final result = await repo.forwardMessages(
        destinationConversationId: conversation.id,
        messageIds: [folha.id],
        keepOriginalDate: true,
        carryTag: true,
      );
      expect(result.forwardedCount, 1);

      final duplicada = (await repo.getMessagesByIds(result.createdIds))
          .single;
      expect(duplicada.id, isNot(folha.id));
      expect(duplicada.arquivoPath, isNot(folha.arquivoPath));
      expect(duplicada.data, folha.data);

      await repo.deleteMessagesMany([folha.id]);
      final file = await storage.resolve(duplicada.arquivoPath!);
      expect(await file.exists(), isTrue);
      expect(decodeFolhaFile(await file.readAsBytes()).strokes.length, 1);
    });

    test('copiar para envelope via forwardMessages cria cópia dentro dele',
        () async {
      final conversation = await repo.create(titulo: 'Teste');
      final envelopeId = (await repo.appendMessages(conversation.id, [
        const NewMessage.envelope('Pasta'),
      ])).single;
      final folha = await createFolha(conversation.id);

      final result = await repo.forwardMessages(
        destinationConversationId: conversation.id,
        messageIds: [folha.id],
        keepOriginalDate: true,
        destinationEnvelopeId: envelopeId,
      );
      expect(result.forwardedCount, 1);
      final copia = (await repo.getMessagesByIds(result.createdIds)).single;
      expect(copia.envelopeId, envelopeId);
      expect(copia.arquivoPath, isNot(folha.arquivoPath));
    });

    test('encaminhar pula arquivo ausente e conta como ignorado', () async {
      final origem = await repo.create(titulo: 'Origem');
      final destino = await repo.create(titulo: 'Destino');
      final folha = await createFolha(origem.id);
      // Apaga só o arquivo físico (o registro continua).
      await storage.delete(folha.arquivoPath!);

      final result = await repo.forwardMessages(
        destinationConversationId: destino.id,
        messageIds: [folha.id],
      );
      expect(result.forwardedCount, 0);
      expect(result.skippedCount, 1);
      expect(await repo.countMessages(destino.id), 0);
    });
  });

  group('folha: excluir remove arquivo e miniatura (Sprint 25)', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint25_delete');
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

    Future<Message> createFolha(String conversationId) async {
      final source = File('${tempDir.path}/rascunho.folha');
      await source.writeAsBytes(encodeFolhaFile(_sampleDoc()));
      final ids = await repo.appendMessages(conversationId, [
        NewMessage.arquivo(
          tipo: MessageType.folha,
          arquivo: source,
          nomeOriginal: 'Folha.folha',
          mimeTypeOverride: folhaMimeType,
        ),
      ]);
      return (await repo.getMessagesByIds(ids)).single;
    }

    test('deleteMessagesMany apaga o .folha e a miniatura', () async {
      final conversation = await repo.create(titulo: 'Teste');
      final folha = await createFolha(conversation.id);
      final thumb = await ensureFolhaThumbnail(storage, folha);
      expect(thumb, isNotNull);
      expect(await thumb!.exists(), isTrue);
      final file = await storage.resolve(folha.arquivoPath!);
      expect(await file.exists(), isTrue);

      await repo.deleteMessagesMany([folha.id]);

      expect(await file.exists(), isFalse);
      expect(await thumb.exists(), isFalse);
      expect(await repo.getMessagesByIds([folha.id]), isEmpty);
    });

    test('deleteMessage (unitário) também apaga arquivo e miniatura',
        () async {
      final conversation = await repo.create(titulo: 'Teste');
      final folha = await createFolha(conversation.id);
      final thumb = await ensureFolhaThumbnail(storage, folha);
      expect(thumb, isNotNull);

      await repo.deleteMessage(folha.id);

      final file = await storage.resolve(folha.arquivoPath!);
      expect(await file.exists(), isFalse);
      expect(await thumb!.exists(), isFalse);
    });
  });

  group('folha: envelopes e mover (Sprint 25)', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint25_move');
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

    Future<Message> createFolha(String conversationId) async {
      final source = File('${tempDir.path}/rascunho.folha');
      await source.writeAsBytes(encodeFolhaFile(_sampleDoc()));
      final ids = await repo.appendMessages(conversationId, [
        NewMessage.arquivo(
          tipo: MessageType.folha,
          arquivo: source,
          nomeOriginal: 'Folha.folha',
          mimeTypeOverride: folhaMimeType,
        ),
      ]);
      return (await repo.getMessagesByIds(ids)).single;
    }

    test('mover folha para envelope e de volta, sem mudar metadados',
        () async {
      final conversation = await repo.create(titulo: 'Teste');
      final envelopeId = (await repo.appendMessages(conversation.id, [
        const NewMessage.envelope('Pasta'),
      ])).single;
      final folha = await createFolha(conversation.id);

      await repo.moveToEnvelope([folha.id], envelopeId);
      var depois = (await repo.getMessagesByIds([folha.id])).single;
      expect(depois.envelopeId, envelopeId);
      expect(depois.data, folha.data);
      expect(depois.position, folha.position);
      expect(depois.arquivoPath, folha.arquivoPath);

      await repo.moveToEnvelope([folha.id], null);
      depois = (await repo.getMessagesByIds([folha.id])).single;
      expect(depois.envelopeId, isNull);
    });

    test('excluir envelope exclui a folha dentro dele e seus arquivos',
        () async {
      final conversation = await repo.create(titulo: 'Teste');
      final envelopeId = (await repo.appendMessages(conversation.id, [
        const NewMessage.envelope('Pasta'),
      ])).single;
      final folha = await createFolha(conversation.id);
      await repo.moveToEnvelope([folha.id], envelopeId);
      final thumb = await ensureFolhaThumbnail(storage, folha);
      expect(thumb, isNotNull);

      await repo.deleteMessagesMany([envelopeId]);

      expect(await repo.getMessagesByIds([folha.id]), isEmpty);
      final file = await storage.resolve(folha.arquivoPath!);
      expect(await file.exists(), isFalse);
      expect(await thumb!.exists(), isFalse);
    });
  });

  group('folha: backup e restauração (Sprint 25)', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint25_backup');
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

    test('restauração recria a folha válida (arquivo e manifesto)',
        () async {
      final bytes = encodeFolhaFile(_sampleDoc());
      final extracted = File('${tempDir.path}/Folha.folha');
      await extracted.writeAsBytes(bytes);

      final restoredId = await repo.restoreBackup(
        conversation: {
          'id': 'old-conversation',
          'titulo': 'Backup',
          'criadoEm': DateTime(2026, 1, 1).toIso8601String(),
          'atualizadoEm': DateTime(2026, 1, 2).toIso8601String(),
          'protegidoPorSenha': false,
          'senhaHash': null,
          'salt': null,
          'rascunho': '',
        },
        tags: const [],
        messages: [
          {
            'id': 'old-message',
            'envelopeId': null,
            'tagId': null,
            'position': 1000,
            'tipo': MessageType.folha.index,
            'conteudoTexto': null,
            'arquivoZipName': 'Folha.folha',
            'arquivoNomeOriginal': 'Folha 20261211-075938.folha',
            'arquivoNomeExibicao': 'Folha 20261211-075938.folha',
            'arquivoMimeType': folhaMimeType,
            'arquivoTamanhoBytes': bytes.length,
            'data': DateTime(2026, 1, 2).toIso8601String(),
            'dataEditadaManualmente': false,
          },
        ],
        missingFiles: const [],
        conversationIds: const {'old-conversation': 'new-conversation'},
        tagIds: const {},
        messageIds: const {'old-message': 'new-message'},
        extractedMedia: {'Folha.folha': extracted},
        onProgress: null,
      );

      final restored = await repo.getById(restoredId);
      expect(restored, isNotNull);
      final messages = await repo.getMessagesByIds(['new-message']);
      expect(messages.length, 1);
      final folha = messages.single;
      expect(folha.tipo, MessageType.folha);
      expect(folha.arquivoMimeType, folhaMimeType);

      // O .folha restaurado é válido e tem o mesmo conteúdo.
      final file = await storage.resolve(folha.arquivoPath!);
      expect(await file.exists(), isTrue);
      final doc = decodeFolhaFile(await file.readAsBytes());
      expect(doc.strokes.length, 1);
      expect(doc.texts.single.text, 'Olá');

      // A miniatura é regenerada sob demanda na exibição.
      final thumb = await ensureFolhaThumbnail(storage, folha);
      expect(thumb, isNotNull);
      expect(await thumb!.exists(), isTrue);
    });
  });

  group('folha: widgets (Sprint 25)', () {
    late Directory tempDir;
    late MediaStorage storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('sprint25_widgets');
      storage = MediaStorage.withBaseDir(() async => tempDir);
      final file = File('${tempDir.path}/media/c1/folha.folha');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(encodeFolhaFile(_sampleDoc()));
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    final message = Message(
      id: 'f1',
      conversationId: 'c1',
      position: 1000,
      tipo: MessageType.folha,
      arquivoPath: 'media/c1/folha.folha',
      arquivoNomeExibicao: 'Folha 20261211.folha',
      arquivoTamanhoBytes: 2048,
      data: DateTime(2026, 12, 11),
    );

    testWidgets('balão mostra a miniatura, o nome e o tamanho', (
      tester,
    ) async {
      await ensureFolhaThumbnail(storage, message);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(body: MessageBubble(message: message)),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.byType(Image), findsOneWidget);
      expect(find.byType(FolhaPaperFrame), findsOneWidget);
      expect(find.text('Folha'), findsOneWidget);
      // Legenda igual à de foto e vídeo: só o nome, sem tamanho.
      expect(find.text('Folha 20261211.folha'), findsOneWidget);
      expect(find.textContaining('2.0 KB'), findsNothing);
    });

    testWidgets('balão esconde o nome quando ocultar nomes está ativo', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(
              body: MessageBubble(message: message, hideMediaName: true),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.byType(Image), findsOneWidget);
      expect(find.text('Folha 20261211.folha'), findsNothing);
      // O selo "Folha" da moldura de papel continua: ele marca o
      // tipo, não é o nome do arquivo.
      expect(find.text('Folha'), findsOneWidget);
    });

    testWidgets('caderno (miniatura desligada) mostra linha pequena', (
      tester,
    ) async {
      await ensureFolhaThumbnail(storage, message);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(
              // Desligado: miniatura pequena de 36×36. Ligado, a
              // folha aparece grande, como no balão (ver
              // media_thumbnail_test).
              body: NotebookEntry(message: message, mediaThumbnail: false),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.byType(Image), findsOneWidget);
      // Miniatura em formato de papel, sem o selo grande do balão.
      expect(find.byType(FolhaPaperFrame), findsOneWidget);
      expect(find.text('Folha'), findsNothing);
      expect(find.textContaining('Folha 20261211.folha'), findsOneWidget);
    });

    testWidgets('caderno com ocultar nomes mostra só a folha, sem legenda', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(
              body: NotebookEntry(message: message, hideMediaName: true),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.byType(Image), findsOneWidget);
      // Ocultar no Caderno esconde a identificação inteira: sem
      // nome, sem legenda e sem tamanho. O selo "Folha" da moldura
      // grande continua (marca o tipo, não o arquivo).
      expect(find.textContaining('Folha 20261211.folha'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);
      expect(find.text('Folha'), findsOneWidget);
    });

    testWidgets('pop-up mostra miniatura e "Abrir no editor"', (
      tester,
    ) async {
      await ensureFolhaThumbnail(storage, message);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(body: MessageContentView(message: message)),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(find.byType(Image), findsOneWidget);
      expect(find.byType(FolhaPaperFrame), findsOneWidget);
      expect(find.text('Folha'), findsOneWidget);
      expect(find.text('Abrir no editor'), findsOneWidget);
      expect(find.textContaining('Folha 20261211.folha'), findsOneWidget);
    });

    testWidgets('pop-up da folha dentro de AlertDialog não estoura', (
      tester,
    ) async {
      // O pop-up do calendário é um AlertDialog, que mede o conteúdo
      // pela largura intrínseca: com a miniatura em largura infinita,
      // marcar uma folha no calendário estourava 'width.isFinite'; a
      // tentativa seguinte (LayoutBuilder) também quebrou — ele não
      // devolve dimensões intrínsecas e o diálogo falhava sem mostrar
      // a folha. Por isso o teste também drena as exceções de layout.
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => AlertDialog(
                      content: MessageContentView(message: message),
                    ),
                  ),
                  child: const Text('abrir'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();

      final layoutErrors = <Object?>[];
      Object? layoutError;
      while ((layoutError = tester.takeException()) != null) {
        layoutErrors.add(layoutError);
      }
      expect(
        layoutErrors,
        isEmpty,
        reason: 'exceções de layout no pop-up: $layoutErrors',
      );
      expect(find.byType(FolhaPaperFrame), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('Abrir no editor'), findsOneWidget);
    });

    testWidgets('miniatura recarrega quando o tamanho da mensagem muda', (
      tester,
    ) async {
      // Editar e salvar a folha reescreve o mesmo arquivo e só muda o
      // tamanho: antes, a miniatura não era refeita e a capa ficava
      // com o desenho antigo.
      Future<void> pump(Message msg) async {
        await ensureFolhaThumbnail(storage, msg);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [mediaStorageProvider.overrideWithValue(storage)],
            child: MaterialApp(
              home: Scaffold(body: MessageBubble(message: msg)),
            ),
          ),
        );
        await _pumpFrames(tester);
      }

      await pump(message);
      expect(find.byType(Image), findsOneWidget);
      final edited = Message(
        id: message.id,
        conversationId: message.conversationId,
        position: message.position,
        tipo: MessageType.folha,
        arquivoPath: message.arquivoPath,
        arquivoNomeExibicao: message.arquivoNomeExibicao,
        arquivoTamanhoBytes: 4096,
        data: message.data,
      );
      await pump(edited);
      expect(find.byType(Image), findsOneWidget);
      expect(find.textContaining('4.0 KB'), findsOneWidget);
    });

    test('evictFolhaThumbnail não falha com e sem miniatura', () async {
      await evictFolhaThumbnail(storage, message);
      final thumb = await ensureFolhaThumbnail(storage, message);
      expect(thumb, isNotNull);
      await evictFolhaThumbnail(storage, message);
    });
  });

  group('folha: conversa protegida (Sprint 25)', () {
    test(
      'rascunho fica só em memória quando persistToDisk é false '
      '(invariante 67)',
      () async {
      FolhaDraftStore.clearMemory();
      const key = 'sprint25-protected-draft';
      const manifest =
          '{"version":1,"strokes":[],"texts":[],"images":[]}';
      await FolhaDraftStore.save(
        key,
        manifest,
        persistToDisk: false,
      );

      // A leitura em memória funciona (o editor recupera o rascunho
      // se fechar sem salvar)...
      final draft = await FolhaDraftStore.readWithImages(
        key,
        allowDisk: false,
      );
      expect(draft?.manifest, manifest);

      // ...e some com a morte do processo (aqui, com a limpeza da
      // memória): sem disco, não há o que recuperar.
      FolhaDraftStore.clearMemory();
      expect(
        await FolhaDraftStore.readWithImages(key, allowDisk: false),
        isNull,
      );
    });

    testWidgets('bloqueio em segundo plano fecha o editor', (tester) async {
      final tempDir = await Directory.systemTemp.createTemp(
        'sprint25_lock',
      );
    // O editor lê o rascunho em disco (`FolhaDraftStore`), que usa
    // `path_provider`: sem mock, o canal sem implementação pode nunca
    // responder no ambiente de teste e o `_load` do editor nunca
    // termina (spinner para sempre, `pumpAndSettle` trava).
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      _pathProviderChannel,
      (MethodCall call) async {
        switch (call.method) {
          case 'getApplicationSupportDirectory':
          case 'getApplicationDocumentsDirectory':
          case 'getTemporaryDirectory':
            return tempDir.path;
          default:
            return null;
        }
      },
    );

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final storage = MediaStorage.withBaseDir(() async => tempDir);
      final repo = ConversationRepository(db, storage);
      addTearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pathProviderChannel, null);
        await db.close();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final conversation = await repo.create(titulo: 'Segredo');
      await repo.protectConversation(conversation.id, 'senha123');
      final source = File('${tempDir.path}/rascunho.folha');
      await source.writeAsBytes(encodeFolhaFile(_sampleDoc()));
      final ids = await repo.appendMessages(conversation.id, [
        NewMessage.arquivo(
          tipo: MessageType.folha,
          arquivo: source,
          nomeOriginal: 'Folha secreta.folha',
          mimeTypeOverride: folhaMimeType,
        ),
      ]);
      final folha = (await repo.getMessagesByIds(ids)).single;
      expect(repo.isUnlocked(conversation.id), isTrue);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            mediaStorageProvider.overrideWithValue(storage),
            conversationRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: _OpenFolhaHarness(message: folha),
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.text('abrir folha'));
      await _pumpFrames(tester);
      expect(find.byType(FolhaEditorScreen), findsOneWidget);

      // O app vai para segundo plano e a conversa bloqueia; ao voltar,
      // o editor fecha até a Home (o rascunho em memória já foi
      // guardado no `paused`).
      repo.lockConversation(conversation.id);
      tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      await _pumpFrames(tester);

      expect(find.byType(FolhaEditorScreen), findsNothing);
      expect(find.text('abrir folha'), findsOneWidget);
    });
  });
}

/// Tela de teste: um botão que abre o editor da folha.
class _OpenFolhaHarness extends StatelessWidget {
  final Message message;
  const _OpenFolhaHarness({required this.message});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => openFolhaEditor(context, message: message),
          child: const Text('abrir folha'),
        ),
      ),
    );
  }
}
