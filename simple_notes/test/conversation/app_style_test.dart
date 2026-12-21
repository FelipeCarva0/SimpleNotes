import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/providers/settings_provider.dart';
import 'package:simple_notes/repositories/settings_repository.dart';
import 'package:simple_notes/screens/settings_screen.dart';
import 'package:simple_notes/theme/app_theme.dart';

/// Não usa pumpAndSettle: a tela de configurações monta o provider de
/// settings (load async) e o diálogo da roda anima; bombeamento fixo
/// de quadros, como nos testes das sprints 22-25.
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
  group('AppTheme CARVOAK claro', () {
    test('fundo creme, texto marrom, primary brasa e secondary âmbar', () {
      final theme = AppTheme.carvoakLight();
      final scheme = theme.colorScheme;

      expect(scheme.brightness, Brightness.light);
      expect(scheme.surface, const Color(0xFFF8F2ED));
      expect(scheme.onSurface, const Color(0xFF432212));
      expect(scheme.primary, const Color(0xFFF16400));
      expect(scheme.secondary, const Color(0xFFE99806));
      expect(theme.scaffoldBackgroundColor, const Color(0xFFF8F2ED));
    });
  });

  group('AppTheme CARVOAK escuro', () {
    test('fundo carvão, texto creme, primary brasa e secondary âmbar', () {
      final theme = AppTheme.carvoakDark();
      final scheme = theme.colorScheme;

      expect(scheme.brightness, Brightness.dark);
      expect(scheme.surface, const Color(0xFF272425));
      expect(scheme.onSurface, const Color(0xFFF8F2ED));
      expect(scheme.primary, const Color(0xFFF56900));
      expect(scheme.secondary, const Color(0xFFF89300));
      expect(theme.scaffoldBackgroundColor, const Color(0xFF272425));
    });

    test('AMOLED leva o fundo para preto e mantém os destaques', () {
      final scheme = AppTheme.carvoakDark(amoled: true).colorScheme;

      expect(scheme.surface, const Color(0xFF000000));
      expect(scheme.onSurface, const Color(0xFFF8F2ED));
      expect(scheme.primary, const Color(0xFFF56900));
      expect(scheme.secondary, const Color(0xFFF89300));
    });
  });

  group('AppTheme por estilo (lightFor/darkFor)', () {
    test('Padrão é o default e não muda nada', () {
      const settings = AppSettings();
      expect(settings.appStyle, AppStyle.padrao);
      expect(settings.customPaletteColor, isNull);

      final light = AppTheme.lightFor();
      final defaultLight = AppTheme.lightWithPalette();
      expect(light.colorScheme.primary, defaultLight.colorScheme.primary);
      expect(light.colorScheme.surface, defaultLight.colorScheme.surface);

      final dark = AppTheme.darkFor();
      final defaultDark = AppTheme.dark();
      expect(dark.colorScheme.primary, defaultDark.colorScheme.primary);
      expect(dark.colorScheme.surface, defaultDark.colorScheme.surface);
    });

    test('CARVOAK claro e escuro usam os esquemas explícitos', () {
      final light = AppTheme.lightFor(style: AppStyle.carvoak);
      expect(light.colorScheme.surface, const Color(0xFFF8F2ED));
      expect(light.colorScheme.onSurface, const Color(0xFF432212));
      expect(light.colorScheme.primary, const Color(0xFFF16400));

      final dark = AppTheme.darkFor(style: AppStyle.carvoak);
      expect(dark.colorScheme.surface, const Color(0xFF272425));
      expect(dark.colorScheme.onSurface, const Color(0xFFF8F2ED));
      expect(dark.colorScheme.primary, const Color(0xFFF56900));
    });

    test('Personalizado usa a cor da roda como seed no claro e no escuro', () {
      const custom = Color(0xFFFF0000);
      final seedLight = ColorScheme.fromSeed(
        seedColor: custom,
        brightness: Brightness.light,
      );
      final seedDark = ColorScheme.fromSeed(
        seedColor: custom,
        brightness: Brightness.dark,
      );

      final light = AppTheme.lightFor(
        style: AppStyle.personalizado,
        customPalette: custom,
      );
      expect(light.colorScheme.primary, seedLight.primary);
      expect(light.colorScheme.surface, seedLight.surface);

      final dark = AppTheme.darkFor(
        style: AppStyle.personalizado,
        customPalette: custom,
      );
      expect(dark.colorScheme.primary, seedDark.primary);
      expect(dark.colorScheme.surface, seedDark.surface);
    });

    test('Personalizado sem cor definida cai para o seed das paletas', () {
      final light = AppTheme.lightFor(style: AppStyle.personalizado);
      final expected = AppTheme.lightWithPalette();
      expect(light.colorScheme.primary, expected.colorScheme.primary);

      final dark = AppTheme.darkFor(style: AppStyle.personalizado);
      final expectedDark = AppTheme.dark();
      expect(dark.colorScheme.primary, expectedDark.colorScheme.primary);
    });

    test('AMOLED continua funcionando no escuro Padrão e Personalizado', () {
      final padrao = AppTheme.darkFor(amoled: true);
      expect(padrao.colorScheme.surface, const Color(0xFF000000));

      final personalizado = AppTheme.darkFor(
        style: AppStyle.personalizado,
        customPalette: const Color(0xFFFF0000),
        amoled: true,
      );
      expect(personalizado.colorScheme.surface, const Color(0xFF000000));
    });
  });

  group('Texto padrão no modo escuro não camufla com o fundo', () {
    // Regressão: os temas escuros eram montados por copyWith a partir
    // do tema claro e herdavam o textTheme claro (texto escuro); todo
    // texto sem cor explícita — seções das configurações, datas do
    // calendário — sumia no fundo escuro. O texto padrão tem que ter
    // contraste WCAG AA (4.5) com a superfície em qualquer estilo.
    double contrast(Color a, Color b) {
      final l1 = a.computeLuminance() + 0.05;
      final l2 = b.computeLuminance() + 0.05;
      return l1 > l2 ? l1 / l2 : l2 / l1;
    }

    void expectReadable(ThemeData theme) {
      final scheme = theme.colorScheme;
      final body = theme.textTheme.bodyMedium?.color;
      final title = theme.textTheme.titleMedium?.color;
      final variant = scheme.onSurfaceVariant;
      expect(body, isNotNull);
      expect(title, isNotNull);
      expect(
        contrast(body!, scheme.surface),
        greaterThanOrEqualTo(4.5),
        reason: 'bodyMedium $body sobre surface ${scheme.surface}',
      );
      expect(
        contrast(title!, scheme.surface),
        greaterThanOrEqualTo(4.5),
        reason: 'titleMedium $title sobre surface ${scheme.surface}',
      );
      expect(
        contrast(variant, scheme.surface),
        greaterThanOrEqualTo(4.5),
        reason: 'onSurfaceVariant $variant sobre surface ${scheme.surface}',
      );
    }

    test('CARVOAK escuro (com e sem AMOLED)', () {
      expectReadable(AppTheme.carvoakDark());
      expectReadable(AppTheme.carvoakDark(amoled: true));
    });

    test('Padrão escuro (com e sem AMOLED)', () {
      expectReadable(AppTheme.dark());
      expectReadable(AppTheme.dark(amoled: true));
    });

    test('Personalizado escuro', () {
      expectReadable(
        AppTheme.darkFor(
          style: AppStyle.personalizado,
          customPalette: const Color(0xFFFF0000),
        ),
      );
    });

    test('claros continuam legíveis (sanidade do teste)', () {
      expectReadable(AppTheme.carvoakLight());
      expectReadable(AppTheme.lightWithPalette());
    });
  });

  group('SettingsScreen: escolha de estilo', () {
    Future<void> pumpSettings(
      WidgetTester tester, {
      AppSettings initial = const AppSettings(),
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(
              _FakeSettingsRepository(initial),
            ),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await _pumpFrames(tester);
    }

    testWidgets('mostra as três opções de estilo, cada uma com ícone', (
      tester,
    ) async {
      await pumpSettings(tester);

      expect(
        find.descendant(
          of: find.byType(RadioListTile<AppStyle>),
          matching: find.text('Padrão'),
        ),
        findsOneWidget,
      );
      expect(find.text('CARVOAK'), findsOneWidget);
      expect(find.text('Personalizado'), findsOneWidget);
      expect(find.byIcon(Icons.style_outlined), findsOneWidget);
      expect(find.byIcon(Icons.local_fire_department_outlined), findsOneWidget);
      expect(find.byIcon(Icons.color_lens_outlined), findsOneWidget);
    });

    testWidgets('escolher CARVOAK grava o estilo', (tester) async {
      final fake = _FakeSettingsRepository(const AppSettings());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(fake),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.text('CARVOAK'));
      await _pumpFrames(tester);

      expect(fake.saved.appStyle, AppStyle.carvoak);
      final group = tester.widget<RadioGroup<AppStyle>>(
        find.byType(RadioGroup<AppStyle>),
      );
      expect(group.groupValue, AppStyle.carvoak);
    });

    testWidgets(
      'paletas só no Padrão; no Personalizado, cor do botão pela roda '
      'grava no estilo ativo',
      (tester) async {
        final fake = _FakeSettingsRepository(const AppSettings());
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(fake),
            ],
            child: const MaterialApp(home: SettingsScreen()),
          ),
        );
        await _pumpFrames(tester);

        // Padrão: paletas visíveis, elementos do personalizado não.
        expect(find.bySemanticsLabel('Paleta 1'), findsOneWidget);
        expect(find.byKey(const Key('custom_element_botao')), findsNothing);

        await tester.tap(find.text('Personalizado'));
        await _pumpFrames(tester);

        // Personalizado: paletas somem, elementos aparecem e um
        // estilo é criado e ativado.
        expect(find.bySemanticsLabel('Paleta 1'), findsNothing);
        expect(fake.saved.customStyles, hasLength(1));
        expect(
          fake.saved.activeCustomStyleId,
          fake.saved.customStyles.first.id,
        );

        await tester.scrollUntilVisible(
          find.byKey(const Key('custom_element_botao')),
          120,
        );
        await tester.tap(find.byKey(const Key('custom_element_botao')));
        await _pumpFrames(tester);
        expect(find.text('Botão'), findsWidgets);

        await _dragWheelToRed(tester);
        expect(find.text('#FF0000'), findsOneWidget);
        await tester.tap(find.text('Escolher'));
        await _pumpFrames(tester);

        expect(
          fake.saved.activeCustomStyle?.colors[CustomStyleElement.botao],
          const Color(0xFFFF0000).toARGB32(),
        );
      },
    );

    testWidgets('Personalizado preserva a cor personalizada já definida', (
      tester,
    ) async {
      final fake = _FakeSettingsRepository(
        const AppSettings(customPaletteColor: 0xFFFF0000),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(fake),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await _pumpFrames(tester);

      await tester.tap(find.text('Personalizado'));
      await _pumpFrames(tester);

      expect(fake.saved.appStyle, AppStyle.personalizado);
      expect(
        fake.saved.activeCustomStyle?.colors[CustomStyleElement.botao],
        const Color(0xFFFF0000).toARGB32(),
      );
    });
  });
}
