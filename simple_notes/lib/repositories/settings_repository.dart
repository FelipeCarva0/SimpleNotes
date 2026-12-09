import 'package:shared_preferences/shared_preferences.dart';

enum AppThemeMode { system, light, dark }

enum ConversationViewMode { standard, notebook }

enum ConversationSort { activity, title, created }

enum ConversationListMode { list, grid, details }

class AppSettings {
  final AppThemeMode themeMode;
  final int paletteIndex;
  final bool amoled;
  final double fontScale;
  final ConversationViewMode conversationView;
  final bool hideMediaNames;
  final ConversationSort conversationSort;
  final ConversationListMode conversationListMode;

  const AppSettings({
    this.themeMode = AppThemeMode.system,
    this.paletteIndex = 0,
    this.amoled = false,
    this.fontScale = 1,
    this.conversationView = ConversationViewMode.standard,
    this.hideMediaNames = false,
    this.conversationSort = ConversationSort.activity,
    this.conversationListMode = ConversationListMode.list,
  });

  AppSettings copyWith({
    AppThemeMode? themeMode,
    int? paletteIndex,
    bool? amoled,
    double? fontScale,
    ConversationViewMode? conversationView,
    bool? hideMediaNames,
    ConversationSort? conversationSort,
    ConversationListMode? conversationListMode,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      paletteIndex: paletteIndex ?? this.paletteIndex,
      amoled: amoled ?? this.amoled,
      fontScale: fontScale ?? this.fontScale,
      conversationView: conversationView ?? this.conversationView,
      hideMediaNames: hideMediaNames ?? this.hideMediaNames,
      conversationSort: conversationSort ?? this.conversationSort,
      conversationListMode: conversationListMode ?? this.conversationListMode,
    );
  }
}

class SettingsRepository {
  static const _themeModeKey = 'settings.themeMode';
  static const _paletteKey = 'settings.palette';
  static const _amoledKey = 'settings.amoled';
  static const _fontScaleKey = 'settings.fontScale';
  static const _conversationViewKey = 'settings.conversationView';
  static const _hideMediaNamesKey = 'settings.hideMediaNames';
  static const _conversationSortKey = 'settings.conversationSort';
  static const _conversationListModeKey = 'settings.conversationListMode';

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AppSettings(
      themeMode: AppThemeMode.values[prefs.getInt(_themeModeKey) ?? 0],
      paletteIndex: prefs.getInt(_paletteKey) ?? 0,
      amoled: prefs.getBool(_amoledKey) ?? false,
      fontScale: prefs.getDouble(_fontScaleKey) ?? 1,
      conversationView:
          ConversationViewMode.values[prefs.getInt(_conversationViewKey) ?? 0],
      hideMediaNames: prefs.getBool(_hideMediaNamesKey) ?? false,
      conversationSort:
          ConversationSort.values[prefs.getInt(_conversationSortKey) ?? 0],
      conversationListMode: ConversationListMode
          .values[prefs.getInt(_conversationListModeKey) ?? 0],
    );
  }

  Future<void> save(AppSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_themeModeKey, settings.themeMode.index);
    await prefs.setInt(_paletteKey, settings.paletteIndex);
    await prefs.setBool(_amoledKey, settings.amoled);
    await prefs.setDouble(_fontScaleKey, settings.fontScale);
    await prefs.setInt(_conversationViewKey, settings.conversationView.index);
    await prefs.setBool(_hideMediaNamesKey, settings.hideMediaNames);
    await prefs.setInt(_conversationSortKey, settings.conversationSort.index);
    await prefs.setInt(
      _conversationListModeKey,
      settings.conversationListMode.index,
    );
  }
}
