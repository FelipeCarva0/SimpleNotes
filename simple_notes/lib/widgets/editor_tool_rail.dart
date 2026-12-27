import 'package:flutter/material.dart';

/// Padrão único de ferramentas dos editores na horizontal
/// (imagem, vídeo e Folha): trilho na borda DIREITA da tela,
/// largura de 76 na fonte normal (cresce com a fonte do usuário,
/// até 1,8x, para o rótulo não cortar), fundo
/// `surfaceContainerLow` (o mesmo do
/// cabeçalho padrão) com divisória `outlineVariant` à esquerda,
/// ícones com rótulo curto abaixo e rolagem vertical quando os
/// itens não cabem na altura (fonte grande incluída: o rótulo
/// quebra em até duas linhas e o trilho rola, nada estoura).
///
/// O cabeçalho padrão (`standardFormAppBar`) continua no topo e o
/// conteúdo editável ocupa todo o resto à esquerda, sem ser
/// coberto: quem usa monta `Row[Expanded(conteúdo), painel?,
/// EditorToolRail]`, só na horizontal do app
/// (`width > height && width >= 560`); na vertical nada muda.
///
/// Painéis secundários (paleta, espessura, opções de corte etc.)
/// abrem como faixa junto ao trilho, à esquerda dele, com
/// [EditorRailSidePanel] — fechável, nunca cobrindo o conteúdo
/// de forma permanente.
class EditorToolRail extends StatelessWidget {
  /// Itens do trilho, de cima para baixo: [EditorRailButton]s e
  /// [EditorRailDivider]s, na ordem das ferramentas da tela.
  final List<Widget> children;

  /// Item fixo no fim do trilho, fora da rolagem (ex.: o botão
  /// que abre/fecha a faixa de opções): continua visível mesmo
  /// quando as ferramentas rolam. Ganha uma divisória acima.
  final Widget? footer;

  /// Largura fixa do trilho. O padrão do padrão é 76; só mudar
  /// se o conteúdo da tela pedir, declarando o porquê no uso.
  final double width;

  const EditorToolRail({
    super.key,
    required this.children,
    this.footer,
    this.width = 76,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Fonte maior pede trilho mais largo: em 76 fixos o rótulo
    // ("Desenhar", "Borracha") quebrava no meio da palavra e
    // caía em reticências. Na fonte normal continua 76.
    final fontScale = MediaQuery.textScalerOf(context).scale(1);
    return Container(
      width: width * fontScale.clamp(1.0, 1.8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(left: BorderSide(color: scheme.outlineVariant)),
      ),
      // Borda direita da área segura: o inset lateral (botões de
      // navegação do Android na horizontal, recorte da câmera) já
      // foi reservado uma vez na raiz (app.dart), fora da largura
      // fixa do trilho. SafeArea lateral aqui dentro consumiria o
      // inset dos 76 do trilho e espremeria os ícones — foi o
      // corte visto no aparelho. Só a base continua local; o topo
      // já está abaixo do cabeçalho padrão.
      child: SafeArea(
        left: false,
        right: false,
        top: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(6, 8, 6, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
            if (footer != null) ...[
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 6),
                child: EditorRailDivider(),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
                child: footer,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Botão do trilho: ícone com rótulo curto abaixo, alvo de toque
/// de pelo menos 52 de altura. Selecionado ganha o fundo
/// `secondaryContainer` (o mesmo destaque do trilho de navegação
/// do app); desabilitado apaga ícone e rótulo. [tooltip] guarda o
/// nome completo quando o rótulo é a forma curta.
class EditorRailButton extends StatelessWidget {
  /// Ícone já montado (permite `RotatedBox`, ponto de cor etc.);
  /// a cor é aplicada pelo botão via `IconTheme`.
  final Widget icon;

  /// Rótulo curto sob o ícone; quebra em até três linhas
  /// (a borracha da Folha já usa duas: nome + modo).
  final String label;

  /// Nome completo da ação (toque longo); omitir se [label] já é
  /// o nome inteiro.
  final String? tooltip;

  final bool selected;

  /// `null` desabilita, como nos botões do Material.
  final VoidCallback? onPressed;

  const EditorRailButton({
    super.key,
    required this.icon,
    required this.label,
    this.tooltip,
    this.selected = false,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = onPressed != null;
    final foreground = !enabled
        ? scheme.onSurface.withValues(alpha: 0.38)
        : selected
        ? scheme.onSecondaryContainer
        : scheme.onSurfaceVariant;
    Widget button = Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      label: tooltip ?? label,
      onTap: onPressed,
      child: ExcludeSemantics(
        child: Material(
          color: selected ? scheme.secondaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 2,
                  vertical: 6,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconTheme(
                      data: IconThemeData(color: foreground, size: 24),
                      child: icon,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: foreground,
                        fontWeight: selected ? FontWeight.bold : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final tip = tooltip;
    if (tip != null) {
      button = Tooltip(message: tip, child: button);
    }
    return Padding(padding: const EdgeInsets.only(bottom: 4), child: button);
  }
}

/// Divisória horizontal entre grupos de ferramentas do trilho.
class EditorRailDivider extends StatelessWidget {
  const EditorRailDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 16,
      indent: 10,
      endIndent: 10,
      color: Theme.of(context).colorScheme.outlineVariant,
    );
  }
}

/// Faixa de opções secundárias junto ao trilho, à esquerda dele:
/// largura padrão 184 na fonte normal (cresce com a fonte, até
/// 1,3x, para paleta/espessura/slider não espremerem), mesmo
/// fundo/divisória do trilho e
/// rolagem vertical própria, para fonte grande e altura curta
/// não estourarem. É fechável por quem usa (botão no trilho ou
/// no próprio painel); enquanto aberta, o conteúdo encolhe à
/// esquerda em vez de ficar coberto.
class EditorRailSidePanel extends StatelessWidget {
  final Widget child;

  /// Largura fixa da faixa. O padrão do padrão é 184; só mudar
  /// se o conteúdo da tela pedir, declarando o porquê no uso.
  final double width;

  const EditorRailSidePanel({
    super.key,
    required this.child,
    this.width = 184,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fontScale = MediaQuery.textScalerOf(context).scale(1);
    return Container(
      width: width * fontScale.clamp(1.0, 1.3),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(left: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SafeArea(
        left: false,
        right: false,
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: child,
        ),
      ),
    );
  }
}
