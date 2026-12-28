import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/providers/settings_provider.dart';
import 'package:simple_notes/repositories/settings_repository.dart';
import 'package:simple_notes/screens/home_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';

/// ITEM 4 — menu ⋮ da tela principal em dois níveis (bottom sheet).
///
/// Não usa pumpAndSettle: a árvore da Home monta stream do banco e a
/// folha anima; bombeamento fixo de quadros, como nos testes das
/// sprints 22-25.
Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Repositório de settings em memória: evita SharedPreferences e deixa
/// o estado inicial do teste determinístico.
class _FakeSettingsRepository extends SettingsRepository {
  _FakeSettingsRepository(this.initial);

  final AppSettings initial;
  AppSettings saved = const AppSettings();

  @override
  Future<AppSettings> load() async => initial;

  @override
  Future<void> save(AppSettings settings) async {
    saved = settings;
  }
}

void main() {
  group('menu ⋮ da tela principal (dois níveis)', () {
    late Directory tempDir;
    late AppDatabase db;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('home_menu_test');
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
      await tempDir.delete(recursive: true);
    });

    Future<void> pumpHome(
      WidgetTester tester, {
      AppSettings initial = const AppSettings(),
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            mediaStorageProvider.overrideWithValue(
              MediaStorage.withBaseDir(() async => tempDir),
            ),
            settingsRepositoryProvider.overrideWithValue(
              _FakeSettingsRepository(initial),
            ),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await _pumpFrames(tester);
    }

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Visualizar e ordenar'));
      await _pumpFrames(tester);
    }

    /// Rótulo da opção marcada com check dentro da folha aberta.
    String checkedLabel(WidgetTester tester) {
      final tile = tester.widget<ListTile>(
        find.ancestor(
          of: find.byIcon(Icons.check),
          matching: find.byType(ListTile),
        ),
      );
      return (tile.title as Text).data!;
    }

    testWidgets('primeiro nível mostra só Ordenar e Exibir, com ícones', (
      tester,
    ) async {
      await pumpHome(tester);
      await openMenu(tester);

      expect(find.text('Ordenar'), findsOneWidget);
      expect(find.text('Exibir'), findsOneWidget);
      expect(find.byIcon(Icons.sort), findsOneWidget);
      expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);
      // Nenhuma opção do segundo nível aparece antes de escolher.
      expect(find.text('Por atividade'), findsNothing);
      expect(find.text('Por título'), findsNothing);
      expect(find.text('Por criação'), findsNothing);
      expect(find.text('Lista'), findsNothing);
      expect(find.text('Grade'), findsNothing);
      expect(find.text('Detalhes'), findsNothing);
      expect(find.byIcon(Icons.check), findsNothing);
    });

    testWidgets('Ordenar mostra as opções com ícone e check na atual', (
      tester,
    ) async {
      await pumpHome(tester);
      await openMenu(tester);

      await tester.tap(find.text('Ordenar'));
      await _pumpFrames(tester);

      expect(find.text('Por atividade'), findsOneWidget);
      expect(find.text('Por título'), findsOneWidget);
      expect(find.text('Por criação'), findsOneWidget);
      expect(find.byIcon(Icons.history), findsOneWidget);
      expect(find.byIcon(Icons.sort_by_alpha), findsOneWidget);
      expect(find.byIcon(Icons.calendar_today), findsOneWidget);
      // O padrão é ordenar por atividade.
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(checkedLabel(tester), 'Por atividade');
      // A outra escolha não vaza para este nível.
      expect(find.text('Exibir'), findsNothing);
      expect(find.text('Lista'), findsNothing);
    });

    testWidgets('Exibir mostra as opções com ícone e check na atual', (
      tester,
    ) async {
      await pumpHome(
        tester,
        initial: const AppSettings(
          conversationSort: ConversationSort.title,
          conversationListMode: ConversationListMode.grid,
        ),
      );
      await openMenu(tester);

      await tester.tap(find.text('Exibir'));
      await _pumpFrames(tester);

      expect(find.text('Lista'), findsOneWidget);
      expect(find.text('Grade'), findsOneWidget);
      expect(find.text('Detalhes'), findsOneWidget);
      expect(find.byIcon(Icons.view_list), findsOneWidget);
      expect(find.byIcon(Icons.grid_view), findsOneWidget);
      expect(find.byIcon(Icons.article_outlined), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(checkedLabel(tester), 'Grade');
      expect(find.text('Por atividade'), findsNothing);
    });

    testWidgets('escolher Por título aplica e marca a nova atual', (
      tester,
    ) async {
      await pumpHome(tester);
      await openMenu(tester);
      await tester.tap(find.text('Ordenar'));
      await _pumpFrames(tester);

      await tester.tap(find.text('Por título'));
      await _pumpFrames(tester);

      // A folha fechou ao escolher.
      expect(find.text('Por título'), findsNothing);

      // Reabrindo, a nova escolha é a marcada.
      await openMenu(tester);
      await tester.tap(find.text('Ordenar'));
      await _pumpFrames(tester);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(checkedLabel(tester), 'Por título');
    });

    testWidgets('escolher Lista aplica e marca a nova atual', (
      tester,
    ) async {
      // O padrão é grade; escolher lista troca e marca lista.
      await pumpHome(tester);
      await openMenu(tester);
      await tester.tap(find.text('Exibir'));
      await _pumpFrames(tester);

      await tester.tap(find.text('Lista'));
      await _pumpFrames(tester);

      expect(find.text('Lista'), findsNothing);

      await openMenu(tester);
      await tester.tap(find.text('Exibir'));
      await _pumpFrames(tester);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(checkedLabel(tester), 'Lista');
    });

    testWidgets('voltar do segundo nível retorna a Ordenar/Exibir', (
      tester,
    ) async {
      await pumpHome(tester);
      await openMenu(tester);
      await tester.tap(find.text('Ordenar'));
      await _pumpFrames(tester);
      expect(find.text('Por atividade'), findsOneWidget);

      await tester.tap(find.byTooltip('Voltar'));
      await _pumpFrames(tester);

      expect(find.text('Ordenar'), findsOneWidget);
      expect(find.text('Exibir'), findsOneWidget);
      expect(find.text('Por atividade'), findsNothing);
    });

    testWidgets(
      'restaurar/criar nota de ZIP é uma opção única, com ícone',
      (tester) async {
        await pumpHome(tester);
        await tester.tap(
          find.byTooltip('Restaurar backup ou criar nota de um ZIP'),
        );
        await _pumpFrames(tester);

        // Uma opção só: as duas antigas não existem mais.
        expect(
          find.text('Restaurar backup ou criar nota de um ZIP'),
          findsOneWidget,
        );
        expect(find.text('Restaurar backup'), findsNothing);
        expect(find.text('Criar nota de um ZIP'), findsNothing);
        expect(find.byIcon(Icons.settings_backup_restore), findsOneWidget);
        expect(find.byType(ListTile), findsOneWidget);
      },
    );
  });
}
