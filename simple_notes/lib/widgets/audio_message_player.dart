import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../screens/file_viewer_screen.dart';
import '../utils/format.dart';
import 'highlighted_text.dart';
import '../l10n/translations.dart';
import 'structured_text.dart' show scaledMaxLines;

/// Coordenação da reprodução inline de áudio: um áudio por vez na
/// nota inteira. Começar um pausa o anterior, esteja ele no
/// balão do Padrão ou na linha do Caderno. O controller de cada
/// áudio vive no seu widget; aqui só fica quem está tocando agora.
abstract final class AudioPlaybackCoordinator {
  static VideoPlayerController? _current;

  /// Registra [controller] como o áudio atual, pausando o anterior
  /// se ele ainda estiver tocando.
  static void claim(VideoPlayerController controller) {
    final previous = _current;
    if (previous != null &&
        !identical(previous, controller) &&
        previous.value.isPlaying) {
      previous.pause();
    }
    _current = controller;
  }

  /// Solta o registro quando o widget do áudio sai da tela (sair da
  /// nota, bloquear nota protegida, rolar para longe).
  static void release(VideoPlayerController controller) {
    if (identical(_current, controller)) _current = null;
  }
}

/// Áudio tocável na própria nota (balão do Padrão e linha do
/// Caderno): botão de play/pausa que reproduz ali mesmo, sem abrir
/// outra tela, com duração e progresso. Reaproveita o
/// `video_player` (já é dependência; o `MediaViewer` toca áudio com
/// ele) e o mesmo ciclo de vida: pausa com o app em segundo plano
/// e o controller é descartado ao sair da tela — o que também
/// cobre sair da nota e bloquear nota protegida (a lista
/// é limpa e o widget desmonta). Um áudio por vez, via
/// [AudioPlaybackCoordinator].
///
/// Com o nome visível: botão + nome + tamanho + progresso. Com
/// "Ocultar nome" ligado: botão + faixa de barrinhas estilo
/// WhatsApp + duração, sem nome e sem tamanho — nos dois modos e
/// nos dois estados da miniatura. A faixa é um DESENHO
/// determinístico (semente estável por anotação/arquivo: a mesma
/// faixa toda vez que abrir) com preenchimento conforme o
/// progresso; NÃO é a frequência real extraída do áudio — isso
/// pediria um plugin novo, ainda não aprovado. Toque na faixa
/// avança/volta (seek). Toque fora do botão e da faixa mantém o
/// comportamento atual (abre o visualizador); em modo seleção, o
/// `IgnorePointer` de fora bloqueia o botão como nas prévias. A
/// busca continua encontrando pelo nome real.
class AudioMessageContent extends ConsumerStatefulWidget {
  final Message message;

  /// Ocultar nome ligado: faixa de barrinhas no lugar do nome.
  final bool hideName;
  final SearchHighlight? highlight;

  /// Linha do Caderno (cores sobre a superfície, faixa ocupando a
  /// largura da linha) em vez de balão do Padrão (cores sobre o
  /// container primário, faixa com teto de largura para o balão
  /// não esticar até o limite).
  final bool notebook;

  const AudioMessageContent({
    super.key,
    required this.message,
    this.hideName = false,
    this.highlight,
    this.notebook = false,
  });

  @override
  ConsumerState<AudioMessageContent> createState() =>
      _AudioMessageContentState();
}

class _AudioMessageContentState extends ConsumerState<AudioMessageContent>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  bool _missing = false;

  /// Player não inicializou (formato não suportado no aparelho):
  /// a estrutura continua na tela e o botão cai para o
  /// visualizador, que oferece abrir em outro app.
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resolve();
  }

  @override
  void didUpdateWidget(covariant AudioMessageContent old) {
    super.didUpdateWidget(old);
    if (old.message.arquivoPath != widget.message.arquivoPath) {
      _disposeController();
      _missing = false;
      _failed = false;
      _resolve();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Nunca toca em segundo plano (mesmo padrão do MediaViewer).
    if (state == AppLifecycleState.paused) _controller?.pause();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeController();
    super.dispose();
  }

  void _disposeController() {
    final controller = _controller;
    if (controller == null) return;
    _controller = null;
    AudioPlaybackCoordinator.release(controller);
    controller.dispose();
  }

  Future<void> _resolve() async {
    final path = widget.message.arquivoPath;
    if (path == null) {
      if (mounted) setState(() => _missing = true);
      return;
    }
    final file = await ref.read(mediaStorageProvider).resolve(path);
    if (!mounted) return;
    if (!await file.exists()) {
      if (mounted) setState(() => _missing = true);
      return;
    }
    if (!mounted) return;
    final controller = VideoPlayerController.file(file);
    _controller = controller;
    try {
      await controller.initialize();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      return;
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggle() async {
    final controller = _controller;
    if (controller == null || _failed || !controller.value.isInitialized) {
      // Sem player (formato não suportado): o visualizador mostra o
      // aviso e oferece abrir em outro app, como antes.
      if (_failed) await openFileViewer(context, widget.message);
      return;
    }
    if (controller.value.isPlaying) {
      await controller.pause();
      return;
    }
    AudioPlaybackCoordinator.claim(controller);
    // Terminou de tocar: play de novo recomeça do início.
    if (controller.value.position >= controller.value.duration &&
        controller.value.duration > Duration.zero) {
      await controller.seekTo(Duration.zero);
    }
    await controller.play();
  }

  void _seekToFraction(double fraction) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final duration = controller.value.duration;
    if (duration <= Duration.zero) return;
    controller.seekTo(duration * fraction.clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = widget.notebook
        ? scheme.onSurface
        : scheme.onPrimaryContainer;

    if (_missing) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.broken_image_outlined, color: color),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                tr('Arquivo indisponível'),
                style: TextStyle(color: color),
              ),
            ),
          ],
        ),
      );
    }

    final controller = _controller;
    final content = controller == null
        ? _buildContent(context, scheme, color, null)
        : ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: controller,
            builder: (context, value, _) =>
                _buildContent(context, scheme, color, value),
          );

    if (widget.notebook) {
      // O toque fora do botão/faixa é o da entrada inteira (abre o
      // visualizador), tratado pelo NotebookEntry.
      return content;
    }
    // Balão: toque fora do botão/faixa abre o visualizador, como no
    // cartão de arquivo; o botão e a faixa vencem o gesto na área
    // deles.
    return InkWell(
      onTap: () => openFileViewer(context, widget.message),
      child: content,
    );
  }

  Widget _buildContent(
    BuildContext context,
    ColorScheme scheme,
    Color color,
    VideoPlayerValue? value,
  ) {
    final ready = value?.isInitialized ?? false;
    final playing = value?.isPlaying ?? false;
    final duration = ready ? value!.duration : Duration.zero;
    final position = ready ? value!.position : Duration.zero;
    final progress = duration > Duration.zero
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    final button = IconButton.filled(
      tooltip: playing ? 'Pausar' : 'Reproduzir',
      iconSize: 22,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
      ),
      icon: Icon(playing ? Icons.pause : Icons.play_arrow),
      onPressed: _toggle,
    );

    if (widget.hideName) {
      // Nome oculto: botão + faixa + duração (posição, enquanto
      // toca/pausado no meio). Sem nome, sem tamanho.
      final timeText = !ready
          ? '--:--'
          : formatDuration(position > Duration.zero ? position : duration);
      final waveform = AudioWaveform(
        bars: audioWaveformBars(
          '${widget.message.id}|${widget.message.arquivoPath}|'
          '${widget.message.arquivoTamanhoBytes}',
        ),
        progress: progress,
        playedColor: scheme.primary,
        remainingColor: color.withValues(alpha: 0.35),
        onSeek: _seekToFraction,
      );
      return Row(
        mainAxisSize: widget.notebook ? MainAxisSize.max : MainAxisSize.min,
        children: [
          button,
          const SizedBox(width: 8),
          if (widget.notebook)
            Expanded(child: waveform)
          else
            // Balão: faixa com teto de largura, encolhendo em tela
            // estreita para não estourar os 70% do balão.
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: waveform,
              ),
            ),
          const SizedBox(width: 8),
          Text(
            timeText,
            style: TextStyle(
              color: color.withValues(alpha: 0.75),
              fontSize: 12,
            ),
          ),
        ],
      );
    }

    // Nome visível: botão + nome + tamanho, com duração e barra de
    // progresso da reprodução.
    final rawName = widget.message.arquivoNomeExibicao;
    final name = (rawName == null || rawName.isEmpty) ? tr('Áudio') : rawName;
    final size = formatBytes(widget.message.arquivoTamanhoBytes);
    final timeText = ready ? '${formatDuration(position)} / ${formatDuration(duration)}' : null;
    final details = [
      if (size.isNotEmpty) size,
      ?timeText,
    ].join('  ·  ');

    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        highlightedText(
          name,
          TextStyle(color: color, fontWeight: FontWeight.w500),
          widget.highlight,
          maxLines: scaledMaxLines(context, widget.notebook ? 1 : 2),
          overflow: TextOverflow.ellipsis,
        ),
        if (details.isNotEmpty)
          Text(
            details,
            style: TextStyle(
              color: color.withValues(alpha: 0.7),
              fontSize: 12,
            ),
          ),
        const SizedBox(height: 4),
        LinearProgressIndicator(
          value: progress,
          minHeight: 3,
          borderRadius: BorderRadius.circular(2),
          backgroundColor: color.withValues(alpha: 0.2),
          color: scheme.primary,
        ),
      ],
    );

    return Row(
      mainAxisSize: widget.notebook ? MainAxisSize.max : MainAxisSize.min,
      children: [
        button,
        const SizedBox(width: 10),
        if (widget.notebook)
          Expanded(child: column)
        else
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 140),
              child: column,
            ),
          ),
      ],
    );
  }
}

/// Faixa de barrinhas do áudio (desenho estilo WhatsApp): alturas
/// determinísticas de [audioWaveformBars], preenchidas conforme o
/// [progress] da reprodução. Toque ou arraste busca a posição
/// correspondente ([onSeek] recebe a fração 0..1). NÃO é a
/// frequência real do áudio — ver [AudioMessageContent].
class AudioWaveform extends StatelessWidget {
  final List<double> bars;

  /// Fração reproduzida, 0..1.
  final double progress;
  final Color playedColor;
  final Color remainingColor;
  final ValueChanged<double>? onSeek;

  const AudioWaveform({
    super.key,
    required this.bars,
    required this.progress,
    required this.playedColor,
    required this.remainingColor,
    this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        void seekAt(double dx) {
          if (constraints.maxWidth <= 0) return;
          onSeek?.call((dx / constraints.maxWidth).clamp(0.0, 1.0));
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) => seekAt(details.localPosition.dx),
          onHorizontalDragUpdate: (details) =>
              seekAt(details.localPosition.dx),
          child: SizedBox(
            // Alvo de toque da faixa: 36 em fonte normal, mais alto
            // em fonte grande (as barrinhas acompanham a altura).
            height: 36 *
                MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.4),
            child: CustomPaint(
              painter: _WaveformPainter(
                bars: bars,
                progress: progress,
                playedColor: playedColor,
                remainingColor: remainingColor,
              ),
              size: Size.infinite,
            ),
          ),
        );
      },
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final List<double> bars;
  final double progress;
  final Color playedColor;
  final Color remainingColor;

  const _WaveformPainter({
    required this.bars,
    required this.progress,
    required this.playedColor,
    required this.remainingColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty || size.width <= 0 || size.height <= 0) return;
    final step = size.width / bars.length;
    final barWidth = math.min(3.0, step * 0.6);
    final playedPaint = Paint()..color = playedColor;
    final remainingPaint = Paint()..color = remainingColor;
    for (var i = 0; i < bars.length; i++) {
      final centerX = step * i + step / 2;
      // Barrinha já reproduzida quando o centro dela está antes do
      // ponto atual da reprodução.
      final played = (i + 0.5) / bars.length <= progress;
      final height = math.max(3.0, bars[i] * size.height);
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(centerX, size.height / 2),
          width: barWidth,
          height: height,
        ),
        Radius.circular(barWidth / 2),
      );
      canvas.drawRRect(rect, played ? playedPaint : remainingPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter old) =>
      old.bars != bars ||
      old.progress != progress ||
      old.playedColor != playedColor ||
      old.remainingColor != remainingColor;
}

/// Alturas determinísticas das barrinhas da faixa (0..1), geradas
/// de uma semente estável (anotação/arquivo): a mesma faixa toda
/// vez que abrir, em qualquer aparelho. É só um desenho — não lê
/// o conteúdo do áudio.
final _waveformCache = <String, List<double>>{};

List<double> audioWaveformBars(String seed, {int count = 36}) {
  final cacheKey = '$seed#$count';
  final cached = _waveformCache[cacheKey];
  if (cached != null) return cached;
  // FNV-1a sobre a semente (hashCode de String não é garantido
  // estável entre execuções/versões; este é).
  var state = 0x811c9dc5;
  for (final unit in seed.codeUnits) {
    state ^= unit;
    state = (state * 0x01000193) & 0xffffffff;
  }
  if (state == 0) state = 0x1234567;

  double next() {
    // xorshift32.
    state ^= (state << 13) & 0xffffffff;
    state ^= state >> 17;
    state ^= (state << 5) & 0xffffffff;
    state &= 0xffffffff;
    return state / 0xffffffff;
  }

  final bars = <double>[];
  var level = 0.5;
  for (var i = 0; i < count; i++) {
    // O nível anda em direção a um alvo aleatório: barrinhas
    // vizinhas parecidas, como numa faixa de verdade.
    final target = 0.2 + next() * 0.8;
    level += (target - level) * 0.55;
    bars.add(level.clamp(0.15, 1.0));
  }
  if (_waveformCache.length >= 128) _waveformCache.clear();
  return _waveformCache[cacheKey] = bars;
}
