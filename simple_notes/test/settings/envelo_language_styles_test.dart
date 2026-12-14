import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_notes/l10n/app_strings.dart';
import 'package:simple_notes/repositories/settings_repository.dart';
import 'package:simple_notes/theme/app_theme.dart';

void main() {
  group('idioma', () {
    test('padrão segue o sistema e persiste a escolha', () async {
      SharedPreferences.setMockInitialValues({});
      final repository = SettingsRepository();
      expect((await repository.load()).language, AppLanguage.system);

      await repository.save(
        const AppSettings(language: AppLanguage.english),
      );
      expect((await repository.load()).language, AppLanguage.english);
    });

    test('textos das configurações mudam com o idioma', () {
      expect(AppStrings.of(AppLanguage.portugues).language, 'Idioma');
      expect(AppStrings.of(AppLanguage.english).language, 'Language');
      expect(
        AppStrings.of(AppLanguage.english)
            .elementLabel(CustomStyleElement.botao),
        'Button',
      );
    });
  });

  group('estilos personalizados salvos', () {
    test('vários estilos persistem, um ativo por vez', () async {
      SharedPreferences.setMockInitialValues({});
      final repository = SettingsRepository();
      const um = CustomStyle(
        id: 'um',
        name: 'Um',
        colors: {CustomStyleElement.botao: 0xFFFF0000},
      );
      const dois = CustomStyle(
        id: 'dois',
        name: 'Dois',
        colors: {CustomStyleElement.fundo: 0xFF00FF00},
      );
      await repository.save(
        const AppSettings(
          appStyle: AppStyle.personalizado,
          customStyles: [um, dois],
          activeCustomStyleId: 'dois',
        ),
      );
      final loaded = await repository.load();
      expect(loaded.customStyles, hasLength(2));
      expect(loaded.activeCustomStyle?.name, 'Dois');
      expect(
        loaded.activeCustomStyle?.colors[CustomStyleElement.fundo],
        0xFF00FF00,
      );
    });

    test('cor personalizada antiga migra para o botão do 1º estilo',
        () async {
      SharedPreferences.setMockInitialValues({
        'settings.customPaletteColor': 0xFF123456,
      });
      final loaded = await SettingsRepository().load();
      expect(loaded.customStyles, hasLength(1));
      expect(
        loaded.activeCustomStyle?.colors[CustomStyleElement.botao],
        0xFF123456,
      );
    });

    test('tema personalizado aplica a cor de cada elemento', () {
      const style = CustomStyle(
        id: 'x',
        name: 'X',
        colors: {
          CustomStyleElement.fundo: 0xFF101010,
          CustomStyleElement.texto: 0xFFEEEEEE,
          CustomStyleElement.botao: 0xFFFF0000,
          CustomStyleElement.balao: 0xFF00FF00,
          CustomStyleElement.destaque: 0xFF0000FF,
        },
      );
      final theme = AppTheme.lightFor(
        style: AppStyle.personalizado,
        customStyle: style,
      );
      expect(theme.colorScheme.surface, const Color(0xFF101010));
      expect(theme.colorScheme.onSurface, const Color(0xFFEEEEEE));
      expect(theme.colorScheme.primary, const Color(0xFFFF0000));
      expect(theme.colorScheme.primaryContainer, const Color(0xFF00FF00));
      expect(theme.colorScheme.secondary, const Color(0xFF0000FF));
    });
  });
}
