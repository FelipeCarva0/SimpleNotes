import 'package:flutter/material.dart';
import '../screens/file_viewer_screen.dart';
import '../services/open_with_receiver.dart';
import '../l10n/translations.dart';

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
    // A pílula (com progresso por bytes) é do receiver, igual no
    // app aberto; aqui só esperamos o arquivo chegar.
    final f = await _receiver.getInitial();
    if (f != null && mounted) _onFile(f);
  }

  void _onFile(OpenedFile f) {
    if (!mounted) return;
    if (!f.ok) {
      // O erro nativo nomeia a causa (ex.: espaço insuficiente
      // para copiar o arquivo gigante): mostrar, não esconder.
      final detail = f.error?.trim();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              detail == null || detail.isEmpty
                  ? tr('Não foi possível abrir o arquivo.')
                  : '${tr('Não foi possível abrir o arquivo.')} $detail',
            ),
          ),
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