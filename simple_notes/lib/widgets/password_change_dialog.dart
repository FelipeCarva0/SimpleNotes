import 'package:flutter/material.dart';
import '../security/password_crypto.dart';
import '../l10n/translations.dart';
import 'landscape_form_dialog.dart';

/// RF08 — troca a senha de uma nota protegida.
/// Devolve `(oldPassword, newPassword)` se confirmar, ou null se cancelar.
/// O chamador é quem chama `changeConversationPassword` no repositório.
Future<({String oldPassword, String newPassword})?> showPasswordChangeDialog(
  BuildContext context, {
  required String conversationTitle,
}) {
  return showDialog<({String oldPassword, String newPassword})>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PasswordChangeDialog(conversationTitle: conversationTitle),
  );
}

class _PasswordChangeDialog extends StatefulWidget {
  final String conversationTitle;
  const _PasswordChangeDialog({required this.conversationTitle});

  @override
  State<_PasswordChangeDialog> createState() => _PasswordChangeDialogState();
}

class _PasswordChangeDialogState extends State<_PasswordChangeDialog> {
  final _oldPwd = TextEditingController();
  final _newPwd = TextEditingController();
  final _confirm = TextEditingController();
  bool _obscure = true;
  String? _error;

  
  @override
  void dispose() {
    _oldPwd.dispose();
    _newPwd.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    final oldP = _oldPwd.text;
    final newP = _newPwd.text;
    final conf = _confirm.text;

    if (oldP.isEmpty) {
      setState(() => _error = tr('Informe a senha atual.'));
      return;
    }
    if (newP.length < PasswordCrypto.minPasswordLength) {
      setState(() => _error = tr('Nova senha: pelo menos ${PasswordCrypto.minPasswordLength} caracteres.'));
      return;
    }
    if (newP != conf) {
      setState(() => _error = tr('As senhas novas não coincidem.'));
      return;
    }

    Navigator.pop(
      context,
      (oldPassword: oldP, newPassword: newP),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LandscapeFormDialog(
      icon: Icons.vpn_key_outlined,
      title: Text(tr('Trocar senha')),
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Nota: "${widget.conversationTitle}"')),
            const SizedBox(height: 12),
            TextField(
              controller: _oldPwd,
              autofocus: true,
              obscureText: _obscure,
              decoration: InputDecoration(
                labelText: tr('Senha atual'),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            LandscapeFieldPair(
              first: TextField(
                            controller: _newPwd,
                            obscureText: _obscure,
                            decoration: InputDecoration(
                              labelText: tr('Nova senha'),
                              border: OutlineInputBorder(),
                              suffixIcon: Icon(Icons.lock_outline),
                            ),
                          ),
              second: TextField(
                            controller: _confirm,
                            obscureText: _obscure,
                            decoration: InputDecoration(
                              labelText: tr('Confirmar nova senha'),
                              border: const OutlineInputBorder(),
                              errorText: _error,
                              suffixIcon: IconButton(
                                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                                onPressed: () => setState(() => _obscure = !_obscure),
                                tooltip: _obscure ? 'Mostrar senhas' : 'Ocultar senhas',
                              ),
                            ),
                            onSubmitted: (_) => _submit(),
                          ),
            ),
          ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(tr('Trocar')),
        ),
      ],
    );
  }
}