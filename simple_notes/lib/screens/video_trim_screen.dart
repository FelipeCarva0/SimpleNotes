import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:video_player/video_player.dart';

import '../l10n/translations.dart';
import '../media/media_edit_logic.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../repositories/conversation_repository.dart';
import '../services/video_trim_service.dart';
import '../storage/media_storage.dart';
import '../utils/format.dart';
import '../widgets/background_loading.dart';
import '../widgets/landscape_form_dialog.dart';

/// Recorte de vídeo da anotação: só início/fim, com prévia do trecho.
///
/// O corte é feito no Android (MediaExtractor + MediaMuxer, sem
/// re-encodar) num arquivo temporário; só depois do sucesso ele
/// substitui o arquivo da mesma anotação de forma atômica
/// (`updateAttachmentFile`, só o tamanho muda no banco). Sem
/// re-encodar, o corte começa no quadro-chave anterior ao início
/// escolhido; a tela sonda esse início efetivo no nativo e mostra a
/// duração que o arquivo salvo realmente terá (não a do trecho
/// escolhido). A saída é MP4 no mesmo caminho/nome — formato sem
/// suporte falha com erro claro e o original fica intacto.
class VideoTrimScreen extends ConsumerStatefulWidget {
  final Message message;
  const VideoTrimScreen({super.key, required this.message});

  @override
  ConsumerState<VideoTrimScreen> createState() => _VideoTrimScreenState();
}

class _VideoTrimScreenState extends ConsumerState<VideoTrimScreen>
    with WidgetsBindingObserver {
  late final ConversationRepository _repo;
  late final MediaStorage _storage;
  final _trimService = VideoTrimService();

  File? _file;
  VideoPlayerController? _controller;
  TrimRange? _range;
  bool _loading = true;
  String? _loadError;
  bool _saving = false;
  double _progress = 0;
  bool _previewing = false;

  // Plano real do recorte (início no quadro-chave + duração do
  // arquivo salvo), sondado no nativo a cada mudança de trecho.
  // Sem sondagem ainda, a tela mostra o trecho escolhido.
  TrimPlan? _plan;
  Timer? _probeTimer;
  int _probeToken = 0;

  bool get _dirty => _range != null && !_range!.isFull;

  @override
  void initState() {
    super.initState();
    _repo = ref.read(conversationRepositoryProvider);
    _storage = ref.read(mediaStorageProvider);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    _probeTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller?.removeListener(_onPlayerChanged);
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _controller?.pause();
  }

  Future<void> _load() async {
    try {
      final path = widget.message.arquivoPath;
      if (path == null) throw StateError('sem arquivo');
      final file = await _storage.resolve(path);
      if (!await file.exists()) throw StateError('arquivo ausente');
      final controller = VideoPlayerController.file(file);
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      controller.addListener(_onPlayerChanged);
      setState(() {
        _file = file;
        _controller = controller;
        _range = TrimRange.full(controller.value.duration);
        _loading = false;
      });
      _scheduleProbe();
    } catch (e) {
      debugPrint('Erro ao abrir vídeo para recorte: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = tr('Não foi possível abrir este vídeo para edição.');
      });
    }
  }

  /// Prévia do trecho: para sozinha ao chegar no fim escolhido.
  void _onPlayerChanged() {
    final controller = _controller;
    final range = _range;
    if (controller == null || range == null) return;
    if (_previewing &&
        controller.value.isPlaying &&
        controller.value.position >= range.end) {
      controller.pause();
      controller.seekTo(range.end);
      if (mounted) setState(() => _previewing = false);
    }
  }

  Future<void> _preview() async {
    final controller = _controller;
    final range = _range;
    if (controller == null || range == null || _saving) return;
    // Prévia do que será salvo: começa no quadro-chave efetivo,
    // não no início escolhido (que pode cair no meio do GOP).
    await controller.seekTo(_plan?.actualStart ?? range.start);
    if (!mounted) return;
    setState(() => _previewing = true);
    await controller.play();
  }

  void _togglePlay() {
    final controller = _controller;
    final range = _range;
    if (controller == null || range == null || _saving) return;
    if (controller.value.isPlaying) {
      controller.pause();
      setState(() => _previewing = false);
    } else if (controller.value.position >= range.end ||
        controller.value.position < (_plan?.actualStart ?? range.start)) {
      _preview();
    } else {
      setState(() => _previewing = true);
      controller.play();
    }
  }

  void _setRange(TrimRange range, {required bool seekToStart}) {
    final controller = _controller;
    setState(() {
      _range = range;
      _previewing = false;
      // Plano antigo não vale para o trecho novo: até a sondagem
      // voltar, mostra o trecho escolhido em vez de um tempo errado.
      _plan = null;
    });
    controller?.pause();
    controller?.seekTo(seekToStart ? range.start : range.end);
    _scheduleProbe();
  }

  /// Sonda o início efetivo/duração salva do trecho atual, com
  /// espera curta para não sondar a cada pixel do arrasto. Resposta
  /// de trecho já trocado é descartada pelo token.
  void _scheduleProbe() {
    _probeTimer?.cancel();
    final token = ++_probeToken;
    _probeTimer = Timer(const Duration(milliseconds: 350), () async {
      final file = _file;
      final range = _range;
      if (file == null || range == null || !mounted) return;
      try {
        final probe = await _trimService.probe(
          input: file,
          start: range.start,
          end: range.end,
        );
        if (!mounted || token != _probeToken) return;
        setState(() {
          _plan = trimPlan(
            requestedStart: range.start,
            actualStart: probe.actualStart,
            end: range.end,
          );
        });
      } catch (_) {
        // Sem sondagem (formato/plataforma): fica o trecho escolhido;
        // o salvar continua reportando o erro real, se houver.
      }
    });
  }

  // ---------------------------------------------------------------
  // Salvar / sair
  // ---------------------------------------------------------------

  Future<void> _save() async {
    final file = _file;
    final range = _range;
    if (file == null || range == null || _saving || !_dirty) return;
    await _controller?.pause();
    if (!mounted) return;
    setState(() {
      _saving = true;
      _progress = 0;
      _previewing = false;
    });

    File? output;
    try {
      final tmpDir = await getTemporaryDirectory();
      output = File(p.join(tmpDir.path, 'trim-${const Uuid().v4()}.mp4'));
      final out = output;
      // A pílula cobre só o trabalho (recortar + trocar o arquivo),
      // com o percentual vindo dos eventos do nativo.
      await BackgroundLoading.run(tr('Recortando vídeo...'), (task) async {
        await _trimService.trim(
          input: file,
          output: out,
          start: range.start,
          end: range.end,
          onProgress: (progress) {
            final percent = (progress * 100).round();
            task.update(label: '${tr('Recortando vídeo...')} $percent%');
            if (mounted) setState(() => _progress = progress);
          },
        );
        // Troca atômica: temporário + rename sobre o original, só o
        // tamanho muda no banco. Consome o temporário.
        await _repo.updateAttachmentFile(widget.message.id, out);
      });
      if (!mounted) return;
      Navigator.pop(context, true);
    } on VideoTrimException catch (e) {
      debugPrint('Erro ao recortar vídeo (${e.code}): ${e.message}');
      if (!mounted) return;
      setState(() => _saving = false);
      _showSnack(
        e.isCancelled
            ? tr('Recorte cancelado.')
            : e.isUnsupported
            ? tr(
                'Este formato de vídeo não pode ser recortado aqui. '
                'O arquivo original não foi alterado.',
              )
            : tr(
                'Não foi possível recortar o vídeo. '
                'O arquivo original não foi alterado.',
              ),
      );
    } catch (e) {
      debugPrint('Erro ao salvar vídeo recortado: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      _showSnack(
        tr(
          'Não foi possível recortar o vídeo. '
          'O arquivo original não foi alterado.',
        ),
      );
    } finally {
      // Sucesso consome o temporário na troca; falha/cancelamento
      // não deixa parcial para trás.
      final out = output;
      if (out != null && await out.exists()) {
        try {
          await out.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _cancelTrim() => _trimService.cancel();

  Future<void> _confirmExit() async {
    if (_saving) return;
    if (!_dirty) {
      Navigator.pop(context, false);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.save_outlined,
        title: Text(tr('Alterações não salvas')),
        content: Text(tr('Deseja salvar o recorte deste vídeo?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'keep'),
            child: Text(tr('Continuar editando')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'discard'),
            child: Text(tr('Descartar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'save'),
            child: Text(tr('Salvar')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'save') {
      await _save();
    } else if (choice == 'discard') {
      Navigator.pop(context, false);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ---------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_dirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _saving) return;
        _confirmExit();
      },
      child: Scaffold(
        appBar: standardFormAppBar(
          context,
          icon: Icons.content_cut,
          title: Text(tr('Editar vídeo')),
          actions: [
            TextButton(
              onPressed: _saving ? _cancelTrim : _confirmExit,
              child: Text(tr('Cancelar')),
            ),
            FilledButton(
              onPressed: (_dirty && !_saving) ? _save : null,
              child: Text(tr('Salvar')),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _loadError != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(_loadError!, textAlign: TextAlign.center),
                ),
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  final isLandscape =
                      constraints.maxWidth > constraints.maxHeight &&
                      constraints.maxWidth >= 560;
                  if (isLandscape) {
                    return Row(
                      children: [
                        Expanded(child: _videoArea(context)),
                        SizedBox(
                          width: 340,
                          child: SingleChildScrollView(
                            child: _controls(context),
                          ),
                        ),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      Expanded(child: _videoArea(context)),
                      _controls(context),
                    ],
                  );
                },
              ),
      ),
    );
  }

  Widget _videoArea(BuildContext context) {
    final controller = _controller!;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _togglePlay,
      child: Center(
        child: AspectRatio(
          aspectRatio: controller.value.aspectRatio,
          child: VideoPlayer(controller),
        ),
      ),
    );
  }

  Widget _stepRow({
    required String label,
    required Duration value,
    required ValueChanged<Duration> onStep,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(width: 64, child: Text(label)),
        IconButton(
          icon: const Icon(Icons.remove_circle_outline),
          tooltip: tr('Um segundo antes'),
          onPressed: _saving
              ? null
              : () => onStep(value - const Duration(seconds: 1)),
        ),
        SizedBox(
          width: 56,
          child: Text(formatDuration(value), textAlign: TextAlign.center),
        ),
        IconButton(
          icon: const Icon(Icons.add_circle_outline),
          tooltip: tr('Um segundo depois'),
          onPressed: _saving
              ? null
              : () => onStep(value + const Duration(seconds: 1)),
        ),
      ],
    );
  }

  Widget _controls(BuildContext context) {
    final controller = _controller!;
    final range = _range!;
    final duration = range.duration;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, value, _) => Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(formatDuration(value.position)),
                  Text(formatDuration(duration)),
                ],
              ),
            ),
            RangeSlider(
              values: RangeValues(
                range.start.inMilliseconds.toDouble(),
                range.end.inMilliseconds.toDouble(),
              ),
              min: 0,
              max: duration.inMilliseconds.toDouble().clamp(1, double.infinity),
              labels: RangeLabels(
                formatDuration(range.start),
                formatDuration(range.end),
              ),
              onChanged: _saving
                  ? null
                  : (values) {
                      final newStart = Duration(
                        milliseconds: values.start.round(),
                      );
                      final newEnd = Duration(
                        milliseconds: values.end.round(),
                      );
                      final startMoved = newStart != range.start;
                      _setRange(
                        TrimRange.clamped(
                          start: newStart,
                          end: newEnd,
                          duration: duration,
                        ),
                        seekToStart: startMoved,
                      );
                    },
            ),
            _stepRow(
              label: tr('Início'),
              value: range.start,
              onStep: (value) =>
                  _setRange(range.withStart(value), seekToStart: true),
            ),
            _stepRow(
              label: tr('Fim'),
              value: range.end,
              onStep: (value) =>
                  _setRange(range.withEnd(value), seekToStart: false),
            ),
            Text(
              '${tr('Trecho')}: '
              '${formatDuration(_plan?.expectedLength ?? range.length)}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (_plan != null &&
                _plan!.actualStart != range.start) ...[
              const SizedBox(height: 2),
              Text(
                '${tr('Início real (quadro-chave)')}: '
                '${formatDuration(_plan!.actualStart)}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (_saving) ...[
              LinearProgressIndicator(value: _progress),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _cancelTrim,
                icon: const Icon(Icons.close),
                label: Text(tr('Cancelar recorte')),
              ),
            ] else
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: controller,
                builder: (context, value, _) => FilledButton.tonalIcon(
                  onPressed: value.isPlaying ? _togglePlay : _preview,
                  icon: Icon(
                    value.isPlaying ? Icons.pause : Icons.play_arrow,
                  ),
                  label: Text(tr('Pré-visualizar trecho')),
                ),
              ),
            const SizedBox(height: 8),
            Text(
              tr(
                'O corte começa no quadro-chave anterior ao início '
                'escolhido, sem re-encodar; a duração do trecho acima '
                'já é a do arquivo salvo, um MP4 no mesmo arquivo.',
              ),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
