import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_notes/repositories/settings_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('persists appearance and conversation preferences', () async {
    SharedPreferences.setMockInitialValues({});

    final repository = SettingsRepository();
    final settings = const AppSettings(
      themeMode: AppThemeMode.dark,
      paletteIndex: 3,
      amoled: true,
      fontScale: 1.5,
      conversationView: ConversationViewMode.notebook,
      hideMediaNames: true,
      mediaThumbnail: false,
      appStyle: AppStyle.carvoak,
      customPaletteColor: 0xFFFF0000,
    );

    await repository.save(settings);
    final loaded = await repository.load();

    expect(loaded.themeMode, AppThemeMode.dark);
    expect(loaded.paletteIndex, 3);
    expect(loaded.amoled, isTrue);
    expect(loaded.fontScale, 1.5);
    expect(loaded.conversationView, ConversationViewMode.notebook);
    expect(loaded.hideMediaNames, isTrue);
    expect(loaded.mediaThumbnail, isFalse);
    expect(loaded.appStyle, AppStyle.carvoak);
    expect(loaded.customPaletteColor, 0xFFFF0000);
  });

  test('persists clearing the custom palette color', () async {
    SharedPreferences.setMockInitialValues({});

    final repository = SettingsRepository();
    await repository.save(
      const AppSettings(customPaletteColor: 0xFFFF0000),
    );
    expect((await repository.load()).customPaletteColor, 0xFFFF0000);

    await repository.save(
      const AppSettings().copyWith(clearCustomPaletteColor: true),
    );
    expect((await repository.load()).customPaletteColor, isNull);
  });

  test('uses default preferences on a fresh install', () async {
    SharedPreferences.setMockInitialValues({});

    final loaded = await SettingsRepository().load();

    expect(loaded.themeMode, AppThemeMode.system);
    expect(loaded.paletteIndex, 0);
    expect(loaded.amoled, isFalse);
    expect(loaded.fontScale, 1);
    expect(loaded.conversationView, ConversationViewMode.standard);
    // Ocultar nome da mídia nasce LIGADO:
    // instalação nova não mostra nome de arquivo na nota.
    expect(loaded.hideMediaNames, isTrue);
    // "Mídia em miniatura" nasce ligado: o Padrão continua como
    // sempre foi e o Caderno mostra a prévia grande.
    expect(loaded.mediaThumbnail, isTrue);
    // Exibição da Home nasce em GRADE.
    expect(loaded.conversationListMode, ConversationListMode.grid);
    expect(loaded.appStyle, AppStyle.padrao);
    expect(loaded.customPaletteColor, isNull);
  });

  test('saved hide-media-names choice is kept over the new default',
      () async {
    SharedPreferences.setMockInitialValues({});

    final repository = SettingsRepository();
    await repository.save(const AppSettings(hideMediaNames: false));

    // Quem já escolheu mostrar os nomes mantém a escolha, mesmo com
    // o padrão novo ligado.
    expect((await repository.load()).hideMediaNames, isFalse);
  });

  test('saved home display choice is kept over the grid default',
      () async {
    SharedPreferences.setMockInitialValues({});

    final repository = SettingsRepository();
    await repository.save(
      const AppSettings(conversationListMode: ConversationListMode.list),
    );

    // Quem já escolheu lista mantém lista, mesmo com o padrão
    // novo em grade.
    expect(
      (await repository.load()).conversationListMode,
      ConversationListMode.list,
    );
  });
}
