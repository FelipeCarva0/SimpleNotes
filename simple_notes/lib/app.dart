import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'l10n/app_strings.dart';
import 'providers/settings_provider.dart';
import 'repositories/settings_repository.dart';
import 'theme/app_theme.dart';
import 'widgets/lock_on_background.dart';
import 'widgets/top_notices.dart';
import 'widgets/background_loading.dart';
import 'widgets/lost_capture_gate.dart';
import 'widgets/share_receiver_gate.dart';
import 'widgets/open_with_gate.dart';
import 'widgets/calendar_notification_gate.dart';
import 'screens/main_shell.dart';

class EnveloNotesApp extends ConsumerWidget {
  const EnveloNotesApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    AppStrings.currentCode = AppStrings.of(settings.language).code;
    final palette = AppTheme
        .palettes[settings.paletteIndex.clamp(0, AppTheme.palettes.length - 1)];
    final customPalette = settings.customPaletteColor == null
        ? null
        : Color(settings.customPaletteColor!);
    final themeMode = settings.themeMode == AppThemeMode.light
        ? ThemeMode.light
        : settings.themeMode == AppThemeMode.dark
        ? ThemeMode.dark
        : ThemeMode.system;
    return MaterialApp(
      navigatorObservers: [TopNoticeRouteObserver()],
      title: 'Envelo Notes',
      locale: switch (settings.language) {
        AppLanguage.portugues => const Locale('pt', 'BR'),
        AppLanguage.english => const Locale('en', 'US'),
        AppLanguage.espanhol => const Locale('es'),
        AppLanguage.frances => const Locale('fr'),
        AppLanguage.system => null,
      },
      supportedLocales: const [Locale('pt', 'BR'), Locale('en', 'US'), Locale('es'), Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: AppTheme.lightFor(
        style: settings.appStyle,
        palette: palette,
        customPalette: customPalette,
        customStyle: settings.activeCustomStyle,
      ),
      darkTheme: AppTheme.darkFor(
        style: settings.appStyle,
        palette: palette,
        customPalette: customPalette,
        customStyle: settings.activeCustomStyle,
        amoled: settings.amoled,
      ),
      themeMode: themeMode,
      builder: (context, child) => TopScaffoldMessenger(
        child: BackgroundLoadingOverlay(
          child: MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(settings.fontScale)),
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      ),
      home: const LockOnBackground(
        child: CalendarNotificationGate(
          child: LostCaptureGate(
            child: ShareReceiverGate(child: OpenWithGate(child: MainShell())),
          ),
        ),
      ),
    );
  }
}
