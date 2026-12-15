import 'package:flutter/material.dart';

/// Avisos (SnackBar) no topo da tela, com o mesmo estilo e
/// comportamento de sempre: só muda a posição. Intercepta o
/// ScaffoldMessenger e reposiciona cada SnackBar existente.
/// Mata o aviso ao trocar de tela: aviso de uma tela só aparece
/// nela.
class TopNoticeRouteObserver extends NavigatorObserver {
  // Só troca de tela (PageRoute) mata o aviso. Diálogo, folha
  // inferior e menu são PopupRoute sobre a mesma tela: abrir ou
  // fechar um deles não é trocar de tela — inclusive há avisos
  // mostrados de dentro de uma folha que fecha logo em seguida
  // (ex.: "tag reutilizada"), e eles têm que sobreviver ao
  // fechamento pra serem vistos na tela de baixo.
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _kill();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _kill();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute is PageRoute || oldRoute is PageRoute) _kill();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) _kill();
  }

  void _kill() {
    final context = navigator?.context;
    if (context != null) {
      // clearSnackBars, não hideCurrentSnackBar: esconder só o
      // atual deixava os avisos enfileirados aparecerem depois,
      // já na tela nova.
      ScaffoldMessenger.of(context).clearSnackBars();
    }
  }
}

class TopScaffoldMessenger extends ScaffoldMessenger {
  const TopScaffoldMessenger({super.key, required super.child});

  @override
  ScaffoldMessengerState createState() => _TopScaffoldMessengerState();
}

class _TopScaffoldMessengerState extends ScaffoldMessengerState {
  @override
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showSnackBar(
    SnackBar snackBar, {
    AnimationStyle? snackBarAnimationStyle,
  }) {
    final size = MediaQuery.of(context).size;
    final topPadding = MediaQuery.of(context).padding.top;
    // Flutuante com margem inferior calculada pra encostar no topo.
    final bottomMargin = (size.height - topPadding - 140).clamp(
      16.0,
      size.height,
    );
    return super.showSnackBar(
      SnackBar(
        content: snackBar.content,
        action: snackBar.action,
        // Teto de 4 segundos pra qualquer aviso.
        duration: snackBar.duration > const Duration(seconds: 4)
            ? const Duration(seconds: 4)
            : snackBar.duration,
        backgroundColor: snackBar.backgroundColor,
        elevation: snackBar.elevation,
        shape: snackBar.shape,
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.only(left: 16, right: 16, bottom: bottomMargin),
        padding: snackBar.padding,
        width: snackBar.width,
        showCloseIcon: snackBar.showCloseIcon,
        closeIconColor: snackBar.closeIconColor,
        onVisible: snackBar.onVisible,
        dismissDirection: DismissDirection.horizontal,
        clipBehavior: snackBar.clipBehavior,
        hitTestBehavior: snackBar.hitTestBehavior,
      ),
      snackBarAnimationStyle: snackBarAnimationStyle,
    );
  }
}
