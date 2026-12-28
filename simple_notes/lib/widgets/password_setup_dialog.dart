import 'package:flutter/material.dart';
import '../security/password_crypto.dart';
import '../l10n/translations.dart';
import 'landscape_form_dialog.dart';

/// RF08 — define uma senha nova para uma nota (ativar a proteção).
/// Devolve a senha digitada (String) se confirmar, ou null se cancelar.
///
/// Regra mínima: 4 caracteres. O chamador é quem efetivamente chama o
/// repositório (`protectConversation`).
Future<String?> showPasswordSetupDialog(
  BuildContext context, {
  required String conversationTitle,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PasswordSetupDialog(conversationTitle: conversationTitle),
  );
}

class _PasswordSetupDialog extends StatefulWidget {
  final String conversationTitle;
  const _PasswordSetupDialog({required this.conversationTitle});

  @override
  State<_PasswordSetupDialog> createState() => _PasswordSetupDialogState();
}

class _PasswordSetupDialogState extends State<_PasswordSetupDialog> {
  final _pwd = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  String? _error;
  bool _saving = false;

  
  @override
  void dispose() {
    _pwd.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final a = _pwd.text;
    final b = _confirm.text;

    if (a.length < PasswordCrypto.minPasswordLength) {
      setState(() => _error = 'Use pelo menos ${PasswordCrypto.minPasswordLength} caracteres.');
      return;
    }
    if (a != b) {
      setState(() => _error = tr('As senhas não coincidem.'));
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    Navigator.pop(context, a);
  }

  @override
  Widget build(BuildContext context) {
    return LandscapeFormDialog(
      icon: Icons.lock_outline,
      title: Text(tr('Definir senha')),
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('A nota "${widget.conversationTitle}" será protegida e ') +
              tr('só seus textos serão cifrados; mídia, tags e marcações ficam em claro. Guarde a senha: não há ') + tr('recuperação.'),
            ),
            const SizedBox(height: 12),
            LandscapeFieldPair(
              first: TextField(
                            controller: _pwd,
                            autofocus: true,
                            obscureText: _obscure,
                            enabled: !_saving,
                            decoration: InputDecoration(
                              labelText: tr('Senha'),
                              border: const OutlineInputBorder(),
                              suffixIcon: IconButton(
                                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                                onPressed: () => setState(() => _obscure = !_obscure),
                                tooltip: _obscure ? tr('Mostrar senha') : tr('Ocultar senha'),
                              ),
                            ),
                            onChanged: (_) {
                              if (_error != null) setState(() => _error = null);
                            },
                          ),
              second: TextField(
                            controller: _confirm,
                            obscureText: _obscure,
                            enabled: !_saving,
                            decoration: InputDecoration(
                              labelText: tr('Confirmar senha'),
                              border: const OutlineInputBorder(),
                              errorText: _error,
                            ),
                            onSubmitted: (_) => _submit(),
                          ),
            ),
          ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(tr('Definir')),
        ),
      ],
    );
  }
}