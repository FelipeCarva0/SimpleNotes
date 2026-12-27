import 'package:flutter/material.dart';

/// Campo de edição de texto dentro do próprio balão/linha (edição
/// inline).
///
/// Substitui a antiga `MessageEditorScreen` (tela cheia): ao editar, o
/// balão/linha vira este campo editável no lugar, com autofocus e
/// teclado. As opções Cancelar/Salvar NÃO ficam aqui: elas moram na
/// barra de edição que ocupa o lugar do campo de nova anotação
/// (composer) enquanto a edição está aberta — manter os dois campos
/// na tela confundia o usuário.
///
/// O [controller] é do `ChatScreen` (criado ao começar a editar com o
/// texto atual da anotação, descartado ao salvar/cancelar): é ele que
/// liga este campo à barra de edição (texto, "mudou ou não" e
/// salvamento são o mesmo estado nos dois lugares).
class InlineTextEditor extends StatelessWidget {
  final TextEditingController controller;
  final TextStyle? textStyle;

  /// `false` enquanto o salvamento está em andamento: o campo trava
  /// para o texto não mudar no meio da gravação.
  final bool enabled;

  const InlineTextEditor({
    super.key,
    required this.controller,
    this.textStyle,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      autofocus: true,
      enabled: enabled,
      maxLines: null,
      // Respiro maior embaixo: com fonte grande a linha do cursor
      // é alta e 24 px deixavam parte dela atrás do teclado.
      scrollPadding: const EdgeInsets.only(bottom: 48),
      keyboardType: TextInputType.multiline,
      textCapitalization: TextCapitalization.sentences,
      style: textStyle,
      decoration: const InputDecoration(
        border: InputBorder.none,
        isDense: true,
        // Margem interna do campo: sem ela as letras encostavam
        // na borda do componente mais interno do balão/linha.
        contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      ),
    );
  }
}
