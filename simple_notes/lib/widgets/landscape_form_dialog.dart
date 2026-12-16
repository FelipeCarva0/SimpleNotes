import 'package:flutter/material.dart';

/// Cabeçalho padrão dos formulários: ícone da função, título e
/// ações (Cancelar + confirmar) sempre no mesmo lugar e com o
/// mesmo visual, em qualquer formulário do app, nas duas
/// orientações.
///
/// Não é um AppBar de verdade: AppBar dentro do título de um
/// diálogo recebe altura ilimitada e quebra o layout ("RenderFlex
/// children have non-zero flex but incoming height constraints are
/// unbounded"). É uma faixa de altura fixa com o mesmo visual, que
/// serve tanto de título de diálogo quanto de barra do topo de
/// tela cheia (por isso implementa PreferredSizeWidget).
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

  @override
  Size get preferredSize => const Size.fromHeight(53);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      height: 53,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      padding: const EdgeInsets.only(left: 16, right: 12),
      child: Row(
        children: [
          Container(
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
          ),
          const SizedBox(width: 12),
          Expanded(
            child: DefaultTextStyle.merge(
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onSurface,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              child: title,
            ),
          ),
          ...actions,
        ],
      ),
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
    preferredSize: Size.fromHeight(53 + topInset),
    child: Padding(
      padding: EdgeInsets.only(top: topInset),
      child: StandardFormHeader(title: title, icon: icon, actions: actions),
    ),
  );
}

/// Dois campos lado a lado na horizontal (ex.: Senha | Confirmar
/// senha); na vertical empilham, como sempre foi.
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
    final isLandscape = size.width > size.height && size.width >= 560;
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
        scrollable: true,
        titlePadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        title: landscapeFormAppBar(
          context,
          title: title,
          icon: icon,
          actions: actions,
        ),
        content: content,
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
      scrollable: true,
      titlePadding: EdgeInsets.zero,
      contentPadding: contentPadding,
      title: landscapeFormAppBar(
        context,
        title: title,
        icon: icon,
        actions: const [],
      ),
      content: content,
      actions: actions,
    );
  }
}
