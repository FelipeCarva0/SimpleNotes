import 'dart:convert';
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
import 'package:simple_notes/folha/folha_thumbnail.dart';
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/screens/folha_editor_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';

/// Ajustes do editor de Folha (2026-12-12): sem aviso em nota
/// protegida, cor de fundo do papel, espessura analógica, OK na
/// seleção e miniatura corrompida regenerada.
///
/// Sem `pumpAndSettle` (mesmo motivo dos testes das Sprints 23–25:
/// trabalho async real + spinner), só bombeamento limitado.
Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

const _pathProviderChannel = MethodChannel(
  'plugins.flutter.io/path_provider',
);

FolhaDocument _doc({int backgroundColor = 0xFFFFFFFF}) => FolhaDocument(
  backgroundColor: backgroundColor,
  strokes: [
    FolhaStroke(
      points: [ui.Offset(0, 0), ui.Offset(40, 40)],
      color: 0xFF000000,
      width: 4,
    ),
  ],
);

void main() {
  group('folha: cor de fundo do papel', () {
    test('round-trip preserva a cor de fundo', () {
      final doc = _doc(backgroundColor: 0xFFF8E1B0);
      final restored = decodeFolhaFile(encodeFolhaFile(doc));
      expect(restored.backgroundColor, 0xFFF8E1B0);
      expect(restored.strokes, hasLength(1));
    });

    test('folha antiga sem o campo abre com fundo branco', () {
      final manifest = jsonEncode({
        'version': 1,
        'strokes': [
          {
            'color': 0xFF000000,
            'width': 4,
            'points': [
              [0, 0],
              [10, 10],
            ],
          },
        ],
        'texts': [],
        'images': [],
      });
      final doc = FolhaDocument.fromManifestString(manifest);
      expect(doc.backgroundColor, FolhaDocument.defaultBackgroundColor);
    });

    test('campo malformado vira branco sem perder o conteúdo', () {
      final manifest = jsonEncode({
        'version': 1,
        'backgroundColor': 'azul',
        'strokes': [
          {
            'color': 0xFF000000,
            'width': 4,
            'points': [
              [0, 0],
              [10, 10],
            ],
          },
        ],
        'texts': [],
        'images': [],
      });
      final doc = FolhaDocument.fromManifestString(manifest);
      expect(doc.backgroundColor, FolhaDocument.defaultBackgroundColor);
      expect(doc.strokes, hasLength(1));
    });

    test('fundo branco não grava o campo (formato antigo intacto)', () {
      expect(_doc().toManifestJson().containsKey('backgroundColor'), isFalse);
      expect(
        _doc(backgroundColor: 0xFF112233)
            .toManifestJson()
            .containsKey('backgroundColor'),
        isTrue,
      );
    });

    test('miniatura PNG sai com a cor de fundo escolhida', () async {
      final png = await renderFolhaThumbnailPng(
        _doc(backgroundColor: 0xFF204060),
      );
      expect(png, isNotNull);
      final codec = await ui.instantiateImageCodec(png!);
      final image = (await codec.getNextFrame()).image;
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      // Canto superior esquerdo é só fundo (o traço está no meio).
      expect(data!.getUint8(0), 0x20);
      expect(data.getUint8(1), 0x40);
      expect(data.getUint8(2), 0x60);
      image.dispose();
    });
  });

  group('folha: miniatura que não aparecia', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folha_ajustes');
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
      final source = File('${tempDir.path}/origem.folha');
      await source.writeAsBytes(encodeFolhaFile(_doc()));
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

    test('miniatura corrompida existente é regenerada', () async {
      final conversation = await repo.create(titulo: 'Teste');
      final message = await createFolha(conversation.id);

      // Simula a miniatura quebrada por escrita concorrente/
      // interrompida: o arquivo existe, mas não é imagem.
      final thumb = await storage.thumbnailFileFor(message.arquivoPath!);
      await thumb.writeAsBytes(List.filled(200, 7), flush: true);

      final regenerated = await ensureFolhaThumbnail(storage, message);
      expect(regenerated, isNotNull);
      final bytes = await regenerated!.readAsBytes();
      expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    });

    test('miniatura vazia existente é regenerada', () async {
      final conversation = await repo.create(titulo: 'Teste');
      final message = await createFolha(conversation.id);

      final thumb = await storage.thumbnailFileFor(message.arquivoPath!);
      await thumb.writeAsBytes(const [], flush: true);

      final regenerated = await ensureFolhaThumbnail(storage, message);
      expect(regenerated, isNotNull);
      expect(await regenerated!.length(), greaterThan(64));
    });

    test('miniatura mais velha que a folha é regenerada', () async {
      final conversation = await repo.create(titulo: 'Teste');
      final message = await createFolha(conversation.id);

      final thumb = await ensureFolhaThumbnail(storage, message);
      expect(thumb, isNotNull);
      // Folha substituída depois da miniatura (sem apagar a capa):
      // volta o relógio da miniatura para trás.
      await thumb!.setLastModified(
        DateTime.now().subtract(const Duration(days: 1)),
      );

      final regenerated = await ensureFolhaThumbnail(storage, message);
      expect(regenerated, isNotNull);
      final modified = await regenerated!.lastModified();
      expect(
        modified.isAfter(DateTime.now().subtract(const Duration(hours: 1))),
        isTrue,
      );
    });
  });

  group('folha: editor (ajustes)', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('folha_editor_ajustes');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      storage = MediaStorage.withBaseDir(() async => tempDir);
      repo = ConversationRepository(db, storage);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_pathProviderChannel, (call) async {
            switch (call.method) {
              case 'getApplicationSupportDirectory':
              case 'getApplicationDocumentsDirectory':
              case 'getTemporaryDirectory':
                return tempDir.path;
              default:
                return null;
            }
          });
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_pathProviderChannel, null);
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> pumpEditor(WidgetTester tester, String conversationId) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            mediaStorageProvider.overrideWithValue(storage),
            conversationRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: FolhaEditorScreen(conversationId: conversationId),
          ),
        ),
      );
      await _pumpFrames(tester);
    }

    testWidgets('sem aviso em nota protegida; slider e Fundo visíveis', (
      tester,
    ) async {
      final conversation = await repo.create(titulo: 'Protegida');
      await repo.protectConversation(conversation.id, 'senha123');
      await pumpEditor(tester, conversation.id);

      expect(find.textContaining('só em memória'), findsNothing);
      expect(find.byKey(const Key('folha_width_slider')), findsOneWidget);
      expect(find.text('Espessura'), findsOneWidget);
      expect(find.text('Fundo'), findsOneWidget);
      // As 3 opções fixas saíram.
      expect(find.text('Fina'), findsNothing);
      expect(find.text('Grossa'), findsNothing);
    });

    testWidgets('borracha alterna o modo no próprio botão', (tester) async {
      final conversation = await repo.create(titulo: 'Borracha');
      await pumpEditor(tester, conversation.id);

      expect(find.text('Borracha · Só a parte'), findsOneWidget);
      await tester.tap(find.text('Borracha · Só a parte'));
      await _pumpFrames(tester, 2);
      expect(find.text('Borracha · Só a parte'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is SegmentedButton), findsNothing);

      await tester.tap(find.text('Borracha · Só a parte'));
      await _pumpFrames(tester, 2);
      expect(find.text('Borracha · Tudo'), findsOneWidget);

      await tester.tap(find.text('Borracha · Tudo'));
      await _pumpFrames(tester, 2);
      expect(find.text('Borracha · Só a parte'), findsOneWidget);
    });

    testWidgets('espessura fica acima dos botões do Android', (tester) async {
      tester.view.padding = const FakeViewPadding(bottom: 48);
      addTearDown(tester.view.reset);
      final conversation = await repo.create(titulo: 'Área segura');
      await pumpEditor(tester, conversation.id);

      final slider = tester.getRect(
        find.byKey(const Key('folha_width_slider')),
      );
      final screenHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(slider.bottom, lessThanOrEqualTo(screenHeight - 48));
    });

    testWidgets('OK solta a seleção sem apagar o item', (tester) async {
      final conversation = await repo.create(titulo: 'Teste');
      await pumpEditor(tester, conversation.id);

      // Cria uma caixa de texto (já nasce selecionada).
      await tester.tap(find.text('Texto'));
      await _pumpFrames(tester);
      await tester.tap(find.byType(InteractiveViewer));
      await _pumpFrames(tester);
      await tester.enterText(find.byType(TextField), 'Olá folha');
      await tester.tap(find.text('Salvar'));
      await _pumpFrames(tester);
      expect(find.text('1 selecionado'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);

      // Adicionar texto cai no modo Selecionar: tocar no vazio
      // solta a seleção em vez de abrir outra caixa de texto.
      final canvas = tester.getRect(find.byType(InteractiveViewer));
      await tester.tapAt(canvas.topLeft + const Offset(20, 20));
      await _pumpFrames(tester);
      expect(find.text('Nova caixa de texto'), findsNothing);
      expect(find.text('1 selecionado'), findsNothing);

      // Seleciona de novo tocando no item, para testar o OK.
      await tester.tapAt(canvas.center);
      await _pumpFrames(tester);
      expect(find.text('1 selecionado'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);

      await tester.tap(find.text('OK'));
      await _pumpFrames(tester);

      // Seleção liberada, item continua na folha.
      expect(find.text('1 selecionado'), findsNothing);
      expect(find.text('OK'), findsNothing);
      expect(find.text('Excluir'), findsNothing);
    });
  });
}
