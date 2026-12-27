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
    final padding = MediaQuery.of(context).padding;
    final topPadding = padding.top;
    // Largura útil dentro da área segura lateral da raiz (app.dart):
    // na horizontal os botões de navegação do Android ocupam uma
    // borda, e a geometria do aviso é porcentagem dessa largura
    // segura, não da tela inteira — senão o cartão encolhe e sai
    // do centro da metade direita. Este contexto fica acima do
    // SafeArea da raiz, então o padding aqui ainda é o do sistema;
    // o SnackBar em si é desenhado já dentro da área segura.
    final safeWidth = size.width - padding.left - padding.right;
    final isLandscape = size.width > size.height && size.width >= 560;
    // Flutuante com margem inferior calculada pra encostar no topo.
    // Na horizontal a reserva é menor: a altura é pouca e o aviso
    // tem que ficar colado no topo, não no meio da tela.
    final bottomMargin = (size.height - topPadding - (isLandscape ? 76 : 140))
        .clamp(16.0, size.height);
    return super.showSnackBar(
      SnackBar(
        content: isLandscape
            ? _LandscapeNotice(
                content: snackBar.content,
                action: snackBar.action,
                showCloseIcon: snackBar.showCloseIcon ?? false,
                backgroundColor: snackBar.backgroundColor,
                shape: snackBar.shape,
                elevation: snackBar.elevation,
                closeIconColor: snackBar.closeIconColor,
                onAction: () => hideCurrentSnackBar(
                  reason: SnackBarClosedReason.action,
                ),
                onClose: () => hideCurrentSnackBar(
                  reason: SnackBarClosedReason.dismiss,
                ),
              )
            : snackBar.content,
        action: isLandscape ? null : snackBar.action,
        // Teto de 4 segundos pra qualquer aviso.
        duration: snackBar.duration > const Duration(seconds: 4)
            ? const Duration(seconds: 4)
            : snackBar.duration,
        // Na horizontal o cartão visível é desenhado dentro do
        // conteúdo (fundo transparente aqui) para poder entrar da
        // direita para a esquerda; o SnackBar continua cuidando de
        // duração, fila e arrastar para dispensar.
        backgroundColor:
            isLandscape ? Colors.transparent : snackBar.backgroundColor,
        elevation: isLandscape ? 0 : snackBar.elevation,
        shape: isLandscape
            ? const RoundedRectangleBorder()
            : snackBar.shape,
        behavior: SnackBarBehavior.floating,
        // Horizontal: aviso centrado na metade direita, ocupando
        // 27,5% da largura segura (margens 61,25% + 11,25% dela).
        margin: isLandscape
            ? EdgeInsets.only(
                left: safeWidth * 0.6125,
                right: safeWidth * 0.1125,
                bottom: bottomMargin,
              )
            : EdgeInsets.only(left: 16, right: 16, bottom: bottomMargin),
        padding: isLandscape ? EdgeInsets.zero : snackBar.padding,
        width: isLandscape ? null : snackBar.width,
        showCloseIcon: isLandscape ? false : snackBar.showCloseIcon,
        closeIconColor: snackBar.closeIconColor,
        onVisible: snackBar.onVisible,
        dismissDirection: DismissDirection.horizontal,
        clipBehavior: snackBar.clipBehavior,
        hitTestBehavior: snackBar.hitTestBehavior,
      ),
      // Sem a animação vertical padrão na horizontal: quem anima
      // é o cartão, da direita para a esquerda.
      snackBarAnimationStyle: isLandscape
          ? const AnimationStyle(
              duration: Duration.zero,
              reverseDuration: Duration.zero,
            )
          : snackBarAnimationStyle,
    );
  }
}

/// Cartão do aviso na horizontal: mesmo visual do SnackBar do tema,
/// entrando da direita para a esquerda até o centro da metade
/// direita da tela.
class _LandscapeNotice extends StatelessWidget {
  final Widget content;
  final SnackBarAction? action;
  final bool showCloseIcon;
  final Color? backgroundColor;
  final ShapeBorder? shape;
  final double? elevation;
  final Color? closeIconColor;
  final VoidCallback onAction;
  final VoidCallback onClose;

  const _LandscapeNotice({
    required this.content,
    required this.action,
    required this.showCloseIcon,
    required this.backgroundColor,
    required this.shape,
    required this.elevation,
    required this.closeIconColor,
    required this.onAction,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snackTheme = theme.snackBarTheme;
    return TweenAnimationBuilder<Offset>(
      tween: Tween(begin: const Offset(1.6, 0), end: Offset.zero),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      builder: (context, offset, child) =>
          FractionalTranslation(translation: offset, child: child),
      child: Material(
        color: backgroundColor ??
            snackTheme.backgroundColor ??
            theme.colorScheme.inverseSurface,
        elevation: elevation ?? snackTheme.elevation ?? 6,
        shape: shape ??
            snackTheme.shape ??
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          child: Row(
            children: [
              Expanded(
                child: DefaultTextStyle.merge(
                  style: snackTheme.contentTextStyle ??
                      TextStyle(color: theme.colorScheme.onInverseSurface),
                  child: content,
                ),
              ),
              if (action != null)
                TextButton(
                  onPressed: () {
                    action!.onPressed();
                    onAction();
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: action!.textColor ??
                        snackTheme.actionTextColor ??
                        theme.colorScheme.inversePrimary,
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(action!.label),
                ),
              if (showCloseIcon)
                IconButton(
                  onPressed: onClose,
                  icon: const Icon(Icons.close, size: 20),
                  color: closeIconColor ??
                      snackTheme.closeIconColor ??
                      theme.colorScheme.onInverseSurface,
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
