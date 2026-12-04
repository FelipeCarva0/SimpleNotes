import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Arquivo recebido por "Abrir com", já copiado para o cache do app.
class OpenedFile {
  final File? file;
  final String name;
  final String? error;
  const OpenedFile({this.file, this.name = '', this.error});
  bool get ok => file != null && error == null;
}

/// Ponte com o `MainActivity` (canal `arquivo/open_with`).
class OpenWithReceiver {
  static const _channel = MethodChannel('arquivo/open_with');

  OpenedFile? _parse(Object? raw) {
    if (raw is! Map) return null;
    final error = raw['error'];
    if (error is String) return OpenedFile(error: error);
    final path = raw['path'];
    if (path is! String) return null;
    return OpenedFile(
      file: File(path),
      name: (raw['name'] as String?) ?? p.basename(path),
    );
  }

  /// App frio: o arquivo que originou a abertura (ou null).
  Future<OpenedFile?> getInitial() async {
    try {
      return _parse(await _channel.invokeMethod<Object>('getInitialView'));
    } catch (e) {
      debugPrint('OpenWithReceiver.getInitial: $e');
      return null;
    }
  }

  /// App aberto: novos arquivos chegando.
  void listen(void Function(OpenedFile) onFile) {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onView') return;
      final f = _parse(call.arguments);
      if (f != null) onFile(f);
    });
  }

  void dispose() => _channel.setMethodCallHandler(null);

  /// Apaga cópias que sobraram de execuções anteriores.
  Future<void> sweep() async {
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, 'open_with'));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('OpenWithReceiver.sweep: $e');
    }
  }

  /// Apaga a pasta de UMA cópia (`open_with/<uuid>`). Só age dentro de
  /// `open_with` por segurança.
  static Future<void> deleteCopy(File file) async {
    try {
      final dir = file.parent;
      if (p.basename(p.dirname(dir.path)) != 'open_with') return;
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {/* best-effort */}
  }
}