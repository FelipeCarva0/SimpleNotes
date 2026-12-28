import 'dart:async';
import 'package:flutter/material.dart';
import '../l10n/translations.dart';
import 'landscape_form_dialog.dart';

/// Diálogo exibido durante a gravação de áudio.
/// Retorna true = parar e enviar; false/null = cancelar.
/// [onPause]/[onResume] pausam e retomam a gravação no mesmo
/// arquivo, sem fechar o diálogo.
Future<bool?> showAudioRecorderDialog(
  BuildContext context, {
  required Future<void> Function() onPause,
  required Future<void> Function() onResume,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _AudioRecorderDialog(onPause: onPause, onResume: onResume),
  );
}

class _AudioRecorderDialog extends StatefulWidget {
  final Future<void> Function() onPause;
  final Future<void> Function() onResume;

  const _AudioRecorderDialog({required this.onPause, required this.onResume});

  @override
  State<_AudioRecorderDialog> createState() => _AudioRecorderDialogState();
}

class _AudioRecorderDialogState extends State<_AudioRecorderDialog> {
  late final Timer _timer;
  int _seconds = 0;
  bool _paused = false;
  bool _toggling = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      // Pausado, o relógio congela junto com a gravação.
      if (mounted && !_paused) setState(() => _seconds++);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _togglePause() async {
    if (_toggling) return;
    setState(() => _toggling = true);
    try {
      if (_paused) {
        await widget.onResume();
      } else {
        await widget.onPause();
      }
      if (mounted) setState(() => _paused = !_paused);
    } catch (_) {
      // Pausa/retomada recusada pelo gravador: mantém o estado
      // atual em vez de mostrar pausado gravando (ou o contrário).
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  String get _label {
    final m = (_seconds ~/ 60).toString().padLeft(2, '0');
    final s = (_seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return StandardDialog(
      icon: Icons.mic_none,
      title: Text(tr(_paused ? 'Gravação pausada' : 'Gravando áudio')),
      content: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            _paused ? Icons.pause_circle_outline : Icons.fiber_manual_record,
            color: Colors.red,
          ),
          const SizedBox(width: 8),
          Text(_label, style: Theme.of(context).textTheme.headlineSmall),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr('Cancelar')),
        ),
        TextButton.icon(
          onPressed: _toggling ? null : _togglePause,
          icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
          label: Text(tr(_paused ? 'Retomar gravação' : 'Pausar gravação')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('Parar e enviar')),
        ),
      ],
    );
  }
}