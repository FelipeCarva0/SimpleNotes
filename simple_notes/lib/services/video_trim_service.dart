import 'dart:io';

import 'package:flutter/services.dart';

/// Recorte de vídeo (só início/fim) feito no Android com
/// MediaExtractor + MediaMuxer, sem re-encodar: as amostras são
/// copiadas como estão, então o corte começa no quadro-chave
/// anterior ao início pedido (pode incluir um trecho um pouco antes)
/// e a saída é sempre MP4. Formatos/codecs que o MediaMuxer não
/// aceita (ex.: MKV/AVI, alguns codecs) falham com
/// [VideoTrimException] de código `unsupported` e o original fica
/// intacto — quem chama só substitui o arquivo depois do sucesso.
///
/// Contrato com o MainActivity (canal `simple_notes/video_trim`):
/// - `probe` {input, startMs, endMs} → {actualStartMs,
///   expectedDurationMs}: onde o corte realmente começa (quadro-chave
///   anterior ao início pedido) e a duração do arquivo salvo, para a
///   tela mostrar o tempo que vai sair, não o trecho escolhido.
/// - `trim` {jobId, input, output, startMs, endMs} → {actualStartMs,
///   expectedDurationMs}
///   ou erro com código `unsupported`/`cancelled`/`io`/`invalid`.
/// - `cancel` {jobId} → pede o cancelamento do recorte em andamento.
/// - O nativo chama `onProgress` {jobId, progress 0..1} de volta.
class VideoTrimService {
  static const MethodChannel channel = MethodChannel(
    'simple_notes/video_trim',
  );

  int _nextJobId = 0;
  int? _activeJobId;
  void Function(double progress)? _onProgress;

  bool get isTrimming => _activeJobId != null;

  /// Sonda o início efetivo do recorte de [input] entre [start] e
  /// [end] sem escrever nada: o quadro-chave onde o corte começa e a
  /// duração esperada do arquivo salvo (`end - início efetivo`).
  Future<VideoTrimProbe> probe({
    required File input,
    required Duration start,
    required Duration end,
  }) async {
    try {
      final result = await channel.invokeMapMethod<String, Object?>(
        'probe',
        {
          'input': input.path,
          'startMs': start.inMilliseconds,
          'endMs': end.inMilliseconds,
        },
      );
      final actualStartMs = (result?['actualStartMs'] as num?)?.toInt();
      final expectedMs = (result?['expectedDurationMs'] as num?)?.toInt();
      final actualStart = Duration(
        milliseconds: actualStartMs ?? start.inMilliseconds,
      );
      return VideoTrimProbe(
        actualStart: actualStart,
        expectedDuration: expectedMs == null
            ? end - actualStart
            : Duration(milliseconds: expectedMs),
      );
    } on MissingPluginException {
      throw const VideoTrimException(
        'unsupported',
        'Recorte de vídeo não disponível nesta plataforma.',
      );
    } on PlatformException catch (e) {
      throw VideoTrimException(e.code, e.message ?? 'Falha na sondagem.');
    }
  }

  /// Recorta [input] para [output] (arquivo novo; não toca no
  /// original). [onProgress] recebe 0..1 conforme as amostras são
  /// copiadas. Devolve o início real do trecho (quadro-chave), que pode
  /// ser um pouco antes de [start].
  Future<Duration> trim({
    required File input,
    required File output,
    required Duration start,
    required Duration end,
    void Function(double progress)? onProgress,
  }) async {
    if (_activeJobId != null) {
      throw const VideoTrimException(
        'busy',
        'Já há um recorte de vídeo em andamento.',
      );
    }
    final jobId = _nextJobId++;
    _activeJobId = jobId;
    _onProgress = onProgress;
    channel.setMethodCallHandler(_handleNativeCall);
    try {
      final result = await channel.invokeMapMethod<String, Object?>('trim', {
        'jobId': jobId,
        'input': input.path,
        'output': output.path,
        'startMs': start.inMilliseconds,
        'endMs': end.inMilliseconds,
      });
      final actualStartMs = (result?['actualStartMs'] as num?)?.toInt();
      return Duration(milliseconds: actualStartMs ?? start.inMilliseconds);
    } on MissingPluginException {
      // Plataforma sem o canal (ex.: testes/desktop): sem suporte.
      throw const VideoTrimException(
        'unsupported',
        'Recorte de vídeo não disponível nesta plataforma.',
      );
    } on PlatformException catch (e) {
      throw VideoTrimException(e.code, e.message ?? 'Falha no recorte.');
    } finally {
      if (_activeJobId == jobId) {
        _activeJobId = null;
        _onProgress = null;
      }
    }
  }

  /// Pede o cancelamento do recorte em andamento (se houver). O
  /// futuro de [trim] completa com código `cancelled`.
  Future<void> cancel() async {
    final jobId = _activeJobId;
    if (jobId == null) return;
    try {
      await channel.invokeMethod<void>('cancel', {'jobId': jobId});
    } on MissingPluginException {
      // Sem canal não há o que cancelar.
    } on PlatformException {
      // Cancelar é best-effort: o erro real vem pelo futuro do trim.
    }
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method != 'onProgress') return null;
    final args = call.arguments;
    if (args is! Map) return null;
    if (args['jobId'] != _activeJobId) return null;
    final progress = (args['progress'] as num?)?.toDouble();
    if (progress != null) {
      _onProgress?.call(progress.clamp(0.0, 1.0));
    }
    return null;
  }
}

/// Resultado da sondagem do recorte: início efetivo (quadro-chave)
/// e duração esperada do arquivo salvo.
class VideoTrimProbe {
  final Duration actualStart;
  final Duration expectedDuration;
  const VideoTrimProbe({
    required this.actualStart,
    required this.expectedDuration,
  });
}

/// Falha do recorte com código estável para a tela traduzir:
/// `unsupported` (formato/codec sem suporte), `cancelled`, `invalid`
/// (trecho inválido), `busy` ou `io` (leitura/escrita).
class VideoTrimException implements Exception {
  final String code;
  final String message;
  const VideoTrimException(this.code, this.message);

  bool get isCancelled => code == 'cancelled';
  bool get isUnsupported => code == 'unsupported';

  @override
  String toString() => 'VideoTrimException($code): $message';
}
