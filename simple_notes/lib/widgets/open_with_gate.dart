import 'dart:async';
import 'package:flutter/material.dart';
import '../screens/file_viewer_screen.dart';
import '../services/open_with_receiver.dart';
import '../l10n/translations.dart';
import 'background_loading.dart';

/// "Abrir com": recebe um ACTION_VIEW de outro app e abre o arquivo no
/// visualizador interno (sem salvar). Envolve a Home em `app.dart`.
class OpenWithGate extends StatefulWidget {
  final Widget child;
  const OpenWithGate({super.key, required this.child});

  @override
  State<OpenWithGate> createState() => _OpenWithGateState();
}

class _OpenWithGateState extends State<OpenWithGate> {
  final _receiver = OpenWithReceiver();

  @override
  void initState() {
    super.initState();
    _receiver.listen(_onFile);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initial());
  }

  @override
  void dispose() {
    _receiver.dispose();
    super.dispose();
  }

  Future<void> _initial() async {
    // Primeiro varre sobras; depois lê o arquivo que abriu o app.
    await _receiver.sweep();
    final f = await BackgroundLoading.run(
      tr('Abrindo arquivo...'),
      (_) => _receiver.getInitial(),
    );
    if (f != null && mounted) _onFile(f);
  }

  void _onFile(OpenedFile f) {
    if (!mounted) return;
    if (!f.ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tr('Não foi possível abrir o arquivo.'))),
        );
      return;
    }
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ExternalViewerScreen(file: f.file!, name: f.name),
    ));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}