import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/providers/settings_provider.dart';
import 'package:simple_notes/repositories/settings_repository.dart';
import 'package:simple_notes/screens/settings_screen.dart';

/// Repositório de settings em memória (mesmo padrão do
/// app_style_test): estado inicial determinístico, sem
/// SharedPreferences.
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

Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  Future<_FakeSettingsRepository> pumpSettings(
    WidgetTester tester, {
    AppSettings initial = const AppSettings(),
  }) async {
    final fake = _FakeSettingsRepository(initial);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(fake)],
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await _pumpFrames(tester);
    return fake;
  }

  Future<void> scrollTo(WidgetTester tester, String text) async {
    await tester.scrollUntilVisible(find.text(text), 200);
    await _pumpFrames(tester, 5);
  }

  testWidgets('Voltar configuração padrão restaura os padrões', (
    tester,
  ) async {
    final fake = await pumpSettings(
      tester,
      initial: const AppSettings(
        themeMode: AppThemeMode.dark,
        paletteIndex: 3,
        amoled: true,
        fontScale: 1.5,
        appStyle: AppStyle.carvoak,
        hideMediaNames: false,
        mediaThumbnail: false,
      ),
    );

    await scrollTo(tester, 'Voltar configuração padrão');
    await tester.tap(find.text('Voltar configuração padrão'));
    await _pumpFrames(tester);

    expect(find.text('Voltar configuração padrão?'), findsOneWidget);
    await tester.tap(find.text('Restaurar'));
    await _pumpFrames(tester);

    const defaults = AppSettings();
    expect(fake.saved.themeMode, defaults.themeMode);
    expect(fake.saved.paletteIndex, defaults.paletteIndex);
    expect(fake.saved.amoled, defaults.amoled);
    expect(fake.saved.fontScale, defaults.fontScale);
    expect(fake.saved.appStyle, defaults.appStyle);
    expect(fake.saved.hideMediaNames, defaults.hideMediaNames);
    expect(fake.saved.mediaThumbnail, defaults.mediaThumbnail);
    expect(fake.saved.customPaletteColor, isNull);
    expect(
      find.text('Configurações restauradas para o padrão.'),
      findsOneWidget,
    );
  });

  testWidgets('cancelar não altera as configurações', (tester) async {
    final fake = await pumpSettings(
      tester,
      initial: const AppSettings(appStyle: AppStyle.carvoak),
    );

    await scrollTo(tester, 'Voltar configuração padrão');
    await tester.tap(find.text('Voltar configuração padrão'));
    await _pumpFrames(tester);
    await tester.tap(find.text('Cancelar'));
    await _pumpFrames(tester);

    // Nada foi gravado: o fake continua com o valor inicial dele.
    expect(fake.saved.appStyle, AppStyle.padrao);
  });

  testWidgets('Termos de Uso e Sobre abrem no fim das configurações', (
    tester,
  ) async {
    await pumpSettings(tester);

    await scrollTo(tester, 'Termos de Uso');
    await tester.tap(find.text('Termos de Uso'));
    await _pumpFrames(tester);
    expect(find.text('Termos de Uso e Privacidade'), findsOneWidget);
    expect(
      find.textContaining('Lei Geral de Proteção de Dados'),
      findsOneWidget,
    );
    // Os Termos não podem prometer mais do que o app faz hoje:
    // textos protegidos são criptografados, anexos ainda não.
    await scrollTo(tester, '2. Conversas protegidas por senha');
    expect(
      find.textContaining('os arquivos anexados'),
      findsWidgets,
    );

    await tester.pageBack();
    await _pumpFrames(tester);

    await scrollTo(tester, 'Sobre');
    await tester.tap(find.text('Sobre'));
    await _pumpFrames(tester);
    expect(find.text('Arquivo — Simple Notes'), findsOneWidget);
    expect(find.textContaining('Versão 1.0.0'), findsOneWidget);
  });
}
