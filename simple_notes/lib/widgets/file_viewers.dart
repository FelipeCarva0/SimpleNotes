import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_highlight/flutter_highlight.dart';
import 'package:flutter_highlight/themes/atom-one-dark.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../backup/zip_note_plan.dart' show zipViewerSegments;
import '../backup/zip_reader.dart' as zipstream;
import '../media/media_cache.dart';
import '../storage/media_storage.dart';
import '../utils/file_kind.dart' show maxSvgBytes;
import 'background_loading.dart';
import '../utils/format.dart';
import '../utils/text_normalize.dart';
import '../l10n/app_strings.dart';
import '../l10n/translations.dart';
import 'highlighted_text.dart';
import 'landscape_form_dialog.dart';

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
      child: SingleChildScrollView(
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
              label: Text(
                tr('Abrir em outro app'),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


// ---------------------------------------------------------------------
// Arquivo gigante nos visualizadores de contêiner (ZIP e os formatos
// que são ZIP por dentro: XLSX/DOCX/EPUB/PPTX)
// ---------------------------------------------------------------------
//
// Regra: qualquer tamanho de arquivo abre sem carregar o arquivo
// inteiro na memória. A estrutura vem do diretório central do ZIP
// (StreamingZipReader, só metadados) e cada entrada necessária é
// extraída em fluxo. O que continua inevitável é analisar o
// conteúdo (XML/texto/imagens embutidas) em memória para montar a
// tela: esse conteúdo analisado tem o limite técnico declarado
// abaixo, e passar dele recusa com mensagem nomeando o limite e
// oferecendo abrir em outro app — nunca morte silenciosa. Entradas
// que o visualizador não usa (ex.: um vídeo de 2 GB embutido num
// DOCX) nem são extraídas, então não contam para o limite.

/// Limite do conteúdo extraído para análise em memória nos
/// visualizadores XLSX/DOCX/EPUB/PPTX (soma das entradas usadas).
const maxContainerParsedBytes = 64 * 1024 * 1024;

/// Imagem embutida maior que isto não é carregada na tela do
/// documento: vira um aviso no lugar dela (o resto abre normal).
const maxContainerImageBytes = 16 * 1024 * 1024;

/// Recusa clara de visualização interna, com a mensagem já pronta
/// para a tela (nomeando o limite, quando é limite).
class ViewerLimitException implements Exception {
  final String message;
  const ViewerLimitException(this.message);

  @override
  String toString() => message;
}

/// Motivo a mostrar quando a abertura falhou por limite declarado.
String? _limitReason(Object? error) =>
    error is ViewerLimitException ? error.message : null;

String _containerTooLargeMessage() =>
    '${tr('Este arquivo é grande demais para a visualização interna: o conteúdo a analisar passa do limite de')} '
    '${formatBytes(maxContainerParsedBytes)}. '
    '${tr('Abra em outro app para ver o conteúdo completo.')}';

/// Extrai de [file] (um ZIP) só as entradas que [include] aceita,
/// em fluxo, devolvendo nome -> bytes. Entrada recusada por
/// [include] não é lida. Se a soma das aceitas passar de
/// [maxContainerParsedBytes], recusa nomeando o limite antes de
/// extrair a entrada que estoura (o tamanho vem do diretório
/// central; a extração em fluxo confere o tamanho real durante).
Future<Map<String, List<int>>> _readContainerEntries(
  File file,
  bool Function(String name, int size) include, {
  bool Function(String name, int size)? oversizedImage,
}) async {
  final reader = await zipstream.StreamingZipReader.open(file);
  final out = <String, List<int>>{};
  var total = 0;
  Directory? tempDir;
  try {
    for (final entry in reader.entries) {
      if (!entry.isFile || entry.isSymbolicLink) continue;
      if (!include(entry.name, entry.size)) continue;
      if (oversizedImage != null &&
          entry.size > maxContainerImageBytes &&
          oversizedImage(entry.name, entry.size)) {
        // Imagem embutida grande demais para a tela: não extrai;
        // a lista vazia marca o lugar para o aviso no documento.
        out[entry.name] = const [];
        continue;
      }
      total += entry.size;
      if (total > maxContainerParsedBytes) {
        throw ViewerLimitException(_containerTooLargeMessage());
      }
      tempDir ??= await Directory.systemTemp.createTemp('envelo_doc_');
      final tempFile = File('${tempDir.path}/parte_${entry.index}');
      await reader.extractTo(
        entry,
        tempFile,
        maxOutputBytes: maxContainerParsedBytes,
      );
      out[entry.name] = await tempFile.readAsBytes();
      await tempFile.delete();
    }
  } finally {
    if (tempDir != null) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {
        // Temporário: o sistema limpa depois se algo segurar.
      }
    }
  }
  return out;
}

/// Entradas que cada formato realmente analisa. O resto do
/// contêiner (mídia embutida gigante, fontes, miniaturas) fica no
/// disco, sem ser extraído.
bool _xlsxEntry(String name, int size) =>
    name == 'xl/sharedStrings.xml' ||
    name == 'xl/styles.xml' ||
    name == 'xl/workbook.xml' ||
    name == 'xl/_rels/workbook.xml.rels' ||
    (name.startsWith('xl/worksheets/') && name.endsWith('.xml'));

bool _docxEntry(String name, int size) =>
    name == 'word/document.xml' ||
    name == 'word/_rels/document.xml.rels' ||
    name.startsWith('word/media/');

bool _docxImage(String name, int size) => name.startsWith('word/media/');

bool _epubEntry(String name, int size) =>
    name == 'META-INF/container.xml' ||
    name.endsWith('.opf') ||
    name.endsWith('.xhtml') ||
    name.endsWith('.xml') ||
    name.endsWith('.html') ||
    name.endsWith('.htm') ||
    // Imagens do livro: qualquer pasta (as grandes demais viram
    // aviso no lugar, sem serem extraídas).
    const {
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
      'bmp',
    }.contains(_zipExtension(name));

bool _epubImage(String name, int size) => const {
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'bmp',
}.contains(_zipExtension(name));

bool _pptxEntry(String name, int size) =>
    name == 'ppt/presentation.xml' ||
    name == 'ppt/_rels/presentation.xml.rels' ||
    (name.startsWith('ppt/slides/') && name.endsWith('.xml')) ||
    (name.startsWith('ppt/slides/_rels/') && name.endsWith('.rels')) ||
    name.startsWith('ppt/media/');

bool _pptxImage(String name, int size) => name.startsWith('ppt/media/');

/// Aviso no lugar de uma imagem embutida grande demais para a tela.
DocxParagraph _oversizedImageBlock() => DocxParagraph([
  DocxRun(
    '${tr('[Imagem grande demais para exibir aqui: passa de')} '
    '${formatBytes(maxContainerImageBytes)}.]',
  ),
]);

/// Análise fora da thread principal, com o idioma ativo levado
/// para o isolate (senão os textos gerados na análise — título de
/// capítulo, aviso de imagem grande — sairiam em português).
List<XlsxSheet> _parseXlsxInIsolate((Map<String, List<int>>, String) args) {
  AppStrings.currentCode = args.$2;
  return parseXlsx(args.$1);
}

List<DocxBlock> _parseDocxInIsolate((Map<String, List<int>>, String) args) {
  AppStrings.currentCode = args.$2;
  return parseDocx(args.$1);
}

List<EpubChapter> _parseEpubInIsolate((Map<String, List<int>>, String) args) {
  AppStrings.currentCode = args.$2;
  return parseEpub(args.$1);
}

List<PptxSlide> _parsePptxInIsolate((Map<String, List<int>>, String) args) {
  AppStrings.currentCode = args.$2;
  return parsePptx(args.$1);
}

// ---------------------------------------------------------------------
// Zoom (imagem e SVG): pinça, pan e duplo toque.
// `onZoomChanged` permite à tela desligar o swipe entre páginas enquanto
// o conteúdo está ampliado (senão o pan brigaria com o PageView).
// ---------------------------------------------------------------------

class _Zoomable extends StatefulWidget {
  final Widget child;
  final ValueChanged<bool>? onZoomChanged;
  final VoidCallback? onTap;

  /// Página atual do swipe. Ao sair de cena, o zoom volta ao normal:
  /// senão, ao retornar para a mídia ainda ampliada, o pan brigaria
  /// com o deslize entre páginas.
  final bool active;
  const _Zoomable({
    required this.child,
    this.onZoomChanged,
    this.onTap,
    this.active = true,
  });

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
  void didUpdateWidget(_Zoomable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active && _zoomed) {
      _tc.value = Matrix4.identity();
    }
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
      onTap: widget.onTap,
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
  final VoidCallback? onTap;

  /// Ocupa toda a área disponível sem cortar (margens onde sobrar),
  /// mesmo se a imagem for menor que a tela. É o foco em tela cheia.
  final bool fill;
  final bool active;
  const ImageViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
    this.onZoomChanged,
    this.onTap,
    this.fill = false,
    this.active = true,
  });

  @override
  Widget build(BuildContext context) {
    // MediaFileImage: após editar e salvar no mesmo caminho, a
    // página mostra a imagem nova sem sair do visualizador (o cache
    // por caminho segurava a antiga mesmo com evict).
    final image = MediaFileImage(
      file,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => UnsupportedView(
        reason: tr('Não foi possível exibir esta imagem (formato não suportado).'),
        onOpenExternal: onOpenExternal,
      ),
    );
    return _Zoomable(
      onZoomChanged: onZoomChanged,
      onTap: onTap,
      active: active,
      child: fill ? SizedBox.expand(child: image) : image,
    );
  }
}

// ---------------------------------------------------------------------
// SVG
// ---------------------------------------------------------------------

class SvgViewer extends StatefulWidget {
  final File file;
  final VoidCallback onOpenExternal;
  final ValueChanged<bool>? onZoomChanged;
  final VoidCallback? onTap;
  final bool fill;
  final bool active;
  const SvgViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
    this.onZoomChanged,
    this.onTap,
    this.fill = false,
    this.active = true,
  });

  @override
  State<SvgViewer> createState() => _SvgViewerState();
}

class _SvgViewerState extends State<SvgViewer> {
  // SVG é texto analisado inteiro na memória: conferir o tamanho
  // (só o stat, sem ler o arquivo) antes de entregar ao parser.
  late final Future<int> _length = widget.file.length();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<int>(
      future: _length,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return UnsupportedView(
            reason: tr(
              'Não foi possível exibir este SVG (recursos não suportados).',
            ),
            onOpenExternal: widget.onOpenExternal,
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.data! > maxSvgBytes) {
          return UnsupportedView(
            reason:
                '${tr('Este SVG é grande demais para a visualização interna: passa do limite de')} '
                '${formatBytes(maxSvgBytes)}. '
                '${tr('Abra em outro app para ver o conteúdo completo.')}',
            onOpenExternal: widget.onOpenExternal,
          );
        }
        return _buildSvg(context);
      },
    );
  }

  Widget _buildSvg(BuildContext context) {
    final svg = SvgPicture.file(
      widget.file,
      fit: BoxFit.contain,
      placeholderBuilder: (_) =>
          const Center(child: CircularProgressIndicator()),
      errorBuilder: (_, _, _) => UnsupportedView(
        reason: tr('Não foi possível exibir este SVG (recursos não suportados).'),
        onOpenExternal: widget.onOpenExternal,
      ),
    );
    return _Zoomable(
      onZoomChanged: widget.onZoomChanged,
      onTap: widget.onTap,
      active: widget.active,
      child: widget.fill ? SizedBox.expand(child: svg) : svg,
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
  final VoidCallback? onTap;
  final bool focused;

  /// Página atual do swipe. O PageView monta as páginas vizinhas:
  /// sem isto, o vídeo ao lado tocava (com som) fora da tela, e o
  /// vídeo do qual se deslizou continuava tocando na página vizinha.
  final bool active;
  const MediaViewer({
    super.key,
    required this.file,
    required this.isAudio,
    required this.onOpenExternal,
    this.onTap,
    this.focused = false,
    this.active = true,
  });

  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> with WidgetsBindingObserver {
  late final VideoPlayerController _c = VideoPlayerController.file(widget.file);
  bool _failed = false;

  // Estava tocando quando a página saiu de cena: ao voltar para ela,
  // retoma de onde parou. Se o usuário tinha pausado, continua pausado.
  bool _resumeOnActive = false;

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
      // Só toca se for a página atual; vizinha do swipe fica parada
      // até o deslize chegar nela.
      if (widget.active) await _c.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void didUpdateWidget(MediaViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_c.value.isInitialized) return;
    if (oldWidget.active && !widget.active) {
      _resumeOnActive = _c.value.isPlaying;
      if (_resumeOnActive) _c.pause();
    } else if (!oldWidget.active && widget.active) {
      // Chegou nela deslizando: toca (primeira vez ou retomando).
      // Pausado pelo usuário antes de sair, _resumeOnActive é false
      // só depois da primeira saída; na primeira chegada, toca.
      if (_resumeOnActive || _c.value.position == Duration.zero) {
        _c.play();
      }
      _resumeOnActive = false;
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
            // Vídeo: toque foca/desfoca a tela cheia (pausar é no
            // botão dos controles). Áudio mantém toque = pausar.
            onTap: widget.isAudio ? _toggle : (widget.onTap ?? _toggle),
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
        if (!widget.focused)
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

/// Pesquisa em qualquer arquivo de texto (txt, código, md, tabela).
final fileSearchSignal = pdfSearchSignal;

/// Modo leitura (página por página) ligado/desligado pelo menu ⋮.
final pdfReadingModeSignal = ValueNotifier<bool>(false);

/// Decide se um gesto no modo leitura vira a página: devolve +1
/// (próxima), -1 (anterior) ou 0 (não vira).
///
/// Só um deslize rápido e bem horizontal vira página. Arrastar a
/// gota de seleção ou selecionar texto segurando o dedo demora
/// mais que isso, e sem esse limite o gesto de seleção também
/// virava a página ao soltar o dedo.
/// Próximo índice da pesquisa em fila circular. Sem resultado atual
/// (-1), próximo vai pro primeiro e anterior vai pro último — a
/// conta direta `(-1 - 1) % total` cairia no penúltimo.
int nextMatchIndex(int current, int delta, int total) {
  if (total <= 0) return -1;
  if (current < 0) return delta < 0 ? total - 1 : 0;
  return (current + delta) % total;
}

int pdfReadingSwipeDirection(Offset delta, Duration duration) {
  if (duration > const Duration(milliseconds: 450)) return 0;
  if (delta.dx.abs() <= 40) return 0;
  if (delta.dx.abs() <= delta.dy.abs() * 1.5) return 0;
  return delta.dx < 0 ? 1 : -1;
}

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
    // Modo leitura é página por página: a página não desliza
    // com o dedo; o deslize salta pra próxima/anterior.
    panEnabled: !reading,
    // Modo leitura abre com a página inteira visível e centralizada.
    sizeDelegateProvider: reading
        ? PdfViewerSizeDelegateProviderLegacy(
            calculateInitialZoom: (document, controller, fitZoom, coverZoom) =>
                fitZoom,
          )
        : null,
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
    _matchIndex = nextMatchIndex(_matchIndex, delta, total);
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
  Duration? _swipeStartTime;
  int? _swipePointer;
  int _swipePage = 1;
  final _activePointers = <int>{};

  void _cancelSwipe() {
    _swipeStart = null;
    _swipeStartTime = null;
    _swipePointer = null;
  }

  Widget _buildReadingView() {
    return Listener(
      onPointerDown: (e) {
        _activePointers.add(e.pointer);
        // Segundo dedo é pinça/zoom, não deslize de página.
        if (_activePointers.length > 1) {
          _cancelSwipe();
          return;
        }
        _swipeStart = e.position;
        _swipeStartTime = e.timeStamp;
        _swipePointer = e.pointer;
        _swipePage = _page;
      },
      onPointerCancel: (e) {
        _activePointers.remove(e.pointer);
        if (e.pointer == _swipePointer) _cancelSwipe();
      },
      onPointerUp: (e) {
        _activePointers.remove(e.pointer);
        if (e.pointer != _swipePointer) return;
        final start = _swipeStart;
        final startTime = _swipeStartTime;
        _cancelSwipe();
        if (start == null || startTime == null) return;
        // Deslize rápido pros lados vira a página inteira e
        // centraliza; arrastar seleção não vira.
        final direction = pdfReadingSwipeDirection(
          e.position - start,
          e.timeStamp - startTime,
        );
        if (direction != 0) _goTo(_swipePage + direction);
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
                  // Wrap: em fonte grande o "123 / 456" + 4
                  // botões não cabem numa linha e empilham.
                  child: SizedBox(
                    width: double.infinity,
                    child: Wrap(
            alignment: WrapAlignment.spaceEvenly,
            crossAxisAlignment: WrapCrossAlignment.center,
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
                  padding: const EdgeInsets.all(12),
                  constraints: const BoxConstraints(),
                  tooltip: tr('Anterior'),
                  icon: const Icon(Icons.keyboard_arrow_up),
                  onPressed: matches == 0
                      ? null
                      : () => _stepMatch(-1),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(12),
                  constraints: const BoxConstraints(),
                  tooltip: tr('Próximo'),
                  icon: const Icon(Icons.keyboard_arrow_down),
                  onPressed: matches == 0
                      ? null
                      : () => _stepMatch(1),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(12),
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
          // Acima da barra de controles, cuja altura cresce
          // com a fonte (64 fixo cobria os botões).
          bottom: _controlsVisible
              ? 12 +
                    math.max(
                      48.0,
                      24 * MediaQuery.textScalerOf(context).scale(1) + 16,
                    )
              : 12,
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
  Widget build(BuildContext context) => LandscapeFormDialog(
    icon: Icons.menu_book_outlined,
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
/// Ocorrências (linha, posição) de [query] nas linhas, sem caixa.
List<(int, int)> textMatches(List<String> lines, String query) {
  if (query.isEmpty) return const [];
  final q = query.toLowerCase();
  final out = <(int, int)>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].toLowerCase();
    var from = 0;
    while (true) {
      final at = line.indexOf(q, from);
      if (at < 0) break;
      out.add((i, at));
      from = at + q.length;
    }
  }
  return out;
}

/// Texto com ocorrências destacadas (amarelo; atual laranja) e
/// endereços de site clicáveis. Nomes de item do ZIP passam
/// [linkify] falso para o toque continuar abrindo o item.
Widget highlightedLine(
  String line,
  String query,
  int? currentStart,
  TextStyle style, {
  bool linkify = true,
}) {
  final matches = <MatchRange>[];
  var currentMatch = -1;
  if (query.isNotEmpty) {
    final q = query.toLowerCase();
    final lower = line.toLowerCase();
    var from = 0;
    while (true) {
      final at = lower.indexOf(q, from);
      if (at < 0) break;
      if (at == currentStart) currentMatch = matches.length;
      matches.add(MatchRange(at, at + q.length));
      from = at + q.length;
    }
  }
  return highlightedText(
    line,
    style,
    SearchHighlight(matches: matches, currentMatch: currentMatch),
    linkify: linkify,
  );
}

/// Divide um trecho formatado de documento em segmentos que combinam
/// formatação original, destaque da pesquisa e link clicável. Um
/// `href` externo (HTML) torna o trecho inteiro clicável; sem ele,
/// endereços escritos no texto são reconhecidos.
List<LinkTextSegment> _richSegments({
  required DocxRun run,
  required TextStyle style,
  required ColorScheme scheme,
  required String query,
  required int offset,
  required bool isCurrentBlock,
  required int currentStart,
}) {
  final text = run.text;
  final hrefUri = externalUriForHref(run.href);
  final links = hrefUri == null ? findTextLinks(text) : const <TextLinkRange>[];
  final search = <MatchRange>[];
  if (query.isNotEmpty) {
    final q = query.toLowerCase();
    final lower = text.toLowerCase();
    var from = 0;
    while (true) {
      final at = lower.indexOf(q, from);
      if (at < 0) break;
      search.add(MatchRange(at, at + q.length));
      from = at + q.length;
    }
  }

  final boundaries = <int>{0, text.length};
  for (final link in links) {
    boundaries
      ..add(link.start)
      ..add(link.end);
  }
  for (final match in search) {
    boundaries
      ..add(match.start)
      ..add(match.end);
  }
  final points = boundaries.toList()..sort();
  final segments = <LinkTextSegment>[];

  for (var i = 0; i + 1 < points.length; i++) {
    final start = points[i];
    final end = points[i + 1];
    if (start >= end) continue;

    Uri? uri = hrefUri;
    if (uri == null) {
      for (final link in links) {
        if (start >= link.start && end <= link.end) {
          uri = link.uri;
          break;
        }
      }
    }

    MatchRange? match;
    for (final candidate in search) {
      if (start >= candidate.start && end <= candidate.end) {
        match = candidate;
        break;
      }
    }

    var segmentStyle = style;
    if (uri != null) {
      segmentStyle = segmentStyle.copyWith(
        color: scheme.primary,
        decoration: TextDecoration.combine([
          if (segmentStyle.decoration != null) segmentStyle.decoration!,
          TextDecoration.underline,
        ]),
        decorationColor: scheme.primary,
      );
    }
    if (match != null) {
      final current = isCurrentBlock && offset + match.start == currentStart;
      segmentStyle = segmentStyle.copyWith(
        backgroundColor: current
            ? Colors.orange.withValues(alpha: 0.65)
            : Colors.yellow.withValues(alpha: 0.55),
        color: Colors.black,
      );
    }
    segments.add(
      LinkTextSegment(text.substring(start, end), segmentStyle, uri: uri),
    );
  }
  return segments;
}

/// Barra flutuante de pesquisa, igual à do PDF.
class FileSearchBar extends StatefulWidget {
  const FileSearchBar({
    super.key,
    required this.matches,
    required this.current,
    required this.onChanged,
    required this.onStep,
    required this.onClose,
  });

  final int matches;
  final int current; // -1 = nenhum selecionado
  final ValueChanged<String> onChanged;
  final ValueChanged<int> onStep;
  final VoidCallback onClose;

  @override
  State<FileSearchBar> createState() => _FileSearchBarState();
}

class _FileSearchBarState extends State<FileSearchBar> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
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
                  controller: _controller,
                  autofocus: true,
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 10,
                    ),
                    hintText: tr('Pesquisar'),
                    prefixIcon: const Icon(Icons.search, size: 20),
                    prefixIconConstraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    suffixText: _controller.text.isEmpty
                        ? null
                        : '${widget.current + 1}/${widget.matches}',
                  ),
                  onChanged: (v) {
                    setState(() {});
                    widget.onChanged(v.trim());
                  },
                  onSubmitted: (_) => widget.onStep(1),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.all(12),
                constraints: const BoxConstraints(),
                tooltip: tr('Anterior'),
                icon: const Icon(Icons.keyboard_arrow_up),
                onPressed: widget.matches == 0
                    ? null
                    : () => widget.onStep(-1),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.all(12),
                constraints: const BoxConstraints(),
                tooltip: tr('Próximo'),
                icon: const Icon(Icons.keyboard_arrow_down),
                onPressed: widget.matches == 0
                    ? null
                    : () => widget.onStep(1),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.all(12),
                constraints: const BoxConstraints(),
                tooltip: tr('Fechar busca'),
                icon: const Icon(Icons.close),
                onPressed: widget.onClose,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Estado de pesquisa compartilhado pelos visualizadores de texto.
mixin FileSearchState<T extends StatefulWidget> on State<T> {
  bool searching = false;
  String query = '';
  int matchIndex = -1;

  void initSearch() => fileSearchSignal.addListener(_open);
  void disposeSearch() => fileSearchSignal.removeListener(_open);

  void _open() {
    if (mounted) {
      setState(() => searching = true);
      onSearchOpened();
    }
  }

  void onSearchOpened() {}

  void closeSearch() => setState(() {
        searching = false;
        query = '';
        matchIndex = -1;
      });

  void setQuery(String value) => setState(() {
        query = value;
        matchIndex = -1;
      });

  /// Avança em fila circular e devolve o novo índice (ou -1).
  int stepMatch(int delta, int total) {
    if (total == 0) return -1;
    setState(() => matchIndex = nextMatchIndex(matchIndex, delta, total));
    return matchIndex;
  }
}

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
  final String query;
  final (int, int)? currentMatch;
  final ItemScrollController? scrollController;
  const _PlainLines({
    required this.data,
    required this.lineNumbers,
    this.query = '',
    this.currentMatch,
    this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Largura do número acompanha a fonte (9/dígito fixo
    // quebrava o número em fonte grande).
    final gutter = lineNumbers
        ? data.lines.length.toString().length *
                  9.0 *
                  MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5) +
              12
        : 0.0;

    return SelectionArea(
      child: ScrollablePositionedList.builder(
        itemScrollController: scrollController,
        padding: const EdgeInsets.all(12),
        itemCount: data.lines.length,
        itemBuilder: (context, i) {
          final line = data.lines[i];
          final currentStart =
              currentMatch != null && currentMatch!.$1 == i
                  ? currentMatch!.$2
                  : null;
          final text = highlightedLine(line, query, currentStart, _monoStyle);
          if (!lineNumbers) return text;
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
              Expanded(child: text),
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

class TextFileViewer extends StatefulWidget {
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
  State<TextFileViewer> createState() => _TextFileViewerState();
}

class _TextFileViewerState extends State<TextFileViewer>
    with FileSearchState {
  final _scroll = ItemScrollController();

  @override
  void initState() {
    super.initState();
    initSearch();
  }

  @override
  void dispose() {
    disposeSearch();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _TextLoader(
      file: widget.file,
      onOpenExternal: widget.onOpenExternal,
      builder: (context, data) {
        final matches = textMatches(data.lines, query);
        final lang = widget.language;
        final highlight = lang != null &&
            !data.truncated &&
            data.bytes <= _highlightMaxBytes &&
            query.isEmpty;

        return Stack(
          children: [
            Column(
              children: [
                if (data.truncated)
                  _Banner(tr('Arquivo grande: mostrando apenas o primeiro 1 MB.'))
                else if (lang != null &&
                    (data.truncated || data.bytes > _highlightMaxBytes))
                  _Banner(tr('Arquivo grande: exibido sem destaque de sintaxe.')),
                Expanded(
                  child: highlight
                      ? _HighlightedCode(
                          text: data.text,
                          lineCount: data.lines.length,
                          language: lang,
                        )
                      : _PlainLines(
                          data: data,
                          lineNumbers: widget.lineNumbers,
                          query: query,
                          currentMatch: matchIndex >= 0 &&
                                  matchIndex < matches.length
                              ? matches[matchIndex]
                              : null,
                          scrollController: _scroll,
                        ),
                ),
              ],
            ),
            if (searching)
              FileSearchBar(
                matches: matches.length,
                current: matchIndex,
                onChanged: setQuery,
                onStep: (delta) {
                  final i = stepMatch(delta, matches.length);
                  if (i >= 0) {
                    _scroll.scrollTo(
                      index: matches[i].$1,
                      duration: const Duration(milliseconds: 250),
                      alignment: 0.3,
                    );
                  }
                },
                onClose: closeSearch,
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

class _MarkdownFileViewerState extends State<MarkdownFileViewer>
    with FileSearchState {
  bool _raw = false;
  final _scroll = ItemScrollController();

  @override
  void initState() {
    super.initState();
    initSearch();
  }

  @override
  void dispose() {
    disposeSearch();
    super.dispose();
  }

  @override
  void onSearchOpened() => setState(() => _raw = true);

  @override
  Widget build(BuildContext context) {
    return _TextLoader(
      file: widget.file,
      onOpenExternal: widget.onOpenExternal,
      builder: (context, data) {
        final matches = textMatches(data.lines, query);
        return Stack(
          children: [
            Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: SizedBox(
                width: MediaQuery.textScalerOf(context).scale(1) > 1.3
                    ? double.infinity
                    : null,
                child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.visibility_outlined),
                    label: Text(
                      tr('Renderizado'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.text_snippet_outlined),
                    label: Text(
                      tr('Texto'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
                selected: {_raw},
                onSelectionChanged: (s) {
                  setState(() => _raw = s.first);
                  // A pesquisa anda sobre o texto bruto; voltar pro
                  // renderizado com a barra aberta deixaria o
                  // anterior/próximo sem onde rolar.
                  if (!s.first && searching) closeSearch();
                },
                ),
              ),
            ),
            if (data.truncated)
              _Banner(tr('Arquivo grande: mostrando apenas o primeiro 1 MB.')),
            Expanded(
              child: _raw
                  ? _PlainLines(
                      data: data,
                      lineNumbers: false,
                      query: query,
                      currentMatch:
                          matchIndex >= 0 && matchIndex < matches.length
                              ? matches[matchIndex]
                              : null,
                      scrollController: _scroll,
                    )
                  : Markdown(
                      data: data.text,
                      selectable: true,
                      padding: const EdgeInsets.all(16),
                      // O app segue sem INTERNET: o link abre no
                      // navegador externo e imagens remotas não baixam.
                      onTapLink: (text, href, title) {
                        final uri = externalUriForHref(href);
                        if (uri != null) {
                          openExternalLink(context, uri);
                          return;
                        }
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
            ),
            if (searching)
              FileSearchBar(
                matches: matches.length,
                current: matchIndex,
                onChanged: setQuery,
                onStep: (delta) {
                  final i = stepMatch(delta, matches.length);
                  if (i >= 0) {
                    _scroll.scrollTo(
                      index: matches[i].$1,
                      duration: const Duration(milliseconds: 250),
                      alignment: 0.3,
                    );
                  }
                },
                onClose: closeSearch,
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

/// Células (linha, coluna) que contêm [query], sem caixa.
List<(int, int)> tableMatches(List<List<String>> rows, String query) {
  if (query.isEmpty) return const [];
  final q = query.toLowerCase();
  final out = <(int, int)>[];
  for (var r = 0; r < rows.length; r++) {
    for (var c = 0; c < rows[r].length; c++) {
      if (rows[r][c].toLowerCase().contains(q)) out.add((r, c));
    }
  }
  return out;
}

const _tableMinColWidth = 64.0;
const _tableMaxColWidth = 280.0;
const _tableCellPad = 10.0;
const _tableNumberColWidth = 48.0;

/// Larguras das colunas pela amostra (cabeçalho + 200 primeiras
/// linhas). Compartilhado entre a tabela e o salto da pesquisa,
/// pra os dois concordarem onde cada coluna começa.
/// Altura da linha da tabela (CSV/XLSX) na fonte do usuário:
/// 36 na normal, cresce com a escala (36 fixo cortava o texto
/// da célula, fonte 13, em fonte grande).
double tableRowHeight(double fontScale) =>
    36 * fontScale.clamp(1.0, 2.5);

/// Largura da coluna de números da tabela na fonte do usuário.
double tableNumberColWidth(double fontScale) =>
    _tableNumberColWidth * fontScale.clamp(1.0, 2.5);

List<double> tableColumnWidths(
  List<List<String>> all, {
  required bool header,
  required int colCount,
  double fontScale = 1.0,
}) {
  // Larguras acompanham a fonte: sem isso a célula virava
  // reticências já em fonte 1,5 (a tabela rola na horizontal).
  final scale = fontScale.clamp(1.0, 2.5);
  final head = header && all.isNotEmpty ? all.first : null;
  final body = header && all.isNotEmpty ? all.sublist(1) : all;
  final sample = <List<String>>[?head, ...body.take(200)];
  return List<double>.generate(colCount, (c) {
    var longest = 0;
    for (final r in sample) {
      if (c < r.length) longest = math.max(longest, r[c].length);
    }
    final w = longest * 8.0 * scale + _tableCellPad * 2;
    return w
        .clamp(_tableMinColWidth * scale, _tableMaxColWidth * scale)
        .toDouble();
  });
}

/// Onde a coluna [col] começa na rolagem horizontal da tabela.
double tableColumnOffset(
  List<double> widths,
  int col, {
  double fontScale = 1.0,
}) =>
    tableNumberColWidth(fontScale) +
    widths.take(col).fold<double>(0, (a, b) => a + b);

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

class _CsvFileViewerState extends State<CsvFileViewer>
    with FileSearchState {
  final _rowScroll = ScrollController();
  final _colScroll = ScrollController();
  final _rawScroll = ItemScrollController();

  @override
  void initState() {
    super.initState();
    initSearch();
  }

  @override
  void dispose() {
    disposeSearch();
    _rowScroll.dispose();
    _colScroll.dispose();
    super.dispose();
  }

  bool _raw = false;
  bool _header = true;
  String? _delimiter; // null = automático

  static const _cellPad = _tableCellPad;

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

        final rows = parseCsv(data.text, delimiter);
        // Na tabela a pesquisa anda por célula; no texto bruto,
        // por ocorrência na linha (igual ao txt).
        final matches =
            _raw ? textMatches(data.lines, query) : tableMatches(rows, query);
        return Stack(
          children: [
            Column(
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
                          label: Text(
                            tr('Tabela'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        ButtonSegment(
                          value: true,
                          icon: Icon(Icons.text_snippet_outlined),
                          label: Text(
                            tr('Texto'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                      selected: {_raw},
                      onSelectionChanged: (s) => setState(() {
                        _raw = s.first;
                        matchIndex = -1;
                      }),
                    ),
                  ),
                  if (!_raw)
                    PopupMenuButton<String>(
                      onOpened: () =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      icon: const Icon(Icons.tune),
                      tooltip: tr('Opções da tabela'),
                      onSelected: (v) {
                        setState(() {
                          // Delimitador/cabeçalho mudam as células:
                          // o resultado atual pode não existir mais.
                          matchIndex = -1;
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
                              Flexible(
                                child: Text(tr('Primeira linha é cabeçalho')),
                              ),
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
                              Flexible(
                                child: Text(
                                  tr(
                                    'Automático (${_label(autoDelimiter)})',
                                  ),
                                ),
                              ),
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
                                Flexible(child: Text(_label(d))),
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
                  ? _PlainLines(
                      data: data,
                      lineNumbers: false,
                      query: query,
                      currentMatch:
                          matchIndex >= 0 && matchIndex < matches.length
                              ? matches[matchIndex]
                              : null,
                      scrollController: _rawScroll,
                    )
                  : buildDataTable(
                      context,
                      rows,
                      header: _header,
                      query: query,
                      currentCell:
                          matchIndex >= 0 && matchIndex < matches.length
                              ? matches[matchIndex]
                              : null,
                      rowController: _rowScroll,
                      colController: _colScroll,
                    ),
            ),
          ],
            ),
            if (searching)
              FileSearchBar(
                matches: matches.length,
                current: matchIndex,
                onChanged: setQuery,
                onStep: (delta) {
                  final i = stepMatch(delta, matches.length);
                  if (i < 0) return;
                  if (_raw) {
                    _rawScroll.scrollTo(
                      index: matches[i].$1,
                      duration: const Duration(milliseconds: 250),
                      alignment: 0.3,
                    );
                    return;
                  }
                  final fontScale =
                      MediaQuery.textScalerOf(context).scale(1);
                  if (_rowScroll.hasClients) {
                    final row = matches[i].$1 - (_header ? 1 : 0);
                    _rowScroll.animateTo(
                      (row * (tableRowHeight(fontScale) + 1)).clamp(
                        0.0,
                        _rowScroll.position.maxScrollExtent,
                      ),
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    );
                  }
                  // Sem rolar pros lados, célula em coluna distante
                  // ficava destacada fora da tela.
                  if (_colScroll.hasClients) {
                    final colCount = rows.fold<int>(
                      0,
                      (m, r) => math.max(m, r.length),
                    );
                    final widths = tableColumnWidths(
                      rows,
                      header: _header,
                      colCount: math.min(colCount, _maxCsvColumns),
                      fontScale: fontScale,
                    );
                    _colScroll.animateTo(
                      (tableColumnOffset(
                            widths,
                            matches[i].$2,
                            fontScale: fontScale,
                          ) -
                          tableNumberColWidth(fontScale))
                          .clamp(0.0, _colScroll.position.maxScrollExtent),
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    );
                  }
                },
                onClose: closeSearch,
              ),
          ],
        );
      },
    );
  }

  Widget buildDataTable(
    BuildContext context,
    List<List<String>> all, {
    required bool header,
    String query = '',
    (int, int)? currentCell,
    ScrollController? rowController,
    ScrollController? colController,
  }) {
    if (all.isEmpty || (all.length == 1 && all.first.every((c) => c.isEmpty))) {
      return Center(child: Text(tr('Arquivo vazio.')));
    }

    var colCount = all.fold<int>(0, (m, r) => math.max(m, r.length));
    var colsCut = false;
    if (colCount > _maxCsvColumns) {
      colCount = _maxCsvColumns;
      colsCut = true;
    }

    final head = header ? all.first : null;
    final body = header ? all.sublist(1) : all;

    final fontScale = MediaQuery.textScalerOf(context).scale(1);
    final rowHeight = tableRowHeight(fontScale);
    final numberColWidth = tableNumberColWidth(fontScale);
    final widths = tableColumnWidths(
      all,
      header: header,
      colCount: colCount,
      fontScale: fontScale,
    );
    final tableWidth =
        numberColWidth + widths.fold<double>(0, (a, b) => a + b);

    final scheme = Theme.of(context).colorScheme;
    final borderColor = scheme.outlineVariant;

    Widget cell(String text, double width, {bool head = false, int row = -1, int col = -1}) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: text.length > 30 || text.contains('\n')
            ? () => _showCell(context, text)
            : null,
        child: Container(
          width: width,
          height: rowHeight,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: _cellPad),
          decoration: BoxDecoration(
            color: row >= 0 &&
                    query.isNotEmpty &&
                    text.toLowerCase().contains(query.toLowerCase())
                ? (currentCell != null &&
                        currentCell.$1 == row &&
                        currentCell.$2 == col
                    ? Colors.orange.withValues(alpha: 0.55)
                    : Colors.yellow.withValues(alpha: 0.45))
                : null,
            border: Border(right: BorderSide(color: borderColor)),
          ),
          child: highlightedText(
            text.replaceAll('\n', ' ⏎ '),
            head
                ? const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)
                : const TextStyle(fontSize: 13),
            null,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            linkify: true,
          ),
        ),
      );
    }

    Widget numberCell(String text, {bool head = false}) => Container(
          width: numberColWidth,
          height: rowHeight,
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            border: Border(right: BorderSide(color: borderColor)),
          ),
          child: Text(
            text,
            maxLines: 1,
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
                  head != null && c < head.length
                      ? head[c]
                      : _columnName(c),
                  widths[c],
                  head: true,
                  // Sem cabeçalho, a linha de cima é só o nome da
                  // coluna (A, B...): não é célula pesquisável.
                  row: head != null ? 0 : -1,
                  col: c,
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
              cell(c < r.length ? r[c] : '', widths[c], row: i + (header ? 1 : 0), col: c),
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
            controller: colController,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: tableWidth,
              child: Column(
                children: [
                  headerRow(),
                  Expanded(
                    child: ListView.builder(
                      controller: rowController,
                      itemExtent: rowHeight + 1,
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
            padding: const EdgeInsets.symmetric(
              vertical: 4,
              horizontal: 12,
            ),
            child: Text(
              '${body.length} ${body.length == 1 ? 'linha' : 'linhas'} · '
              '$colCount ${colCount == 1 ? tr('coluna') : tr('colunas')}',
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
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
            maxHeight: (MediaQuery.sizeOf(context).height -
                    MediaQuery.viewInsetsOf(context).bottom -
                    24)
                .clamp(120.0, MediaQuery.sizeOf(context).height * 0.6),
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



// ---------------------------------------------------------------------
// XLSX (tabela, igual ao CSV)
// ---------------------------------------------------------------------

class XlsxSheet {
  const XlsxSheet(this.name, this.rows, {this.truncated = false});
  final String name;
  final List<List<String>> rows;

  /// True quando a planilha passou do teto de linhas/colunas
  /// exibidas (a tela avisa; nada some em silêncio).
  final bool truncated;
}

String _xmlDecode(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1)!);
      return code == null ? m.group(0)! : String.fromCharCode(code);
    })
    .replaceAll('&amp;', '&');

String _attr(String tag, String name) =>
    RegExp('$name="([^"]*)"').firstMatch(tag)?.group(1) ?? '';

/// Lê um XLSX (zip de XML) sem pacote novo: planilhas, textos
/// compartilhados, valores calculados das fórmulas e datas.
/// Recebe só as entradas já extraídas em fluxo (ver
/// [_readContainerEntries]): o arquivo inteiro nunca entra na
/// memória, e mídia embutida gigante nem é extraída.
List<XlsxSheet> parseXlsx(Map<String, List<int>> entries) {
  String? read(String path) {
    final bytes = entries[path];
    return bytes == null ? null : utf8.decode(bytes);
  }

  final shared = <String>[];
  final sharedXml = read('xl/sharedStrings.xml');
  if (sharedXml != null) {
    for (final si in RegExp(r'<si>(.*?)</si>', dotAll: true)
        .allMatches(sharedXml)) {
      shared.add(
        RegExp(r'<t[^>]*>(.*?)</t>', dotAll: true)
            .allMatches(si.group(1)!)
            .map((t) => _xmlDecode(t.group(1)!))
            .join(),
      );
    }
  }

  // Formatos de data (estilos) pra não mostrar o número serial.
  final dateStyles = <int>{};
  final stylesXml = read('xl/styles.xml');
  if (stylesXml != null) {
    final customDate = <int>{};
    for (final m in RegExp(r'<numFmt [^>]*/>').allMatches(stylesXml)) {
      final tag = m.group(0)!;
      final id = int.tryParse(_attr(tag, 'numFmtId'));
      final code = _attr(tag, 'formatCode').toLowerCase();
      if (id != null &&
          RegExp(r'[dmyh]').hasMatch(code.replaceAll(RegExp(r'"[^"]*"'), ''))) {
        customDate.add(id);
      }
    }
    final xfs = RegExp(r'<cellXfs[^>]*>(.*?)</cellXfs>', dotAll: true)
        .firstMatch(stylesXml)
        ?.group(1);
    if (xfs != null) {
      var i = 0;
      for (final m in RegExp(r'<xf [^>]*(?:/>|>.*?</xf>)', dotAll: true)
          .allMatches(xfs)) {
        final fmtId = int.tryParse(_attr(m.group(0)!, 'numFmtId')) ?? 0;
        if ((fmtId >= 14 && fmtId <= 22) ||
            (fmtId >= 45 && fmtId <= 47) ||
            customDate.contains(fmtId)) {
          dateStyles.add(i);
        }
        i++;
      }
    }
  }

  final workbook = read('xl/workbook.xml') ?? '';
  final rels = read('xl/_rels/workbook.xml.rels') ?? '';
  final relTargets = <String, String>{};
  for (final m in RegExp(r'<Relationship [^>]*/>').allMatches(rels)) {
    relTargets[_attr(m.group(0)!, 'Id')] = _attr(m.group(0)!, 'Target');
  }

  final sheets = <XlsxSheet>[];
  for (final m in RegExp(r'<sheet [^>]*/>').allMatches(workbook)) {
    final tag = m.group(0)!;
    final name = _xmlDecode(_attr(tag, 'name'));
    final rid = _attr(tag, 'r:id');
    var target = relTargets[rid] ?? '';
    if (!target.startsWith('xl/')) target = 'xl/$target';
    final xml = read(target.replaceAll('xl//', 'xl/'));
    if (xml == null) continue;
    final (rows, truncated) = _parseSheet(xml, shared, dateStyles);
    sheets.add(XlsxSheet(name, rows, truncated: truncated));
  }
  return sheets;
}

(List<List<String>>, bool) _parseSheet(
  String xml,
  List<String> shared,
  Set<int> dateStyles,
) {
  final rows = <int, Map<int, String>>{};
  var maxRow = -1;
  var maxCol = -1;
  for (final rowMatch
      in RegExp(r'<row[^>]*>(.*?)</row>', dotAll: true).allMatches(xml)) {
    for (final cellMatch in RegExp(r'<c ([^>]*)>(.*?)</c>|<c ([^>]*)/>',
            dotAll: true)
        .allMatches(rowMatch.group(1)!)) {
      final attrs = cellMatch.group(1) ?? cellMatch.group(3) ?? '';
      final inner = cellMatch.group(2) ?? '';
      final ref = _attr(attrs, 'r');
      final refMatch = RegExp(r'^([A-Z]+)(\d+)$').firstMatch(ref);
      if (refMatch == null) continue;
      var col = 0;
      for (final ch in refMatch.group(1)!.codeUnits) {
        col = col * 26 + (ch - 64);
      }
      col -= 1;
      final row = int.parse(refMatch.group(2)!) - 1;
      final type = _attr(attrs, 't');
      final style = int.tryParse(_attr(attrs, 's'));
      var value = '';
      if (type == 'inlineStr') {
        value = RegExp(r'<t[^>]*>(.*?)</t>', dotAll: true)
            .allMatches(inner)
            .map((t) => _xmlDecode(t.group(1)!))
            .join();
      } else {
        final v = RegExp(r'<v>(.*?)</v>', dotAll: true)
            .firstMatch(inner)
            ?.group(1);
        if (v != null) {
          if (type == 's') {
            final idx = int.tryParse(v);
            value = idx != null && idx < shared.length ? shared[idx] : '';
          } else if (type == 'b') {
            value = v == '1' ? 'VERDADEIRO' : 'FALSO';
          } else if (type == 'str' || type == 'e') {
            value = _xmlDecode(v);
          } else {
            final numValue = double.tryParse(v);
            if (numValue != null &&
                style != null &&
                dateStyles.contains(style)) {
              final date = DateTime(1899, 12, 30)
                  .add(Duration(days: numValue.floor()));
              value =
                  '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
            } else if (numValue != null &&
                numValue == numValue.roundToDouble() &&
                numValue.abs() < 1e15) {
              value = numValue.toInt().toString();
            } else {
              value = v;
            }
          }
        }
      }
      rows.putIfAbsent(row, () => {})[col] = value;
      if (row > maxRow) maxRow = row;
      if (col > maxCol) maxCol = col;
    }
  }
  if (maxRow < 0) return (const [], false);
  // Tetos de exibição pra não travar em planilha gigante: linhas e
  // colunas além deles não são materializadas, e a tela avisa.
  final limit = math.min(maxRow, 5000);
  final colLimit = math.min(maxCol, _maxCsvColumns - 1);
  return (
    List.generate(
      limit + 1,
      (r) => List.generate(colLimit + 1, (c) => rows[r]?[c] ?? ''),
    ),
    maxRow > limit || maxCol > colLimit,
  );
}

class XlsxFileViewer extends StatefulWidget {
  final File file;
  final VoidCallback onOpenExternal;
  const XlsxFileViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
  });

  @override
  State<XlsxFileViewer> createState() => _XlsxFileViewerState();
}

class _XlsxFileViewerState extends State<XlsxFileViewer>
    with FileSearchState {
  final _rowScroll = ScrollController();
  final _colScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    initSearch();
  }

  @override
  void dispose() {
    disposeSearch();
    _rowScroll.dispose();
    _colScroll.dispose();
    super.dispose();
  }

  // Extração em fluxo só das entradas analisadas + análise fora da
  // thread principal: arquivo gigante não trava a tela nem a RAM.
  late final Future<List<XlsxSheet>> _future = _readContainerEntries(
    widget.file,
    _xlsxEntry,
  ).then(
    (entries) => compute(_parseXlsxInIsolate, (entries, AppStrings.currentCode)),
  );
  int _sheet = 0;
  final bool _header = true;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<XlsxSheet>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final sheets = snapshot.data;
        if (snapshot.hasError || sheets == null || sheets.isEmpty) {
          return UnsupportedView(
            reason: _limitReason(snapshot.error),
            onOpenExternal: widget.onOpenExternal,
          );
        }
        final sheet = sheets[_sheet.clamp(0, sheets.length - 1)];
        final matches = tableMatches(sheet.rows, query);
        return Stack(
          children: [
            Column(
          children: [
            if (sheets.length > 1)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Row(
                  children: [
                    for (var i = 0; i < sheets.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(sheets[i].name),
                          selected: i == _sheet,
                          onSelected: (_) => setState(() {
                            _sheet = i;
                            // Outra aba, outros resultados: o atual
                            // da aba anterior não vale aqui.
                            matchIndex = -1;
                          }),
                        ),
                      ),
                  ],
                ),
              ),
            if (sheet.truncated)
              _Banner(
                tr(
                  'Planilha grande: mostrando só o começo (5.000 linhas e 200 colunas).',
                ),
              ),
            Expanded(
              child: _CsvFileViewerState().buildDataTable(
                context,
                sheet.rows,
                header: _header,
                query: query,
                currentCell: matchIndex >= 0 && matchIndex < matches.length
                    ? matches[matchIndex]
                    : null,
                rowController: _rowScroll,
                colController: _colScroll,
              ),
            ),
          ],
            ),
            if (searching)
              FileSearchBar(
                matches: matches.length,
                current: matchIndex,
                onChanged: setQuery,
                onStep: (delta) {
                  final i = stepMatch(delta, matches.length);
                  if (i < 0) return;
                  final fontScale =
                      MediaQuery.textScalerOf(context).scale(1);
                  if (_rowScroll.hasClients) {
                    final row = matches[i].$1 - (_header ? 1 : 0);
                    _rowScroll.animateTo(
                      (row * (tableRowHeight(fontScale) + 1)).clamp(
                        0.0,
                        _rowScroll.position.maxScrollExtent,
                      ),
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    );
                  }
                  if (_colScroll.hasClients) {
                    final colCount = sheet.rows.fold<int>(
                      0,
                      (m, r) => math.max(m, r.length),
                    );
                    final widths = tableColumnWidths(
                      sheet.rows,
                      header: _header,
                      colCount: math.min(colCount, _maxCsvColumns),
                      fontScale: fontScale,
                    );
                    _colScroll.animateTo(
                      (tableColumnOffset(
                            widths,
                            matches[i].$2,
                            fontScale: fontScale,
                          ) -
                          tableNumberColWidth(fontScale))
                          .clamp(0.0, _colScroll.position.maxScrollExtent),
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    );
                  }
                },
                onClose: closeSearch,
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------
// DOCX (documento de texto formatado)
// ---------------------------------------------------------------------

class DocxRun {
  const DocxRun(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
    this.link = false,
    this.href,
  });
  final String text;
  final bool bold;
  final bool italic;
  final bool code;
  final bool link;
  final String? href;
}

sealed class DocxBlock {
  String get plainText;
}

class DocxParagraph extends DocxBlock {
  DocxParagraph(this.runs, {this.heading = 0, this.listItem = false});
  final List<DocxRun> runs;
  final int heading; // 0 = normal, 1..3 = título
  final bool listItem;
  @override
  String get plainText => runs.map((r) => r.text).join();
}

class DocxTable extends DocxBlock {
  DocxTable(this.rows);
  final List<List<String>> rows;
  @override
  String get plainText => rows.map((r) => r.join(' ')).join('\n');
}

class DocxImage extends DocxBlock {
  DocxImage(this.bytes);
  final List<int> bytes;
  @override
  String get plainText => '';
}

/// Lê um DOCX (zip de XML) sem pacote novo: parágrafos com
/// negrito/itálico, títulos, itens de lista, tabelas e imagens.
List<DocxBlock> parseDocx(Map<String, List<int>> files) {
  String? read(String path) {
    final bytes = files[path];
    return bytes == null ? null : utf8.decode(bytes);
  }

  // Imagens: rId -> caminho dentro do zip.
  final imagePaths = <String, String>{};
  final rels = read('word/_rels/document.xml.rels') ?? '';
  for (final m in RegExp(r'<Relationship [^>]*/>').allMatches(rels)) {
    final target = _attr(m.group(0)!, 'Target');
    if (target.contains('media/')) {
      imagePaths[_attr(m.group(0)!, 'Id')] =
          target.startsWith('word/') ? target : 'word/$target';
    }
  }

  final xml = read('word/document.xml');
  if (xml == null) return const [];
  final body =
      RegExp(r'<w:body>(.*)</w:body>', dotAll: true).firstMatch(xml)?.group(1) ??
          xml;

  List<DocxRun> runsOf(String paragraphXml) {
    final runs = <DocxRun>[];
    for (final m
        in RegExp(r'<w:r(?: [^>]*)?>(.*?)</w:r>', dotAll: true)
            .allMatches(paragraphXml)) {
      final inner = m.group(1)!;
      final bold = inner.contains('<w:b/>') || inner.contains('<w:b ');
      final italic = inner.contains('<w:i/>') || inner.contains('<w:i ');
      final text = StringBuffer();
      for (final part in RegExp(
        r'<w:t(?: [^>]*)?>(.*?)</w:t>|<w:tab/>|<w:br[^>]*/>',
        dotAll: true,
      ).allMatches(inner)) {
        final t = part.group(1);
        if (t != null) {
          text.write(_xmlDecode(t));
        } else if (part.group(0)!.startsWith('<w:tab')) {
          text.write('\t');
        } else {
          text.write('\n');
        }
      }
      if (text.isNotEmpty) {
        runs.add(DocxRun(text.toString(), bold: bold, italic: italic));
      }
    }
    return runs;
  }

  DocxParagraph paragraphOf(String pXml) {
    final style = RegExp(r'<w:pStyle w:val="([^"]*)"').firstMatch(pXml)?.group(1) ?? '';
    var heading = 0;
    final hm = RegExp(r'(?:Heading|Título|Titulo)\s*([1-6])', caseSensitive: false)
        .firstMatch(style);
    if (hm != null) heading = int.parse(hm.group(1)!).clamp(1, 3);
    if (style.toLowerCase() == 'title') heading = 1;
    return DocxParagraph(
      runsOf(pXml),
      heading: heading,
      listItem: pXml.contains('<w:numPr>'),
    );
  }

  final blocks = <DocxBlock>[];
  // Percorre o corpo na ordem: tabela, parágrafo ou imagem.
  final token = RegExp(
    r'<w:tbl>(.*?)</w:tbl>|<w:p(?: [^>]*)?>(.*?)</w:p>|<a:blip r:embed="([^"]*)"',
    dotAll: true,
  );
  for (final m in token.allMatches(body)) {
    if (m.group(1) != null) {
      final rows = <List<String>>[];
      for (final tr in RegExp(r'<w:tr(?: [^>]*)?>(.*?)</w:tr>', dotAll: true)
          .allMatches(m.group(1)!)) {
        final cells = <String>[];
        for (final tc in RegExp(r'<w:tc>(.*?)</w:tc>', dotAll: true)
            .allMatches(tr.group(1)!)) {
          cells.add(
            RegExp(r'<w:p(?: [^>]*)?>(.*?)</w:p>', dotAll: true)
                .allMatches(tc.group(1)!)
                .map((p) => paragraphOf(p.group(0)!).plainText)
                .join('\n'),
          );
        }
        if (cells.isNotEmpty) rows.add(cells);
      }
      if (rows.isNotEmpty) blocks.add(DocxTable(rows));
    } else if (m.group(2) != null) {
      final p = paragraphOf(m.group(0)!);
      // Imagem dentro do parágrafo.
      final blip = RegExp(r'<a:blip r:embed="([^"]*)"').firstMatch(m.group(0)!);
      if (blip != null) {
        final path = imagePaths[blip.group(1)];
        final f = path == null ? null : files[path];
        if (f != null) {
          blocks.add(f.isEmpty ? _oversizedImageBlock() : DocxImage(f));
        }
      }
      if (p.plainText.trim().isNotEmpty) blocks.add(p);
    }
  }
  return blocks;
}

class DocxFileViewer extends StatefulWidget {
  final File file;
  final VoidCallback onOpenExternal;
  const DocxFileViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
  });

  @override
  State<DocxFileViewer> createState() => _DocxFileViewerState();
}

class _DocxFileViewerState extends State<DocxFileViewer>
    with FileSearchState {
  late final Future<List<DocxBlock>> _future = _readContainerEntries(
    widget.file,
    _docxEntry,
    oversizedImage: _docxImage,
  ).then(
    (entries) => compute(_parseDocxInIsolate, (entries, AppStrings.currentCode)),
  );
  final _scroll = ItemScrollController();

  @override
  void initState() {
    super.initState();
    initSearch();
  }

  @override
  void dispose() {
    disposeSearch();
    super.dispose();
  }

  Widget _richText(
    BuildContext context,
    List<DocxRun> runs,
    TextStyle base, {
    required bool isCurrentBlock,
    required int currentStart,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final segments = <LinkTextSegment>[];
    var offset = 0;
    for (final run in runs) {
      final style = base.copyWith(
        fontWeight: run.bold ? FontWeight.w700 : base.fontWeight,
        fontStyle: run.italic ? FontStyle.italic : base.fontStyle,
      );
      segments.addAll(
        _richSegments(
          run: run,
          style: style,
          scheme: scheme,
          query: query,
          offset: offset,
          isCurrentBlock: isCurrentBlock,
          currentStart: currentStart,
        ),
      );
      offset += run.text.length;
    }
    return LinkifiedRichText(segments: segments);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<DocxBlock>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final blocks = snapshot.data;
        if (snapshot.hasError || blocks == null || blocks.isEmpty) {
          return UnsupportedView(
            reason: _limitReason(snapshot.error),
            onOpenExternal: widget.onOpenExternal,
          );
        }
        final texts = blocks.map((b) => b.plainText).toList();
        final matches = textMatches(texts, query);
        final theme = Theme.of(context).textTheme;
        final scheme = Theme.of(context).colorScheme;

        Widget blockWidget(int i) {
          final block = blocks[i];
          final isCurrent = matchIndex >= 0 &&
              matchIndex < matches.length &&
              matches[matchIndex].$1 == i;
          final currentStart = isCurrent ? matches[matchIndex].$2 : -1;
          return switch (block) {
            DocxImage(:final bytes) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Image.memory(
                  Uint8List.fromList(bytes),
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            DocxTable(:final rows) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Table(
                  border: TableBorder.all(color: scheme.outlineVariant),
                  children: [
                    for (final row in rows)
                      TableRow(
                        children: [
                          for (final cell in row)
                            Padding(
                              padding: const EdgeInsets.all(6),
                              child: highlightedLine(
                                cell,
                                query,
                                null,
                                theme.bodyMedium!,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            DocxParagraph(:final runs, :final heading, :final listItem) =>
              Padding(
                padding: EdgeInsets.only(
                  top: heading > 0 ? 16 : 4,
                  bottom: 4,
                  left: listItem ? 16 : 0,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (listItem) const Text('•  '),
                    Expanded(
                      child: _richText(
                        context,
                        runs,
                        switch (heading) {
                          1 => theme.headlineSmall!,
                          2 => theme.titleLarge!,
                          3 => theme.titleMedium!,
                          _ => theme.bodyLarge!,
                        },
                        isCurrentBlock: isCurrent,
                        currentStart: currentStart,
                      ),
                    ),
                  ],
                ),
              ),
          };
        }

        return Stack(
          children: [
            SelectionArea(
              child: ScrollablePositionedList.builder(
                itemScrollController: _scroll,
                padding: const EdgeInsets.all(16),
                itemCount: blocks.length,
                itemBuilder: (_, i) => blockWidget(i),
              ),
            ),
            if (searching)
              FileSearchBar(
                matches: matches.length,
                current: matchIndex,
                onChanged: setQuery,
                onStep: (delta) {
                  final i = stepMatch(delta, matches.length);
                  if (i >= 0) {
                    _scroll.scrollTo(
                      index: matches[i].$1,
                      duration: const Duration(milliseconds: 250),
                      alignment: 0.2,
                    );
                  }
                },
                onClose: closeSearch,
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------
// EPUB (livro digital, capítulo por capítulo)
// ---------------------------------------------------------------------

class EpubChapter {
  const EpubChapter(this.title, this.blocks, [this.path = '']);
  final String title;
  final List<DocxBlock> blocks;
  final String path;
}


String _stripTags(String html) => _xmlDecode(
      html
          .replaceAll(RegExp(r'<br[^>]*/>'), '\n')
          .replaceAll(RegExp(r'<[^>]+>'), ''),
    ).replaceAll(RegExp(r'[ \t]+'), ' ').trim();

/// Lê um EPUB (zip de XHTML) sem pacote novo: capítulos na ordem
/// de leitura, títulos, parágrafos, listas e imagens.
List<EpubChapter> parseEpub(Map<String, List<int>> files) {
  String? read(String path) {
    final bytes = files[path];
    return bytes == null
        ? null
        : utf8.decode(bytes, allowMalformed: true);
  }

  final container = read('META-INF/container.xml') ?? '';
  final opfPath =
      RegExp(r'full-path="([^"]*)"').firstMatch(container)?.group(1) ??
          'content.opf';
  final opf = read(opfPath) ?? '';
  final base = opfPath.contains('/')
      ? opfPath.substring(0, opfPath.lastIndexOf('/') + 1)
      : '';

  final manifest = <String, String>{};
  for (final m in RegExp(r'<item [^>]*/>').allMatches(opf)) {
    manifest[_attr(m.group(0)!, 'id')] = _attr(m.group(0)!, 'href');
  }
  final spine = RegExp(r'<itemref [^>]*/>')
      .allMatches(opf)
      .map((m) => manifest[_attr(m.group(0)!, 'idref')])
      .whereType<String>()
      .toList();

  String resolve(String from, String href) {
    final clean = Uri.decodeComponent(href.split('#').first);
    if (clean.startsWith('/')) return clean.substring(1);
    final dir = from.contains('/')
        ? from.substring(0, from.lastIndexOf('/') + 1)
        : '';
    final parts = <String>[];
    for (final part in '$dir$clean'.split('/')) {
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else if (part.isNotEmpty && part != '.') {
        parts.add(part);
      }
    }
    return parts.join('/');
  }

  final chapters = <EpubChapter>[];
  for (final href in spine) {
    final path = resolve(base, href);
    final html = read(path);
    if (html == null) continue;
    final blocks = <DocxBlock>[];
    var title = '';
    final token = RegExp(
      r'<(h[1-3]|p|li)(?: [^>]*)?>(.*?)</\1>|<img[^>]*src="([^"]*)"[^>]*>',
      dotAll: true,
      caseSensitive: false,
    );
    for (final m in token.allMatches(html)) {
      if (m.group(3) != null) {
        final imgPath = resolve(path, m.group(3)!);
        final f = files[imgPath];
        if (f != null) {
          blocks.add(f.isEmpty ? _oversizedImageBlock() : DocxImage(f));
        }
        continue;
      }
      final tag = m.group(1)!.toLowerCase();
      final inner = m.group(2)!;
      final text = _stripTags(inner);
      if (text.isEmpty) continue;
      final heading = tag.startsWith('h') ? int.parse(tag[1]) : 0;
      if (heading > 0 && title.isEmpty) title = text;
      final bold = inner.contains('<b>') || inner.contains('<strong>');
      final italic = inner.contains('<i>') || inner.contains('<em>');
      blocks.add(
        DocxParagraph(
          [DocxRun(text, bold: bold && heading == 0, italic: italic)],
          heading: heading,
          listItem: tag == 'li',
        ),
      );
    }
    if (blocks.isNotEmpty) {
      chapters.add(
        EpubChapter(
          title.isEmpty ? '${tr('Capítulo')} ${chapters.length + 1}' : title,
          blocks,
          path,
        ),
      );
    }
  }
  return chapters;
}

class EpubFileViewer extends StatefulWidget {
  final File file;
  final VoidCallback onOpenExternal;
  const EpubFileViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
  });

  @override
  State<EpubFileViewer> createState() => _EpubFileViewerState();
}

class _EpubFileViewerState extends State<EpubFileViewer>
    with FileSearchState {
  late final Future<List<EpubChapter>> _future = _readContainerEntries(
    widget.file,
    _epubEntry,
    oversizedImage: _epubImage,
  ).then(
    (entries) => compute(_parseEpubInIsolate, (entries, AppStrings.currentCode)),
  );
  final _scroll = ItemScrollController();
  final _positions = ItemPositionsListener.create();
  int _chapter = 0;
  int _initialBlock = 0;
  bool _restored = false;
  String? _lastSaved;

  String get _posKey =>
      'epub_pos_${Uri.encodeComponent(widget.file.path)}';

  @override
  void initState() {
    super.initState();
    initSearch();
    _positions.itemPositions.addListener(_savePosition);
    _restore();
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_posKey);
    if (!mounted) return;
    final parts = (saved ?? '').split(':');
    setState(() {
      _chapter = int.tryParse(parts.first) ?? 0;
      _initialBlock = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
      _restored = true;
    });
  }

  void _savePosition() {
    final positions = _positions.itemPositions.value;
    if (positions.isEmpty || !_restored) return;
    final first = positions
        .where((p) => p.itemTrailingEdge > 0)
        .fold<int>(1 << 30, (m, p) => p.index < m ? p.index : m);
    if (first == 1 << 30) return;
    final value = '$_chapter:$first';
    if (value == _lastSaved) return;
    _lastSaved = value;
    SharedPreferences.getInstance().then(
      (prefs) => prefs.setString(_posKey, value),
    );
  }

  @override
  void dispose() {
    _positions.itemPositions.removeListener(_savePosition);
    disposeSearch();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<EpubChapter>>(
      future: _future,
      builder: (context, snapshot) {
        // Só mostra o livro depois de ler o marca-página: senão a
        // lista nasce no topo e o initialScrollIndex restaurado
        // (mesmo capítulo) é ignorado, perdendo onde ele parou.
        if (!_restored ||
            snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final chapters = snapshot.data;
        if (snapshot.hasError || chapters == null || chapters.isEmpty) {
          return UnsupportedView(
            reason: _limitReason(snapshot.error),
            onOpenExternal: widget.onOpenExternal,
          );
        }
        _chapter = _chapter.clamp(0, chapters.length - 1);
        final chapter = chapters[_chapter];
        _initialBlock =
            _initialBlock.clamp(0, chapter.blocks.length - 1);

        // Pesquisa no livro inteiro: (capítulo, bloco, posição).
        final matches = <(int, int, int)>[];
        if (query.isNotEmpty) {
          for (var c = 0; c < chapters.length; c++) {
            final texts =
                chapters[c].blocks.map((b) => b.plainText).toList();
            for (final m in textMatches(texts, query)) {
              matches.add((c, m.$1, m.$2));
            }
          }
        }
        final current =
            matchIndex >= 0 && matchIndex < matches.length
                ? matches[matchIndex]
                : null;

        final theme = Theme.of(context).textTheme;
        Widget blockWidget(int i) {
          final block = chapter.blocks[i];
          final isCurrent =
              current != null && current.$1 == _chapter && current.$2 == i;
          return switch (block) {
            DocxImage(:final bytes) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Image.memory(
                  Uint8List.fromList(bytes),
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            DocxTable() => const SizedBox.shrink(),
            DocxParagraph(:final runs, :final heading, :final listItem) =>
              Padding(
                padding: EdgeInsets.only(
                  top: heading > 0 ? 16 : 4,
                  bottom: 4,
                  left: listItem ? 16 : 0,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (listItem) const Text('•  '),
                    Expanded(
                      child: highlightedLine(
                        runs.map((r) => r.text).join(),
                        query,
                        isCurrent ? current.$3 : null,
                        switch (heading) {
                          1 => theme.headlineSmall!,
                          2 => theme.titleLarge!,
                          3 => theme.titleMedium!,
                          _ => theme.bodyLarge!,
                        },
                      ),
                    ),
                  ],
                ),
              ),
          };
        }

        return Stack(
          children: [
            Column(
              children: [
                if (chapters.length > 1)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    child: Row(
                      children: [
                        for (var i = 0; i < chapters.length; i++)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(chapters[i].title),
                              selected: i == _chapter,
                              onSelected: (_) => setState(() {
                                _chapter = i;
                                _initialBlock = 0;
                                matchIndex = -1;
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  child: SelectionArea(
                    child: ScrollablePositionedList.builder(
                      key: ValueKey('$_chapter:$_initialBlock'),
                      itemScrollController: _scroll,
                      itemPositionsListener: _positions,
                      initialScrollIndex: _initialBlock,
                      padding: const EdgeInsets.all(16),
                      itemCount: chapter.blocks.length,
                      itemBuilder: (_, i) => blockWidget(i),
                    ),
                  ),
                ),
                if (chapters.length > 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                    // Wrap: Anterior/Próximo empilham em fonte
                    // grande em vez de estourar a largura.
                    child: SizedBox(
                      width: double.infinity,
                      child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton.icon(
                          onPressed: _chapter <= 0
                              ? null
                              : () => setState(() {
                                  _chapter--;
                                  _initialBlock = 0;
                                }),
                          icon: const Icon(Icons.chevron_left),
                          label: Text(tr('Anterior')),
                        ),
                        Text('${_chapter + 1}/${chapters.length}'),
                        TextButton.icon(
                          onPressed: _chapter >= chapters.length - 1
                              ? null
                              : () => setState(() {
                                  _chapter++;
                                  _initialBlock = 0;
                                }),
                          icon: const Icon(Icons.chevron_right),
                          label: Text(tr('Próximo')),
                        ),
                      ],
                      ),
                    ),
                  ),
              ],
            ),
            if (searching)
              FileSearchBar(
                matches: matches.length,
                current: matchIndex,
                onChanged: setQuery,
                onStep: (delta) {
                  final i = stepMatch(delta, matches.length);
                  if (i < 0) return;
                  final target = matches[i];
                  setState(() {
                    _chapter = target.$1;
                    _initialBlock = 0;
                  });
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (_scroll.isAttached) {
                      _scroll.scrollTo(
                        index: target.$2,
                        duration: const Duration(milliseconds: 250),
                        alignment: 0.2,
                      );
                    }
                  });
                },
                onClose: closeSearch,
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------
// PPTX (apresentação, slide por slide)
// ---------------------------------------------------------------------

class PptxSlide {
  const PptxSlide(this.blocks);
  final List<DocxBlock> blocks;
  String get plainText => blocks.map((b) => b.plainText).join('\n');
}

/// Lê um PPTX (zip de XML) sem pacote novo: slides na ordem da
/// apresentação, textos (título maior) e imagens de cada slide.
List<PptxSlide> parsePptx(Map<String, List<int>> files) {
  String? read(String path) {
    final bytes = files[path];
    return bytes == null
        ? null
        : utf8.decode(bytes, allowMalformed: true);
  }

  // Ordem dos slides pela apresentação; sem ela, ordem numérica.
  final slidePaths = <String>[];
  final presentation = read('ppt/presentation.xml') ?? '';
  final rels = read('ppt/_rels/presentation.xml.rels') ?? '';
  final targets = <String, String>{};
  for (final m in RegExp(r'<Relationship [^>]*/>').allMatches(rels)) {
    targets[_attr(m.group(0)!, 'Id')] = _attr(m.group(0)!, 'Target');
  }
  for (final m in RegExp(r'<p:sldId [^>]*/>').allMatches(presentation)) {
    final target = targets[_attr(m.group(0)!, 'r:id')];
    if (target != null) {
      slidePaths.add(target.startsWith('ppt/') ? target : 'ppt/$target');
    }
  }
  if (slidePaths.isEmpty) {
    slidePaths.addAll(
      files.keys
          .where((k) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(k))
          .toList()
        ..sort(),
    );
  }

  final slides = <PptxSlide>[];
  for (final path in slidePaths) {
    final xml = read(path);
    if (xml == null) continue;

    // Imagens deste slide.
    final relPath =
        '${path.replaceFirst('ppt/slides/', 'ppt/slides/_rels/')}.rels';
    final slideRels = read(relPath) ?? '';
    final imagePaths = <String, String>{};
    for (final m in RegExp(r'<Relationship [^>]*/>').allMatches(slideRels)) {
      final target = _attr(m.group(0)!, 'Target');
      if (target.contains('media/')) {
        imagePaths[_attr(m.group(0)!, 'Id')] =
            'ppt/${target.replaceAll('../', '')}';
      }
    }

    final blocks = <DocxBlock>[];
    final token = RegExp(
      r'<p:sp>(.*?)</p:sp>|<a:blip r:embed="([^"]*)"',
      dotAll: true,
    );
    for (final m in token.allMatches(xml)) {
      if (m.group(2) != null) {
        final imgPath = imagePaths[m.group(2)];
        final f = imgPath == null ? null : files[imgPath];
        if (f != null) {
          blocks.add(f.isEmpty ? _oversizedImageBlock() : DocxImage(f));
        }
        continue;
      }
      final shape = m.group(1)!;
      final isTitle = shape.contains('type="title"') ||
          shape.contains('type="ctrTitle"');
      for (final p in RegExp(r'<a:p>(.*?)</a:p>', dotAll: true)
          .allMatches(shape)) {
        final runs = <DocxRun>[];
        for (final r in RegExp(r'<a:r>(.*?)</a:r>', dotAll: true)
            .allMatches(p.group(1)!)) {
          final inner = r.group(1)!;
          final text = RegExp(r'<a:t>(.*?)</a:t>', dotAll: true)
              .allMatches(inner)
              .map((t) => _xmlDecode(t.group(1)!))
              .join();
          if (text.isEmpty) continue;
          runs.add(
            DocxRun(
              text,
              bold: inner.contains('b="1"'),
              italic: inner.contains('i="1"'),
            ),
          );
        }
        if (runs.isNotEmpty) {
          blocks.add(
            DocxParagraph(runs, heading: isTitle ? 1 : 0, listItem: !isTitle),
          );
        }
      }
    }
    slides.add(PptxSlide(blocks));
  }
  return slides;
}

class PptxFileViewer extends StatefulWidget {
  final File file;
  final VoidCallback onOpenExternal;
  const PptxFileViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
  });

  @override
  State<PptxFileViewer> createState() => _PptxFileViewerState();
}

class _PptxFileViewerState extends State<PptxFileViewer>
    with FileSearchState {
  late final Future<List<PptxSlide>> _future = _readContainerEntries(
    widget.file,
    _pptxEntry,
    oversizedImage: _pptxImage,
  ).then(
    (entries) => compute(_parsePptxInIsolate, (entries, AppStrings.currentCode)),
  );
  int _slide = 0;
  Offset? _swipeStart;
  DateTime? _swipeTime;

  @override
  void initState() {
    super.initState();
    initSearch();
  }

  @override
  void dispose() {
    disposeSearch();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<PptxSlide>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final slides = snapshot.data;
        if (snapshot.hasError || slides == null || slides.isEmpty) {
          return UnsupportedView(
            reason: _limitReason(snapshot.error),
            onOpenExternal: widget.onOpenExternal,
          );
        }
        final slide = slides[_slide.clamp(0, slides.length - 1)];

        final matches = <(int, int, int)>[];
        if (query.isNotEmpty) {
          for (var s = 0; s < slides.length; s++) {
            final texts =
                slides[s].blocks.map((b) => b.plainText).toList();
            for (final m in textMatches(texts, query)) {
              matches.add((s, m.$1, m.$2));
            }
          }
        }
        final current =
            matchIndex >= 0 && matchIndex < matches.length
                ? matches[matchIndex]
                : null;
        final theme = Theme.of(context).textTheme;
        final scheme = Theme.of(context).colorScheme;

        Widget blockWidget(int i) {
          final block = slide.blocks[i];
          final isCurrent =
              current != null && current.$1 == _slide && current.$2 == i;
          return switch (block) {
            DocxImage(:final bytes) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Image.memory(
                  Uint8List.fromList(bytes),
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            DocxTable() => const SizedBox.shrink(),
            DocxParagraph(:final runs, :final heading, :final listItem) =>
              Padding(
                padding: EdgeInsets.only(
                  top: heading > 0 ? 8 : 4,
                  bottom: 4,
                  left: listItem ? 16 : 0,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (listItem) const Text('•  '),
                    Expanded(
                      child: highlightedLine(
                        runs.map((r) => r.text).join(),
                        query,
                        isCurrent ? current.$3 : null,
                        heading > 0
                            ? theme.headlineSmall!
                            : theme.titleMedium!,
                      ),
                    ),
                  ],
                ),
              ),
          };
        }

        return Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: Listener(
                    onPointerDown: (e) {
                      _swipeStart = e.position;
                      _swipeTime = DateTime.now();
                    },
                    onPointerUp: (e) {
                      final start = _swipeStart;
                      final time = _swipeTime;
                      _swipeStart = null;
                      if (start == null || time == null) return;
                      final delta = e.position - start;
                      final dir = pdfReadingSwipeDirection(
                        delta,
                        DateTime.now().difference(time),
                      );
                      if (dir != 0) {
                        setState(() {
                          _slide = (_slide + dir)
                              .clamp(0, slides.length - 1);
                          matchIndex = -1;
                        });
                      }
                    },
                    child: Container(
                      margin: const EdgeInsets.all(16),
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLowest,
                        border: Border.all(color: scheme.outlineVariant),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SelectionArea(
                        child: ListView.builder(
                          key: ValueKey(_slide),
                          itemCount: slide.blocks.length,
                          itemBuilder: (_, i) => blockWidget(i),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  // Wrap: Anterior/Próximo empilham em fonte
                  // grande em vez de estourar a largura.
                  child: SizedBox(
                    width: double.infinity,
                    child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      TextButton.icon(
                        onPressed: _slide <= 0
                            ? null
                            : () => setState(() => _slide--),
                        icon: const Icon(Icons.chevron_left),
                        label: Text(tr('Anterior')),
                      ),
                      Text('${_slide + 1}/${slides.length}'),
                      TextButton.icon(
                        onPressed: _slide >= slides.length - 1
                            ? null
                            : () => setState(() => _slide++),
                        icon: const Icon(Icons.chevron_right),
                        label: Text(tr('Próximo')),
                      ),
                    ],
                    ),
                  ),
                ),
              ],
            ),
            if (searching)
              FileSearchBar(
                matches: matches.length,
                current: matchIndex,
                onChanged: setQuery,
                onStep: (delta) {
                  final i = stepMatch(delta, matches.length);
                  if (i >= 0) setState(() => _slide = matches[i].$1);
                },
                onClose: closeSearch,
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------
// HTML (página renderizada offline, com alternância para o código)
// ---------------------------------------------------------------------

String _htmlDecode(String s) {
  const named = <String, String>{
    'nbsp': ' ',
    'copy': '©',
    'reg': '®',
    'trade': '™',
    'hellip': '…',
    'mdash': '—',
    'ndash': '–',
    'laquo': '«',
    'raquo': '»',
    'middot': '·',
    'bull': '•',
    'aacute': 'á',
    'eacute': 'é',
    'iacute': 'í',
    'oacute': 'ó',
    'uacute': 'ú',
    'agrave': 'à',
    'acirc': 'â',
    'ecirc': 'ê',
    'ocirc': 'ô',
    'atilde': 'ã',
    'otilde': 'õ',
    'ccedil': 'ç',
    'Aacute': 'Á',
    'Eacute': 'É',
    'Iacute': 'Í',
    'Oacute': 'Ó',
    'Uacute': 'Ú',
    'Agrave': 'À',
    'Acirc': 'Â',
    'Ecirc': 'Ê',
    'Ocirc': 'Ô',
    'Atilde': 'Ã',
    'Otilde': 'Õ',
    'Ccedil': 'Ç',
  };
  var out = s.replaceAllMapped(RegExp(r'&([A-Za-z]+);'), (m) {
    return named[m.group(1)] ?? m.group(0)!;
  });
  out = out.replaceAllMapped(RegExp(r'&#x([0-9A-Fa-f]+);'), (m) {
    final code = int.tryParse(m.group(1)!, radix: 16);
    return code == null || code > 0x10FFFF
        ? m.group(0)!
        : String.fromCharCode(code);
  });
  return _xmlDecode(out);
}

String _htmlAttr(String tag, String name) {
  final m = RegExp(
    '(?:^|\\s)$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
    caseSensitive: false,
  ).firstMatch(tag);
  if (m == null) return '';
  return _htmlDecode(m.group(1) ?? m.group(2) ?? m.group(3) ?? '');
}

class _HtmlListState {
  _HtmlListState(this.ordered);
  final bool ordered;
  int counter = 0;
}

/// Lê HTML sem pacote novo e sem rede: títulos, parágrafos,
/// negrito/itálico/código/links, listas, citações, tabelas,
/// texto pré-formatado e imagens locais ou embutidas (data URI).
/// Script, estilo e recursos remotos nunca são executados/baixados.
List<DocxBlock> parseHtml(
  String html, {
  List<int>? Function(String src)? resolveImage,
}) {
  final titleMatch = RegExp(
    r'<title[^>]*>(.*?)</title>',
    dotAll: true,
    caseSensitive: false,
  ).firstMatch(html);
  final title = titleMatch == null
      ? ''
      : _htmlDecode(
          titleMatch.group(1)!.replaceAll(RegExp(r'<[^>]+>'), ''),
        ).replaceAll(RegExp(r'\s+'), ' ').trim();

  final body = html
      .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '')
      .replaceAll(
        RegExp(r'<script\b[^>]*>.*?</script>', dotAll: true, caseSensitive: false),
        '',
      )
      .replaceAll(
        RegExp(r'<style\b[^>]*>.*?</style>', dotAll: true, caseSensitive: false),
        '',
      )
      .replaceAll(
        RegExp(r'<head\b[^>]*>.*?</head>', dotAll: true, caseSensitive: false),
        '',
      )
      .replaceAll(
        RegExp(r'<(iframe|object|embed|form|button|input|select|textarea)\b[^>]*>.*?</\1>',
            dotAll: true, caseSensitive: false),
        '',
      );

  final blocks = <DocxBlock>[];
  var runs = <DocxRun>[];
  var heading = 0;
  var listItem = false;
  var quoteDepth = 0;
  var preDepth = 0;
  var boldDepth = 0;
  var italicDepth = 0;
  var codeDepth = 0;
  final lists = <_HtmlListState>[];
  final links = <(String, int)>[];

  var tableDepth = 0;
  var tableRows = <List<String>>[];
  List<String>? tableRow;
  StringBuffer? tableCell;

  String plainRuns() => runs.map((r) => r.text).join();

  void flush() {
    if (tableDepth > 0) return;
    final plain = plainRuns();
    if (plain.trim().isEmpty) {
      runs = <DocxRun>[];
      heading = 0;
      listItem = false;
      return;
    }
    var out = runs;
    if (quoteDepth > 0 && heading == 0 && !listItem) {
      out = [const DocxRun('│ ', italic: true), ...out];
    }
    blocks.add(
      DocxParagraph(out, heading: heading, listItem: listItem),
    );
    runs = <DocxRun>[];
    heading = 0;
    listItem = false;
  }

  void addText(String raw) {
    var text = _htmlDecode(raw);
    if (tableCell != null) {
      tableCell.write(text.replaceAll(RegExp(r'\s+'), ' '));
      return;
    }
    if (preDepth == 0) {
      text = text.replaceAll(RegExp(r'\s+'), ' ');
      if (runs.isEmpty) text = text.trimLeft();
      if (text.isEmpty) return;
    }
    runs.add(
      DocxRun(
        text,
        bold: boldDepth > 0,
        italic: italicDepth > 0 || quoteDepth > 0,
        code: codeDepth > 0 || preDepth > 0,
        link: links.isNotEmpty,
        href: links.isEmpty ? null : links.last.$1,
      ),
    );
  }

  void addImage(String tag) {
    final src = _htmlAttr(tag, 'src').trim();
    final alt = _htmlAttr(tag, 'alt').trim();
    if (tableCell != null) {
      if (alt.isNotEmpty) tableCell.write(' [$alt] ');
      return;
    }
    flush();
    List<int>? bytes;
    if (src.toLowerCase().startsWith('data:image/')) {
      final comma = src.indexOf(',');
      if (comma > 0 && src.substring(0, comma).contains(';base64')) {
        try {
          final decoded = base64Decode(src.substring(comma + 1));
          if (decoded.length <= 10 * 1024 * 1024) bytes = decoded;
        } catch (_) {
          bytes = null;
        }
      }
    } else if (src.isNotEmpty &&
        !src.toLowerCase().startsWith('http://') &&
        !src.toLowerCase().startsWith('https://') &&
        !src.toLowerCase().startsWith('//')) {
      bytes = resolveImage?.call(src);
    }
    if (bytes != null && bytes.isNotEmpty) {
      blocks.add(DocxImage(bytes));
    } else {
      blocks.add(
        DocxParagraph([
          DocxRun('[${alt.isEmpty ? tr('Imagem') : alt}]', italic: true),
        ]),
      );
    }
  }

  final token = RegExp(r'<[^>]+>|[^<]+', dotAll: true);
  for (final m in token.allMatches(body)) {
    final part = m.group(0)!;
    if (!part.startsWith('<')) {
      addText(part);
      continue;
    }
    final tagMatch = RegExp(r'^<\s*(/?)\s*([A-Za-z][A-Za-z0-9-]*)')
        .firstMatch(part);
    if (tagMatch == null) continue;
    final closing = tagMatch.group(1) == '/';
    final tag = tagMatch.group(2)!.toLowerCase();

    if (tag == 'table') {
      if (!closing) {
        if (tableDepth == 0) {
          flush();
          tableRows = <List<String>>[];
          tableRow = null;
          tableCell = null;
        }
        tableDepth++;
      } else if (tableDepth > 0) {
        tableDepth--;
        if (tableDepth == 0) {
          if (tableCell != null && tableRow != null) {
            tableRow.add(tableCell.toString().trim());
          }
          if (tableRow != null && tableRow.isNotEmpty) {
            tableRows.add(tableRow);
          }
          tableCell = null;
          tableRow = null;
          if (tableRows.isNotEmpty) blocks.add(DocxTable(tableRows));
          tableRows = <List<String>>[];
        }
      }
      continue;
    }
    if (tableDepth > 0) {
      if (tag == 'tr') {
        if (!closing) {
          tableRow = <String>[];
        } else if (tableRow != null) {
          if (tableCell != null) {
            tableRow.add(tableCell.toString().trim());
            tableCell = null;
          }
          if (tableRow.isNotEmpty) tableRows.add(tableRow);
          tableRow = null;
        }
      } else if (tag == 'td' || tag == 'th') {
        if (!closing) {
          tableRow ??= <String>[];
          tableCell = StringBuffer();
        } else if (tableCell != null && tableRow != null) {
          tableRow.add(tableCell.toString().trim());
          tableCell = null;
        }
      } else if (tag == 'br' && !closing) {
        tableCell?.write('\n');
      } else if (tag == 'img' && !closing) {
        addImage(part);
      }
      continue;
    }

    switch (tag) {
      case 'br':
        if (!closing) runs.add(const DocxRun('\n'));
      case 'hr':
        if (!closing) {
          flush();
          blocks.add(DocxParagraph([const DocxRun('────────')]));
        }
      case 'img':
        if (!closing) addImage(part);
      case 'b':
      case 'strong':
        boldDepth = closing
            ? math.max(0, boldDepth - 1)
            : boldDepth + 1;
      case 'i':
      case 'em':
        italicDepth = closing
            ? math.max(0, italicDepth - 1)
            : italicDepth + 1;
      case 'code':
      case 'kbd':
      case 'samp':
        codeDepth = closing
            ? math.max(0, codeDepth - 1)
            : codeDepth + 1;
      case 'a':
        if (!closing) {
          links.add((_htmlAttr(part, 'href').trim(), plainRuns().length));
        } else if (links.isNotEmpty) {
          final (href, start) = links.removeLast();
          final plain = plainRuns();
          final text = start <= plain.length ? plain.substring(start) : '';
          if ((href.startsWith('http://') || href.startsWith('https://')) &&
              text.trim() != href) {
            runs.add(DocxRun(' ($href)', italic: true, link: true, href: href));
          }
        }
      case 'ul':
      case 'ol':
        flush();
        if (!closing) {
          lists.add(_HtmlListState(tag == 'ol'));
        } else if (lists.isNotEmpty) {
          lists.removeLast();
        }
      case 'li':
        flush();
        if (!closing) {
          final state = lists.isEmpty ? null : lists.last;
          if (state != null && state.ordered) {
            state.counter++;
            listItem = false;
            runs.add(DocxRun('${state.counter}. '));
          } else {
            listItem = true;
          }
        }
      case 'blockquote':
        flush();
        quoteDepth = closing
            ? math.max(0, quoteDepth - 1)
            : quoteDepth + 1;
      case 'pre':
        flush();
        preDepth = closing ? math.max(0, preDepth - 1) : preDepth + 1;
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        flush();
        if (!closing) heading = math.min(int.parse(tag[1]), 3);
      case 'p':
      case 'div':
      case 'section':
      case 'article':
      case 'main':
      case 'header':
      case 'footer':
      case 'nav':
      case 'aside':
      case 'figure':
      case 'figcaption':
      case 'details':
      case 'summary':
        flush();
      default:
        break;
    }
  }
  flush();

  final hasHeading1 = blocks.any(
    (b) => b is DocxParagraph && b.heading == 1,
  );
  if (title.isNotEmpty && !hasHeading1) {
    blocks.insert(
      0,
      DocxParagraph([DocxRun(title)], heading: 1),
    );
  }
  return blocks;
}

class HtmlFileViewer extends StatefulWidget {
  final File file;
  final VoidCallback onOpenExternal;
  const HtmlFileViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
  });

  @override
  State<HtmlFileViewer> createState() => _HtmlFileViewerState();
}

class _HtmlFileViewerState extends State<HtmlFileViewer>
    with FileSearchState {
  bool _raw = false;
  final _renderScroll = ItemScrollController();
  final _rawScroll = ItemScrollController();
  String? _cachedText;
  List<DocxBlock> _cachedBlocks = const [];
  int _resolvedImageBytes = 0;

  @override
  void initState() {
    super.initState();
    initSearch();
  }

  @override
  void dispose() {
    disposeSearch();
    super.dispose();
  }

  List<int>? _resolveLocalImage(String src) {
    try {
      final clean = Uri.decodeComponent(src.split('#').first.split('?').first);
      if (clean.startsWith('/') || clean.contains(':')) return null;
      final parts = <String>[];
      for (final part in clean.replaceAll('\\', '/').split('/')) {
        if (part == '..') {
          if (parts.isEmpty) return null;
          parts.removeLast();
        } else if (part.isNotEmpty && part != '.') {
          parts.add(part);
        }
      }
      if (parts.isEmpty) return null;
      final file = File(
        '${widget.file.parent.path}/${parts.join('/')}',
      );
      if (!file.existsSync()) return null;
      final length = file.lengthSync();
      // Imagem local grande demais (ou muitas somando demais) não
      // entra na memória: o HTML mostra o texto alternativo dela.
      if (length <= 0 || length > 10 * 1024 * 1024) return null;
      if (_resolvedImageBytes + length > maxContainerImageBytes) {
        return null;
      }
      _resolvedImageBytes += length;
      return file.readAsBytesSync();
    } catch (_) {
      return null;
    }
  }

  List<DocxBlock> _blocksFor(String text) {
    if (_cachedText != text) {
      _cachedText = text;
      _resolvedImageBytes = 0;
      _cachedBlocks = parseHtml(text, resolveImage: _resolveLocalImage);
    }
    return _cachedBlocks;
  }

  Widget _richText(
    BuildContext context,
    List<DocxRun> runs,
    TextStyle base, {
    required bool isCurrentBlock,
    required int currentStart,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final segments = <LinkTextSegment>[];
    var offset = 0;
    for (final run in runs) {
      var style = base.copyWith(
        fontWeight: run.bold ? FontWeight.w700 : base.fontWeight,
        fontStyle: run.italic ? FontStyle.italic : base.fontStyle,
        fontFamily: run.code ? 'monospace' : base.fontFamily,
        color: run.link ? scheme.primary : base.color,
        decoration: run.link ? TextDecoration.underline : base.decoration,
      );
      if (run.code && !run.text.contains('\n')) {
        style = style.copyWith(backgroundColor: scheme.surfaceContainerHighest);
      }
      segments.addAll(
        _richSegments(
          run: run,
          style: style,
          scheme: scheme,
          query: query,
          offset: offset,
          isCurrentBlock: isCurrentBlock,
          currentStart: currentStart,
        ),
      );
      offset += run.text.length;
    }
    return LinkifiedRichText(segments: segments);
  }

  @override
  Widget build(BuildContext context) {
    return _TextLoader(
      file: widget.file,
      onOpenExternal: widget.onOpenExternal,
      builder: (context, data) {
        final blocks = _blocksFor(data.text);
        if (!_raw && blocks.isEmpty) {
          return UnsupportedView(onOpenExternal: widget.onOpenExternal);
        }
        final matches = _raw
            ? textMatches(data.lines, query)
            : textMatches(
                blocks.map((b) => b.plainText).toList(),
                query,
              );
        final theme = Theme.of(context).textTheme;
        final scheme = Theme.of(context).colorScheme;

        Widget blockWidget(int i) {
          final block = blocks[i];
          final isCurrent = matchIndex >= 0 &&
              matchIndex < matches.length &&
              matches[matchIndex].$1 == i;
          final currentStart = isCurrent ? matches[matchIndex].$2 : -1;
          return switch (block) {
            DocxImage(:final bytes) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Image.memory(
                  Uint8List.fromList(bytes),
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            DocxTable(:final rows) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Table(
                    border: TableBorder.all(color: scheme.outlineVariant),
                    defaultColumnWidth: const IntrinsicColumnWidth(),
                    children: [
                      for (final row in rows)
                        TableRow(
                          children: [
                            for (final cell in row)
                              Padding(
                                padding: const EdgeInsets.all(6),
                                child: highlightedLine(
                                  cell,
                                  query,
                                  null,
                                  theme.bodyMedium!,
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            DocxParagraph(:final runs, :final heading, :final listItem) =>
              Padding(
                padding: EdgeInsets.only(
                  top: heading > 0 ? 16 : 4,
                  bottom: 4,
                  left: listItem ? 16 : 0,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (listItem) const Text('•  '),
                    Expanded(
                      child: _richText(
                        context,
                        runs,
                        runs.isNotEmpty && runs.every((r) => r.code)
                            ? _monoStyle.copyWith(color: scheme.onSurface)
                            : switch (heading) {
                                1 => theme.headlineSmall!,
                                2 => theme.titleLarge!,
                                3 => theme.titleMedium!,
                                _ => theme.bodyLarge!,
                              },
                        isCurrentBlock: isCurrent,
                        currentStart: currentStart,
                      ),
                    ),
                  ],
                ),
              ),
          };
        }

        return Stack(
          children: [
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: false,
                        icon: const Icon(Icons.visibility_outlined),
                        label: Text(tr('Renderizado')),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: const Icon(Icons.code_outlined),
                        label: Text(tr('Texto')),
                      ),
                    ],
                    selected: {_raw},
                    onSelectionChanged: (s) {
                      if (searching) closeSearch();
                      setState(() => _raw = s.first);
                    },
                  ),
                ),
                if (data.truncated)
                  _Banner(
                    tr('Arquivo grande: mostrando apenas o primeiro 1 MB.'),
                  ),
                Expanded(
                  child: _raw
                      ? _PlainLines(
                          data: data,
                          lineNumbers: true,
                          query: query,
                          currentMatch:
                              matchIndex >= 0 && matchIndex < matches.length
                                  ? matches[matchIndex]
                                  : null,
                          scrollController: _rawScroll,
                        )
                      : SelectionArea(
                          child: ScrollablePositionedList.builder(
                            itemScrollController: _renderScroll,
                            padding: const EdgeInsets.all(16),
                            itemCount: blocks.length,
                            itemBuilder: (_, i) => blockWidget(i),
                          ),
                        ),
                ),
              ],
            ),
            if (searching)
              FileSearchBar(
                matches: matches.length,
                current: matchIndex,
                onChanged: setQuery,
                onStep: (delta) {
                  final i = stepMatch(delta, matches.length);
                  if (i < 0) return;
                  final scroll = _raw ? _rawScroll : _renderScroll;
                  if (scroll.isAttached) {
                    scroll.scrollTo(
                      index: matches[i].$1,
                      duration: const Duration(milliseconds: 250),
                      alignment: 0.2,
                    );
                  }
                },
                onClose: closeSearch,
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------
// ZIP (explorador de pastas e arquivos, com pré-visualização interna)
// ---------------------------------------------------------------------

class ZipEntryInfo {
  const ZipEntryInfo({
    required this.path,
    required this.lowerPath,
    required this.name,
    required this.size,
    required this.isDirectory,
    this.index = -1,
  });

  final String path;

  /// [path] em minúsculas, pré-computado: ordenar e pesquisar num
  /// ZIP com dezenas de milhares de entradas não pode baixar a
  /// caixa de cada caminho a cada comparação/tecla.
  final String lowerPath;
  final String name;
  final int size;
  final bool isDirectory;

  /// Posição da entrada no diretório central do ZIP (para extrair
  /// em fluxo na pré-visualização); -1 para pasta implícita.
  final int index;
}

/// Lista as entradas de um ZIP lendo só o diretório central
/// (metadados), sem carregar o arquivo nem extrair nada: um ZIP de
/// vários GB lista e pesquisa na hora. Sem teto de quantidade de
/// entradas — a lista é de metadados e a tela renderiza só o que
/// está visível. Caminhos são normalizados (`\` vira `/`, `..`
/// nunca escapa da raiz) para a navegação por pastas e para a
/// pré-visualização.
Future<List<ZipEntryInfo>> readZipEntries(File file) async {
  final reader = await zipstream.StreamingZipReader.open(file);
  // Normalizar/ordenar dezenas de milhares de nomes fora da thread
  // principal: a tela não congela abrindo um ZIP com muita entrada.
  return compute(zipEntriesFromCentral, reader.entries);
}

/// Normaliza as entradas do diretório central para a navegação.
List<ZipEntryInfo> zipEntriesFromCentral(
  List<zipstream.ZipEntryInfo> central,
) {
  final entries = <ZipEntryInfo>[];
  for (final file in central) {
    // Mesma normalização do recorte de "Extrair na nota": a pasta
    // que a tela mostra é a pasta que a extração recorta.
    final parts = zipViewerSegments(file.name);
    if (parts.isEmpty) continue;
    final isDirectory = !file.isFile;
    final path = isDirectory ? '${parts.join('/')}/' : parts.join('/');
    entries.add(
      ZipEntryInfo(
        path: path,
        lowerPath: path.toLowerCase(),
        name: parts.last,
        size: isDirectory ? 0 : file.size,
        isDirectory: isDirectory,
        index: file.index,
      ),
    );
  }
  entries.sort((a, b) => a.lowerPath.compareTo(b.lowerPath));
  return entries;
}

String _zipExtension(String path) {
  final name = path.split('/').last;
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(dot + 1).toLowerCase() : '';
}

IconData _zipEntryIcon(ZipEntryInfo entry) {
  if (entry.isDirectory) return Icons.folder_outlined;
  return switch (_zipExtension(entry.path)) {
    'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'bmp' || 'svg' =>
      Icons.image_outlined,
    'mp4' || 'm4v' || 'mkv' || 'webm' || 'mov' || 'avi' =>
      Icons.videocam_outlined,
    'mp3' || 'm4a' || 'aac' || 'wav' || 'ogg' || 'opus' || 'flac' =>
      Icons.audiotrack_outlined,
    'pdf' => Icons.picture_as_pdf_outlined,
    'zip' => Icons.folder_zip_outlined,
    'html' || 'htm' => Icons.language_outlined,
    'xlsx' || 'xlsm' || 'csv' || 'tsv' => Icons.table_chart_outlined,
    'pptx' || 'ppt' || 'odp' => Icons.slideshow_outlined,
    'epub' => Icons.menu_book_outlined,
    _ => Icons.insert_drive_file_outlined,
  };
}

const _zipCodeLanguages = <String, String>{
  'c': 'c',
  'h': 'cpp',
  'cpp': 'cpp',
  'cc': 'cpp',
  'hpp': 'cpp',
  'cs': 'cs',
  'java': 'java',
  'kt': 'kotlin',
  'kts': 'kotlin',
  'py': 'python',
  'dart': 'dart',
  'js': 'javascript',
  'jsx': 'javascript',
  'ts': 'typescript',
  'tsx': 'typescript',
  'go': 'go',
  'rs': 'rust',
  'rb': 'ruby',
  'php': 'php',
  'swift': 'swift',
  'sh': 'bash',
  'bat': 'dos',
  'sql': 'sql',
  'r': 'r',
  'lua': 'lua',
  'pl': 'perl',
  'css': 'css',
  'xml': 'xml',
  'json': 'json',
  'yaml': 'yaml',
  'yml': 'yaml',
  'toml': 'ini',
  'ini': 'ini',
  'gradle': 'gradle',
  'm': 'objectivec',
  'scala': 'scala',
  'hs': 'haskell',
};

bool _zipPreviewSearchable(String ext) => const {
      'pdf',
      'txt',
      'log',
      'tex',
      'md',
      'markdown',
      'csv',
      'tsv',
      'xlsx',
      'xlsm',
      'docx',
      'epub',
      'pptx',
      'zip',
      'html',
      'htm',
    }.contains(ext) ||
    _zipCodeLanguages.containsKey(ext);

Widget? _zipPreviewWidget(
  File file,
  String ext,
  VoidCallback onUnsupported,
) {
  if (const {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'wbmp'}
      .contains(ext)) {
    return ImageViewer(file: file, onOpenExternal: onUnsupported);
  }
  if (ext == 'svg') {
    return SvgViewer(file: file, onOpenExternal: onUnsupported);
  }
  if (const {'mp4', 'm4v', 'mkv', 'webm', '3gp', 'mov', 'avi'}
      .contains(ext)) {
    return MediaViewer(
      file: file,
      isAudio: false,
      onOpenExternal: onUnsupported,
    );
  }
  if (const {
    'mp3',
    'm4a',
    'aac',
    'wav',
    'ogg',
    'oga',
    'opus',
    'flac',
    'amr',
    'mid',
  }.contains(ext)) {
    return MediaViewer(
      file: file,
      isAudio: true,
      onOpenExternal: onUnsupported,
    );
  }
  if (ext == 'pdf') return PdfFileViewer(file: file);
  if (ext == 'md' || ext == 'markdown') {
    return MarkdownFileViewer(file: file, onOpenExternal: onUnsupported);
  }
  if (ext == 'csv' || ext == 'tsv') {
    return CsvFileViewer(
      file: file,
      isTsv: ext == 'tsv',
      onOpenExternal: onUnsupported,
    );
  }
  if (ext == 'xlsx' || ext == 'xlsm') {
    return XlsxFileViewer(file: file, onOpenExternal: onUnsupported);
  }
  if (ext == 'docx') {
    return DocxFileViewer(file: file, onOpenExternal: onUnsupported);
  }
  if (ext == 'epub') {
    return EpubFileViewer(file: file, onOpenExternal: onUnsupported);
  }
  if (ext == 'pptx') {
    return PptxFileViewer(file: file, onOpenExternal: onUnsupported);
  }
  if (ext == 'zip') {
    return ZipFileViewer(file: file, onOpenExternal: onUnsupported);
  }
  if (ext == 'html' || ext == 'htm') {
    return HtmlFileViewer(file: file, onOpenExternal: onUnsupported);
  }
  if (const {'txt', 'log', 'tex', 'rtf'}.contains(ext)) {
    return TextFileViewer(file: file, onOpenExternal: onUnsupported);
  }
  final language = _zipCodeLanguages[ext];
  if (language != null) {
    return TextFileViewer(
      file: file,
      lineNumbers: true,
      language: language,
      onOpenExternal: onUnsupported,
    );
  }
  return null;
}

class _ZipVisibleItem {
  _ZipVisibleItem({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.size = 0,
    this.count = 0,
    this.entry,
  });

  final String name;
  final String path;
  final bool isDirectory;
  int size;
  int count;
  final ZipEntryInfo? entry;
}

class ZipFileViewer extends StatefulWidget {
  final File file;
  final VoidCallback onOpenExternal;

  /// Pasta navegada agora (`''` = raiz), para o menu ⋮ da tela
  /// saber o escopo de "Extrair na nota". Só o explorador de nível
  /// superior passa isto: a pré-visualização de um ZIP dentro de
  /// outro não muda o escopo do ZIP de fora.
  final ValueChanged<String>? onFolderChanged;
  const ZipFileViewer({
    super.key,
    required this.file,
    required this.onOpenExternal,
    this.onFolderChanged,
  });

  @override
  State<ZipFileViewer> createState() => _ZipFileViewerState();
}

class _ZipFileViewerState extends State<ZipFileViewer>
    with FileSearchState {
  late final Future<List<ZipEntryInfo>> _future = readZipEntries(
    widget.file,
  );
  final _scroll = ItemScrollController();
  String _folder = '';
  bool _previewOpen = false;

  // Cache da lista visível: sem ele, cada rebuild (digitar na
  // pesquisa, rolar) refazia a varredura de todas as entradas.
  List<ZipEntryInfo>? _visibleFor;
  String _visibleFolder = '';
  String _visibleQuery = '';
  List<_ZipVisibleItem> _visibleCache = const [];

  @override
  void initState() {
    super.initState();
    initSearch();
    widget.onFolderChanged?.call(_folder);
  }

  @override
  void dispose() {
    disposeSearch();
    super.dispose();
  }

  void _setFolder(String folder) {
    setState(() {
      _folder = folder;
      matchIndex = -1;
    });
    widget.onFolderChanged?.call(folder);
  }

  @override
  void onSearchOpened() {
    // A pesquisa aberta na pré-visualização de um item não pode
    // abrir também a barra do ZIP que ficou embaixo na pilha.
    if (_previewOpen) {
      searching = false;
      query = '';
      matchIndex = -1;
    }
  }

  List<_ZipVisibleItem> _visible(List<ZipEntryInfo> entries) {
    if (identical(_visibleFor, entries) &&
        _visibleFolder == _folder &&
        _visibleQuery == query) {
      return _visibleCache;
    }
    final visible = _computeVisible(entries);
    _visibleFor = entries;
    _visibleFolder = _folder;
    _visibleQuery = query;
    _visibleCache = visible;
    return visible;
  }

  /// Quantidade e tamanho dos arquivos sob a pasta [path]. As
  /// entradas estão ordenadas por caminho, então os filhos formam
  /// um trecho contíguo: busca binária pelo começo, sem varrer o
  /// ZIP inteiro para cada pasta do resultado da pesquisa (era
  /// quadrático num ZIP com muitas entradas).
  (int, int) _folderStats(List<ZipEntryInfo> entries, String path) {
    var lo = 0;
    var hi = entries.length;
    final prefix = path.toLowerCase();
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (entries[mid].lowerPath.compareTo(prefix) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    var count = 0;
    var size = 0;
    for (var i = lo; i < entries.length; i++) {
      final child = entries[i];
      if (!child.lowerPath.startsWith(prefix)) break;
      if (!child.isDirectory) {
        count++;
        size += child.size;
      }
    }
    return (count, size);
  }

  List<_ZipVisibleItem> _computeVisible(List<ZipEntryInfo> entries) {
    if (query.isNotEmpty) {
      final q = query.toLowerCase();
      return entries
          .where((e) => e.lowerPath.contains(q))
          .map((e) {
            var count = 0;
            var size = e.size;
            if (e.isDirectory) {
              (count, size) = _folderStats(entries, e.path);
            }
            return _ZipVisibleItem(
              name: e.name,
              path: e.path,
              isDirectory: e.isDirectory,
              size: size,
              count: count,
              entry: e,
            );
          })
          .toList();
    }

    final folders = <String, _ZipVisibleItem>{};
    final files = <_ZipVisibleItem>[];
    for (final entry in entries) {
      if (!entry.path.startsWith(_folder)) continue;
      final rest = entry.path.substring(_folder.length);
      if (rest.isEmpty) continue;
      final slash = rest.indexOf('/');
      if (slash >= 0) {
        final name = rest.substring(0, slash);
        final path = '$_folder$name/';
        final folder = folders.putIfAbsent(
          path,
          () => _ZipVisibleItem(
            name: name,
            path: path,
            isDirectory: true,
          ),
        );
        if (!entry.isDirectory) {
          folder.count++;
          folder.size += entry.size;
        }
      } else if (entry.isDirectory) {
        folders.putIfAbsent(
          entry.path,
          () => _ZipVisibleItem(
            name: entry.name,
            path: entry.path,
            isDirectory: true,
          ),
        );
      } else {
        files.add(
          _ZipVisibleItem(
            name: entry.name,
            path: entry.path,
            isDirectory: false,
            size: entry.size,
            entry: entry,
          ),
        );
      }
    }
    final out = [...folders.values, ...files];
    out.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }

  void _notice(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _preview(ZipEntryInfo entry) async {
    final ext = _zipExtension(entry.path);
    if (_zipPreviewWidget(File(entry.name), ext, () {}) == null) {
      _notice(tr('Não há visualização interna para este formato.'));
      return;
    }
    if (entry.index < 0) {
      _notice(tr('Não foi possível abrir este item do ZIP.'));
      return;
    }

    if (searching) closeSearch();
    final navigator = Navigator.of(context);
    Directory? tempDir;
    _previewOpen = true;
    try {
      // A prévia materializa o item num temporário, de qualquer
      // tamanho: extração em fluxo (memória constante), progresso
      // por bytes na pílula e recusa clara antes se não couber no
      // espaço livre. Item interno que é outro ZIP gigante abre no
      // mesmo explorador, que lê só o diretório central dele.
      final free = await MediaStorage().availableBytes();
      if (free != null && free < entry.size) {
        _notice(
          '${tr('Espaço insuficiente para abrir este item do ZIP: ele tem')} '
          '${formatBytes(entry.size)} ${tr('e há')} '
          '${formatBytes(free)} ${tr('livres.')}',
        );
        return;
      }
      final reader = await zipstream.StreamingZipReader.open(widget.file);
      if (entry.index >= reader.entries.length) {
        _notice(tr('Não foi possível abrir este item do ZIP.'));
        return;
      }
      final central = reader.entries[entry.index];
      tempDir = await Directory.systemTemp.createTemp('envelo_zip_');
      final safeName = entry.name.replaceAll(
        RegExp(r'[\\/:*?"<>|\x00-\x1f]'),
        '_',
      );
      final tempFile = File(
        '${tempDir.path}/${safeName.isEmpty ? 'arquivo' : safeName}',
      );
      await BackgroundLoading.run(
        tr('Abrindo arquivo...'),
        (task) => reader.extractTo(
          central,
          tempFile,
          maxOutputBytes: free ?? central.size,
          onBytes: (written) => task.update(
            fraction: central.size == 0 ? 1 : written / central.size,
            progressText:
                '${formatBytes(written)} ${tr('de')} '
                '${formatBytes(central.size)}',
          ),
        ),
        showImmediately: entry.size > 8 * 1024 * 1024,
      );
      if (!mounted) return;

      void unsupported() {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                tr('Não há visualização interna para este formato.'),
              ),
            ),
          );
      }

      await navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(
              title: Text(entry.name, overflow: TextOverflow.ellipsis),
              actions: [
                if (_zipPreviewSearchable(ext))
                  IconButton(
                    icon: const Icon(Icons.search),
                    tooltip: tr('Pesquisar'),
                    onPressed: () => fileSearchSignal.value++,
                  ),
              ],
            ),
            body: _zipPreviewWidget(tempFile, ext, unsupported) ??
                UnsupportedView(onOpenExternal: unsupported),
          ),
        ),
      );
    } on FormatException catch (e) {
      // Senha, método não suportado, corrupção: o leitor nomeia o
      // problema; mostrar em vez de um erro genérico.
      _notice(e.message);
    } on FileSystemException {
      _notice(
        tr(
          'Não foi possível abrir este item do ZIP. Verifique o espaço livre do aparelho.',
        ),
      );
    } catch (_) {
      _notice(tr('Não foi possível abrir este item do ZIP.'));
    } finally {
      _previewOpen = false;
      if (tempDir != null) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {
          // Temporário: o sistema limpa depois se algo segurar o arquivo.
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<ZipEntryInfo>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final entries = snapshot.data;
        if (snapshot.hasError || entries == null) {
          return UnsupportedView(
            reason: snapshot.error is FormatException
                ? (snapshot.error! as FormatException).message
                : null,
            onOpenExternal: widget.onOpenExternal,
          );
        }
        final visible = _visible(entries);
        final fileCount = entries.where((e) => !e.isDirectory).length;
        final totalSize = entries
            .where((e) => !e.isDirectory)
            .fold<int>(0, (sum, e) => sum + e.size);
        final scheme = Theme.of(context).colorScheme;

        return Stack(
          children: [
            Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_upward),
                        tooltip: tr('Voltar'),
                        onPressed: _folder.isEmpty
                            ? null
                            : () {
                                final trimmed = _folder.substring(
                                  0,
                                  _folder.length - 1,
                                );
                                final slash = trimmed.lastIndexOf('/');
                                _setFolder(
                                  slash < 0
                                      ? ''
                                      : trimmed.substring(0, slash + 1),
                                );
                              },
                      ),
                      const Icon(Icons.folder_zip_outlined),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: Text(
                          '/$_folder',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          '$fileCount ${tr('itens')} · ${formatBytes(totalSize)}',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                          textAlign: TextAlign.end,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: visible.isEmpty
                      ? Center(
                          child: Text(
                            query.isEmpty ? tr('Pasta vazia') : '',
                          ),
                        )
                      : ScrollablePositionedList.builder(
                          itemScrollController: _scroll,
                          itemCount: visible.length,
                          itemBuilder: (context, i) {
                            final item = visible[i];
                            final currentStart = matchIndex == i &&
                                    query.isNotEmpty
                                ? item.name
                                    .toLowerCase()
                                    .indexOf(query.toLowerCase())
                                : null;
                            final subtitle = item.isDirectory
                                ? '${item.count} ${tr('itens')} · ${formatBytes(item.size)}'
                                : query.isEmpty
                                    ? formatBytes(item.size)
                                    : '${item.path} · ${formatBytes(item.size)}';
                            return ListTile(
                              leading: Icon(
                                item.entry == null
                                    ? Icons.folder_outlined
                                    : _zipEntryIcon(item.entry!),
                                color: item.isDirectory
                                    ? scheme.primary
                                    : scheme.onSurfaceVariant,
                              ),
                              title: highlightedLine(
                                item.name,
                                query,
                                currentStart != null && currentStart >= 0
                                    ? currentStart
                                    : null,
                                Theme.of(context).textTheme.bodyLarge!,
                                linkify: false,
                              ),
                              subtitle: Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: item.isDirectory
                                  ? const Icon(Icons.chevron_right)
                                  : null,
                              onTap: () {
                                if (item.isDirectory) {
                                  if (searching) closeSearch();
                                  _setFolder(item.path);
                                } else if (item.entry != null) {
                                  _preview(item.entry!);
                                }
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
            if (searching)
              FileSearchBar(
                matches: visible.length,
                current: matchIndex,
                onChanged: setQuery,
                onStep: (delta) {
                  final i = stepMatch(delta, visible.length);
                  if (i >= 0 && _scroll.isAttached) {
                    _scroll.scrollTo(
                      index: i,
                      duration: const Duration(milliseconds: 250),
                      alignment: 0.2,
                    );
                  }
                },
                onClose: closeSearch,
              ),
          ],
        );
      },
    );
  }
}
