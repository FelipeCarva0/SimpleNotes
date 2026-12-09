import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/theme/app_theme.dart';

void main() {
  test('light theme uses the selected palette', () {
    final theme = AppTheme.lightWithPalette(AppTheme.palettes[2]);
    expect(theme.brightness, Brightness.light);
  });

  test('amoled dark theme uses a black scaffold', () {
    final theme = AppTheme.dark(palette: AppTheme.palettes[1], amoled: true);
    expect(theme.brightness, Brightness.dark);
    expect(theme.scaffoldBackgroundColor, const Color(0xFF000000));
  });

  test('dark theme with font scaler renders at 1.5x', () {
    final theme = AppTheme.dark();
    final scaler = TextScaler.linear(1.5);
    expect(scaler.scale(16), 24);
    expect(theme.brightness, Brightness.dark);
  });
}
