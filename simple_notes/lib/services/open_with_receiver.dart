import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../l10n/translations.dart';
import '../utils/format.dart';
import '../widgets/background_loading.dart';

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

  // Aviso da cópia nativa (frio e aberto), mesmo padrão do share
  // recebido: nasce no 'onViewStarted', avança por bytes no
  // 'onViewProgress' e morre quando o arquivo chega (ou falha).
  // Arquivo único gigante mostra barra por bytes; sem tamanho
  // declarado, só o spinner honesto.
  static BackgroundLoadingTask? _receivingTask;
  static Timer? _receivingWatchdogTimer;
  static const _receivingWatchdog = Duration(minutes: 5);

  static void _startReceiving() {
    _endReceiving();
    _receivingTask = BackgroundLoading.begin(tr('Abrindo arquivo...'));
    _armWatchdog();
  }

  static void _bytesReceiving(int bytesDone, int? bytesTotal) {
    if (_receivingTask == null) _startReceiving();
    if (bytesTotal != null && bytesTotal > 0) {
      _receivingTask?.update(
        fraction: bytesDone / bytesTotal,
        progressText:
            '${formatBytes(bytesDone)} ${tr('de')} ${formatBytes(bytesTotal)}',
      );
    }
    _armWatchdog();
  }

  static void _endReceiving() {
    _receivingWatchdogTimer?.cancel();
    _receivingWatchdogTimer = null;
    _receivingTask?.end();
    _receivingTask = null;
  }

  static void _armWatchdog() {
    _receivingWatchdogTimer?.cancel();
    _receivingWatchdogTimer = Timer(_receivingWatchdog, _endReceiving);
  }

  @visibleForTesting
  static void debugSimulateViewStarted() => _startReceiving();

  @visibleForTesting
  static void debugSimulateViewBytes(int bytesDone, int? bytesTotal) =>
      _bytesReceiving(bytesDone, bytesTotal);

  @visibleForTesting
  static void debugSimulateViewArrived() => _endReceiving();

  static void _handleProgressCall(MethodCall call) {
    if (call.method == 'onViewStarted') {
      _startReceiving();
    } else if (call.method == 'onViewProgress') {
      final args = call.arguments;
      if (args is Map) {
        _bytesReceiving(
          (args['bytesDone'] as num?)?.toInt() ?? 0,
          (args['bytesTotal'] as num?)?.toInt(),
        );
      }
    }
  }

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
    } finally {
      _endReceiving();
    }
  }

  /// App aberto: novos arquivos chegando.
  void listen(void Function(OpenedFile) onFile) {
    _channel.setMethodCallHandler((call) async {
      _handleProgressCall(call);
      if (call.method != 'onView') return;
      _endReceiving();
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