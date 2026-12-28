import 'package:flutter/material.dart';
import '../l10n/translations.dart';
import 'landscape_form_dialog.dart';

/// Diálogo "Novo envelope", usado na nota e na folha de seleção de
/// envelope. Devolve o nome (já sem espaços nas pontas), ou null se
/// cancelar. Nome vazio não fecha o diálogo: o campo mostra o aviso
/// interno de que precisa de um nome.
Future<String?> showCreateEnvelopeDialog(BuildContext context) {
  return showDialog<String>(
    context: context,
    builder: (_) => const _CreateEnvelopeDialog(),
  );
}

class _CreateEnvelopeDialog extends StatefulWidget {
  const _CreateEnvelopeDialog();

  @override
  State<_CreateEnvelopeDialog> createState() => _CreateEnvelopeDialogState();
}

class _CreateEnvelopeDialogState extends State<_CreateEnvelopeDialog> {
  final _nameController = TextEditingController();
  String? _nameError;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _create() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = tr('Informe um nome.'));
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return LandscapeFormDialog(
      icon: Icons.create_new_folder_outlined,
      title: Text(tr('Novo envelope')),
      content: TextField(
        controller: _nameController,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          labelText: tr('Nome'),
          errorText: _nameError,
        ),
        onChanged: (_) {
          if (_nameError != null) setState(() => _nameError = null);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          onPressed: _create,
          child: Text(tr('Criar')),
        ),
      ],
    );
  }
}
