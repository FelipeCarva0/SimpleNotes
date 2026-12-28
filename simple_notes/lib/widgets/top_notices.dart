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
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5);
    // Em fonte muito grande o cartão próprio também vale na
    // vertical: o SnackBar comum põe a ação ao lado do texto e o
    // conjunto estourava a largura; no cartão a ação desce para
    // baixo do texto.
    final customCard = isLandscape || scale > 1.8;
    // Reserva de altura do cartão: a de sempre (76 na horizontal,
    // 140 na vertical), crescendo com a estimativa do texto quebrado
    // em fonte grande — sem isso o cartão alto saía pelo topo da
    // tela. O teto mantém o cartão inteiro dentro da tela.
    final baseReserve = isLandscape ? 76.0 : 140.0;
    final estimated = _estimatedNoticeHeight(
      snackBar,
      cardWidth: isLandscape ? safeWidth * 0.275 : safeWidth - 32,
      scale: scale,
      stackedAction: customCard && scale > 1.6,
    );
    final reserve = (estimated + 8 > baseReserve ? estimated + 8 : baseReserve)
        .clamp(
          0.0,
          (size.height - topPadding - 16).clamp(0.0, size.height),
        );
    // Flutuante com margem inferior calculada pra encostar no topo.
    // Na horizontal a reserva é menor: a altura é pouca e o aviso
    // tem que ficar colado no topo, não no meio da tela.
    final bottomMargin =
        (size.height - topPadding - reserve).clamp(16.0, size.height);
    return super.showSnackBar(
      SnackBar(
        content: customCard
            ? _NoticeCard(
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
        action: customCard ? null : snackBar.action,
        // Teto de 4 segundos pra qualquer aviso.
        duration: snackBar.duration > const Duration(seconds: 4)
            ? const Duration(seconds: 4)
            : snackBar.duration,
        // Aviso com ação (ex.: "Itens movidos para o envelope." +
        // Desfazer) não vence sozinho no Flutter atual: sem isto
        // ele fica na tela até ser dispensado, ignorando a duração
        // e o teto acima. Aqui todo aviso vence no timer.
        persist: false,
        // Na horizontal o cartão visível é desenhado dentro do
        // conteúdo (fundo transparente aqui) para poder entrar da
        // direita para a esquerda; o SnackBar continua cuidando de
        // duração, fila e arrastar para dispensar.
        backgroundColor:
            customCard ? Colors.transparent : snackBar.backgroundColor,
        elevation: customCard ? 0 : snackBar.elevation,
        shape: customCard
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
        padding: customCard ? EdgeInsets.zero : snackBar.padding,
        width: customCard ? null : snackBar.width,
        showCloseIcon: customCard ? false : snackBar.showCloseIcon,
        closeIconColor: snackBar.closeIconColor,
        onVisible: snackBar.onVisible,
        dismissDirection: DismissDirection.horizontal,
        clipBehavior: snackBar.clipBehavior,
        hitTestBehavior: snackBar.hitTestBehavior,
      ),
      // Sem a animação vertical padrão na horizontal: quem anima
      // é o cartão, da direita para a esquerda.
      snackBarAnimationStyle: customCard
          ? const AnimationStyle(
              duration: Duration.zero,
              reverseDuration: Duration.zero,
            )
          : snackBarAnimationStyle,
    );
  }
}

/// Estimativa da altura do cartão do aviso, para a reserva do
/// topo acompanhar a fonte: texto quebrado na largura do cartão
/// (bodyMedium ~14 px, caractere médio ~7 px na escala 1) mais os
/// respiros e, quando empilhada, a linha da ação. Conteúdo que não
/// é Text simples cai numa estimativa de duas linhas escaladas.
double _estimatedNoticeHeight(
  SnackBar snackBar, {
  required double cardWidth,
  required double scale,
  required bool stackedAction,
}) {
  final content = snackBar.content;
  final text = content is Text ? (content.data ?? '') : '';
  var available = cardWidth - 24;
  if (!stackedAction && snackBar.action != null) {
    available -= snackBar.action!.label.length * 7 * scale + 32;
  }
  if (snackBar.showCloseIcon ?? false) available -= 48;
  if (available < 60) available = 60;
  final charsPerLine = available / (7 * scale);
  final lines = text.isEmpty
      ? 2
      : (text.length / charsPerLine).ceil().clamp(1, 8);
  var height = lines * 20 * scale + 24;
  if (stackedAction && snackBar.action != null) {
    height += 21 * scale + 22;
  }
  return height;
}

/// Cartão do aviso: mesmo visual do SnackBar do tema, entrando da
/// direita para a esquerda. Na horizontal fica centrado na metade
/// direita da tela (27,5% da largura segura); na vertical só
/// aparece em fonte muito grande, com a ação embaixo do texto.
class _NoticeCard extends StatelessWidget {
  final Widget content;
  final SnackBarAction? action;
  final bool showCloseIcon;
  final Color? backgroundColor;
  final ShapeBorder? shape;
  final double? elevation;
  final Color? closeIconColor;
  final VoidCallback onAction;
  final VoidCallback onClose;

  const _NoticeCard({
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
        // Teto de altura com rolagem: aviso longo em fonte máxima
        // na horizontal não cabe inteiro na tela; rola dentro do
        // cartão em vez de sair pelo topo.
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (MediaQuery.sizeOf(context).height -
                    MediaQuery.paddingOf(context).top -
                    16)
                .clamp(80.0, MediaQuery.sizeOf(context).height),
          ),
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Builder(
                builder: (context) {
                  final scale = MediaQuery.textScalerOf(context).scale(1);
                      final text = DefaultTextStyle.merge(
                        style: snackTheme.contentTextStyle ??
                            TextStyle(color: theme.colorScheme.onInverseSurface),
                        child: content,
                      );
                      final actionButton = action == null
                          ? null
                          : TextButton(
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
                        );
                  final closeButton = !showCloseIcon
                      ? null
                      : IconButton(
                          onPressed: onClose,
                          icon: const Icon(Icons.close, size: 20),
                          color: closeIconColor ??
                              snackTheme.closeIconColor ??
                              theme.colorScheme.onInverseSurface,
                          visualDensity: VisualDensity.compact,
                        );
                  // Em fonte grande a ação desce para baixo do texto:
                  // ao lado, ela espremia a mensagem do cartão estreito
                  // (27,5% da largura) até virar uma coluna de palavras.
                  if (scale > 1.6 && (actionButton != null || closeButton != null)) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        text,
                        Wrap(
                          alignment: WrapAlignment.end,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ?actionButton,
                            ?closeButton,
                          ],
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: text),
                      ?actionButton,
                      ?closeButton,
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
