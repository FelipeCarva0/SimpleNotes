import 'package:flutter/material.dart';
import '../l10n/translations.dart';
import 'landscape_form_dialog.dart';

Future<String?> showTextInputDialog(
  BuildContext context, {
  required String title,
  String initialText = '',
  String? hint,
  String confirmLabel = 'Salvar',
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _TextInputDialog(
      title: title,
      initialText: initialText,
      hint: hint,
      confirmLabel: confirmLabel,
    ),
  );
}

class _TextInputDialog extends StatefulWidget {
  final String title;
  final String initialText;
  final String? hint;
  final String confirmLabel;
  const _TextInputDialog({
    required this.title,
    required this.initialText,
    required this.hint,
    required this.confirmLabel,
  });

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    _controller.dispose(); // só é descartado quando o diálogo sai da árvore
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text.trim());

  @override
  Widget build(BuildContext context) {
    return LandscapeFormDialog(
      icon: Icons.edit_outlined,
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(onPressed: _submit, child: Text(tr(widget.confirmLabel))),
      ],
    );
  }
}