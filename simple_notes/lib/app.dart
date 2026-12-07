import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'screens/home_screen.dart';
import 'theme/app_theme.dart';
import 'widgets/lock_on_background.dart';
import 'widgets/lost_capture_gate.dart';
import 'widgets/share_receiver_gate.dart';
import 'widgets/open_with_gate.dart';
import 'widgets/calendar_notification_gate.dart';

class ArquivoApp extends StatelessWidget {
  const ArquivoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Arquivo',
      locale: const Locale('pt', 'BR'),
      supportedLocales: const [Locale('pt', 'BR'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: AppTheme.light,
      home: const LockOnBackground(
        child: CalendarNotificationGate(
          child: LostCaptureGate(
            child: ShareReceiverGate(
              child: OpenWithGate(child: HomeScreen()),
            ),
          ),
        ),
      ),
    );
  }
}
