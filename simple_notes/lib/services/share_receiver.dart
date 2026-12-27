import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../l10n/translations.dart';
import '../utils/format.dart';
import '../widgets/background_loading.dart';

/// Payload recebido de outro app (texto + arquivos já copiados para
/// `cache/share_in/<uuid>/`).
class SharedPayload {
  final String? text;
  final List<File> files;

  /// Arquivos que o Android não conseguiu copiar para o cache
  /// (ex.: sem espaço para um arquivo gigante). O usuário precisa
  /// saber — antes isso era só um debugPrint e o compartilhamento
  /// simplesmente não acontecia.
  final int failedCount;

  const SharedPayload({
    this.text,
    this.files = const [],
    this.failedCount = 0,
  });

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
  // Aviso da fase de cópia nativa (app aberto e frio): nasce no
  // 'onShareStarted' do Android, avança no 'onShareProgress' e morre
  // quando o payload chega — inclusive vazio ou inválido. Se o
  // payload nunca chegar (cópia nativa morta/órfã), o watchdog mata
  // o aviso após [receivingWatchdog] sem progresso, para a pílula
  // nunca ficar presa na tela mostrando uma operação já encerrada.
  static BackgroundLoadingTask? _receivingTask;
  static Timer? _receivingWatchdogTimer;

  @visibleForTesting
  static Duration receivingWatchdog = const Duration(minutes: 5);

  static void _startReceiving(int? total) {
    _endReceiving();
    _receivingTask = BackgroundLoading.begin(
      tr('Recebendo arquivos...'),
      total: total,
    );
    _armReceivingWatchdog();
  }

  /// Progresso por bytes acumulados (arquivo único gigante ou lote
  /// com tamanhos conhecidos): barra avança durante a cópia e o
  /// watchdog é rearmado — sem isso, uma cópia de 2 GB mais longa que
  /// o watchdog perdia a pílula no meio e parecia travada.
  static void _bytesReceiving(int bytesDone, int bytesTotal) {
    if (bytesTotal <= 0) return;
    if (_receivingTask == null) _startReceiving(null);
    _receivingTask?.update(
      fraction: bytesDone / bytesTotal,
      progressText:
          '${formatBytes(bytesDone)} ${tr('de')} ${formatBytes(bytesTotal)}',
    );
    _armReceivingWatchdog();
  }

  static void _progressReceiving(int done, int? total) {
    // Se o 'onShareStarted' se perdeu, o primeiro progresso cria a
    // tarefa — a barra aparece de qualquer jeito.
    if (_receivingTask == null) _startReceiving(total);
    _receivingTask?.update(current: done, total: total);
    _armReceivingWatchdog();
  }

  static void _endReceiving() {
    _receivingWatchdogTimer?.cancel();
    _receivingWatchdogTimer = null;
    _receivingTask?.end();
    _receivingTask = null;
  }

  static void _armReceivingWatchdog() {
    _receivingWatchdogTimer?.cancel();
    _receivingWatchdogTimer = Timer(receivingWatchdog, _endReceiving);
  }

  /// Só para testes: simula o início/fim da cópia nativa.
  @visibleForTesting
  static void debugSimulateShareStarted({int? total}) =>
      _startReceiving(total);

  @visibleForTesting
  static void debugSimulateShareProgress(int done, int total) =>
      _progressReceiving(done, total);

  @visibleForTesting
  static void debugSimulateShareBytes(int bytesDone, int bytesTotal) =>
      _bytesReceiving(bytesDone, bytesTotal);

  @visibleForTesting
  static void debugSimulateShareArrived() => _endReceiving();

  static void _wire() {
    if (_wired) return;
    _wired = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onShareStarted') {
        final args = call.arguments;
        _startReceiving(args is Map ? args['total'] as int? : null);
        return;
      }
      if (call.method == 'onShareBytes') {
        final args = call.arguments;
        if (args is Map) {
          _bytesReceiving(
            (args['bytesDone'] as num?)?.toInt() ?? 0,
            (args['bytesTotal'] as num?)?.toInt() ?? 0,
          );
        }
        return;
      }
      if (call.method == 'onShareProgress') {
        final args = call.arguments;
        if (args is Map) {
          _progressReceiving(
            (args['done'] as int?) ?? 0,
            args['total'] as int?,
          );
        }
        return;
      }
      if (call.method != 'onShare') return;
      // Morre sempre, mesmo com payload vazio/inválido.
      _endReceiving();
      final payload = _parse(call.arguments);
      if (payload != null &&
          (!payload.isEmpty || payload.failedCount > 0)) {
        _controller.add(payload);
      }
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
      failedCount: failed,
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
    // Handler registrado ANTES de pedir: o Android emite
    // onShareStarted/onShareProgress durante a cópia nativa, e a
    // mesma tarefa "Recebendo arquivos..." do app aberto mostra a
    // barra N de total também na abertura a frio.
    _wire();
    try {
      final raw = await _channel.invokeMethod<Object>('getInitialShare');
      return _parse(raw);
    } catch (e) {
      debugPrint('ShareReceiver.getInitialPayload: $e');
      return null;
    } finally {
      // Payload chegou (ou falhou/não havia): a pílula da cópia morre
      // aqui; a importação pra nota tem o progresso dela.
      _endReceiving();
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