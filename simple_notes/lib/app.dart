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
      // Área segura lateral na raiz, para todas as telas: na
      // horizontal os botões de navegação do Android (e o recorte
      // da câmera) ocupam uma borda lateral — direita ou esquerda,
      // conforme o lado para o qual o aparelho girou — e o app
      // desenhava embaixo deles, cortando cabeçalho, trilho de
      // ferramentas, balões e botão de enviar. O SafeArea aqui,
      // envolvendo o Navigator inteiro, reserva esse inset uma vez
      // só: telas, diálogos e folhas nascem dentro da área segura,
      // e os SafeArea internos recebem o padding já consumido (sem
      // inset dobrado). Topo e base ficam de fora: a barra de
      // status continua com o AppBar de cada tela e a base com o
      // teclado/barra inferior como já era. O fundo pinta até a
      // borda atrás dos botões; só conteúdo e controles recuam.
      // Mídia em foco imersivo esconde as barras do sistema, o
      // inset zera e a tela cheia continua tela cheia.
      builder: (context, child) => ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: TopScaffoldMessenger(
          child: SafeArea(
            top: false,
            bottom: false,
            child: BackgroundLoadingOverlay(
              child: MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(settings.fontScale)),
                child: SettingsRebuilder(
                  settings: settings,
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            ),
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

/// Reaplica a configuração na aplicação inteira, na hora.
///
/// Os textos da interface saem de tr(), que lê o idioma de um
/// campo estático ([AppStrings.currentCode]) e não cria
/// dependência de InheritedWidget; a tela inicial do
/// MaterialApp é `const` e as abas do IndexedStack e as rotas
/// empilhadas mantêm os elementos vivos. Sem isto, trocar o
/// idioma (ou tema/estilo/fonte) só reconstruía quem assina o
/// settingsProvider ou depende de Theme/MediaQuery — a barra
/// inferior e as telas já construídas ficavam no idioma
/// anterior, ou meio traduzidas ao entrar nelas.
///
/// Ao receber uma configuração nova, marca todos os elementos
/// abaixo para reconstruir no quadro seguinte. Os elementos são
/// os mesmos: estado, rolagem, edição em andamento e pilha de
/// navegação são preservados — só o build roda de novo, já com
/// a configuração nova valendo para todos.
class SettingsRebuilder extends StatefulWidget {
  final AppSettings settings;
  final Widget child;

  const SettingsRebuilder({
    super.key,
    required this.settings,
    required this.child,
  });

  @override
  State<SettingsRebuilder> createState() => _SettingsRebuilderState();
}

class _SettingsRebuilderState extends State<SettingsRebuilder> {
  bool _scheduled = false;

  @override
  void didUpdateWidget(SettingsRebuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.settings, widget.settings) || _scheduled) {
      return;
    }
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      void invalidate(Element element) {
        element.markNeedsBuild();
        element.visitChildElements(invalidate);
      }

      context.visitChildElements(invalidate);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
