import 'package:flutter/material.dart';
import '../l10n/translations.dart';

class CreateDocumentRequest {
  final String name;
  final String extension;
  final String content;

  const CreateDocumentRequest({
    required this.name,
    required this.extension,
    required this.content,
  });

  String get filename => '$name.$extension';
}

Future<CreateDocumentRequest?> showCreateDocumentDialog(BuildContext context) {
  return showDialog<CreateDocumentRequest>(
    context: context,
    builder: (_) => const _CreateDocumentDialog(),
  );
}

class _CreateDocumentDialog extends StatefulWidget {
  const _CreateDocumentDialog();

  @override
  State<_CreateDocumentDialog> createState() => _CreateDocumentDialogState();
}

class _CreateDocumentDialogState extends State<_CreateDocumentDialog> {
  final _nameController = TextEditingController();
  final _extensionController = TextEditingController(text: 'md');
  final _contentController = TextEditingController();
  String? _nameError;
  String? _extensionError;

  @override
  void dispose() {
    _nameController.dispose();
    _extensionController.dispose();
    _contentController.dispose();
    super.dispose();
  }

  void _create() {
    final name = _nameController.text.trim();
    final extension = _extensionController.text.trim();
    final invalidName =
        name.isEmpty ||
        name == '.' ||
        name == '..' ||
        name.endsWith('.') ||
        name.endsWith(' ') ||
        RegExp(r'[\\/:*?"<>|\x00-\x1f]').hasMatch(name);
    final invalidExtension = !RegExp(
      r'^[A-Za-z0-9][A-Za-z0-9_+-]{0,15}$',
    ).hasMatch(extension);

    setState(() {
      _nameError = invalidName ? tr('Informe um nome de arquivo válido.') : null;
      _extensionError = invalidExtension
          ? tr('Use de 1 a 16 letras, números, _ ou -.')
          : null;
    });
    if (invalidName || invalidExtension) return;

    Navigator.pop(
      context,
      CreateDocumentRequest(
        name: name,
        extension: extension,
        content: _contentController.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Criar documento')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('Crie um arquivo de texto UTF-8 com a extensão escolhida. ') +
              tr('Você poderá editá-lo depois.'),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('document-name'),
              controller: _nameController,
              autofocus: true,
              maxLength: 100,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: tr('Nome (sem extensão)'),
                hintText: 'minhas-anotacoes',
                errorText: _nameError,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_nameError != null) setState(() => _nameError = null);
              },
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('document-extension'),
              controller: _extensionController,
              maxLength: 16,
              textCapitalization: TextCapitalization.none,
              decoration: InputDecoration(
                labelText: tr('Extensão'),
                prefixText: '.',
                hintText: 'md',
                errorText: _extensionError,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_extensionError != null) {
                  setState(() => _extensionError = null);
                }
              },
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('document-content'),
              controller: _contentController,
              minLines: 4,
              maxLines: 7,
              keyboardType: TextInputType.multiline,
              textAlignVertical: TextAlignVertical.top,
              decoration: InputDecoration(
                labelText: tr('Conteúdo inicial (opcional)'),
                hintText: tr('Escreva o conteúdo do documento'),
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(onPressed: _create, child: Text(tr('Criar e anexar'))),
      ],
    );
  }
}
