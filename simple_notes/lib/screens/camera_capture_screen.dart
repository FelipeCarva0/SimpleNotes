import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:video_player/video_player.dart';

import '../database/tables.dart' show MessageType;
import '../l10n/translations.dart';
import '../services/attachment_service.dart' show PickedAttachment;

/// Resultado da câmera interna: a captura, ou o pedido para cair na
/// câmera do sistema (quando a interna não abre neste aparelho).
class CameraCaptureResult {
  final PickedAttachment? picked;
  final bool useSystemCamera;

  const CameraCaptureResult.captured(this.picked) : useSystemCamera = false;
  const CameraCaptureResult.systemCamera()
    : picked = null,
      useSystemCamera = true;
}

/// Câmera dentro do próprio app (foto e vídeo).
///
/// Antes a captura abria o app de câmera do Android; com pouca
/// memória, o sistema encerrava o Envelo Notes em segundo plano e
/// ele "reiniciava" ao voltar, dependendo da recuperação de captura
/// perdida. Com a câmera interna o processo nunca sai de cena: o
/// arquivo volta direto para a nota. A recuperação continua existindo
/// como rede de segurança para a câmera do sistema (fallback).
class CameraCaptureScreen extends StatefulWidget {
  /// Abre já no modo vídeo.
  final bool startInVideoMode;

  const CameraCaptureScreen({super.key, this.startInVideoMode = false});

  @override
  State<CameraCaptureScreen> createState() => _CameraCaptureScreenState();
}

class _CameraCaptureScreenState extends State<CameraCaptureScreen>
    with WidgetsBindingObserver {
  List<CameraDescription> _cameras = const [];
  CameraController? _controller;
  int _cameraIndex = 0;
  bool _videoMode = false;
  bool _busy = false;
  bool _recording = false;
  bool _paused = false;
  FlashMode _flashMode = FlashMode.off;
  String? _error;
  Timer? _recordTimer;
  int _recordSeconds = 0;
  // Prévia da captura aguardando confirmação: só vai para a nota
  // quando o usuário confirma; refazer descarta o arquivo.
  PickedAttachment? _preview;
  VideoPlayerController? _videoPreview;

  @override
  void initState() {
    super.initState();
    _videoMode = widget.startInVideoMode;
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordTimer?.cancel();
    _videoPreview?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    // No resumed o controller pode estar null justamente porque o
    // inactive o liberou — não pode sair antes de religar a câmera.
    if (state == AppLifecycleState.resumed) {
      if (controller == null && _cameras.isNotEmpty) {
        _startController(_cameras[_cameraIndex]);
      }
      return;
    }
    if (controller == null || !controller.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      // Libera a câmera ao sair de cena; volta ao retornar. Gravando,
      // não mexe: parar no meio perderia o vídeo.
      if (!_recording) {
        controller.dispose();
        _controller = null;
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _init() async {
    try {
      _cameras = await availableCameras();
      debugPrint('Câmera interna: ${_cameras.length} câmera(s)');
    } on CameraException catch (e) {
      _showError(e);
      return;
    } catch (e) {
      // Ex.: plugin ausente no build (sem flutter pub get/reinstalar).
      // Mostra o erro com a saída para a câmera do sistema, em vez
      // de ficar preso numa tela preta.
      debugPrint('Câmera interna indisponível: $e');
      if (mounted) {
        setState(() => _error = tr('Não foi possível abrir a câmera.'));
      }
      return;
    }
    if (_cameras.isEmpty) {
      if (mounted) {
        setState(() => _error = tr('Nenhuma câmera encontrada.'));
      }
      return;
    }
    // Traseira primeiro, como na câmera do sistema.
    _cameraIndex = _cameras.indexWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
    );
    if (_cameraIndex < 0) _cameraIndex = 0;
    await _startController(_cameras[_cameraIndex]);
  }

  Future<void> _startController(CameraDescription description) async {
    final controller = CameraController(
      description,
      ResolutionPreset.high,
      enableAudio: true,
    );
    _controller = controller;
    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      // Flash é opcional: câmera frontal sem flash não pode derrubar
      // a tela inteira com erro — a prévia já abriu e captura normal.
      try {
        await controller.setFlashMode(_flashMode);
      } on CameraException {
        _flashMode = FlashMode.off;
      }
    } on CameraException catch (e) {
      _showError(e);
      return;
    } catch (e) {
      debugPrint('Câmera interna indisponível: $e');
      if (mounted) {
        setState(() => _error = tr('Não foi possível abrir a câmera.'));
      }
      return;
    }
    if (mounted) setState(() => _error = null);
  }

  void _showError(CameraException e) {
    if (!mounted) return;
    setState(() {
      _error = e.code == 'CameraAccessDenied' ||
              e.code == 'CameraAccessDeniedWithoutPrompt' ||
              e.code == 'CameraAccessRestricted'
          ? tr(
              'Permissão de câmera negada. Ative nas configurações do aparelho.',
            )
          : tr('Não foi possível abrir a câmera.');
    });
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _busy) return;
    if (_recording) {
      // Gravando, troca a câmera sem parar o vídeo (gravação
      // persistente). Se o aparelho não suportar, mantém gravando
      // na câmera atual.
      final next = (_cameraIndex + 1) % _cameras.length;
      try {
        await _controller?.setDescription(_cameras[next]);
        _cameraIndex = next;
        if (mounted) setState(() {});
      } on CameraException {
        // Sem suporte à troca gravando: segue na mesma câmera.
      }
      return;
    }
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    final old = _controller;
    _controller = null;
    if (mounted) setState(() {});
    await old?.dispose();
    await _startController(_cameras[_cameraIndex]);
  }

  Future<void> _cycleFlash() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    // No vídeo o flash é lanterna contínua: liga/desliga, inclusive
    // durante a gravação. Na foto, alterna desligado/automático/ligado.
    final next = _videoMode
        ? (_flashMode == FlashMode.torch ? FlashMode.off : FlashMode.torch)
        : switch (_flashMode) {
            FlashMode.off => FlashMode.auto,
            FlashMode.auto => FlashMode.always,
            _ => FlashMode.off,
          };
    try {
      await controller.setFlashMode(next);
      if (mounted) setState(() => _flashMode = next);
    } on CameraException {
      // Aparelho sem flash (ex.: frontal): mantém o modo atual.
    }
  }

  String _friendlyName(String prefix, String path) {
    final s = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '$prefix ${s.year}${two(s.month)}${two(s.day)}-'
        '${two(s.hour)}${two(s.minute)}${two(s.second)}${p.extension(path)}';
  }

  /// Capturou: mostra a prévia. Confirmar manda para a nota;
  /// refazer descarta e volta para a câmera.
  Future<void> _showPreview(XFile file, MessageType tipo, String prefix) async {
    if (!mounted) return;
    final picked = PickedAttachment(
      file: File(file.path),
      nomeOriginal: _friendlyName(prefix, file.path),
      tipo: tipo,
    );
    VideoPlayerController? video;
    if (tipo == MessageType.video) {
      video = VideoPlayerController.file(picked.file);
      try {
        await video.initialize();
        await video.setLooping(true);
        await video.play();
      } catch (_) {
        // Sem prévia reproduzível, ainda dá para confirmar/refazer.
      }
    }
    if (!mounted) {
      await video?.dispose();
      return;
    }
    setState(() {
      _preview = picked;
      _videoPreview = video;
    });
  }

  void _confirmPreview() {
    final picked = _preview;
    if (picked == null || !mounted) return;
    Navigator.pop(context, CameraCaptureResult.captured(picked));
  }

  Future<void> _retake() async {
    final picked = _preview;
    final video = _videoPreview;
    setState(() {
      _preview = null;
      _videoPreview = null;
    });
    await video?.dispose();
    if (picked != null) {
      try {
        await picked.file.delete();
      } catch (_) {}
    }
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _busy) {
      return;
    }
    if (!_videoMode) {
      setState(() => _busy = true);
      try {
        final file = await controller.takePicture();
        await _showPreview(file, MessageType.imagem, 'Foto');
      } on CameraException catch (e) {
        _showError(e);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }

    if (!_recording) {
      try {
        await controller.startVideoRecording(enablePersistentRecording: true);
        _recordSeconds = 0;
        _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          // Pausado, o relógio congela junto com o vídeo.
          if (mounted && !_paused) setState(() => _recordSeconds++);
        });
        if (mounted) {
          setState(() {
            _recording = true;
            _paused = false;
          });
        }
      } on CameraException catch (e) {
        _showError(e);
      }
    } else {
      setState(() => _busy = true);
      try {
        final file = await controller.stopVideoRecording();
        _recordTimer?.cancel();
        await _showPreview(file, MessageType.video, 'Vídeo');
      } on CameraException catch (e) {
        _showError(e);
      } finally {
        if (mounted) {
          setState(() {
            _busy = false;
            _recording = false;
            _paused = false;
          });
        }
      }
    }
  }

  /// Pausa/retoma o vídeo no mesmo arquivo: o trecho pausado não
  /// entra na gravação e a retomada continua de onde parou.
  Future<void> _togglePauseRecording() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        !_recording ||
        _busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      if (_paused) {
        await controller.resumeVideoRecording();
      } else {
        await controller.pauseVideoRecording();
      }
      if (mounted) setState(() => _paused = !_paused);
    } on CameraException catch (e) {
      // Aparelho sem suporte à pausa: segue gravando como estava,
      // sem derrubar a tela nem fingir que pausou.
      debugPrint('Pausa de vídeo recusada: ${e.code}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _focusAt(TapDownDetails details, Size previewSize) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final point = Offset(
      details.localPosition.dx / previewSize.width,
      details.localPosition.dy / previewSize.height,
    );
    try {
      await controller.setFocusPoint(point);
      await controller.setExposurePoint(point);
    } on CameraException {
      // Nem todo aparelho aceita foco por toque; ignora.
    }
  }

  String get _recordLabel {
    final minutes = (_recordSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (_recordSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;

    // Gravando, o voltar do sistema não fecha a tela: fechar no meio
    // descartaria o vídeo. Para sair, para a gravação primeiro.
    return PopScope(
      canPop: !_recording,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
        fit: StackFit.expand,
        children: [
          if (ready)
            LayoutBuilder(
              builder: (context, constraints) {
                final size = Size(constraints.maxWidth, constraints.maxHeight);
                // O sensor é horizontal; na vertical a prévia exibida
                // tem a proporção invertida. Cobrir a tela sem distorcer.
                final sensorRatio = controller.value.aspectRatio;
                final displayRatio = size.height > size.width
                    ? 1 / sensorRatio
                    : sensorRatio;
                return GestureDetector(
                  onTapDown: (d) => _focusAt(d, size),
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: size.width,
                      height: size.width / displayRatio,
                      child: CameraPreview(controller),
                    ),
                  ),
                );
              },
            )
          else
            const Center(child: CircularProgressIndicator(color: Colors.white)),
          if (_error != null)
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.no_photography_outlined,
                      color: Colors.white,
                      size: 48,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: () => Navigator.pop(
                        context,
                        const CameraCaptureResult.systemCamera(),
                      ),
                      icon: const Icon(Icons.photo_camera_outlined),
                      label: Text(
                        tr('Usar câmera do sistema'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (_preview != null) ...[
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black,
                child: _preview!.tipo == MessageType.video
                    ? (_videoPreview != null &&
                              _videoPreview!.value.isInitialized
                          ? GestureDetector(
                              onTap: () {
                                final v = _videoPreview!;
                                v.value.isPlaying ? v.pause() : v.play();
                              },
                              child: Center(
                                child: AspectRatio(
                                  aspectRatio: _videoPreview!.value.aspectRatio,
                                  child: VideoPlayer(_videoPreview!),
                                ),
                              ),
                            )
                          : const Center(
                              child: Icon(
                                Icons.videocam_outlined,
                                color: Colors.white,
                                size: 64,
                              ),
                            ))
                    : Image.file(_preview!.file, fit: BoxFit.contain),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  // Altura curta + fonte grande: os controles da
                  // prévia rolam em vez de estourar a tela.
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight:
                          MediaQuery.sizeOf(context).height * 0.85,
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_preview!.tipo == MessageType.video &&
                          _videoPreview != null &&
                          _videoPreview!.value.isInitialized)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: ValueListenableBuilder<VideoPlayerValue>(
                            valueListenable: _videoPreview!,
                            builder: (context, value, _) {
                              String fmt(Duration d) =>
                                  '${(d.inMinutes).toString().padLeft(2, '0')}:'
                                  '${(d.inSeconds % 60).toString().padLeft(2, '0')}';
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    children: [
                                      IconButton(
                                        onPressed: () => value.isPlaying
                                            ? _videoPreview!.pause()
                                            : _videoPreview!.play(),
                                        icon: Icon(
                                          value.isPlaying
                                              ? Icons.pause
                                              : Icons.play_arrow,
                                          color: Colors.white,
                                        ),
                                      ),
                                      Text(
                                        '${fmt(value.position)} / ${fmt(value.duration)}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                  VideoProgressIndicator(
                                    _videoPreview!,
                                    allowScrubbing: true,
                                    colors: const VideoProgressColors(
                                      playedColor: Colors.white,
                                      bufferedColor: Colors.white38,
                                      backgroundColor: Colors.white24,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                ],
                              );
                            },
                          ),
                        ),
                  // Wrap: em fonte grande os dois botões não
                  // cabem lado a lado e empilham, sem estourar.
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _retake,
                        icon: const Icon(Icons.replay),
                        label: Text(
                          tr(
                            _preview!.tipo == MessageType.video
                                ? 'Gravar outro'
                                : 'Tirar outra',
                          ),
                          textAlign: TextAlign.center,
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white),
                          backgroundColor: Colors.black54,
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: _confirmPreview,
                        icon: const Icon(Icons.check),
                        label: Text(
                          tr('Enviar para a nota'),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
                    ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (_preview == null)
          SafeArea(
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: _recording
                          ? null
                          : () => Navigator.pop(context),
                      icon: const Icon(Icons.close, color: Colors.white),
                      tooltip: tr('Cancelar'),
                    ),
                    const Spacer(),
                    if (_recording)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _paused
                                  ? Icons.pause
                                  : Icons.fiber_manual_record,
                              color: Colors.red,
                              size: 12,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _recordLabel,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    const Spacer(),
                    IconButton(
                      onPressed: ready ? _cycleFlash : null,
                      icon: Icon(
                        switch (_flashMode) {
                          FlashMode.auto => Icons.flash_auto,
                          FlashMode.always || FlashMode.torch => Icons.flash_on,
                          _ => Icons.flash_off,
                        },
                        color: Colors.white,
                      ),
                      tooltip: tr('Flash'),
                    ),
                  ],
                ),
                const Spacer(),
                if (!_recording)
                  SegmentedButton<bool>(
                    // Em fonte grande o ✓ do selecionado roubava
                    // a largura do rótulo.
                    showSelectedIcon:
                        MediaQuery.textScalerOf(context).scale(1) <= 1.6,
                    segments: [
                      ButtonSegment(
                        value: false,
                        icon: const Icon(Icons.photo_camera_outlined),
                        label: Text(
                          tr('Foto'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: const Icon(Icons.videocam_outlined),
                        label: Text(
                          tr('Vídeo'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    selected: {_videoMode},
                    onSelectionChanged: (selection) {
                      setState(() => _videoMode = selection.first);
                      // Lanterna é do vídeo: ao voltar pra foto, apaga.
                      if (!_videoMode && _flashMode == FlashMode.torch) {
                        _flashMode = FlashMode.off;
                        _controller?.setFlashMode(FlashMode.off);
                      }
                    },
                    style: SegmentedButton.styleFrom(
                      backgroundColor: Colors.black54,
                      foregroundColor: Colors.white,
                      selectedForegroundColor: Colors.black,
                      selectedBackgroundColor: Colors.white,
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    if (_recording)
                      IconButton(
                        onPressed: _busy ? null : _togglePauseRecording,
                        icon: Icon(
                          _paused ? Icons.play_arrow : Icons.pause,
                          color: Colors.white,
                          size: 32,
                        ),
                        tooltip: tr(
                          _paused ? 'Retomar gravação' : 'Pausar gravação',
                        ),
                      )
                    else
                      const SizedBox(width: 48),
                    GestureDetector(
                      onTap: ready && !_busy ? _capture : null,
                      child: Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 4),
                        ),
                        child: Center(
                          child: Container(
                            width: _recording ? 28 : 56,
                            height: _recording ? 28 : 56,
                            decoration: BoxDecoration(
                              color: _videoMode ? Colors.red : Colors.white,
                              borderRadius: BorderRadius.circular(
                                _recording ? 6 : 28,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: _cameras.length > 1 && !_busy
                          ? _switchCamera
                          : null,
                      icon: const Icon(
                        Icons.cameraswitch_outlined,
                        color: Colors.white,
                        size: 32,
                      ),
                      tooltip: tr('Trocar câmera'),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
          ],
        ),
      ),
    );
  }
}
