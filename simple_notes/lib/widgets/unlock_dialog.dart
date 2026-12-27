import 'package:flutter/material.dart';
import '../l10n/translations.dart';
import 'landscape_form_dialog.dart';

/// Sprint 8 — diálogo de senha com contrato **rico** (não só a string).
///
/// Motivo: o usuário pode querer trocar para biometria ou configurá-la
/// sem cancelar o fluxo. Devolver só `String?` obrigaria o chamador a
/// adivinhar. Com o `sealed` abaixo, o `runUnlockFlow` sabe exatamente
/// o que fazer.
///
/// Regras:
/// - "Desbloquear com biometria" aparece se `hasBiometricEnrollment`.
/// - "Configurar biometria nesta nota" aparece se
///   `biometricAvailable && !hasBiometricEnrollment && allowSetupBiometric`.
/// - Os dois **não** coexistem (uma nota ou tem ou não tem enrolamento).
sealed class PasswordUnlockResult {
  const PasswordUnlockResult();
}

class PasswordUnlockResultPassword extends PasswordUnlockResult {
  final String password;
  const PasswordUnlockResultPassword(this.password);
}

class PasswordUnlockResultUseBiometric extends PasswordUnlockResult {
  const PasswordUnlockResultUseBiometric();
}

class PasswordUnlockResultSetupBiometric extends PasswordUnlockResult {
  const PasswordUnlockResultSetupBiometric();
}

Future<PasswordUnlockResult?> showPasswordUnlockDialog(
  BuildContext context, {
  required String conversationTitle,
  bool hasBiometricEnrollment = false,
  bool biometricAvailable = false,
  bool allowSetupBiometric = true,
}) {
  return showDialog<PasswordUnlockResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PasswordUnlockDialog(
      conversationTitle: conversationTitle,
      hasBiometricEnrollment: hasBiometricEnrollment,
      biometricAvailable: biometricAvailable,
      allowSetupBiometric: allowSetupBiometric,
    ),
  );
}

class _PasswordUnlockDialog extends StatefulWidget {
  final String conversationTitle;
  final bool hasBiometricEnrollment;
  final bool biometricAvailable;
  final bool allowSetupBiometric;

  const _PasswordUnlockDialog({
    required this.conversationTitle,
    required this.hasBiometricEnrollment,
    required this.biometricAvailable,
    required this.allowSetupBiometric,
  });

  @override
  State<_PasswordUnlockDialog> createState() => _PasswordUnlockDialogState();
}

class _PasswordUnlockDialogState extends State<_PasswordUnlockDialog> {
  final _controller = TextEditingController();
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _controller.text;
    if (value.isEmpty) {
      setState(() => _error = tr('Digite a senha.'));
      return;
    }
    Navigator.pop(context, PasswordUnlockResultPassword(value));
  }

  void _useBiometric() {
    Navigator.pop(context, const PasswordUnlockResultUseBiometric());
  }

  void _setupBiometric() {
    Navigator.pop(context, const PasswordUnlockResultSetupBiometric());
  }

  bool get _showBiometricLink => widget.hasBiometricEnrollment;
  bool get _showSetupLink =>
      !widget.hasBiometricEnrollment &&
      widget.biometricAvailable &&
      widget.allowSetupBiometric;

  @override
  Widget build(BuildContext context) {
    return LandscapeFormDialog(
      icon: Icons.lock_open_outlined,
      title: Text(
        widget.conversationTitle,
        overflow: TextOverflow.ellipsis,
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('Esta nota está protegida por senha.')),
          const SizedBox(height: 12),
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
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
                tooltip: _obscure ? tr('Mostrar senha') : tr('Ocultar senha'),
              ),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _submit(),
          ),
          if (_showBiometricLink || _showSetupLink) ...[
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 4),
            // Rótulo longo quebra de linha em fonte grande em vez
            // de estourar a largura do diálogo.
            if (_showBiometricLink)
              TextButton(
                onPressed: _useBiometric,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.fingerprint),
                    const SizedBox(width: 8),
                    WrappingButtonLabel(
                      tr('Desbloquear com biometria'),
                      reserve: 160,
                    ),
                  ],
                ),
              ),
            if (_showSetupLink)
              TextButton(
                onPressed: _setupBiometric,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.fingerprint),
                    const SizedBox(width: 8),
                    WrappingButtonLabel(
                      tr('Configurar biometria nesta nota'),
                      reserve: 160,
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(tr('Desbloquear')),
        ),
      ],
    );
  }
}
