import 'package:flutter/material.dart';

/// Editor de texto dentro do próprio balão/linha (edição inline).
///
/// Substitui a antiga `MessageEditorScreen` (tela cheia): ao editar, o
/// balão vira um campo editável no lugar, com autofocus e teclado, e
/// ações Salvar/Cancelar ali mesmo (botões de ícone).
///
/// - Salvar chama [onSave] com o texto digitado; o pai persiste via
///   `updateMessageContent` e sai do modo de edição. Se [onSave]
///   lançar (falha ao salvar), o editor fica aberto para tentar de novo.
/// - Cancelar chama [onCancel]; o campo é descartado e o texto
///   original volta (o balão é reconstruído com o conteúdo do banco).
/// - O botão Salvar só fica ativo quando o texto mudou ([initialText]).
class InlineTextEditor extends StatefulWidget {
  final String initialText;
  final TextStyle? textStyle;

  /// Cor dos botões de ação (o balão e o caderno usam cores de
  /// primeiro plano diferentes).
  final Color? actionColor;
  final Future<void> Function(String newText) onSave;
  final VoidCallback onCancel;

  const InlineTextEditor({
    super.key,
    required this.initialText,
    this.textStyle,
    this.actionColor,
    required this.onSave,
    required this.onCancel,
  });

  @override
  State<InlineTextEditor> createState() => _InlineTextEditorState();
}

class _InlineTextEditorState extends State<InlineTextEditor> {
  late final TextEditingController _controller;
  bool _saving = false;

  bool get _dirty => _controller.text != widget.initialText;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    _controller.addListener(_onChanged);
  }

  void _onChanged() {
    // Atualiza o estado do botão Salvar enquanto o usuário digita.
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_dirty) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(_controller.text);
    } catch (_) {
      // Falha ao salvar: o pai já avisou com SnackBar; mantém o
      // editor aberto para o usuário tentar de novo.
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _controller,
          autofocus: true,
          enabled: !_saving,
          maxLines: null,
          keyboardType: TextInputType.multiline,
          textCapitalization: TextCapitalization.sentences,
          style: widget.textStyle,
          decoration: const InputDecoration(
            border: InputBorder.none,
            isDense: true,
            contentPadding: EdgeInsets.zero,
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'Cancelar',
              color: widget.actionColor,
              onPressed: _saving ? null : widget.onCancel,
            ),
            IconButton(
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check),
              tooltip: 'Salvar',
              color: widget.actionColor,
              onPressed: (_dirty && !_saving) ? _save : null,
            ),
          ],
        ),
      ],
    );
  }
}
