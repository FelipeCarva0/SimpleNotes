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
    );

    await repository.save(settings);
    final loaded = await repository.load();

    expect(loaded.themeMode, AppThemeMode.dark);
    expect(loaded.paletteIndex, 3);
    expect(loaded.amoled, isTrue);
    expect(loaded.fontScale, 1.5);
    expect(loaded.conversationView, ConversationViewMode.notebook);
    expect(loaded.hideMediaNames, isTrue);
  });

  test('uses default preferences on a fresh install', () async {
    SharedPreferences.setMockInitialValues({});

    final loaded = await SettingsRepository().load();

    expect(loaded.themeMode, AppThemeMode.system);
    expect(loaded.paletteIndex, 0);
    expect(loaded.amoled, isFalse);
    expect(loaded.fontScale, 1);
    expect(loaded.conversationView, ConversationViewMode.standard);
    expect(loaded.hideMediaNames, isFalse);
  });
}
