import 'package:flutter/material.dart';

/// Cabeçalho padrão dos formulários em tela cheia na horizontal:
/// ícone da função, título e ações (Cancelar + confirmar) sempre no
/// mesmo lugar e com o mesmo visual, em qualquer formulário do app.
AppBar landscapeFormAppBar(
  BuildContext context, {
  required Widget title,
  required IconData icon,
  required List<Widget> actions,
}) {
  final theme = Theme.of(context);
  final scheme = theme.colorScheme;
  return AppBar(
    toolbarHeight: 52,
    automaticallyImplyLeading: false,
    backgroundColor: scheme.surfaceContainerLow,
    foregroundColor: scheme.onSurface,
    elevation: 0,
    scrolledUnderElevation: 0,
    titleSpacing: 16,
    title: Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: scheme.onPrimaryContainer),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: DefaultTextStyle.merge(
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: title,
          ),
        ),
      ],
    ),
    actions: [
      ...actions,
      const SizedBox(width: 12),
    ],
    bottom: PreferredSize(
      preferredSize: const Size.fromHeight(1),
      child: Divider(height: 1, color: scheme.outlineVariant),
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

/// Formulário de diálogo que se adapta à horizontal: na vertical é o
/// AlertDialog de sempre; na horizontal vira tela cheia com o
/// cabeçalho padrão no topo e o conteúdo rolável no meio, para o
/// teclado não esconder o campo em edição nem estourar o diálogo.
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
        title: Row(
          children: [
            Icon(icon),
            const SizedBox(width: 10),
            Expanded(child: title),
          ],
        ),
        content: content,
        actions: actions,
      );
    }
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: landscapeFormAppBar(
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
