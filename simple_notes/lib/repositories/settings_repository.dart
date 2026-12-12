import 'package:shared_preferences/shared_preferences.dart';

enum AppThemeMode { system, light, dark }

enum ConversationViewMode { standard, notebook }

enum ConversationSort { activity, title, created }

enum ConversationListMode { list, grid, details }

/// Estilo visual do app (item 3): "padrao" é o tema atual, sem nenhuma
/// mudança visual; "carvoak" usa as cores medidas da identidade
/// CARVOAK; "personalizado" usa a cor personalizada da roda
/// ([AppSettings.customPaletteColor]) como seed do tema.
enum AppStyle { padrao, carvoak, personalizado }

class AppSettings {
  final AppThemeMode themeMode;
  final int paletteIndex;
  final bool amoled;
  final double fontScale;
  final ConversationViewMode conversationView;

  /// Ocultar nome de foto, vídeo, folha e áudio: ligado, a conversa
  /// não mostra o nome do arquivo (foto/vídeo/folha ficam só com a
  /// prévia ou o rótulo genérico no Caderno compacto; o áudio mostra
  /// a faixa de barrinhas no lugar do nome). O padrão é LIGADO:
  /// instalação nova nasce com os nomes ocultos. Quem já tem valor
  /// salvo mantém o seu.
  final bool hideMediaNames;

  /// Mídia em miniatura: ligado, foto, vídeo e folha aparecem com a
  /// prévia na conversa (no Caderno, prévia grande no fluxo do
  /// texto, visível sem abrir); desligado, foto e vídeo viram só o
  /// ícone do arquivo e a folha fica na miniatura pequena. Vale para
  /// os dois modos de visualização (Padrão e Caderno). O padrão é
  /// ligado: o Padrão continua como sempre foi.
  final bool mediaThumbnail;
  final ConversationSort conversationSort;
  final ConversationListMode conversationListMode;
  final AppStyle appStyle;

  /// Cor personalizada da roda (item 2b), como valor ARGB (`Color.value`).
  /// Nula quando o usuário nunca escolheu uma: o estilo Personalizado
  /// então cai para o seed das paletas fixas, sem quebrar.
  final int? customPaletteColor;

  const AppSettings({
    this.themeMode = AppThemeMode.system,
    this.paletteIndex = 0,
    this.amoled = false,
    this.fontScale = 1,
    this.conversationView = ConversationViewMode.standard,
    this.hideMediaNames = true,
    this.mediaThumbnail = true,
    this.conversationSort = ConversationSort.activity,
    this.conversationListMode = ConversationListMode.list,
    this.appStyle = AppStyle.padrao,
    this.customPaletteColor,
  });

  AppSettings copyWith({
    AppThemeMode? themeMode,
    int? paletteIndex,
    bool? amoled,
    double? fontScale,
    ConversationViewMode? conversationView,
    bool? hideMediaNames,
    bool? mediaThumbnail,
    ConversationSort? conversationSort,
    ConversationListMode? conversationListMode,
    AppStyle? appStyle,
    int? customPaletteColor,
    bool clearCustomPaletteColor = false,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      paletteIndex: paletteIndex ?? this.paletteIndex,
      amoled: amoled ?? this.amoled,
      fontScale: fontScale ?? this.fontScale,
      conversationView: conversationView ?? this.conversationView,
      hideMediaNames: hideMediaNames ?? this.hideMediaNames,
      mediaThumbnail: mediaThumbnail ?? this.mediaThumbnail,
      conversationSort: conversationSort ?? this.conversationSort,
      conversationListMode: conversationListMode ?? this.conversationListMode,
      appStyle: appStyle ?? this.appStyle,
      customPaletteColor: clearCustomPaletteColor
          ? null
          : (customPaletteColor ?? this.customPaletteColor),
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
  static const _mediaThumbnailKey = 'settings.mediaThumbnail';
  static const _conversationSortKey = 'settings.conversationSort';
  static const _conversationListModeKey = 'settings.conversationListMode';
  static const _appStyleKey = 'settings.appStyle';
  static const _customPaletteKey = 'settings.customPaletteColor';

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AppSettings(
      themeMode: AppThemeMode.values[prefs.getInt(_themeModeKey) ?? 0],
      paletteIndex: prefs.getInt(_paletteKey) ?? 0,
      amoled: prefs.getBool(_amoledKey) ?? false,
      fontScale: prefs.getDouble(_fontScaleKey) ?? 1,
      conversationView:
          ConversationViewMode.values[prefs.getInt(_conversationViewKey) ?? 0],
      hideMediaNames: prefs.getBool(_hideMediaNamesKey) ?? true,
      mediaThumbnail: prefs.getBool(_mediaThumbnailKey) ?? true,
      conversationSort:
          ConversationSort.values[prefs.getInt(_conversationSortKey) ?? 0],
      conversationListMode: ConversationListMode
          .values[prefs.getInt(_conversationListModeKey) ?? 0],
      appStyle: AppStyle.values[(prefs.getInt(_appStyleKey) ?? 0).clamp(
        0,
        AppStyle.values.length - 1,
      )],
      customPaletteColor: prefs.getInt(_customPaletteKey),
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
    await prefs.setBool(_mediaThumbnailKey, settings.mediaThumbnail);
    await prefs.setInt(_conversationSortKey, settings.conversationSort.index);
    await prefs.setInt(
      _conversationListModeKey,
      settings.conversationListMode.index,
    );
    await prefs.setInt(_appStyleKey, settings.appStyle.index);
    if (settings.customPaletteColor == null) {
      await prefs.remove(_customPaletteKey);
    } else {
      await prefs.setInt(_customPaletteKey, settings.customPaletteColor!);
    }
  }
}
