import 'dart:convert';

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

/// Idioma da interface: sistema segue o aparelho; os demais fixam
/// português ou inglês.
enum AppLanguage { system, portugues, english, espanhol, frances }

/// Elementos que o estilo Personalizado deixa colorir um a um,
/// só pela roda de cores.
enum CustomStyleElement { fundo, texto, botao, balao, destaque }

/// Um estilo personalizado salvo pelo usuário: nome + cor (ARGB)
/// de cada elemento que ele mexeu. Elemento sem cor usa a cor
/// derivada da base do tema. Vários estilos podem existir salvos,
/// mas só um fica ativo por vez
/// ([AppSettings.activeCustomStyleId]).
class CustomStyle {
  final String id;
  final String name;
  final Map<CustomStyleElement, int> colors;

  const CustomStyle({required this.id, required this.name, this.colors = const {}});

  CustomStyle copyWith({String? name, Map<CustomStyleElement, int>? colors}) {
    return CustomStyle(id: id, name: name ?? this.name, colors: colors ?? this.colors);
  }

  CustomStyle withColor(CustomStyleElement element, int argb) {
    return copyWith(colors: {...colors, element: argb});
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'colors': {for (final e in colors.entries) e.key.name: e.value},
  };

  static CustomStyle? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final name = raw['name'];
    if (id is! String || name is! String) return null;
    final colors = <CustomStyleElement, int>{};
    final rawColors = raw['colors'];
    if (rawColors is Map) {
      for (final element in CustomStyleElement.values) {
        final value = rawColors[element.name];
        if (value is int) colors[element] = value;
      }
    }
    return CustomStyle(id: id, name: name, colors: colors);
  }
}

class AppSettings {
  final AppThemeMode themeMode;
  final int paletteIndex;
  final bool amoled;
  final double fontScale;
  final ConversationViewMode conversationView;

  /// Nome da mídia (foto, vídeo, folha e áudio): ligado, a nota
  /// não mostra o nome do arquivo (foto/vídeo/folha ficam só com a
  /// prévia ou o rótulo genérico no Caderno compacto; o áudio mostra
  /// a faixa de barrinhas no lugar do nome). O padrão é LIGADO:
  /// instalação nova nasce com os nomes ocultos. Quem já tem valor
  /// salvo mantém o seu.
  final bool hideMediaNames;

  /// Mídia em miniatura: ligado, foto, vídeo e folha aparecem com a
  /// prévia na nota (no Caderno, prévia grande no fluxo do
  /// texto, visível sem abrir); desligado, foto e vídeo viram só o
  /// ícone do arquivo e a folha fica na miniatura pequena. Vale para
  /// os dois modos de visualização (Padrão e Caderno). O padrão é
  /// ligado: o Padrão continua como sempre foi.
  final bool mediaThumbnail;
  final ConversationSort conversationSort;

  /// Exibição das notas na Home: o padrão é GRADE (instalação
  /// nova e quem nunca escolheu). Quem já escolheu lista, grade
  /// ou detalhes mantém o valor salvo.
  final ConversationListMode conversationListMode;
  final AppStyle appStyle;

  /// Cor personalizada da roda (item 2b), como valor ARGB (`Color.value`).
  /// Nula quando o usuário nunca escolheu uma: o estilo Personalizado
  /// então cai para o seed das paletas fixas, sem quebrar.
  final int? customPaletteColor;

  /// Idioma escolhido (padrão: seguir o sistema).
  final AppLanguage language;

  /// Estilos personalizados salvos; só o de
  /// [activeCustomStyleId] está ativo.
  final List<CustomStyle> customStyles;
  final String? activeCustomStyleId;

  const AppSettings({
    this.themeMode = AppThemeMode.system,
    this.paletteIndex = 0,
    this.amoled = false,
    this.fontScale = 1,
    this.conversationView = ConversationViewMode.standard,
    this.hideMediaNames = true,
    this.mediaThumbnail = true,
    this.conversationSort = ConversationSort.activity,
    this.conversationListMode = ConversationListMode.grid,
    this.appStyle = AppStyle.padrao,
    this.customPaletteColor,
    this.language = AppLanguage.system,
    this.customStyles = const [],
    this.activeCustomStyleId,
  });

  /// Estilo personalizado ativo, se houver um válido.
  CustomStyle? get activeCustomStyle {
    for (final style in customStyles) {
      if (style.id == activeCustomStyleId) return style;
    }
    return customStyles.isEmpty ? null : customStyles.first;
  }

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
    AppLanguage? language,
    List<CustomStyle>? customStyles,
    String? activeCustomStyleId,
    bool clearActiveCustomStyleId = false,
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
      language: language ?? this.language,
      customStyles: customStyles ?? this.customStyles,
      activeCustomStyleId: clearActiveCustomStyleId
          ? null
          : (activeCustomStyleId ?? this.activeCustomStyleId),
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
  static const _languageKey = 'settings.language';
  static const _customStylesKey = 'settings.customStyles';
  static const _activeCustomStyleKey = 'settings.activeCustomStyleId';

  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    final customPaletteColor = prefs.getInt(_customPaletteKey);
    var customStyles = <CustomStyle>[];
    final rawStyles = prefs.getString(_customStylesKey);
    if (rawStyles != null) {
      try {
        final decoded = jsonDecode(rawStyles);
        if (decoded is List) {
          customStyles = decoded
              .map(CustomStyle.fromJson)
              .whereType<CustomStyle>()
              .toList();
        }
      } catch (_) {
        customStyles = <CustomStyle>[];
      }
    }
    // Migração: a antiga cor personalizada única vira o botão do
    // primeiro estilo salvo, para ninguém perder a cor escolhida.
    if (customStyles.isEmpty && customPaletteColor != null) {
      customStyles = [
        CustomStyle(
          id: 'migrado',
          name: 'Meu estilo',
          colors: {CustomStyleElement.botao: customPaletteColor},
        ),
      ];
    }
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
      // Sem valor salvo (nunca escolheu): grade é o padrão.
      // Valor salvo é a escolha do usuário e é mantido.
      conversationListMode: ConversationListMode.values[
          prefs.getInt(_conversationListModeKey) ??
              ConversationListMode.grid.index],
      appStyle: AppStyle.values[(prefs.getInt(_appStyleKey) ?? 0).clamp(
        0,
        AppStyle.values.length - 1,
      )],
      customPaletteColor: customPaletteColor,
      language: AppLanguage.values[(prefs.getInt(_languageKey) ?? 0).clamp(
        0,
        AppLanguage.values.length - 1,
      )],
      customStyles: customStyles,
      activeCustomStyleId:
          prefs.getString(_activeCustomStyleKey) ??
          (customStyles.isEmpty ? null : customStyles.first.id),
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
    await prefs.setInt(_languageKey, settings.language.index);
    await prefs.setString(
      _customStylesKey,
      jsonEncode(settings.customStyles.map((s) => s.toJson()).toList()),
    );
    if (settings.activeCustomStyleId == null) {
      await prefs.remove(_activeCustomStyleKey);
    } else {
      await prefs.setString(
        _activeCustomStyleKey,
        settings.activeCustomStyleId!,
      );
    }
  }
}
