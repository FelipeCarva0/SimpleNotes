import 'package:flutter/material.dart';

import '../repositories/settings_repository.dart';

abstract final class AppTheme {
  static const palettes = <Color>[
    Color(0xFF6750A4),
    Color(0xFF2563EB),
    Color(0xFF00897B),
    Color(0xFFB45309),
    Color(0xFFBE123C),
  ];

  // --- Cores medidas da identidade CARVOAK (item 3) ---
  //
  // Modo claro: fundo branco, texto/contorno marrom, destaques âmbar
  // e brasa. Modo escuro: fundo carvão, texto creme, destaques âmbar
  // e brasa. Os demais tons (containers, contornos, variantes) são
  // derivados destes quatro valores de cada modo.

  /// CARVOAK claro: fundo.
  static const carvoakLightSurface = Color(0xFFFFFFFF);

  /// CARVOAK claro: texto e contorno.
  static const carvoakLightOnSurface = Color(0xFF432212);

  /// CARVOAK claro: âmbar.
  static const carvoakLightAmber = Color(0xFFE99806);

  /// CARVOAK claro: brasa.
  static const carvoakLightEmber = Color(0xFFF16400);

  /// CARVOAK escuro: fundo.
  static const carvoakDarkSurface = Color(0xFF272425);

  /// CARVOAK escuro: texto.
  static const carvoakDarkOnSurface = Color(0xFFF8F2ED);

  /// CARVOAK escuro: âmbar.
  static const carvoakDarkAmber = Color(0xFFF89300);

  /// CARVOAK escuro: brasa.
  static const carvoakDarkEmber = Color(0xFFF56900);

  /// Esquema CARVOAK claro, explícito (não gerado por seed).
  static const _carvoakLightScheme = ColorScheme(
    brightness: Brightness.light,
    primary: carvoakLightAmber,
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFFCF0DA),
    onPrimaryContainer: carvoakLightOnSurface,
    secondary: carvoakLightEmber,
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFFDE8DA),
    onSecondaryContainer: carvoakLightOnSurface,
    tertiary: carvoakLightEmber,
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFFDE8DA),
    onTertiaryContainer: carvoakLightOnSurface,
    error: Color(0xFFB3261E),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFF9DEDC),
    onErrorContainer: Color(0xFF410E0B),
    surface: carvoakLightSurface,
    onSurface: carvoakLightOnSurface,
    surfaceDim: Color(0xFFEDE4DA),
    surfaceBright: Color(0xFFFFFFFF),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFFAF6F1),
    surfaceContainer: Color(0xFFF3EDE6),
    surfaceContainerHigh: Color(0xFFEBE3DA),
    surfaceContainerHighest: Color(0xFFE0D6CB),
    onSurfaceVariant: Color(0xFF6B4A2F),
    outline: Color(0xFF8A6D52),
    outlineVariant: Color(0xFFD8CBBD),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
    inverseSurface: carvoakLightOnSurface,
    onInverseSurface: Color(0xFFF8F2ED),
    inversePrimary: carvoakLightAmber,
    surfaceTint: carvoakLightAmber,
  );

  /// Esquema CARVOAK escuro, explícito (não gerado por seed).
  static const _carvoakDarkScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: carvoakDarkAmber,
    onPrimary: carvoakDarkSurface,
    primaryContainer: Color(0xFF6B3E00),
    onPrimaryContainer: Color(0xFFFFD9A0),
    secondary: carvoakDarkEmber,
    onSecondary: carvoakDarkSurface,
    secondaryContainer: Color(0xFF6B2A00),
    onSecondaryContainer: Color(0xFFFFC9A8),
    tertiary: carvoakDarkEmber,
    onTertiary: carvoakDarkSurface,
    tertiaryContainer: Color(0xFF6B2A00),
    onTertiaryContainer: Color(0xFFFFC9A8),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    errorContainer: Color(0xFF93000A),
    onErrorContainer: Color(0xFFFFDAD6),
    surface: carvoakDarkSurface,
    onSurface: carvoakDarkOnSurface,
    surfaceDim: Color(0xFF171515),
    surfaceBright: Color(0xFF3A3637),
    surfaceContainerLowest: Color(0xFF171515),
    surfaceContainerLow: Color(0xFF2E2B2C),
    surfaceContainer: Color(0xFF353233),
    surfaceContainerHigh: Color(0xFF403D3E),
    surfaceContainerHighest: Color(0xFF4B4849),
    onSurfaceVariant: Color(0xFFD8CFC7),
    outline: Color(0xFF8A7F78),
    outlineVariant: Color(0xFF4A4443),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
    inverseSurface: carvoakDarkOnSurface,
    onInverseSurface: carvoakDarkSurface,
    inversePrimary: carvoakLightAmber,
    surfaceTint: carvoakDarkAmber,
  );

  static ThemeData get light => lightWithPalette(const Color(0xFF6750A4));

  static ThemeData lightWithPalette([Color palette = const Color(0xFF6750A4)]) {
    return _build(
      ColorScheme.fromSeed(
        seedColor: palette,
        brightness: Brightness.light,
      ),
    );
  }

  /// Tema claro do estilo CARVOAK, com o esquema explícito acima.
  static ThemeData carvoakLight() => _build(_carvoakLightScheme);

  /// Tema escuro do estilo CARVOAK. Com AMOLED, o fundo vai para
  /// preto, como no tema escuro atual; no claro o AMOLED não tem
  /// efeito.
  static ThemeData carvoakDark({bool amoled = false}) {
    final scheme = amoled
        ? _carvoakDarkScheme.copyWith(surface: const Color(0xFF000000))
        : _carvoakDarkScheme;
    final lightTheme = carvoakLight();
    return lightTheme.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: lightTheme.appBarTheme.copyWith(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
      ),
      canvasColor: scheme.surface,
      dialogTheme: lightTheme.dialogTheme.copyWith(
        backgroundColor: scheme.surfaceContainerHigh,
      ),
      bottomSheetTheme: lightTheme.bottomSheetTheme.copyWith(
        backgroundColor: scheme.surface,
      ),
    );
  }

  /// Tema claro conforme o estilo escolhido: Padrão usa as paletas
  /// fixas (comportamento atual); CARVOAK usa o esquema explícito;
  /// Personalizado usa a cor da roda como seed e, sem cor definida,
  /// cai para o seed das paletas fixas.
  static ThemeData lightFor({
    AppStyle style = AppStyle.padrao,
    Color palette = const Color(0xFF6750A4),
    Color? customPalette,
  }) {
    switch (style) {
      case AppStyle.carvoak:
        return carvoakLight();
      case AppStyle.personalizado:
        return lightWithPalette(customPalette ?? palette);
      case AppStyle.padrao:
        return lightWithPalette(palette);
    }
  }

  /// Tema escuro conforme o estilo escolhido (mesma regra de
  /// [lightFor]; o AMOLED só afeta o modo escuro).
  static ThemeData darkFor({
    AppStyle style = AppStyle.padrao,
    Color palette = const Color(0xFF6750A4),
    Color? customPalette,
    bool amoled = false,
  }) {
    switch (style) {
      case AppStyle.carvoak:
        return carvoakDark(amoled: amoled);
      case AppStyle.personalizado:
        return dark(palette: customPalette ?? palette, amoled: amoled);
      case AppStyle.padrao:
        return dark(palette: palette, amoled: amoled);
    }
  }

  /// Monta o [ThemeData] a partir de um [ColorScheme]: os temas dos
  /// componentes são sempre os mesmos, qualquer que seja o esquema.
  static ThemeData _build(ColorScheme scheme) {
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: BorderSide(color: scheme.outlineVariant),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLow,
        border: outline,
        enabledBorder: outline,
        focusedBorder: outline.copyWith(
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
        errorBorder: outline.copyWith(
          borderSide: BorderSide(color: scheme.error),
        ),
        focusedErrorBorder: outline.copyWith(
          borderSide: BorderSide(color: scheme.error, width: 2),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLow,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: TextStyle(color: scheme.onInverseSurface),
        actionTextColor: scheme.inversePrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
      listTileTheme: const ListTileThemeData(
        contentPadding: EdgeInsets.symmetric(horizontal: 16),
        minVerticalPadding: 8,
      ),
    );
  }

  static ThemeData dark({
    Color palette = const Color(0xFF6750A4),
    bool amoled = false,
  }) {
    final scheme = ColorScheme.fromSeed(
      seedColor: palette,
      brightness: Brightness.dark,
      surface: amoled ? const Color(0xFF000000) : null,
    );
    final lightTheme = lightWithPalette(palette);
    return lightTheme.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      appBarTheme: lightTheme.appBarTheme.copyWith(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
      ),
      canvasColor: scheme.surface,
      dialogTheme: lightTheme.dialogTheme.copyWith(
        backgroundColor: scheme.surfaceContainerHigh,
      ),
      bottomSheetTheme: lightTheme.bottomSheetTheme.copyWith(
        backgroundColor: scheme.surface,
      ),
    );
  }
}
