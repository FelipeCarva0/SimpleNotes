import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/tag_repository.dart';
import 'package:simple_notes/screens/folha_editor_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/widgets/color_wheel.dart';
import 'package:simple_notes/widgets/tag_editor_dialog.dart';

/// Bomba um número fixo de quadros em vez de `pumpAndSettle`: nestes
/// testes há diálogo sobre diálogo e trabalho async real (leitura do
/// rascunho da Folha no disco), que nem sempre assenta no relógio
/// fake do `flutter_test` — o spinner (`CircularProgressIndicator`)
/// fica girando e o `pumpAndSettle` trava até o timeout. Bombear
/// quadros com avanço de tempo deixa os futures completarem.
Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

const _pathProviderChannel = MethodChannel(
  'plugins.flutter.io/path_provider',
);

/// Arrasta do centro da roda para a direita, para fora do disco:
/// matiz 0 e saturação 1 (o raio é limitado) = vermelho puro.
Future<void> _dragWheelToRed(WidgetTester tester) async {
  await tester.drag(
    find.byKey(const Key('color_wheel_gesture')),
    const Offset(300, 0),
  );
  await _pumpFrames(tester);
}

void main() {
  group('colorToHex', () {
    test('formata #RRGGBB em maiúsculas, mesmo formato de Tags.cor', () {
      expect(colorToHex(const Color(0xFFFF0000)), '#FF0000');
      expect(colorToHex(const Color(0xFF000000)), '#000000');
      expect(colorToHex(const Color(0xFF123ABC)), '#123ABC');
      expect(colorToHex(const Color(0xFFF8F2ED)), '#F8F2ED');
    });
  });

  group('ColorWheel', () {
    testWidgets('mostra o hex da cor inicial', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ColorWheel(initialColor: Colors.blue)),
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('#0000FF'), findsOneWidget);
    });

    testWidgets('arrastar para a borda direita seleciona vermelho',
        (tester) async {
      Color? changed;
      Color? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ColorWheel(
              initialColor: Colors.blue,
              onChanged: (c) => changed = c,
              onSelected: (c) => selected = c,
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      await _dragWheelToRed(tester);

      expect(changed, const Color(0xFFFF0000));
      expect(selected, const Color(0xFFFF0000));
      expect(find.text('#FF0000'), findsOneWidget);
    });

    testWidgets('slider de brilho clareia a cor até o máximo', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ColorWheel(initialColor: Color(0xFF800000)),
          ),
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('#800000'), findsOneWidget);

      await tester.drag(
        find.byKey(const Key('color_wheel_value')),
        const Offset(500, 0),
      );
      await _pumpFrames(tester);

      expect(find.text('#FF0000'), findsOneWidget);
    });

    testWidgets('showColorWheelDialog devolve a cor escolhida', (
      tester,
    ) async {
      Color? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showColorWheelDialog(
                    context,
                    initialColor: Colors.blue,
                  );
                },
                child: const Text('abrir roda'),
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.text('abrir roda'));
      await _pumpFrames(tester);
      expect(find.text('Cor personalizada'), findsOneWidget);

      await _dragWheelToRed(tester);
      await tester.tap(find.text('Escolher'));
      await _pumpFrames(tester);

      expect(result, const Color(0xFFFF0000));
    });

    testWidgets('showColorWheelDialog devolve null ao cancelar', (
      tester,
    ) async {
      Color? result = Colors.green;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showColorWheelDialog(
                    context,
                    initialColor: Colors.blue,
                  );
                },
                child: const Text('abrir roda'),
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.text('abrir roda'));
      await _pumpFrames(tester);
      await tester.tap(find.text('Cancelar'));
      await _pumpFrames(tester);

      expect(result, isNull);
    });
  });

  group('tag: cor personalizada', () {
    late Directory tempDir;
    late AppDatabase db;
    late ConversationRepository repo;
    late TagRepository tagRepo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('color_wheel_tag');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = ConversationRepository(
        db,
        MediaStorage.withBaseDir(() async => tempDir),
      );
      tagRepo = TagRepository(db);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('escolher cor na roda grava o hex na tag', (tester) async {
      final conversation = await repo.create(titulo: 'Teste');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            conversationRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: _TagHarness(conversationId: conversation.id),
          ),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.text('nova tag'));
      await _pumpFrames(tester);
      expect(find.text('Nova tag'), findsOneWidget);
      expect(find.text('Personalizada'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Minha Tag');
      await tester.tap(find.text('Personalizada'));
      await _pumpFrames(tester);
      expect(find.text('Cor personalizada'), findsOneWidget);

      await _dragWheelToRed(tester);
      expect(find.text('#FF0000'), findsOneWidget);
      await tester.tap(find.text('Escolher'));
      await _pumpFrames(tester);

      // De volta ao diálogo da tag, a cor personalizada aparece.
      expect(find.text('Personalizada: #FF0000'), findsOneWidget);

      await tester.tap(find.text('Salvar'));
      await _pumpFrames(tester);

      final tags = await tagRepo
          .watchByConversation(conversation.id)
          .first;
      expect(tags, hasLength(1));
      expect(tags.single.nome, 'MINHA TAG');
      expect(tags.single.cor, '#FF0000');
    });
  });

  group('folha: cor personalizada da caneta', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('color_wheel_folha');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_pathProviderChannel, (
            MethodCall call,
          ) async {
            switch (call.method) {
              case 'getApplicationSupportDirectory':
              case 'getApplicationDocumentsDirectory':
              case 'getTemporaryDirectory':
                return tempDir.path;
              default:
                return null;
            }
          });
      db = AppDatabase.forTesting(NativeDatabase.memory());
      storage = MediaStorage.withBaseDir(() async => tempDir);
      repo = ConversationRepository(db, storage);
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_pathProviderChannel, null);
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('escolher cor na roda muda a cor da caneta', (
      tester,
    ) async {
      final conversation = await repo.create(titulo: 'Teste');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            mediaStorageProvider.overrideWithValue(storage),
            conversationRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: FolhaEditorScreen(conversationId: conversation.id),
          ),
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('Nova folha'), findsOneWidget);

      await tester.tap(find.byKey(const Key('folha_custom_color')));
      await _pumpFrames(tester);
      expect(find.text('Cor personalizada'), findsOneWidget);

      await _dragWheelToRed(tester);
      await tester.tap(find.text('Escolher'));
      await _pumpFrames(tester);

      // O ponto personalizado da barra passa a mostrar a cor escolhida.
      final dot = tester.widget<Container>(
        find.descendant(
          of: find.byKey(const Key('folha_custom_color')),
          matching: find.byType(Container),
        ),
      );
      final decoration = dot.decoration as BoxDecoration;
      expect(decoration.color, const Color(0xFFFF0000));
    });
  });
}

/// Tela de teste: um botão que abre o diálogo de criar tag.
class _TagHarness extends ConsumerWidget {
  final String conversationId;
  const _TagHarness({required this.conversationId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () =>
              showCreateTagDialog(context, ref, conversationId),
          child: const Text('nova tag'),
        ),
      ),
    );
  }
}
