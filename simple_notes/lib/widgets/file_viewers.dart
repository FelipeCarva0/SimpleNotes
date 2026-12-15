import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../utils/format.dart';
import '../l10n/translations.dart';

// ---------------------------------------------------------------------
// Fallback
// ---------------------------------------------------------------------

class UnsupportedView extends StatelessWidget {
  final String? reason;
  final VoidCallback onOpenExternal;
  const UnsupportedView({
    super.key,
    required this.onOpenExternal,
    this.reason,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.insert_drive_file_outlined, size: 64),
            const SizedBox(height: 12),
            Text(reason ?? tr('Não há visualização interna para este formato.'), textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: onOpenExternal,
              icon: const Icon(Icons.open_in_new),
              label: Text(tr('Abrir em outro app')),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Zoom (imagem e SVG): pinça, pan e duplo toque.
// `onZoomChanged` permite à tela desligar o swipe entre páginas enquanto
// o conteúdo está ampliado (senão o pan brigaria com o PageView).
// ---------------------------------------------------------------------

class _Zoomable extends StatefulWidget {
  final Widget child;
  final ValueChanged<bool>? onZoomChanged;
  const _Zoomable({required this.child, this.onZoomChanged});

  @override
  State<_Zoomable> createState() => _ZoomableState();
}

class _ZoomableState extends State<_Zoomable> {
  final _tc = TransformationController();
  Offset _tapPos = Offset.zero;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _tc.addListener(_onChange);
  }

  @override
  void dispose() {
    _tc.removeListener(_onChange);
    _tc.dispose();
    super.dispose();
  }

  void _onChange() {
    final z = _tc.value.getMaxScaleOnAxis() > 1.01;
    if (z != _zoomed) {
      _zoomed = z;
      widget.onZoomChanged?.call(z);
    }
  }

  void _onDoubleTap() {
    if (_zoomed) {
      _tc.value = Matrix4.identity();
      return;
    }
    const s = 2.5;
    final p = _tapPos;
    // Escala s com o ponto tocado fixo na tela (matriz column-major).
    _tc.value = Matrix4(
      s, 0, 0, 0, //
      0, s, 0, 0, //
      0, 0, 1, 0, //
      -p.dx * (s - 1), -p.dy * (s - 1), 0, 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTapDown: (d) => _tapPos = d.localPosition,
      onDoubleTap: _onDoubleTap,
      child: InteractiveViewer(
        transformationController: _tc,
        minScale: 1,
        maxScale: 6,
        child: Center(child: widget.child),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Imagem / GIF (GIF e WebP animados rodam sozinhos)
// ---------------------------------------------------------------------

class ImageViewer extends StatelessWidget {
  final File file;
  final VoidCallback onOpenExternal;
  final ValueChanged<bool>? onZoomChanged;
  const ImageViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
    this.onZoomChanged,
  });

  @override
  Widget build(BuildContext context) {
    return _Zoomable(
      onZoomChanged: onZoomChanged,
      child: Image.file(
        file,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => UnsupportedView(
          reason: tr('Não foi possível exibir esta imagem (formato não suportado).'),
          onOpenExternal: onOpenExternal,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// SVG
// ---------------------------------------------------------------------

class SvgViewer extends StatelessWidget {
  final File file;
  final VoidCallback onOpenExternal;
  final ValueChanged<bool>? onZoomChanged;
  const SvgViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
    this.onZoomChanged,
  });

  @override
  Widget build(BuildContext context) {
    return _Zoomable(
      onZoomChanged: onZoomChanged,
      child: SvgPicture.file(
        file,
        fit: BoxFit.contain,
        placeholderBuilder: (_) =>
            const Center(child: CircularProgressIndicator()),
        errorBuilder: (_, _, _) => UnsupportedView(
          reason: tr('Não foi possível exibir este SVG (recursos não suportados).'),
          onOpenExternal: onOpenExternal,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Vídeo e áudio (mesmo player; áudio só não desenha o frame)
// ---------------------------------------------------------------------

class MediaViewer extends StatefulWidget {
  final File file;
  final bool isAudio;
  final VoidCallback onOpenExternal;
  const MediaViewer({
    super.key,
    required this.file,
    required this.isAudio,
    required this.onOpenExternal,
  });

  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> with WidgetsBindingObserver {
  late final VideoPlayerController _c = VideoPlayerController.file(widget.file);
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  Future<void> _init() async {
    try {
      await _c.initialize();
      if (!mounted) return;
      setState(() {});
      await _c.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Nunca toca em segundo plano.
    if (state == AppLifecycleState.paused) _c.pause();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c.dispose();
    super.dispose();
  }

  void _toggle() => _c.value.isPlaying ? _c.pause() : _c.play();

  void _seekBy(int seconds) {
    final v = _c.value;
    final target = v.position + Duration(seconds: seconds);
    final clamped = target < Duration.zero
        ? Duration.zero
        : (target > v.duration ? v.duration : target);
    _c.seekTo(clamped);
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return UnsupportedView(
        reason: tr('Este aparelho não consegue reproduzir este arquivo.'),
        onOpenExternal: widget.onOpenExternal,
      );
    }
    if (!_c.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggle,
            child: Center(
              child: widget.isAudio
                  ? Icon(Icons.audiotrack,
                      size: 96, color: Theme.of(context).colorScheme.primary)
                  : AspectRatio(
                      aspectRatio: _c.value.aspectRatio,
                      child: VideoPlayer(_c),
                    ),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: _c,
            builder: (context, v, _) {
              final total = v.duration.inMilliseconds;
              final pos = v.position.inMilliseconds.clamp(0, total);
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Slider(
                      value: pos.toDouble(),
                      max: total == 0 ? 1 : total.toDouble(),
                      onChanged: (x) =>
                          _c.seekTo(Duration(milliseconds: x.round())),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [Text(formatDuration(v.position)), Text(formatDuration(v.duration))],
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.replay_10),
                          onPressed: () => _seekBy(-10),
                        ),
                        IconButton.filled(
                          iconSize: 32,
                          icon: Icon(v.isPlaying ? Icons.pause : Icons.play_arrow),
                          onPressed: _toggle,
                        ),
                        IconButton(
                          icon: const Icon(Icons.forward_10),
                          onPressed: () => _seekBy(10),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------
// PDF
// ---------------------------------------------------------------------

/// Sinal pra abrir a pesquisa do PDF a partir do menu ⋮ da tela.
final pdfSearchSignal = ValueNotifier<int>(0);

/// Modo leitura (página por página) ligado/desligado pelo menu ⋮.
final pdfReadingModeSignal = ValueNotifier<bool>(false);

class PdfFileViewer extends StatefulWidget {
  final File file;
  const PdfFileViewer({super.key, required this.file});

  @override
  State<PdfFileViewer> createState() => _PdfFileViewerState();
}

class _PdfFileViewerState extends State<PdfFileViewer> {
  final _controller = PdfViewerController();
  // Criado só quando o visualizador fica pronto: antes disso o
  // PdfTextSearcher quebra ao se registrar no controller.
  PdfTextSearcher? _searcher;

  // Params fixos: recriar a cada build fazia o PDF recarregar e
  // só mostrar o conteúdo na segunda abertura.
  late final _params = _makeParams(reading: false);
  late final _readingParams = _makeParams(reading: true);

  PdfViewerParams _makeParams({required bool reading}) => PdfViewerParams(
    pageAnchor: reading ? PdfPageAnchor.center : PdfPageAnchor.top,
    // Modo leitura: páginas lado a lado, uma por vez ao deslizar,
    // com a mesma seleção de texto do modo deslizante.
    layoutPages: reading
        ? (pages, params) {
            final height =
                pages.fold(0.0, (prev, page) => page.height > prev ? page.height : prev) +
                params.margin * 2;
            final layouts = <Rect>[];
            var x = params.margin;
            for (final page in pages) {
              layouts.add(
                Rect.fromLTWH(x, (height - page.height) / 2, page.width, page.height),
              );
              x += page.width + params.margin;
            }
            return PdfPageLayout(pageLayouts: layouts, documentSize: Size(x, height));
          }
        : null,
    textSelectionParams: PdfTextSelectionParams(
      enableSelectionHandles: true,
      // A mesma gota da seleção de texto das anotações.
      buildSelectionHandle: (context, anchor, state) =>
          materialTextSelectionHandleControls.buildHandle(
            context,
            anchor.type == PdfTextSelectionAnchorType.a
                ? TextSelectionHandleType.left
                : TextSelectionHandleType.right,
            22,
          ),
    ),
    pagePaintCallbacks: [
      (canvas, pageRect, page) {
        _searcher?.pageTextMatchPaintCallback(canvas, pageRect, page);
        // Destaque do resultado atual: preenchimento laranja forte
        // com contorno, diferente do amarelo dos demais.
        final searcher = _searcher;
        if (searcher == null ||
            _matchIndex < 0 ||
            _matchIndex >= searcher.matches.length) {
          return;
        }
        final match = searcher.matches[_matchIndex];
        if (match.pageNumber != page.pageNumber) return;
        final rect = match.bounds
            .toRect(page: page, scaledPageSize: pageRect.size)
            .translate(pageRect.left, pageRect.top)
            .inflate(2);
        canvas.drawRect(
          rect,
          Paint()..color = Colors.orange.withValues(alpha: 0.55),
        );
        canvas.drawRect(
          rect,
          Paint()
            ..color = Colors.deepOrange
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      },
    ],
    onPageChanged: (page) {
      if (page != null && mounted) {
        setState(() {
          _page = page;
          _pageCount = _controller.pageCount;
        });
      }
    },
    onViewerReady: (document, controller) {
      _searcher ??= PdfTextSearcher(_controller)
        ..addListener(_onSearchChanged);
      if (mounted) {
        setState(() => _pageCount = document.pages.length);
      }
      final query = _searchController.text.trim();
      if (query.isNotEmpty) {
        _searcher?.startTextSearch(query, goToFirstMatch: false);
      }
    },
  );
  final _searchController = TextEditingController();
  bool _searching = false;
  bool _controlsVisible = false;
  bool _readingMode = pdfReadingModeSignal.value;
  PageController? _pageController;
  Widget? _readingView;
  int _page = 1;
  int? _pageCount;
  int? _bookmark;
  int? _initialPage;

  // Chave pelo caminho inteiro: hashCode nao e garantido estavel entre
  // execucoes e dois PDFs diferentes poderiam colidir no mesmo marcador.
  String get _bookmarkKey =>
      'pdf_bookmark_${Uri.encodeComponent(widget.file.path)}';

  @override
  void initState() {
    super.initState();
    pdfSearchSignal.addListener(_openSearch);
    pdfReadingModeSignal.addListener(_toggleReadingMode);
    SharedPreferences.getInstance().then((prefs) {
      if (mounted) {
        setState(() {
          _bookmark = prefs.getInt(_bookmarkKey);
          // Nasce na página marcada: saltar depois de abrir
          // deixava o conteúdo em branco na primeira abertura.
          _initialPage = _bookmark ?? 1;
          _page = _initialPage!;
        });
      }
    });
  }

  void _toggleReadingMode() {
    if (!mounted) return;
    setState(() {
      _readingMode = pdfReadingModeSignal.value;
      _readingView = null;
      // Alternar de modo fica na página atual; o marcador só vale
      // ao abrir o PDF ou pelo botão de ir pra marcação.
      _initialPage = _page;
      if (_readingMode) {
        _pageController?.dispose();
        _pageController = PageController(initialPage: _page - 1);
      }
    });
  }

  Future<void> _goTo(int page) async {
    final target = page.clamp(1, _pageCount ?? page);
    await _controller.goToPage(pageNumber: target);
  }

  void _openSearch() {
    if (mounted) setState(() => _searching = true);
  }

  void _closeSearch() {
    _searcher?.resetTextSearch();
    _searchController.clear();
    if (mounted) setState(() => _searching = false);
  }

  @override
  void dispose() {
    _stopHold();
    pdfSearchSignal.removeListener(_openSearch);
    pdfReadingModeSignal.removeListener(_toggleReadingMode);
    _pageController?.dispose();
    _searcher?.removeListener(_onSearchChanged);
    _searcher?.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  /// Anterior/próximo em fila circular: do primeiro, anterior vai
  /// pro último; do último, próximo volta pro primeiro. O contador
  /// acompanha na hora.
  int _matchIndex = -1;

  Future<void> _stepMatch(int delta) async {
    final searcher = _searcher;
    if (searcher == null || searcher.matches.isEmpty) return;
    final total = searcher.matches.length;
    _matchIndex = (_matchIndex + delta) % total;
    // Vai pra página do resultado sem mexer no zoom: o salto
    // padrão do buscador recalcula o zoom pra caber o trecho com
    // margem, e em alguns PDFs isso vira zoom out.
    await _goTo(searcher.matches[_matchIndex].pageNumber);
    _controller.invalidate();
    if (mounted) setState(() {});
  }

  Future<void> _toggleBookmark() async {
    final prefs = await SharedPreferences.getInstance();
    final removing = _bookmark == _page;
    if (removing) {
      await prefs.remove(_bookmarkKey);
      if (mounted) setState(() => _bookmark = null);
    } else {
      await prefs.setInt(_bookmarkKey, _page);
      if (mounted) setState(() => _bookmark = _page);
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(
              removing
                  ? tr('Marcador removido')
                  : '${tr('Página marcada')}: $_page',
            ),
          ),
        );
    }
  }

  Timer? _holdTimer;

  void _startHold(int delta) {
    _holdTimer?.cancel();
    _holdTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
      final target = _page + delta;
      if (target < 1 || (_pageCount != null && target > _pageCount!)) {
        _stopHold();
        return;
      }
      _goTo(target);
    });
  }

  void _stopHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
  }

  Future<void> _goToPageDialog() async {
    final page = await showDialog<int>(
      context: context,
      builder: (_) => _GoToPageDialog(page: _page, pageCount: _pageCount),
    );
    if (page != null && mounted) {
      final target = page.clamp(1, _pageCount ?? page);
      await _goTo(target);
    }
  }

  /// Instância fixa: recriar o builder a cada rebuild recarregava
  /// o documento e travava na página atual.
  Offset? _swipeStart;
  int _swipePage = 1;

  Widget _buildReadingView() {
    return Listener(
      onPointerDown: (e) {
        _swipeStart = e.position;
        _swipePage = _page;
      },
      onPointerUp: (e) {
        final start = _swipeStart;
        _swipeStart = null;
        if (start == null) return;
        final delta = e.position - start;
        // Deslize pros lados vira a página inteira.
        if (delta.dx.abs() > 60 && delta.dx.abs() > delta.dy.abs() * 1.5) {
          _goTo(_swipePage + (delta.dx < 0 ? 1 : -1));
        }
      },
      child: PdfViewer.file(
      widget.file.path,
      key: ValueKey('pdf-reading-$_page'),
      controller: _controller,
        params: _readingParams,
        initialPageNumber: _page,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final matches = _searcher?.matches.length ?? 0;
    return Stack(
      children: [
        Column(
      children: [
        Expanded(
          child: _initialPage == null
              ? const Center(child: CircularProgressIndicator())
              : _readingMode
              ? (_readingView ??= _buildReadingView())
              : PdfViewer.file(
                  widget.file.path,
                  controller: _controller,
                  params: _params,
                  initialPageNumber: _initialPage!,
                ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          child: !_controlsVisible
              ? const SizedBox.shrink()
              : Material(
                  color: scheme.surfaceContainerHighest,
                  child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              GestureDetector(
                onLongPressStart: (_) => _startHold(-1),
                onLongPressEnd: (_) => _stopHold(),
                onLongPressCancel: _stopHold,
                child: IconButton(
                  icon: const Icon(Icons.chevron_left),
                  onPressed: _page <= 1
                      ? null
                      : () => _goTo(_page - 1),
                ),
              ),
              TextButton(
                onPressed: _goToPageDialog,
                child: Text(
                  _pageCount == null ? '$_page' : '$_page / $_pageCount',
                ),
              ),
              GestureDetector(
                onLongPressStart: (_) => _startHold(1),
                onLongPressEnd: (_) => _stopHold(),
                onLongPressCancel: _stopHold,
                child: IconButton(
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _pageCount != null && _page >= _pageCount!
                      ? null
                      : () => _goTo(_page + 1),
                ),
              ),
              IconButton(
                tooltip: _bookmark == _page
                    ? tr('Remover marcador')
                    : tr('Marcar página'),
                icon: Icon(
                  _bookmark == _page
                      ? Icons.bookmark
                      : Icons.bookmark_border,
                ),
                onPressed: _toggleBookmark,
              ),
              IconButton(
                tooltip: tr('Voltar ao marcador'),
                icon: const Icon(Icons.bookmark_added_outlined),
                onPressed: _bookmark == null
                    ? null
                    : () => _goTo(_bookmark!),
              ),
                    ],
                  ),
                ),
        ),
        ],
        ),
        if (_searching)
          Positioned(
            top: 8,
            left: 12,
            right: 12,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(12),
              color: scheme.surface,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    autofocus: true,
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 10,
                      ),
                      hintText: tr('Pesquisar no PDF'),
                      prefixIcon: const Icon(Icons.search, size: 20),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      suffixText: _searchController.text.isEmpty
                          ? null
                          : '${_matchIndex + 1}/$matches',
                    ),
                    onChanged: (value) {
                      if (value.trim().isEmpty) {
                        _searcher?.resetTextSearch();
                      } else {
                        _matchIndex = -1;
                        _searcher?.startTextSearch(
                          value.trim(),
                          goToFirstMatch: false,
                        );
                      }
                    },
                    onSubmitted: (_) => _stepMatch(1),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(),
                  tooltip: tr('Anterior'),
                  icon: const Icon(Icons.keyboard_arrow_up),
                  onPressed: matches == 0
                      ? null
                      : () => _stepMatch(-1),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(),
                  tooltip: tr('Próximo'),
                  icon: const Icon(Icons.keyboard_arrow_down),
                  onPressed: matches == 0
                      ? null
                      : () => _stepMatch(1),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(),
                  tooltip: tr('Fechar busca'),
                  icon: const Icon(Icons.close),
                  onPressed: _closeSearch,
                ),
                ],
                ),
              ),
            ),
          ),
        Positioned(
          right: 12,
          bottom: _controlsVisible ? 64 : 12,
          child: FloatingActionButton.small(
              heroTag: null,
              tooltip: tr('Navegação e marcador'),
              onPressed: () =>
                  setState(() => _controlsVisible = !_controlsVisible),
            child: Icon(
              _controlsVisible ? Icons.expand_more : Icons.map_outlined,
            ),
          ),
        ),
      ],
    );
  }
}

class _GoToPageDialog extends StatefulWidget {
  final int page;
  final int? pageCount;
  const _GoToPageDialog({required this.page, required this.pageCount});

  @override
  State<_GoToPageDialog> createState() => _GoToPageDialogState();
}

class _GoToPageDialogState extends State<_GoToPageDialog> {
  late final _controller = TextEditingController(text: '${widget.page}');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('Ir para a página')),
    content: TextField(
      controller: _controller,
      autofocus: true,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        labelText: tr('Página'),
        suffixText: widget.pageCount == null
            ? null
            : '/ ${widget.pageCount}',
      ),
      onSubmitted: (v) => Navigator.pop(context, int.tryParse(v)),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('Cancelar')),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, int.tryParse(_controller.text)),
        child: Text(tr('Ir')),
      ),
    ],
  );
}

// ---------------------------------------------------------------------
// Leitura de texto (compartilhada por texto, código e markdown)
// ---------------------------------------------------------------------

const _maxTextBytes = 1024 * 1024; // 1 MB
const _highlightMaxBytes = 150 * 1024; // acima disso, sem destaque

const _monoStyle = TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.35);

class _TextData {
  final String text;
  final List<String> lines;
  final int bytes;
  final bool truncated;
  final bool binary;

  const _TextData({
    required this.text,
    required this.lines,
    required this.bytes,
    this.truncated = false,
  }) : binary = false;

  const _TextData.binary()
      : text = '',
        lines = const [],
        bytes = 0,
        truncated = false,
        binary = true;
}

Future<_TextData> _readText(File file) async {
  final len = await file.length();
  final raf = await file.open();
  final List<int> bytes;
  try {
    bytes = await raf.read(math.min(len, _maxTextBytes));
  } finally {
    await raf.close();
  }

  // Heurística simples: byte nulo nos primeiros 4 KB => binário.
  if (bytes.take(4096).contains(0)) return const _TextData.binary();

  final text = utf8.decode(bytes, allowMalformed: true);
  return _TextData(
    text: text,
    lines: const LineSplitter().convert(text),
    bytes: bytes.length,
    truncated: len > _maxTextBytes,
  );
}

/// Carrega o texto uma vez e trata carregando/erro/binário.
class _TextLoader extends StatefulWidget {
  final File file;
  final VoidCallback onOpenExternal;
  final Widget Function(BuildContext, _TextData) builder;
  const _TextLoader({
    required this.file,
    required this.onOpenExternal,
    required this.builder,
  });

  @override
  State<_TextLoader> createState() => _TextLoaderState();
}

class _TextLoaderState extends State<_TextLoader> {
  late final Future<_TextData> _future = _readText(widget.file);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_TextData>(
      future: _future,
      builder: (context, snap) {
        if (snap.hasError) {
          return UnsupportedView(
            reason: tr('Não foi possível ler o arquivo.'),
            onOpenExternal: widget.onOpenExternal,
          );
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snap.data!;
        if (data.binary) {
          return UnsupportedView(
            reason: tr('O arquivo parece binário, não texto.'),
            onOpenExternal: widget.onOpenExternal,
          );
        }
        return widget.builder(context, data);
      },
    );
  }
}

class _Banner extends StatelessWidget {
  final String text;
  const _Banner(this.text);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      color: scheme.tertiaryContainer,
      padding: const EdgeInsets.all(8),
      child: Text(text, style: TextStyle(color: scheme.onTertiaryContainer)),
    );
  }
}

/// Lista de linhas (rápida em arquivos grandes), com números opcionais.
class _PlainLines extends StatelessWidget {
  final _TextData data;
  final bool lineNumbers;
  const _PlainLines({required this.data, required this.lineNumbers});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final gutter =
        lineNumbers ? data.lines.length.toString().length * 9.0 + 12 : 0.0;

    return SelectionArea(
      child: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: data.lines.length,
        itemBuilder: (context, i) {
          final line = data.lines[i];
          if (!lineNumbers) return Text(line, style: _monoStyle);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: gutter,
                child: Text(
                  '${i + 1}',
                  textAlign: TextAlign.right,
                  style: _monoStyle.copyWith(color: scheme.outline),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(line, style: _monoStyle)),
            ],
          );
        },
      ),
    );
  }
}

/// Código com destaque de sintaxe, números de linha e rolagem nos dois
/// eixos. Só para arquivos pequenos (um único RichText).
class _HighlightedCode extends StatelessWidget {
  final String text;
  final int lineCount;
  final String language;
  const _HighlightedCode({
    required this.text,
    required this.lineCount,
    required this.language,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final theme = dark ? atomOneDarkTheme : githubTheme;
    final bg = theme['root']?.backgroundColor ?? Colors.transparent;
    final fg = theme['root']?.color ?? (dark ? Colors.white : Colors.black87);
    final numbers = List.generate(lineCount, (i) => '${i + 1}').join('\n');

    return ColoredBox(
      color: bg,
      child: SelectionArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // O gutter não deve entrar na seleção/cópia.
                SelectionContainer.disabled(
                  child: Text(
                    numbers,
                    textAlign: TextAlign.right,
                    style: _monoStyle.copyWith(color: fg.withValues(alpha: 0.45)),
                  ),
                ),
                const SizedBox(width: 12),
                HighlightView(
                  text,
                  language: language,
                  theme: theme,
                  padding: EdgeInsets.zero,
                  textStyle: _monoStyle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Texto puro e código (somente leitura)
// ---------------------------------------------------------------------

class TextFileViewer extends StatelessWidget {
  final File file;
  final bool lineNumbers;

  /// Se informado (código), ativa o destaque de sintaxe quando o arquivo
  /// é pequeno o bastante.
  final String? language;
  final VoidCallback onOpenExternal;

  const TextFileViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
    this.lineNumbers = false,
    this.language,
  });

  @override
  Widget build(BuildContext context) {
    return _TextLoader(
      file: file,
      onOpenExternal: onOpenExternal,
      builder: (context, data) {
        final lang = language;
        final highlight =
            lang != null && !data.truncated && data.bytes <= _highlightMaxBytes;

        return Column(
          children: [
            if (data.truncated)
              _Banner(tr('Arquivo grande: mostrando apenas o primeiro 1 MB.'))
            else if (lang != null && !highlight)
              _Banner(tr('Arquivo grande: exibido sem destaque de sintaxe.')),
            Expanded(
              child: highlight
                  ? _HighlightedCode(
                      text: data.text,
                      lineCount: data.lines.length,
                      language: lang,
                    )
                  : _PlainLines(data: data, lineNumbers: lineNumbers),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------
// Markdown (renderizado, com alternância para texto bruto)
// ---------------------------------------------------------------------

class MarkdownFileViewer extends StatefulWidget {
  final File file;
  final VoidCallback onOpenExternal;
  const MarkdownFileViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
  });

  @override
  State<MarkdownFileViewer> createState() => _MarkdownFileViewerState();
}

class _MarkdownFileViewerState extends State<MarkdownFileViewer> {
  bool _raw = false;

  @override
  Widget build(BuildContext context) {
    return _TextLoader(
      file: widget.file,
      onOpenExternal: widget.onOpenExternal,
      builder: (context, data) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.visibility_outlined),
                    label: Text(tr('Renderizado')),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.text_snippet_outlined),
                    label: Text(tr('Texto')),
                  ),
                ],
                selected: {_raw},
                onSelectionChanged: (s) => setState(() => _raw = s.first),
              ),
            ),
            if (data.truncated)
              _Banner(tr('Arquivo grande: mostrando apenas o primeiro 1 MB.')),
            Expanded(
              child: _raw
                  ? _PlainLines(data: data, lineNumbers: false)
                  : Markdown(
                      data: data.text,
                      selectable: true,
                      padding: const EdgeInsets.all(16),
                      // Sem INTERNET no app: não abre links nem baixa imagens.
                      onTapLink: (text, href, title) {
                        if (href == null) return;
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(SnackBar(content: Text(href)));
                      },
                      imageBuilder: (uri, title, alt) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          '[imagem: ${(alt != null && alt.isNotEmpty) ? alt : uri.toString()}]',
                          style: TextStyle(
                            fontStyle: FontStyle.italic,
                            color: Theme.of(context).colorScheme.outline,
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------
// CSV / TSV (tabela)
// ---------------------------------------------------------------------

const _maxCsvColumns = 200;

/// Parser de CSV (RFC 4180): campos entre aspas, `""` como aspas literais
/// e quebras de linha dentro de campo.
List<List<String>> parseCsv(String text, String delimiter) {
  final d = delimiter.codeUnitAt(0);
  const quote = 0x22; // "
  const cr = 0x0D;
  const lf = 0x0A;

  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var fieldHasData = false;

  void endField() {
    row.add(field.toString());
    field.clear();
    fieldHasData = false;
  }

  void endRow() {
    endField();
    rows.add(row);
    row = <String>[];
  }

  final units = text.codeUnits;
  // Remove BOM UTF-8 decodificado (U+FEFF), comum em CSV do Excel.
  var i = (units.isNotEmpty && units[0] == 0xFEFF) ? 1 : 0;

  for (; i < units.length; i++) {
    final c = units[i];
    if (inQuotes) {
      if (c == quote) {
        if (i + 1 < units.length && units[i + 1] == quote) {
          field.writeCharCode(quote);
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        field.writeCharCode(c);
      }
      continue;
    }

    if (c == quote && !fieldHasData) {
      inQuotes = true;
      fieldHasData = true;
    } else if (c == d) {
      endField();
    } else if (c == cr) {
      if (i + 1 < units.length && units[i + 1] == lf) i++;
      endRow();
    } else if (c == lf) {
      endRow();
    } else {
      field.writeCharCode(c);
      fieldHasData = true;
    }
  }

  // Última linha sem quebra final.
  if (field.isNotEmpty || fieldHasData || row.isNotEmpty) endRow();

  return rows;
}

/// Escolhe o delimitador contando `,` `;` e tab na primeira linha,
/// ignorando o que está entre aspas.
String detectDelimiter(String text) {
  const candidates = [',', ';', '\t'];
  final counts = {for (final c in candidates) c: 0};
  var inQuotes = false;

  for (final ch in text.characters) {
    if (ch == '"') {
      inQuotes = !inQuotes;
    } else if (!inQuotes) {
      if (ch == '\n' || ch == '\r') break;
      if (counts.containsKey(ch)) counts[ch] = counts[ch]! + 1;
    }
  }

  var best = ',';
  var bestCount = 0;
  for (final c in candidates) {
    if (counts[c]! > bestCount) {
      best = c;
      bestCount = counts[c]!;
    }
  }
  return best;
}

class CsvFileViewer extends StatefulWidget {
  final File file;
  final bool isTsv;
  final VoidCallback onOpenExternal;
  const CsvFileViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
    this.isTsv = false,
  });

  @override
  State<CsvFileViewer> createState() => _CsvFileViewerState();
}

class _CsvFileViewerState extends State<CsvFileViewer> {
  bool _raw = false;
  bool _header = true;
  String? _delimiter; // null = automático

  static const _minColWidth = 64.0;
  static const _maxColWidth = 280.0;
  static const _rowHeight = 36.0;
  static const _cellPad = 10.0;
  static const _numberColWidth = 48.0;

  String _label(String d) => switch (d) {
        ',' => tr('Vírgula ( , )'),
        ';' => tr('Ponto e vírgula ( ; )'),
        _ => tr('Tabulação'),
      };

  @override
  Widget build(BuildContext context) {
    return _TextLoader(
      file: widget.file,
      onOpenExternal: widget.onOpenExternal,
      builder: (context, data) {
        final autoDelimiter =
            widget.isTsv ? '\t' : detectDelimiter(data.text);
        final delimiter = _delimiter ?? autoDelimiter;

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: SegmentedButton<bool>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: false,
                          icon: Icon(Icons.table_chart_outlined),
                          label: Text(tr('Tabela')),
                        ),
                        ButtonSegment(
                          value: true,
                          icon: Icon(Icons.text_snippet_outlined),
                          label: Text(tr('Texto')),
                        ),
                      ],
                      selected: {_raw},
                      onSelectionChanged: (s) => setState(() => _raw = s.first),
                    ),
                  ),
                  if (!_raw)
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.tune),
                      tooltip: tr('Opções da tabela'),
                      onSelected: (v) {
                        setState(() {
                          if (v == 'header') {
                            _header = !_header;
                          } else if (v == 'auto') {
                            _delimiter = null;
                          } else {
                            _delimiter = v;
                          }
                        });
                      },
                      itemBuilder: (_) => [
                        CheckedPopupMenuItem(
                          value: 'header',
                          checked: _header,
                          child: Row(
                            children: [
                              Icon(Icons.table_rows_outlined),
                              SizedBox(width: 12),
                              Text(tr('Primeira linha é cabeçalho')),
                            ],
                          ),
                        ),
                        const PopupMenuDivider(),
                        CheckedPopupMenuItem(
                          value: 'auto',
                          checked: _delimiter == null,
                          enabled: !widget.isTsv,
                          child: Row(
                            children: [
                              const Icon(Icons.auto_awesome_outlined),
                              const SizedBox(width: 12),
                              Text(tr('Automático (${_label(autoDelimiter)})')),
                            ],
                          ),
                        ),
                        for (final d in const [',', ';', '\t'])
                          CheckedPopupMenuItem(
                            value: d,
                            checked: _delimiter == d,
                            enabled: !widget.isTsv,
                            child: Row(
                              children: [
                                const Icon(Icons.text_fields_outlined),
                                const SizedBox(width: 12),
                                Text(_label(d)),
                              ],
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            if (data.truncated)
              _Banner(tr('Arquivo grande: mostrando apenas o primeiro 1 MB.')),
            Expanded(
              child: _raw
                  ? _PlainLines(data: data, lineNumbers: false)
                  : _buildTable(context, data.text, delimiter),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTable(BuildContext context, String text, String delimiter) {
    final all = parseCsv(text, delimiter);
    if (all.isEmpty || (all.length == 1 && all.first.every((c) => c.isEmpty))) {
      return Center(child: Text(tr('Arquivo vazio.')));
    }

    var colCount = all.fold<int>(0, (m, r) => math.max(m, r.length));
    var colsCut = false;
    if (colCount > _maxCsvColumns) {
      colCount = _maxCsvColumns;
      colsCut = true;
    }

    final header = _header ? all.first : null;
    final body = _header ? all.sublist(1) : all;

    // Larguras: calculadas pela amostra (cabeçalho + 200 primeiras linhas).
    final sample = <List<String>>[
      ?header,
      ...body.take(200),
    ];
    final widths = List<double>.generate(colCount, (c) {
      var longest = 0;
      for (final r in sample) {
        if (c < r.length) longest = math.max(longest, r[c].length);
      }
      final w = longest * 8.0 + _cellPad * 2;
      return w.clamp(_minColWidth, _maxColWidth).toDouble();
    });
    final tableWidth =
        _numberColWidth + widths.fold<double>(0, (a, b) => a + b);

    final scheme = Theme.of(context).colorScheme;
    final borderColor = scheme.outlineVariant;

    Widget cell(String text, double width, {bool head = false}) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: text.length > 30 || text.contains('\n')
            ? () => _showCell(context, text)
            : null,
        child: Container(
          width: width,
          height: _rowHeight,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: _cellPad),
          decoration: BoxDecoration(
            border: Border(right: BorderSide(color: borderColor)),
          ),
          child: Text(
            text.replaceAll('\n', ' ⏎ '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: head
                ? const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)
                : const TextStyle(fontSize: 13),
          ),
        ),
      );
    }

    Widget numberCell(String text, {bool head = false}) => Container(
          width: _numberColWidth,
          height: _rowHeight,
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            border: Border(right: BorderSide(color: borderColor)),
          ),
          child: Text(
            text,
            style: TextStyle(fontSize: 11, color: scheme.outline),
          ),
        );

    Widget headerRow() => Container(
          color: scheme.surfaceContainerHigh,
          child: Row(
            children: [
              numberCell('#', head: true),
              for (var c = 0; c < colCount; c++)
                cell(
                  header != null && c < header.length
                      ? header[c]
                      : _columnName(c),
                  widths[c],
                  head: true,
                ),
            ],
          ),
        );

    Widget dataRow(int i) {
      final r = body[i];
      return Container(
        decoration: BoxDecoration(
          color: i.isOdd
              ? scheme.surfaceContainerLow
              : Colors.transparent,
          border: Border(bottom: BorderSide(color: borderColor.withValues(alpha: 0.5))),
        ),
        child: Row(
          children: [
            numberCell('${i + 1}'),
            for (var c = 0; c < colCount; c++)
              cell(c < r.length ? r[c] : '', widths[c]),
          ],
        ),
      );
    }

    return Column(
      children: [
        if (colsCut)
          _Banner(tr('Muitas colunas: mostrando as primeiras 200.')),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth,
              child: Column(
                children: [
                  headerRow(),
                  Expanded(
                    child: ListView.builder(
                      itemExtent: _rowHeight + 1,
                      itemCount: body.length,
                      itemBuilder: (_, i) => dataRow(i),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              '${body.length} ${body.length == 1 ? 'linha' : 'linhas'} · '
              '$colCount ${colCount == 1 ? tr('coluna') : tr('colunas')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
      ],
    );
  }

  /// A, B, ..., Z, AA, AB... (cabeçalho desligado ou linha curta).
  static String _columnName(int index) {
    var n = index;
    var s = '';
    do {
      s = String.fromCharCode(65 + n % 26) + s;
      n = n ~/ 26 - 1;
    } while (n >= 0);
    return s;
  }

  void _showCell(BuildContext context, String text) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.6,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: SelectableText(text),
          ),
        ),
      ),
    );
  }
}

