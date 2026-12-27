import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/translations.dart';
import '../media/media_edit_logic.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../repositories/conversation_repository.dart';
import '../storage/media_storage.dart';
import '../widgets/background_loading.dart';
import '../widgets/color_wheel.dart';
import '../widgets/landscape_form_dialog.dart';
import '../utils/format.dart';

enum _ImageTool { draw, crop }

/// Traço desenhado sobre a imagem: pontos normalizados (0..1) na
/// imagem atual e espessura como fração da largura dela, para o
/// traço sair igual na tela e no arquivo salvo, em qualquer tamanho.
class _Stroke {
  final List<Offset> points;
  final Color color;
  final double widthFraction;

  _Stroke({required this.points, required this.color, required this.widthFraction});
}

/// Estado anterior a uma transformação (girar/inverter/cortar), para
/// o desfazer voltar exatamente ao que estava na tela.
typedef _Snapshot = ({ui.Image image, List<_Stroke> strokes});

/// Limite técnico da edição de imagem (decodificação inteira em
/// memória). Acima dele, recusa clara nomeando o limite.
const _maxEditImageBytes = 64 * 1024 * 1024;

/// Editor de imagem da anotação: girar 90° para os dois lados,
/// inverter os eixos horizontal/vertical, cortar com retângulo
/// ajustável e desenhar por cima (cores/espessura da Folha).
///
/// Cada transformação é "assada" numa nova imagem em memória
/// (dart:ui), com os traços desenhados junto; salvar exporta PNG e
/// substitui o arquivo da mesma anotação de forma atômica
/// (`updateAttachmentContent`: temporário + rename, só o tamanho
/// muda no banco). O nome/extensão do arquivo não mudam — o conteúdo
/// passa a ser PNG mesmo se o nome termina em .jpg, e GIF animado
/// vira o primeiro quadro. Falha ao salvar não toca no original.
class ImageEditorScreen extends ConsumerStatefulWidget {
  final Message message;
  const ImageEditorScreen({super.key, required this.message});

  @override
  ConsumerState<ImageEditorScreen> createState() => _ImageEditorScreenState();
}

class _ImageEditorScreenState extends ConsumerState<ImageEditorScreen> {
  // Mesma paleta e faixa de espessura da Folha.
  static const _palette = <int>[
    0xFF000000,
    0xFFD32F2F,
    0xFF1565C0,
    0xFF2E7D32,
    0xFFF9A825,
    0xFF6A1B9A,
  ];
  static const _minWidth = 1.0;
  static const _maxWidth = 24.0;

  /// Teto da pilha de desfazer das transformações: cada nível guarda
  /// uma imagem inteira em memória.
  static const _maxUndo = 8;

  late final ConversationRepository _repo;
  late final MediaStorage _storage;

  ui.Image? _base;
  List<_Stroke> _strokes = const [];
  _Stroke? _currentStroke;
  final List<_Snapshot> _undoStack = [];

  bool _loading = true;
  String? _loadError;
  bool _saving = false;
  bool _busy = false; // assando uma transformação

  _ImageTool _tool = _ImageTool.draw;
  Rect _crop = const Rect.fromLTWH(0, 0, 1, 1);
  CropHandle? _activeHandle;
  int? _activePointer;
  Rect _displayRect = Rect.zero;

  int _color = _palette.first;
  double _width = 4;

  bool get _pendingCrop =>
      _tool == _ImageTool.crop && _crop != const Rect.fromLTWH(0, 0, 1, 1);
  bool get _dirty =>
      _strokes.isNotEmpty || _undoStack.isNotEmpty || _pendingCrop;
  bool get _canUndo => _strokes.isNotEmpty || _undoStack.isNotEmpty;
  bool get _isCustomColor => !_palette.contains(_color);

  @override
  void initState() {
    super.initState();
    _repo = ref.read(conversationRepositoryProvider);
    _storage = ref.read(mediaStorageProvider);
    _load();
  }

  @override
  void dispose() {
    _base?.dispose();
    for (final snapshot in _undoStack) {
      snapshot.image.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final path = widget.message.arquivoPath;
      if (path == null) throw StateError('sem arquivo');
      final file = await _storage.resolve(path);
      if (!await file.exists()) throw StateError('arquivo ausente');
      // Editar decodifica a imagem inteira em memória: tamanho
      // conferido antes de ler, recusa nomeando o limite (ver a
      // imagem continua funcionando; só a edição é recusada).
      final size = await file.length();
      if (size > _maxEditImageBytes) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _loadError =
              '${tr('Esta imagem é grande demais para editar aqui: passa do limite de')} '
              '${formatBytes(_maxEditImageBytes)} '
              '(${formatBytes(size)}).';
        });
        return;
      }
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        final frame = await codec.getNextFrame();
        if (!mounted) {
          frame.image.dispose();
          return;
        }
        setState(() {
          _base = frame.image;
          _loading = false;
        });
      } finally {
        codec.dispose();
      }
    } catch (e) {
      debugPrint('Erro ao abrir imagem para edição: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = tr('Não foi possível abrir esta imagem para edição.');
      });
    }
  }

  // ---------------------------------------------------------------
  // Transformações (assadas em nova imagem, com desfazer)
  // ---------------------------------------------------------------

  /// Desenha imagem + traços num canvas [outSize], aplicando corte
  /// [srcRect] (pixels da imagem atual), giro de [quarterTurns]
  /// quartos de volta no sentido horário e inversões de eixo.
  Future<ui.Image> _render({
    required Rect srcRect,
    required int quarterTurns,
    required bool flipHorizontal,
    required bool flipVertical,
  }) async {
    final base = _base!;
    final outSize = rotatedSize(srcRect.size, quarterTurns);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.translate(outSize.width / 2, outSize.height / 2);
    if (quarterTurns != 0) {
      canvas.rotate(quarterTurns * math.pi / 2);
    }
    canvas.scale(flipHorizontal ? -1 : 1, flipVertical ? -1 : 1);
    final dst = Rect.fromCenter(
      center: Offset.zero,
      width: srcRect.width,
      height: srcRect.height,
    );
    canvas.drawImageRect(
      base,
      srcRect,
      dst,
      Paint()..filterQuality = FilterQuality.high,
    );
    // Traços em coordenadas do recorte, centradas como a imagem.
    Offset mapPoint(Offset p) => Offset(
      p.dx * base.width - srcRect.left - srcRect.width / 2,
      p.dy * base.height - srcRect.top - srcRect.height / 2,
    );
    for (final stroke in _strokes) {
      _paintStroke(canvas, stroke, mapPoint, base.width.toDouble());
    }
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(
        outSize.width.round(),
        outSize.height.round(),
      );
    } finally {
      picture.dispose();
    }
  }

  void _paintStroke(
    Canvas canvas,
    _Stroke stroke,
    Offset Function(Offset) mapPoint,
    double widthBase,
  ) {
    if (stroke.points.isEmpty) return;
    final paint = Paint()
      ..color = stroke.color
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1, stroke.widthFraction * widthBase)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (stroke.points.length == 1) {
      canvas.drawCircle(
        mapPoint(stroke.points.first),
        paint.strokeWidth / 2,
        Paint()..color = stroke.color,
      );
      return;
    }
    final path = Path()..moveTo(
      mapPoint(stroke.points.first).dx,
      mapPoint(stroke.points.first).dy,
    );
    for (final point in stroke.points.skip(1)) {
      final mapped = mapPoint(point);
      path.lineTo(mapped.dx, mapped.dy);
    }
    canvas.drawPath(path, paint);
  }

  Future<void> _applyTransform({
    int quarterTurns = 0,
    bool flipHorizontal = false,
    bool flipVertical = false,
    Rect? cropNormalized,
  }) async {
    final base = _base;
    if (base == null || _busy || _saving) return;
    final srcRect = cropNormalized == null
        ? Rect.fromLTWH(0, 0, base.width.toDouble(), base.height.toDouble())
        : cropPixelRect(
            cropNormalized,
            Size(base.width.toDouble(), base.height.toDouble()),
          );
    setState(() => _busy = true);
    try {
      final rendered = await _render(
        srcRect: srcRect,
        quarterTurns: quarterTurns,
        flipHorizontal: flipHorizontal,
        flipVertical: flipVertical,
      );
      if (!mounted) {
        rendered.dispose();
        return;
      }
      setState(() {
        _undoStack.add((image: base, strokes: _strokes));
        while (_undoStack.length > _maxUndo) {
          _undoStack.removeAt(0).image.dispose();
        }
        _base = rendered;
        _strokes = const [];
        _currentStroke = null;
        _crop = const Rect.fromLTWH(0, 0, 1, 1);
        _busy = false;
      });
    } catch (e) {
      debugPrint('Erro ao transformar imagem: $e');
      if (!mounted) return;
      setState(() => _busy = false);
      _showSnack(tr('Não foi possível aplicar a alteração na imagem.'));
    }
  }

  void _undo() {
    if (_busy || _saving) return;
    if (_strokes.isNotEmpty) {
      setState(() => _strokes = _strokes.sublist(0, _strokes.length - 1));
      return;
    }
    if (_undoStack.isEmpty) return;
    final snapshot = _undoStack.removeLast();
    setState(() {
      _base?.dispose();
      _base = snapshot.image;
      _strokes = snapshot.strokes;
      _currentStroke = null;
      _crop = const Rect.fromLTWH(0, 0, 1, 1);
    });
  }

  // ---------------------------------------------------------------
  // Gestos: desenhar e arrastar o retângulo de corte
  // ---------------------------------------------------------------

  Offset? _normalizedPoint(Offset local) {
    final rect = _displayRect;
    if (rect.isEmpty) return null;
    return Offset(
      ((local.dx - rect.left) / rect.width).clamp(0.0, 1.0),
      ((local.dy - rect.top) / rect.height).clamp(0.0, 1.0),
    );
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_activePointer != null || _busy || _saving || _base == null) return;
    final point = _normalizedPoint(event.localPosition);
    if (point == null) return;
    if (_tool == _ImageTool.crop) {
      // Alça em pixels da tela: tolerância de toque constante,
      // independente do tamanho da imagem.
      final rect = _displayRect;
      final cropPx = Rect.fromLTRB(
        _crop.left * rect.width,
        _crop.top * rect.height,
        _crop.right * rect.width,
        _crop.bottom * rect.height,
      );
      final pointPx = Offset(
        point.dx * rect.width,
        point.dy * rect.height,
      );
      final handle = cropHandleAt(cropPx, pointPx, 28);
      if (handle == null) return;
      _activePointer = event.pointer;
      _activeHandle = handle;
      return;
    }
    if (!_displayRect.contains(event.localPosition)) return;
    _activePointer = event.pointer;
    setState(() {
      _currentStroke = _Stroke(
        points: [point],
        color: Color(_color),
        widthFraction: _width / _displayRect.width,
      );
    });
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer) return;
    final point = _normalizedPoint(event.localPosition);
    if (point == null) return;
    if (_tool == _ImageTool.crop) {
      final handle = _activeHandle;
      if (handle == null) return;
      final delta = Offset(
        event.delta.dx / _displayRect.width,
        event.delta.dy / _displayRect.height,
      );
      setState(() => _crop = dragCropRect(_crop, handle, delta));
      return;
    }
    final stroke = _currentStroke;
    if (stroke == null) return;
    if ((point - stroke.points.last).distance < 0.001) return;
    setState(() => stroke.points.add(point));
  }

  void _onPointerEnd(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    _activeHandle = null;
    final stroke = _currentStroke;
    if (stroke != null) {
      setState(() {
        _strokes = [..._strokes, stroke];
        _currentStroke = null;
      });
    }
  }

  // ---------------------------------------------------------------
  // Salvar / sair
  // ---------------------------------------------------------------

  /// Salvar com o retângulo de corte ainda aberto aplica o corte
  /// antes, em vez de ignorá-lo em silêncio.
  Future<void> _saveApplyingCrop() async {
    if (_tool == _ImageTool.crop &&
        _crop != const Rect.fromLTWH(0, 0, 1, 1)) {
      await _applyTransform(cropNormalized: _crop);
      if (!mounted) return;
      setState(() => _tool = _ImageTool.draw);
    }
    await _save();
  }

  Future<void> _save() async {
    final base = _base;
    if (base == null || _saving || !_dirty) return;
    setState(() => _saving = true);
    try {
      // A pílula cobre só o trabalho (exportar PNG + trocar o
      // arquivo); imagem gigante não trava a tela além do decode e
      // da renderização necessários.
      await BackgroundLoading.run(tr('Salvando imagem...'), (_) async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawImage(base, Offset.zero, Paint());
        Offset mapPoint(Offset p) =>
            Offset(p.dx * base.width, p.dy * base.height);
        for (final stroke in _strokes) {
          _paintStroke(canvas, stroke, mapPoint, base.width.toDouble());
        }
        final picture = recorder.endRecording();
        final ui.Image rendered;
        try {
          rendered = await picture.toImage(base.width, base.height);
        } catch (_) {
          picture.dispose();
          rethrow;
        }
        picture.dispose();
        try {
          final byteData = await rendered.toByteData(
            format: ui.ImageByteFormat.png,
          );
          if (byteData == null) {
            throw StateError('exportação PNG falhou');
          }
          final bytes = byteData.buffer.asUint8List(
            byteData.offsetInBytes,
            byteData.lengthInBytes,
          );
          // Temporário + rename dentro do storage: se falhar, o
          // arquivo original continua intacto.
          await _repo.updateAttachmentContent(widget.message.id, bytes);
        } finally {
          rendered.dispose();
        }
      });
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Erro ao salvar imagem editada: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      _showSnack(tr('Não foi possível salvar a imagem.'));
    }
  }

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
        content: Text(tr('Deseja salvar as alterações nesta imagem?')),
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
      await _saveApplyingCrop();
    } else if (choice == 'discard') {
      Navigator.pop(context, false);
    }
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickCustomColor() async {
    final picked = await showColorWheelDialog(
      context,
      initialColor: Color(_color),
      title: tr('Cor personalizada'),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _color = picked.toARGB32();
      _tool = _ImageTool.draw;
    });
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
          icon: Icons.image_outlined,
          title: Text(tr('Editar imagem')),
          actions: [
            TextButton(
              onPressed: _saving ? null : _confirmExit,
              child: Text(tr('Cancelar')),
            ),
            FilledButton(
              onPressed: (_dirty && !_saving && !_busy)
                  ? _saveApplyingCrop
                  : null,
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
            : Column(
                children: [
                  Expanded(child: _canvasArea(context)),
                  _toolbar(context),
                ],
              ),
      ),
    );
  }

  Widget _canvasArea(BuildContext context) {
    final base = _base!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final avail = Size(constraints.maxWidth, constraints.maxHeight);
        final scale = math.min(
          avail.width / base.width,
          avail.height / base.height,
        );
        final size = Size(base.width * scale, base.height * scale);
        _displayRect = Rect.fromCenter(
          center: Offset(avail.width / 2, avail.height / 2),
          width: size.width,
          height: size.height,
        );
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerEnd,
          onPointerCancel: _onPointerEnd,
          child: CustomPaint(
            size: avail,
            painter: _ImageEditorPainter(
              image: base,
              displayRect: _displayRect,
              strokes: _strokes,
              currentStroke: _currentStroke,
              crop: _crop,
              showCrop: _tool == _ImageTool.crop,
              accent: Theme.of(context).colorScheme.primary,
              paintStroke: _paintStroke,
            ),
          ),
        );
      },
    );
  }

  Widget _toolButton(IconData icon, String label, _ImageTool tool) {
    final selected = _tool == tool;
    void onPressed() => setState(() {
      _tool = tool;
      if (tool == _ImageTool.crop) {
        _crop = const Rect.fromLTWH(0, 0, 1, 1);
      }
    });
    final labelWidget = Text(
      label,
      style: selected ? const TextStyle(fontWeight: FontWeight.bold) : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: selected
          ? FilledButton.icon(
              onPressed: onPressed,
              icon: Icon(icon),
              label: labelWidget,
            )
          : FilledButton.tonalIcon(
              onPressed: onPressed,
              icon: Icon(icon),
              label: labelWidget,
            ),
    );
  }

  Widget _toolbar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final inCrop = _tool == _ImageTool.crop;
    final transformEnabled = !_busy && !_saving && !inCrop;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _toolButton(Icons.draw_outlined, tr('Desenhar'), _ImageTool.draw),
                  _toolButton(Icons.crop, tr('Cortar'), _ImageTool.crop),
                  IconButton(
                    icon: const Icon(Icons.undo),
                    tooltip: tr('Desfazer'),
                    onPressed: _canUndo ? _undo : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.rotate_left),
                    tooltip: tr('Girar para a esquerda'),
                    onPressed: transformEnabled
                        ? () => _applyTransform(quarterTurns: -1)
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.rotate_right),
                    tooltip: tr('Girar para a direita'),
                    onPressed: transformEnabled
                        ? () => _applyTransform(quarterTurns: 1)
                        : null,
                  ),
                  IconButton(
                    icon: const Icon(Icons.flip),
                    tooltip: tr('Inverter horizontal'),
                    onPressed: transformEnabled
                        ? () => _applyTransform(flipHorizontal: true)
                        : null,
                  ),
                  IconButton(
                    icon: const RotatedBox(
                      quarterTurns: 1,
                      child: Icon(Icons.flip),
                    ),
                    tooltip: tr('Inverter vertical'),
                    onPressed: transformEnabled
                        ? () => _applyTransform(flipVertical: true)
                        : null,
                  ),
                ],
              ),
            ),
            if (inCrop)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    TextButton.icon(
                      onPressed: _busy
                          ? null
                          : () => setState(() => _tool = _ImageTool.draw),
                      icon: const Icon(Icons.close),
                      label: Text(tr('Cancelar')),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: _busy
                          ? null
                          : () async {
                              if (_crop == const Rect.fromLTWH(0, 0, 1, 1)) {
                                setState(() => _tool = _ImageTool.draw);
                                return;
                              }
                              await _applyTransform(cropNormalized: _crop);
                              if (mounted) {
                                setState(() => _tool = _ImageTool.draw);
                              }
                            },
                      icon: const Icon(Icons.check),
                      label: Text(tr('Aplicar corte')),
                    ),
                  ],
                ),
              )
            else ...[
              const SizedBox(height: 4),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final c in _palette)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: GestureDetector(
                          onTap: () => setState(() => _color = c),
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: Color(c),
                              shape: BoxShape.circle,
                              border: _color == c
                                  ? Border.all(color: scheme.primary, width: 3)
                                  : Border.all(color: scheme.outlineVariant),
                            ),
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: GestureDetector(
                        onTap: _pickCustomColor,
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: _isCustomColor
                                ? null
                                : const SweepGradient(
                                    colors: [
                                      Color(0xFFFF0000),
                                      Color(0xFFFFFF00),
                                      Color(0xFF00FF00),
                                      Color(0xFF00FFFF),
                                      Color(0xFF0000FF),
                                      Color(0xFFFF00FF),
                                      Color(0xFFFF0000),
                                    ],
                                  ),
                            color: _isCustomColor ? Color(_color) : null,
                            border: _isCustomColor
                                ? Border.all(color: scheme.primary, width: 3)
                                : Border.all(color: scheme.outlineVariant),
                          ),
                          child: Icon(
                            _isCustomColor
                                ? Icons.check
                                : Icons.palette_outlined,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  const Icon(Icons.line_weight, size: 20),
                  const SizedBox(width: 6),
                  Text(tr('Espessura')),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: Center(
                      child: Container(
                        width: _width.clamp(2.0, 26.0),
                        height: _width.clamp(2.0, 26.0),
                        decoration: BoxDecoration(
                          color: Color(_color),
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      value: _width,
                      min: _minWidth,
                      max: _maxWidth,
                      label: _width.toStringAsFixed(1).replaceAll('.', ','),
                      onChanged: (value) => setState(() => _width = value),
                    ),
                  ),
                  SizedBox(
                    width: 36,
                    child: Text(
                      _width.toStringAsFixed(1).replaceAll('.', ','),
                      textAlign: TextAlign.end,
                    ),
                  ),
                ],
              ),
            ],
            Text(
              tr('Ao salvar, a imagem é gravada em PNG no mesmo arquivo.'),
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

class _ImageEditorPainter extends CustomPainter {
  final ui.Image image;
  final Rect displayRect;
  final List<_Stroke> strokes;
  final _Stroke? currentStroke;
  final Rect crop;
  final bool showCrop;
  final Color accent;
  final void Function(
    Canvas canvas,
    _Stroke stroke,
    Offset Function(Offset) mapPoint,
    double widthBase,
  )
  paintStroke;

  const _ImageEditorPainter({
    required this.image,
    required this.displayRect,
    required this.strokes,
    required this.currentStroke,
    required this.crop,
    required this.showCrop,
    required this.accent,
    required this.paintStroke,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Fundo xadrez sob a imagem: transparência (PNG) fica visível.
    canvas.save();
    canvas.clipRect(displayRect);
    const cell = 12.0;
    final light = Paint()..color = const Color(0xFFFFFFFF);
    final dark = Paint()..color = const Color(0xFFD9D9D9);
    canvas.drawRect(displayRect, light);
    for (var y = displayRect.top; y < displayRect.bottom; y += cell) {
      for (var x = displayRect.left; x < displayRect.right; x += cell) {
        final col = ((x - displayRect.left) / cell).floor();
        final row = ((y - displayRect.top) / cell).floor();
        if ((col + row).isOdd) {
          canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), dark);
        }
      }
    }
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      displayRect,
      Paint()..filterQuality = FilterQuality.high,
    );
    Offset mapPoint(Offset p) => Offset(
      displayRect.left + p.dx * displayRect.width,
      displayRect.top + p.dy * displayRect.height,
    );
    for (final stroke in strokes) {
      paintStroke(canvas, stroke, mapPoint, displayRect.width);
    }
    final current = currentStroke;
    if (current != null) {
      paintStroke(canvas, current, mapPoint, displayRect.width);
    }
    canvas.restore();

    if (!showCrop) return;
    final cropRect = Rect.fromLTRB(
      displayRect.left + crop.left * displayRect.width,
      displayRect.top + crop.top * displayRect.height,
      displayRect.left + crop.right * displayRect.width,
      displayRect.top + crop.bottom * displayRect.height,
    );
    // Escurece fora do corte.
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(displayRect)
      ..addRect(cropRect);
    canvas.drawPath(outside, Paint()..color = const Color(0x99000000));
    // Grade de terços dentro do corte.
    final gridPaint = Paint()
      ..color = const Color(0x66FFFFFF)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = cropRect.left + cropRect.width * i / 3;
      final y = cropRect.top + cropRect.height * i / 3;
      canvas.drawLine(
        Offset(x, cropRect.top),
        Offset(x, cropRect.bottom),
        gridPaint,
      );
      canvas.drawLine(
        Offset(cropRect.left, y),
        Offset(cropRect.right, y),
        gridPaint,
      );
    }
    canvas.drawRect(
      cropRect,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    // Alças nos cantos e meios das bordas.
    final handleFill = Paint()..color = accent;
    final handleStroke = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final centers = [
      cropRect.topLeft,
      cropRect.topCenter,
      cropRect.topRight,
      cropRect.centerLeft,
      cropRect.centerRight,
      cropRect.bottomLeft,
      cropRect.bottomCenter,
      cropRect.bottomRight,
    ];
    for (final center in centers) {
      canvas.drawCircle(center, 7, handleFill);
      canvas.drawCircle(center, 7, handleStroke);
    }
  }

  @override
  bool shouldRepaint(_ImageEditorPainter oldDelegate) => true;
}
