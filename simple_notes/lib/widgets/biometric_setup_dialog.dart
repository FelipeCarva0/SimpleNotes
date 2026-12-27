import 'package:flutter/material.dart';
import '../l10n/translations.dart';
import 'landscape_form_dialog.dart';

Future<bool?> showBiometricSetupDialog(
  BuildContext context, {
  required String conversationTitle,
  required Future<String?> Function(String password) onSetup,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BiometricSetupDialog(
      conversationTitle: conversationTitle,
      onSetup: onSetup,
    ),
  );
}

class _BiometricSetupDialog extends StatefulWidget {
  final String conversationTitle;
  final Future<String?> Function(String password) onSetup;

  const _BiometricSetupDialog({
    required this.conversationTitle,
    required this.onSetup,
  });

  @override
  State<_BiometricSetupDialog> createState() => _BiometricSetupDialogState();
}

class _BiometricSetupDialogState extends State<_BiometricSetupDialog> {
  final _controller = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _configured = false;
  bool _obscure = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _configure() async {
    final password = _controller.text;
    if (password.isEmpty) {
      setState(() => _error = tr('Digite a senha da nota.'));
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onSetup(password);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _configured = error == null;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LandscapeFormDialog(
      icon: Icons.fingerprint,
      title: Text(
        _configured ? tr('Biometria configurada') : tr('Configurar biometria'),
      ),
      content: _configured
          ? Text(
              tr('A biometria foi ativada para "${widget.conversationTitle}". ') +
              tr('Você pode usá-la para desbloquear esta nota.'),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr('Confirme a senha de "${widget.conversationTitle}" para ativar o desbloqueio por biometria.'),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _controller,
                  autofocus: true,
                  obscureText: _obscure,
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(
                    labelText: tr('Senha'),
                    border: const OutlineInputBorder(),
                    errorText: _error,
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscure ? Icons.visibility : Icons.visibility_off,
                      ),
                      tooltip: _obscure ? tr('Mostrar senha') : tr('Ocultar senha'),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                  onSubmitted: (_) => _configure(),
                ),
              ],
            ),
      actions: [
        if (!_configured)
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context, false),
            child: Text(tr('Cancelar')),
          ),
        FilledButton(
          onPressed: _busy
              ? null
              : _configured
              ? () => Navigator.pop(context, true)
              : _configure,
          child: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : WrappingButtonLabel(
                  _configured ? tr('Concluir') : tr('Ativar biometria'),
                ),
        ),
      ],
    );
  }
}
