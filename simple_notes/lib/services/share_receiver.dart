import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Payload recebido de outro app (texto + arquivos já copiados para
/// `cache/share_in/<uuid>/`).
class SharedPayload {
  final String? text;
  final List<File> files;

  const SharedPayload({this.text, this.files = const []});

  bool get isEmpty => (text == null || text!.trim().isEmpty) && files.isEmpty;
}

/// Recebe ACTION_SEND / ACTION_SEND_MULTIPLE pelo `MainActivity` (canal
/// `arquivo/share_in`). O Android copia cada `content://` via
/// ContentResolver, então funciona com qualquer app de origem (WhatsApp
/// etc.) e o tipo é decidido pelo que veio em EXTRA_STREAM, não pelo MIME
/// declarado.
///
/// O chamador deve apagar as cópias com [cleanupFiles] (o gate faz isso).
class ShareReceiver {
  const ShareReceiver();

  static const _channel = MethodChannel('arquivo/share_in');
  static final _controller = StreamController<SharedPayload>.broadcast();
  static bool _wired = false;

  static void _wire() {
    if (_wired) return;
    _wired = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'onShare') return;
      final payload = _parse(call.arguments);
      if (payload != null && !payload.isEmpty) _controller.add(payload);
    });
  }

  static SharedPayload? _parse(Object? raw) {
    if (raw is! Map) return null;

    final text = (raw['text'] as String?)?.trim();
    final files = <File>[];
    final rawFiles = raw['files'];
    if (rawFiles is List) {
      for (final f in rawFiles) {
        if (f is Map && f['path'] is String) files.add(File(f['path'] as String));
      }
    }
    final failed = (raw['failed'] as int?) ?? 0;
    if (failed > 0) debugPrint('ShareReceiver: $failed arquivo(s) não copiados');

     final cleanText = (text == null || text.isEmpty) ? null : text;

    return SharedPayload(
      text: _dropFilenameCaption(cleanText, files),
      files: files,
    );
  }

  /// Alguns apps (ex.: WhatsApp) mandam o nome do arquivo em EXTRA_TEXT como
  /// legenda. Se o texto for só o nome de um dos arquivos, não é conteúdo.
  static String? _dropFilenameCaption(String? text, List<File> files) {
    if (text == null || files.isEmpty) return text;

    String norm(String s) => s.trim().toLowerCase();
    final t = norm(text);

    for (final f in files) {
      final base = p.basename(f.path);
      if (t == norm(base) || t == norm(p.basenameWithoutExtension(base))) {
        return null;
      }
    }
    return text;
  }
  

  /// App frio: o que originou a abertura (ou null).
  Future<SharedPayload?> getInitialPayload() async {
    _wire();
    try {
      final raw = await _channel.invokeMethod<Object>('getInitialShare');
      return _parse(raw);
    } catch (e) {
      debugPrint('ShareReceiver.getInitialPayload: $e');
      return null;
    }
  }

  /// App aberto: novos compartilhamentos.
  Stream<SharedPayload> get stream {
    _wire();
    return _controller.stream;
  }

  /// Apaga as cópias (a pasta `share_in/<uuid>` de cada arquivo). Best-effort.
  Future<void> cleanupFiles(SharedPayload payload) async {
    for (final f in payload.files) {
      try {
        final dir = f.parent;
        if (p.basename(p.dirname(dir.path)) == 'share_in') {
          if (await dir.exists()) await dir.delete(recursive: true);
        } else if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {/* ignora */}
    }
  }

  /// Varre sobras de execuções anteriores (processo morto no meio).
  /// Chamar ANTES de [getInitialPayload].
  Future<void> sweep() async {
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(p.join(tmp.path, 'share_in'));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('ShareReceiver.sweep: $e');
    }
  }
}