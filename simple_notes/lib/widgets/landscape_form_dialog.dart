import 'package:flutter/material.dart';

/// Cabeçalho padrão dos formulários: ícone da função, título e
/// ações (Cancelar + confirmar) sempre no mesmo lugar e com o
/// mesmo visual, em qualquer formulário do app, nas duas
/// orientações.
///
/// Não é um AppBar de verdade: AppBar dentro do título de um
/// diálogo recebe altura ilimitada e quebra o layout ("RenderFlex
/// children have non-zero flex but incoming height constraints are
/// unbounded"). É uma faixa com o mesmo visual, que serve tanto de
/// título de diálogo quanto de barra do topo de tela cheia (por
/// isso implementa PreferredSizeWidget).
///
/// Fonte grande: em fonte normal a faixa tem os 53 px de sempre,
/// numa linha só. Acima de ~120% as ações descem para uma segunda
/// linha (alinhadas à direita, quebrando com Wrap se nem assim
/// couberem) e o título ganha a largura inteira, quebrando em até
/// 3 linhas — antes título e Cancelar/Salvar disputavam a mesma
/// linha de 53 px e o título virava reticências ou a linha
/// estourava. Sem ações (diálogo de confirmação), o título também
/// quebra em até 3 linhas e a faixa cresce com ele.
class StandardFormHeader extends StatelessWidget
    implements PreferredSizeWidget {
  final Widget title;
  final IconData icon;
  final List<Widget> actions;

  const StandardFormHeader({
    super.key,
    required this.title,
    required this.icon,
    required this.actions,
  });

  /// Sem contexto não dá para saber a escala da fonte: quem usa
  /// como barra de tela passa por [standardFormAppBar], que calcula
  /// a altura real. Este valor é o da fonte normal.
  @override
  Size get preferredSize => const Size.fromHeight(53);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final stacked = actions.isNotEmpty && scale > 1.2;
    final iconBox = Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        icon,
        size: 18,
        color: scheme.onPrimaryContainer,
      ),
    );
    final titleWidget = Expanded(
      child: DefaultTextStyle.merge(
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: scheme.onSurface,
        ),
        // Com ações na mesma linha (fonte normal) o título segue
        // de uma linha com reticências, como sempre; com as ações
        // embaixo ou sem ações, ele quebra em até 3 linhas.
        maxLines: actions.isEmpty || stacked ? 3 : 1,
        overflow: TextOverflow.ellipsis,
        child: title,
      ),
    );
    return Container(
      constraints: BoxConstraints(
        minHeight: standardFormHeaderHeight(
          context,
          hasActions: actions.isNotEmpty,
          titleText: title is Text ? (title as Text).data : null,
        ),
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      padding: EdgeInsets.fromLTRB(16, stacked ? 8 : 4, 12, stacked ? 8 : 4),
      child: stacked
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    iconBox,
                    const SizedBox(width: 12),
                    titleWidget,
                  ],
                ),
                const SizedBox(height: 4),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 4,
                  children: actions,
                ),
              ],
            )
          : Row(
              children: [
                iconBox,
                const SizedBox(width: 12),
                titleWidget,
                ...actions,
              ],
            ),
    );
  }
}

/// Altura que o cabeçalho padrão ocupa na escala de fonte atual:
/// 53 em fonte normal, crescendo com o título quebrado e com a
/// linha de ações em fonte grande. É estimativa (o título pode ser
/// qualquer widget): em diálogo ela é só altura mínima e a faixa
/// cresce além dela se precisar; como barra de tela ela vira o
/// `preferredSize`, por isso leva uma folga quando a fonte cresce.
double standardFormHeaderHeight(
  BuildContext context, {
  required bool hasActions,
  String? titleText,
}) {
  final scale = MediaQuery.textScalerOf(context).scale(1);
  if (scale <= 1) return 53;
  final width = MediaQuery.sizeOf(context).width;
  final stacked = hasActions && scale > 1.2;
  // Linhas do título: com ações na mesma linha é 1; senão estima
  // pelo comprimento (titleMedium ~16 px, caractere médio ~8,8 px
  // na escala 1, com folga para a quebra por palavras).
  final int titleLines;
  if (hasActions && !stacked) {
    titleLines = 1;
  } else if (titleText == null || titleText.isEmpty) {
    titleLines = scale > 1.2 ? 2 : 1;
  } else {
    final available = (width - 72).clamp(80.0, double.infinity);
    titleLines = (titleText.length * 8.8 * scale * 1.15 / available)
        .ceil()
        .clamp(1, 3);
  }
  final titleHeight = titleLines * 25 * scale;
  final actionsHeight = hasActions ? (21 * scale + 22) : 0.0;
  if (stacked) {
    // Título + linha de ações; em tela estreita com fonte enorme
    // as ações podem quebrar em duas linhas do Wrap.
    final wrapExtra = width < 360 && scale > 2 ? actionsHeight + 4 : 0.0;
    final titleRow = titleHeight < 32 ? 32.0 : titleHeight;
    return 8 + titleRow + 4 + actionsHeight + wrapExtra + 8 + 6;
  }
  final content = titleHeight > actionsHeight ? titleHeight : actionsHeight;
  final single = 8 + content + 6;
  return single < 53 ? 53 : single;
}

/// Rótulo de botão que quebra de linha em vez de estourar: em fonte
/// máxima um rótulo longo ("Criar e anexar", "Tentar novamente")
/// passa da largura do diálogo/cabeçalho e o botão comum reporta
/// overflow. A largura máxima acompanha a tela; em fonte normal o
/// rótulo cabe numa linha e nada muda.
class WrappingButtonLabel extends StatelessWidget {
  final String text;

  /// Espaço reservado ao resto do botão (ícone, respiros).
  final double reserve;

  const WrappingButtonLabel(this.text, {super.key, this.reserve = 120});

  @override
  Widget build(BuildContext context) {
    final maxWidth =
        (MediaQuery.sizeOf(context).width - reserve).clamp(72.0, 520.0);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: Text(text, textAlign: TextAlign.center),
    );
  }
}

StandardFormHeader landscapeFormAppBar(
  BuildContext context, {
  required Widget title,
  required IconData icon,
  required List<Widget> actions,
}) {
  return StandardFormHeader(title: title, icon: icon, actions: actions);
}

/// O mesmo cabeçalho como barra do topo de uma tela (Scaffold):
/// soma o respiro da barra de status, senão as opções ficam
/// coladas no topo da tela, por baixo do relógio.
PreferredSizeWidget standardFormAppBar(
  BuildContext context, {
  required Widget title,
  required IconData icon,
  required List<Widget> actions,
}) {
  final topInset = MediaQuery.paddingOf(context).top;
  return PreferredSize(
    preferredSize: Size.fromHeight(
      standardFormHeaderHeight(
            context,
            hasActions: actions.isNotEmpty,
            titleText: title is Text ? title.data : null,
          ) +
          topInset,
    ),
    child: Padding(
      padding: EdgeInsets.only(top: topInset),
      child: StandardFormHeader(title: title, icon: icon, actions: actions),
    ),
  );
}

/// Dois campos lado a lado na horizontal (ex.: Senha | Confirmar
/// senha); na vertical empilham, como sempre foi. Em fonte muito
/// grande empilham também na horizontal: lado a lado, o rótulo de
/// cada campo ("Confirmar senha") era cortado dentro da metade da
/// largura; o corpo do formulário rola, então empilhar não
/// esconde campo nenhum.
class LandscapeFieldPair extends StatelessWidget {
  final Widget first;
  final Widget second;

  /// Proporção das colunas na horizontal (ex.: Nome 3 | Extensão 1).
  final int firstFlex;
  final int secondFlex;

  const LandscapeFieldPair({
    super.key,
    required this.first,
    required this.second,
    this.firstFlex = 1,
    this.secondFlex = 1,
  });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final isLandscape =
        size.width > size.height && size.width >= 560 && scale <= 1.6;
    if (!isLandscape) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          first,
          const SizedBox(height: 12),
          second,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: firstFlex, child: first),
        const SizedBox(width: 12),
        Expanded(flex: secondFlex, child: second),
      ],
    );
  }
}

/// Formato do balão dos diálogos com cabeçalho: pontas quadradas
/// em cima (o cabeçalho é uma faixa reta) e arredondado embaixo.
/// O recorte do conteúdo rolado segue este formato — com o raio
/// nos quatro cantos, o recorte arredondava o topo e mudava o
/// estilo do balão.
const standardDialogShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
);

/// Formulário de diálogo padronizado: mesmo cabeçalho nas duas
/// orientações (ícone no quadradinho, título e Cancelar/confirmar
/// no topo). Na horizontal vira tela cheia com o conteúdo rolável
/// no meio, para o teclado não esconder o campo em edição; na
/// vertical a base é o AlertDialog de sempre, com o cabeçalho
/// padrão como título e os campos empilhados na mesma ordem.
class LandscapeFormDialog extends StatelessWidget {
  final Widget title;
  final IconData icon;
  final Widget content;
  final List<Widget> actions;

  const LandscapeFormDialog({
    super.key,
    required this.title,
    required this.icon,
    required this.content,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height && size.width >= 560;
    if (!isLandscape) {
      return AlertDialog(
        // Sem `scrollable: true`: ele envolve título + conteúdo
        // na mesma rolagem e o cabeçalho (título, Cancelar,
        // Salvar) some ao rolar. Aqui só o conteúdo rola, numa
        // rolagem própria abaixo do cabeçalho estático.
        // Recorta o conteúdo rolado no formato arredondado do
        // diálogo: sem o recorte, campo rolado até a borda de
        // baixo vazava para fora do balão (rótulo e corpo do
        // campo aparecendo abaixo dele, com o teclado aberto).
        clipBehavior: Clip.antiAlias,
        shape: standardDialogShape,
        titlePadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        title: landscapeFormAppBar(
          context,
          title: title,
          icon: icon,
          actions: actions,
        ),
        content: SingleChildScrollView(child: content),
      );
    }
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: standardFormAppBar(
          context,
          title: title,
          icon: icon,
          actions: actions,
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: content,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Diálogo padrão de confirmação/escolha: mesmo cabeçalho dos
/// formulários (ícone da função no quadradinho + título) nas duas
/// orientações, sem virar tela cheia na horizontal. A base é o
/// AlertDialog de sempre; o conteúdo e os botões mantêm a ordem e
/// a posição de sempre (botões embaixo, à direita).
class StandardDialog extends StatelessWidget {
  final Widget title;
  final IconData icon;
  final Widget? content;
  final List<Widget> actions;
  final EdgeInsetsGeometry contentPadding;

  const StandardDialog({
    super.key,
    required this.title,
    required this.icon,
    this.content,
    this.actions = const [],
    this.contentPadding = const EdgeInsets.fromLTRB(16, 12, 16, 4),
  });

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      // Título e botões estáticos; só o conteúdo rola (ver o
      // formulário acima).
      // Mesmo recorte do formulário: conteúdo rolado não vaza
      // para fora do formato arredondado do diálogo.
      clipBehavior: Clip.antiAlias,
      shape: standardDialogShape,
      titlePadding: EdgeInsets.zero,
      contentPadding: contentPadding,
      title: landscapeFormAppBar(
        context,
        title: title,
        icon: icon,
        actions: const [],
      ),
      content: content == null
          ? null
          : SingleChildScrollView(child: content),
      actions: actions,
    );
  }
}
