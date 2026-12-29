import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../folha/folha_document.dart';
import '../folha/folha_draft_store.dart';
import '../folha/folha_thumbnail.dart' show writeFolhaThumbnailBytes;
import '../database/tables.dart' show MessageType;
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../repositories/new_message.dart';
import '../widgets/color_wheel.dart';
import '../l10n/translations.dart';
import '../widgets/landscape_form_dialog.dart';
import '../widgets/background_loading.dart';
import 'image_editor_screen.dart';
import '../widgets/editor_tool_rail.dart';
import '../widgets/structured_text.dart';
import '../utils/format.dart';

/// Ponto único de entrada para abrir uma folha existente no editor.
/// Devolve true se a folha foi salva (para quem abriu atualizar a
/// miniatura da capa), false se saiu sem salvar e null se fechou por
/// outro caminho.
Future<bool?> openFolhaEditor(
  BuildContext context, {
  required Message message,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => FolhaEditorScreen(
        conversationId: message.conversationId,
        message: message,
      ),
    ),
  );
}

enum _FolhaTool { pen, eraser, pan, select, text }

enum _TextMode { text, table, list }

/// Modo da borracha: [partial] apaga só o pedaço do traço por onde
/// ela passa (o traço é cortado ali); [whole] apaga o traço inteiro
/// que ela tocar.
enum _EraserMode { partial, whole }

/// Gesto de seleção em curso (mover, redimensionar ou girar).
enum _DragKind { none, move, resize, rotate, stretchH, stretchV, endpointA, endpointB }

/// Alça de seleção sob o ponteiro.
enum _SelectionHandle { resize, rotate, stretchH, stretchV, endpointA, endpointB }

/// Resultado do diálogo de edição de uma caixa de texto.
class _TextEditResult {
  final String text;
  final double fontSize;
  final int color;

  const _TextEditResult({
    required this.text,
    required this.fontSize,
    required this.color,
  });
}

/// Diálogo de edição de uma caixa de texto (texto, tamanho e cor).
///
/// É um StatefulWidget próprio — e não um StatefulBuilder com um
/// controller criado na função que abre o diálogo — porque o controller
/// precisa viver exatamente enquanto o diálogo existir, inclusive
/// durante a animação de saída. A versão anterior descartava o
/// controller no `whenComplete` do showDialog, ou seja, no momento do
/// pop; durante a saída, esconder o teclado ainda reconstruía o
/// TextField, que tentava usar o controller já descartado e estourava
/// "A TextEditingController was used after being disposed", quebrando
/// o texto da folha. Aqui o dispose acontece no dispose() do State,
/// quando o diálogo sai da árvore de fato.
class _TextEditDialog extends StatefulWidget {
  final String initialText;
  final double initialFontSize;
  final int initialColor;
  final String title;

  const _TextEditDialog({
    required this.initialText,
    required this.initialFontSize,
    required this.initialColor,
    required this.title,
  });

  @override
  State<_TextEditDialog> createState() => _TextEditDialogState();
}

class _TextEditDialogState extends State<_TextEditDialog> {
  late final TextEditingController _controller;
  late double _fontSize;
  late int _color;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    _fontSize = widget.initialFontSize;
    _color = widget.initialColor;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Campo de texto do formulário: ocupa toda a largura útil do
  /// formulário, com o mesmo respiro dos dois lados (o respiro é
  /// o contentPadding do formulário padrão); a altura acompanha
  /// as linhas — nasce com 1, cresce e rola a partir de 5. A
  /// caixa na folha continua justa ao conteúdo. Sem
  /// LayoutBuilder/Align aqui: na vertical o conteúdo vai para um
  /// AlertDialog rolável, que mede o conteúdo pela largura
  /// intrínseca — LayoutBuilder não sabe responder a isso e o
  /// diálogo não aparecia.
  Widget _textField(BuildContext context) {
    final style =
        Theme.of(context).textTheme.bodyLarge ?? const TextStyle(fontSize: 16);
    return TextField(
      controller: _controller,
      autofocus: true,
      minLines: 1,
      maxLines: 5,
      style: style,
      decoration: InputDecoration(
        hintText: tr('Escreva o texto da caixa'),
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LandscapeFormDialog(
      icon: Icons.text_fields_outlined,
      title: Text(widget.title),
      content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _textField(context),
            const SizedBox(height: 16),
            Text(tr('Tamanho da fonte: ${_fontSize.round()}')),
            Slider(
              value: _fontSize.clamp(2, 128),
              min: 2,
              max: 128,
              label: _fontSize.round().toString(),
              onChanged: (v) => setState(() => _fontSize = v),
            ),
            const SizedBox(height: 8),
            Text(tr('Cor')),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final c in _FolhaEditorScreenState._palette)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _color = c),
                    // Alvo de toque de 44 com o círculo de 28.
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: _color == c
                            ? Border.all(
                                color: Theme.of(
                                  context,
                                ).colorScheme.primary,
                                width: 3,
                              )
                            : Border.all(
                                color: c == 0xFFFFFFFF
                                    ? Theme.of(context).colorScheme.outline
                                    : Theme.of(
                                        context,
                                      ).colorScheme.outlineVariant,
                                width: c == 0xFFFFFFFF ? 1.5 : 1,
                              ),
                        ),
                      ),
                    ),
                  ),
                  ),
              ],
            ),
          ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            _TextEditResult(
              text: _controller.text,
              fontSize: _fontSize,
              color: _color,
            ),
          ),
          child: Text(tr('Salvar')),
        ),
      ],
    );
  }
}

/// Raio das alças de seleção, em unidades da cena, para um diâmetro
/// de ~28 px na tela. O mesmo cálculo no pintor e no hit-test, para a
/// alça desenhada ser a alça tocável em qualquer zoom.
double _selectionHandleRadius(double scale) {
  if (scale <= 0) return 15;
  // Sem trava estreita: o zoom vai de 0,1x a 10x, então o raio em
  // cena vai de 150 a 1,5 para o círculo de 15 px na tela continuar
  // sendo exatamente a área tocável nos dois extremos.
  return (15 / scale).clamp(1.5, 150.0);
}

/// Gira [offset] por [angle] radianos em torno da origem.
ui.Offset _rotateOffset(ui.Offset offset, double angle) {
  final c = math.cos(angle);
  final s = math.sin(angle);
  return ui.Offset(
    offset.dx * c - offset.dy * s,
    offset.dx * s + offset.dy * c,
  );
}

/// Canto do retângulo (girado) da imagem: [sx]/[sy] em {-1, 0, 1}.
ui.Offset _imageCorner(FolhaImage image, double sx, double sy) {
  final center = imageCenter(image);
  return center +
      _rotateOffset(
        ui.Offset(sx * image.width / 2, sy * image.height / 2),
        image.rotation,
      );
}

/// Posição da alça de rotação: acima do centro da borda superior,
/// a [gap] unidades da cena da borda.
ui.Offset _rotateHandlePosition(FolhaImage image, double gap) {
  final center = imageCenter(image);
  return center +
      _rotateOffset(
        ui.Offset(0, -image.height / 2 - gap),
        image.rotation,
      );
}

ui.Offset _shapeCorner(FolhaShape shape, double sx, double sy) {
  final center = shapeCenter(shape);
  return center +
      _rotateOffset(
        ui.Offset(sx * shape.width / 2, sy * shape.height / 2),
        shape.rotation,
      );
}

/// Extremidades da linha reta (seletores nas pontas, como no
/// Figma): comprimento e orientação seguem esses dois pontos.
(ui.Offset, ui.Offset) _lineEndpoints(FolhaShape shape) {
  final center = shapeCenter(shape);
  final half = _rotateOffset(ui.Offset(shape.width / 2, 0), shape.rotation);
  return (center - half, center + half);
}

ui.Offset _shapeRotateHandlePosition(FolhaShape shape, double gap) {
  final center = shapeCenter(shape);
  return center +
      _rotateOffset(
        ui.Offset(0, -shape.height / 2 - gap),
        shape.rotation,
      );
}

T? _firstWhereOrNull<T>(Iterable<T> items, bool Function(T) test) {
  for (final item in items) {
    if (test(item)) return item;
  }
  return null;
}

/// True se [point] está dentro do polígono (laço), por ray casting.
bool _pointInPolygon(ui.Offset point, List<ui.Offset> polygon) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final xi = polygon[i].dx;
    final yi = polygon[i].dy;
    final xj = polygon[j].dx;
    final yj = polygon[j].dy;
    final intersects =
        ((yi > point.dy) != (yj > point.dy)) &&
        (point.dx < (xj - xi) * (point.dy - yi) / (yj - yi) + xi);
    if (intersects) inside = !inside;
  }
  return inside;
}

/// Sprint 23 (RF27 — Folha I) — editor de desenho da folha.
/// Sprint 24 (RF27 — Folha II) — caixas de texto, imagens da galeria,
/// seleção (toque/laço), mover, redimensionar, girar, z-order e
/// desfazer/refazer cobrindo todas as operações
/// ([FolhaDocumentHistory]).
///
/// Canvas **infinito** com pan e zoom (`InteractiveViewer` com
/// `boundaryMargin` infinita, sem limite de tamanho), caneta, borracha,
/// cor e espessura, desfazer/refazer (pilha limitada, ver
/// [FolhaDocumentHistory]).
///
/// Desempenho: o documento guarda só pontos simplificados por traço, o
/// pintor descarta (culling) o que está fora da área visível e o canvas
/// vive dentro de um `RepaintBoundary` — meta: fluidez com milhares de
/// traços.
///
/// Ferramentas:
/// - **Desenhar** (padrão): um dedo desenha. Com **dois dedos**, em
///   qualquer ferramenta, deslizar move a tela (pan) e a pinça dá
///   zoom — o segundo dedo cancela o traço em curso sem deixar linha
///   fantasma, e o dedo que sobra não volta a desenhar até soltar.
///   O modo **Mover** continua existindo para pan com um dedo.
/// - **Borracha**: apaga os traços tocados (não pinta por cima).
/// - **Mover**: pan e zoom livres, sem desenhar.
/// - **Selecionar**: toque seleciona um elemento (texto ou imagem);
///   arrastar move a seleção; o laço (arrastar no vazio) seleciona
///   vários; a seleção única mostra alças de redimensionar (canto
///   inferior direito) e de girar (acima, só imagens). Traços não são
///   selecionáveis — continuam a ser apagados pela borracha.
/// - **Texto**: toque cria uma caixa de texto no ponto (abre o diálogo
///   de edição); a caixa selecionada pode ser editada pela barra de
///   seleção (texto, tamanho da fonte e cor).
/// - **Imagem**: escolhe da galeria; a imagem é copiada para dentro do
///   `.folha` (nunca referenciada) e reduzida ao inserir (lado maior
///   com no máximo [folhaMaxImageSide] px).
///
/// PENDÊNCIA (Sprint 24, plano §9 item 1): colar imagem da área de
/// transferência NÃO foi implementado — exige plugin (ex.:
/// `super_clipboard`) e depende de aprovação do usuário, que não houve.
/// O `Clipboard` do Flutter só trata texto. Ver o comentário em
/// [_insertImageFromGallery], o ponto de entrada quando (e se) aprovado.
///
/// Rascunho recuperável (como `EditDraftStore`): em nota protegida,
/// **só em memória** (invariante 67); fora dela, também em disco
/// (manifesto + imagens).
///
/// Bloqueio em segundo plano: como o `FileEditorScreen`, ao voltar do
/// background com a nota protegida bloqueada, fecha até a Home
/// (o rascunho em memória já foi guardado no `paused`).
///
/// Salvar:
/// - folha nova → cria a anotação via `appendMessages` (cifra metadados
///   em nota protegida; bytes em claro, D7);
/// - folha existente → sobrescrita atômica via `updateAttachmentContent`
///   (mesmo caminho da edição de texto da Sprint 11).
/// Nos dois casos, gera a miniatura em `media_thumbs` (a sobrescrita
/// atômica já invalida a miniatura antiga).
class FolhaEditorScreen extends ConsumerStatefulWidget {
  final String conversationId;
  final String? envelopeId;

  /// `null` = criar uma folha nova; informado = editar a existente.
  final Message? message;

  const FolhaEditorScreen({
    super.key,
    required this.conversationId,
    this.envelopeId,
    this.message,
  });

  @override
  ConsumerState<FolhaEditorScreen> createState() => _FolhaEditorScreenState();
}

class _FolhaEditorScreenState extends ConsumerState<FolhaEditorScreen>
    with WidgetsBindingObserver {
  static const _canvasSize = 10000.0;

  /// Lado maior, em unidades da cena, de uma imagem ao ser inserida
  /// (as imagens já chegam reduzidas a [folhaMaxImageSide] px).
  static const _maxImageDisplaySide = 600.0;

  static const _palette = <int>[
    0xFF000000, // preto
    0xFFD32F2F, // vermelho
    0xFF1565C0, // azul
    0xFF2E7D32, // verde
    0xFFF9A825, // âmbar
    0xFFFFFFFF, // branco
  ];
  /// Faixa do tamanho analógico do lápis (slider): cobre do fino
  /// (2) ao bem mais grosso que o antigo "Grossa" (8). A borracha
  /// usa o mesmo tamanho.
  static const _minWidth = 1.0;
  static const _maxWidth = 24.0;

  /// True quando a cor atual da caneta não é uma das 6 fixas: foi
  /// escolhida na roda de cores.
  bool get _isCustomPenColor => !_palette.contains(_color);

  /// Cor personalizada da caneta, via roda de cores (mesmo widget das
  /// tags). A cor escolhida vira a cor da caneta e a ferramenta volta
  /// para Desenhar, como ao tocar numa cor fixa.
  Future<void> _pickCustomPenColor() async {
    final picked = await showColorWheelDialog(
      context,
      initialColor: Color(_color),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _color = picked.toARGB32();
      _registerColor(_color);
      _tool = _FolhaTool.pen;
    });
  }

  /// Cor de fundo do papel, via roda de cores. Faz parte do
  /// documento (gravada no manifesto) e entra no desfazer/refazer
  /// como qualquer outra operação.
  Future<void> _pickPaperColor() async {
    final picked = await showColorWheelDialog(
      context,
      initialColor: Color(_doc.backgroundColor),
      title: tr('Cor do fundo do papel'),
    );
    if (picked == null || !mounted) return;
    final color = picked.toARGB32();
    if (color == _doc.backgroundColor) return;
    _history.push(_doc);
    setState(() {
      _doc = _doc.copyWith(backgroundColor: color);
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  final _transformationController = TransformationController();
  final _history = FolhaDocumentHistory();
  final _uuid = const Uuid();

  FolhaDocument _doc = const FolhaDocument();
  List<ui.Offset> _currentPoints = const [];
  _FolhaTool _tool = _FolhaTool.pen;
  _EraserMode _eraserMode = _EraserMode.partial;
  _TextMode _textMode = _TextMode.text;
  int _color = _palette.first;

  /// Fila das cores usadas no desenho: cor nova entra na
  /// frente e a última da fila sai.
  final List<int> _recentColors = [..._palette];

  void _registerColor(int color) {
    _recentColors.remove(color);
    _recentColors.insert(0, color);
    while (_recentColors.length > _palette.length) {
      _recentColors.removeLast();
    }
  }
  double _width = 4;

  /// Faixa de opções junto ao trilho na horizontal (cores,
  /// fundo do papel e espessura). Abre por
  /// padrão para as opções estarem à vista como na vertical, e
  /// fecha pelo botão Cor do trilho ou pelo X da faixa,
  /// devolvendo a largura para a folha. Na vertical não é usada;
  /// girar o aparelho não perde o estado nem o rascunho.
  bool _landscapePanelOpen = true;
  bool _shapesPanelOpen = false;
  bool _eyedropper = false;
  bool _chromeHidden = false;
  DateTime? _lastNavigateTap;
  DateTime? _lastCanvasTap;
  final Set<int> _hiddenPointers = {};
  bool _hiddenPinch = false;

  /// Candidato a toque no modo sem ferramentas: só conta como
  /// toque (para o toque duplo que restaura) se o dedo descer e
  /// subir quase no mesmo lugar e rápido — arrastar para navegar
  /// não pode restaurar as ferramentas.
  Offset? _hiddenTapDownPosition;
  DateTime? _hiddenTapDownTime;
  double _textFontSize = 24;
  int? _textColor;
  FolhaShapeKind? _pendingShapeKind;
  bool _shapeConfigInSelection = false;
  ui.Offset? _pendingTextPoint;
  ui.Offset? _pendingShapePoint;

  bool _dirty = false;
  bool _saving = false;
  bool _loading = true;
  bool _protected = false;
  String? _loadError;
  bool _centered = false;
  bool _erasingGesturePushed = false;
  ui.Offset? _lastErasePoint;
  int? _activePointer; // só um dedo desenha/apaga por vez.

  /// Ponteiros atualmente na tela (id -> posição em coordenadas da
  /// tela), para o gesto de dois dedos (pan + pinça) em qualquer
  /// ferramenta.
  final Map<int, ui.Offset> _pointers = {};

  /// True enquanto o gesto de dois dedos está ativo: nenhum dedo
  /// desenha/apaga/seleciona até todos soltarem.
  bool _twoFingerGesture = false;
  ui.Offset _twoFingerStartMidpoint = ui.Offset.zero;
  double _twoFingerStartDistance = 0;
  Matrix4 _twoFingerStartMatrix = Matrix4.identity();
  Timer? _draftDebounce;
  Size _viewportSize = Size.zero;

  /// Bytes das imagens embutidas, por nome de arquivo dentro do ZIP.
  /// Os bytes de imagens removidas (ou desfeitas) ficam aqui durante a
  /// sessão — o [encodeFolhaFile] só grava os referenciados por
  /// [_doc.images], então o arquivo não infla, e um desfazer que traz
  /// a imagem de volta continua funcionando.
  Map<String, Uint8List> _imageBytes = {};

  /// Imagens decodificadas para desenhar no canvas, por nome de arquivo.
  Map<String, ui.Image> _decodedImages = {};

  /// Ids dos elementos selecionados (textos e imagens).
  Set<String> _selectedIds = {};

  /// Pontos do laço de seleção em curso (coordenadas da cena).
  List<ui.Offset> _lassoPoints = const [];

  // Gesto de seleção em curso (mover, redimensionar ou girar). O
  // documento no início do gesto ([_dragStartDoc]) é a base de todos
  // os cálculos do gesto (sem acumular erro) e o estado empilhado no
  // desfazer — uma única vez por gesto, no primeiro movimento real.
  _DragKind _dragKind = _DragKind.none;
  ui.Offset _dragStart = ui.Offset.zero;
  FolhaDocument? _dragStartDoc;
  bool _dragPushed = false;
  Map<String, ui.Offset> _dragStartPositions = {};
  String? _dragElementId;
  ui.Offset _dragCenter = ui.Offset.zero;
  double _dragStartDistance = 0;
  double _dragStartWidth = 0;
  double _dragStartHeight = 0;
  double _dragStartAngle = 0;
  double _dragStartRotation = 0;

  String get _draftKey =>
      widget.message?.id ??
      'new:${widget.conversationId}:${widget.envelopeId ?? 'root'}';

  double get _handleRadius => _selectionHandleRadius(
    _transformationController.value.getMaxScaleOnAxis(),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _draftDebounce?.cancel();
    _transformationController.dispose();
    for (final image in _decodedImages.values) {
      image.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final repo = ref.read(conversationRepositoryProvider);
    try {
      final conv = await repo.getById(widget.conversationId);
      _protected = conv?.protegidoPorSenha ?? false;

      if (widget.message != null) {
        final path = widget.message!.arquivoPath;
        if (path == null) throw FormatException(tr('Folha sem arquivo.'));
        final storage = ref.read(mediaStorageProvider);
        final file = await storage.resolve(path);
        if (!await file.exists()) {
          throw FormatException(tr('Arquivo da folha indisponível.'));
        }
        // Tamanho antes de ler: folha gigante (ou arquivo gigante
        // renomeado) é recusada nomeando o limite, sem carregar o
        // arquivo inteiro para a memória.
        final folhaSize = await file.length();
        if (folhaSize > maxFolhaFileBytes) {
          throw FormatException(
            '${tr('Esta folha é grande demais para abrir aqui: passa do limite de')} '
            '${formatBytes(maxFolhaFileBytes)} '
            '(${formatBytes(folhaSize)}).',
          );
        }
        final bytes = await file.readAsBytes();
        final archive = decodeFolhaArchive(bytes);
        _doc = archive.document;
        _imageBytes = Map.of(archive.images);
        await _decodeImagesForCurrentDoc();
      } else {
        // Rascunho recuperável (disco só fora de nota protegida).
        final draft = await FolhaDraftStore.readWithImages(
          _draftKey,
          allowDisk: !_protected,
        );
        if (draft != null) {
          _doc = FolhaDocument.fromManifestString(draft.manifest);
          _imageBytes = Map.of(draft.images);
          await _decodeImagesForCurrentDoc();
        }
      }
    } catch (e) {
      debugPrint('FolhaEditorScreen._load: $e');
      // Recusa com motivo nomeado (ex.: limite de tamanho) chega à
      // tela; o resto continua no erro genérico.
      _loadError =
          e is FormatException &&
                  e.message.contains(formatBytes(maxFolhaFileBytes))
              ? e.message
              : tr('Não foi possível abrir a folha.');
    }
    if (mounted) setState(() => _loading = false);
  }

  /// Decodifica os bytes das imagens do documento atual para desenhar
  /// no canvas. Elementos sem bytes ou com bytes inválidos são
  /// descartados (o arquivo salvo não os continha de forma utilizável)
  /// e o documento fica marcado como alterado, para a limpeza ser
  /// persistida no próximo salvar.
  Future<void> _decodeImagesForCurrentDoc() async {
    final missing = <String>[];
    for (final image in _doc.images) {
      final bytes = _imageBytes[image.fileName];
      if (bytes == null) {
        missing.add(image.id);
        continue;
      }
      final decoded = await decodeFolhaImage(bytes);
      if (decoded == null) {
        missing.add(image.id);
        continue;
      }
      _decodedImages[image.fileName] = decoded;
    }
    if (missing.isNotEmpty) {
      debugPrint(
        'FolhaEditorScreen: ${missing.length} imagem(ns) sem bytes '
        '${tr('válidos; removida(s).')}',
      );
      _doc = _doc.copyWith(
        images: _doc.images.where((i) => !missing.contains(i.id)).toList(),
        order: _doc.orderWithout(missing),
      );
      _dirty = true;
    }
  }

  // ---------------------------------------------------------------
  // Ciclo de vida / bloqueio (invariante 67)
  // ---------------------------------------------------------------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // Guarda o rascunho já: se a nota bloquear em background,
      // nada se perde (o arquivo original não é tocado).
      if (_dirty) _saveDraftNow();
    } else if (state == AppLifecycleState.resumed) {
      _checkLock();
    }
  }

  /// Mesma regra do FileViewerScreen/FileEditorScreen: nota
  /// protegida que perdeu a chave => fecha até a Home.
  Future<void> _checkLock() async {
    final repo = ref.read(conversationRepositoryProvider);
    final conv = await repo.getById(widget.conversationId);
    if (!mounted) return;
    if (conv != null && conv.protegidoPorSenha && !repo.isUnlocked(conv.id)) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  // ---------------------------------------------------------------
  // Desenho / borracha
  // ---------------------------------------------------------------

  Future<void> _pickColorAt(ui.Offset point) async {
    int? picked;
    for (final element in _doc.orderedElements.reversed) {
      switch (element) {
        case FolhaStrokeElement(:final stroke):
          if (strokeHitByPoint(stroke, point, 4)) picked = stroke.color;
        case FolhaTextElement(:final box):
          if (textBoxBounds(box).contains(point)) picked = box.color;
        case FolhaShapeElement(:final shape):
          if (_hitShape(shape, point)) {
            picked = shape.fillColor ?? shape.strokeColor;
          }
        case FolhaImageElement(:final image):
          final rect = imageBounds(image);
          if (rect.contains(point)) {
            final decoded = _decodedImages[image.fileName];
            if (decoded != null) {
              final data = await decoded.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              );
              if (data != null) {
                final px = ((point.dx - rect.left) / rect.width *
                        decoded.width)
                    .floor()
                    .clamp(0, decoded.width - 1);
                final py = ((point.dy - rect.top) / rect.height *
                        decoded.height)
                    .floor()
                    .clamp(0, decoded.height - 1);
                final i = (py * decoded.width + px) * 4;
                picked = (0xFF << 24) |
                    (data.getUint8(i) << 16) |
                    (data.getUint8(i + 1) << 8) |
                    data.getUint8(i + 2);
              }
            }
          }
      }
      if (picked != null) break;
    }
    picked ??= _doc.backgroundColor;
    if (!mounted) return;
    setState(() {
      _color = picked!;
      _eyedropper = false;
      _registerColor(picked);
    });
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_chromeHidden) {
      _hiddenPointers.add(event.pointer);
      if (_hiddenPointers.length == 1) {
        _hiddenTapDownPosition = event.localPosition;
        _hiddenTapDownTime = DateTime.now();
      } else {
        // Pinça: navega sem voltar ao modo normal.
        _hiddenPinch = true;
        _lastCanvasTap = null;
        _hiddenTapDownPosition = null;
        _hiddenTapDownTime = null;
      }
    }
    if (_tool == _FolhaTool.pan) return;
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 2) {
      // Segundo dedo: vira gesto de locomoção (pan + pinça). O
      // traço/gesto de um dedo em curso é cancelado sem aplicar —
      // nada de linha fantasma grudada entre os dedos.
      _pendingTextPoint = null;
      _pendingShapePoint = null;
      _beginTwoFingerGesture();
      return;
    }
    if (_twoFingerGesture || _activePointer != null) return;
    _activePointer = event.pointer;
    // O Listener fica FORA do InteractiveViewer, então localPosition
    // está em coordenadas da tela: toScene() converte para a cena.
    final point = _transformationController.toScene(event.localPosition);
    if (_eyedropper) {
      _pickColorAt(point);
      return;
    }
    if (_shapesPanelOpen) {
      // Com Formas aberto, a folha não executa a ferramenta
      // anterior. A forma só entra ao soltar um dedo: com
      // dois dedos a pinça navega, igual ao Texto.
      if (_pendingShapeKind != null) _pendingShapePoint = point;
      return;
    }
    switch (_tool) {
      case _FolhaTool.pan:
        break;
      case _FolhaTool.pen:
        _currentPoints = [point];
        setState(() {});
        break;
      case _FolhaTool.eraser:
        _erasingGesturePushed = false;
        _lastErasePoint = null;
        _eraseAt(point);
        break;
      case _FolhaTool.select:
        _selectPointerDown(point);
        break;
      case _FolhaTool.text:
        // Só cria o texto ao soltar o dedo: com dois dedos a
        // pinça navega, sem abrir o editor no meio do gesto.
        _pendingTextPoint = point;
        break;
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_pointers.containsKey(event.pointer)) {
      _pointers[event.pointer] = event.localPosition;
    }
    if (_twoFingerGesture) {
      _updateTwoFingerGesture();
      return;
    }
    if (event.pointer != _activePointer) return;
    final point = _transformationController.toScene(event.localPosition);
    switch (_tool) {
      case _FolhaTool.pan:
      case _FolhaTool.text:
        break;
      case _FolhaTool.eraser:
        _eraseAt(point);
        break;
      case _FolhaTool.pen:
        if (_currentPoints.isEmpty) break;
        final last = _currentPoints.last;
        final dx = point.dx - last.dx;
        final dy = point.dy - last.dy;
        // Simplificação na entrada: pontos redundantes nem entram no traço.
        if (dx * dx + dy * dy < 4.0 && _currentPoints.length > 1) break;
        setState(() => _currentPoints = [..._currentPoints, point]);
        break;
      case _FolhaTool.select:
        _selectPointerMove(point);
        break;
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (_chromeHidden) {
      _hiddenPointers.remove(event.pointer);
      if (_hiddenPointers.isEmpty) {
        final downPosition = _hiddenTapDownPosition;
        final downTime = _hiddenTapDownTime;
        _hiddenTapDownPosition = null;
        _hiddenTapDownTime = null;
        final now = DateTime.now();
        // Só toque de verdade conta: dedo quase parado e rápido.
        // Arrastar para navegar (pan de um dedo) ou segurar não
        // restaura as ferramentas, e também quebra a sequência.
        final isTap =
            !_hiddenPinch &&
            downPosition != null &&
            downTime != null &&
            (event.localPosition - downPosition).distance <= 18 &&
            now.difference(downTime) <
                const Duration(milliseconds: 350);
        if (isTap) {
          if (_lastCanvasTap != null &&
              now.difference(_lastCanvasTap!) <
                  const Duration(milliseconds: 400)) {
            setState(() => _chromeHidden = false);
            _lastCanvasTap = null;
          } else {
            _lastCanvasTap = now;
          }
        } else {
          _lastCanvasTap = null;
        }
        _hiddenPinch = false;
      }
    }
    _pointers.remove(event.pointer);
    if (_twoFingerGesture) {
      // Só sai do modo dois dedos quando todos soltarem: o dedo que
      // sobra não volta a desenhar no meio do caminho.
      if (_pointers.isEmpty) _twoFingerGesture = false;
      return;
    }
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    if (_shapesPanelOpen && _pendingShapePoint != null) {
      final shapePoint = _pendingShapePoint;
      _pendingShapePoint = null;
      if (_pendingShapeKind != null) {
        _insertShape(_pendingShapeKind!, shapePoint);
      }
      return;
    }
    switch (_tool) {
      case _FolhaTool.pan:
      case _FolhaTool.text:
        final textPoint = _pendingTextPoint;
        _pendingTextPoint = null;
        if (textPoint != null) unawaited(_addTextBoxAt(textPoint));
        return;
      case _FolhaTool.select:
        _endSelectGesture();
        return;
      case _FolhaTool.eraser:
        return;
      case _FolhaTool.pen:
        if (_currentPoints.isEmpty) return;
        final points = simplifyPoints(_currentPoints);
        final stroke = FolhaStroke(
          points: points,
          color: _color,
          width: _width,
        );
        _history.push(_doc);
        setState(() {
          _doc = _doc.copyWith(
            strokes: [..._doc.strokes, stroke],
            order: [...(_doc.order ?? _doc.defaultOrder), stroke.id],
          );
          _currentPoints = const [];
          _dirty = true;
        });
        _scheduleDraftSave();
        return;
    }
  }

  void _onPointerCancel(PointerCancelEvent event) {
    // Sem isto, um gesto cancelado pelo sistema no modo sem
    // ferramentas deixava o ponteiro registrado para sempre e o
    // toque duplo nunca mais restaurava as ferramentas.
    _hiddenPointers.remove(event.pointer);
    if (_hiddenPointers.isEmpty) {
      _hiddenPinch = false;
      _hiddenTapDownPosition = null;
      _hiddenTapDownTime = null;
      _lastCanvasTap = null;
    }
    _pointers.remove(event.pointer);
    if (_twoFingerGesture) {
      if (_pointers.isEmpty) _twoFingerGesture = false;
      return;
    }
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    setState(() => _currentPoints = const []);
    // Gesto cancelado no meio: mantém o que já foi aplicado (como no
    // fim do gesto) e limpa o estado do gesto.
    _endSelectGesture();
  }

  /// Início do gesto de dois dedos: cancela o gesto de um dedo em
  /// curso (traço não confirmado é descartado; seleção em arraste
  /// volta ao documento do início do arraste) e guarda o ponto de
  /// partida (meio, distância e matriz) para o pan/pinça.
  void _beginTwoFingerGesture() {
    _twoFingerGesture = true;
    _activePointer = null;
    if (_currentPoints.isNotEmpty || _lassoPoints.isNotEmpty) {
      setState(() {
        _currentPoints = const [];
        _lassoPoints = const [];
      });
    }
    if (_dragKind != _DragKind.none && _dragStartDoc != null) {
      // Arrastar seleção interrompido: desfaz o movimento parcial
      // (o estado empilhado no histórico continua válido para o
      // desfazer, como num gesto comum).
      setState(() => _doc = _dragStartDoc!);
    }
    _dragKind = _DragKind.none;
    _dragStartDoc = null;
    _dragPushed = false;
    _dragElementId = null;
    _dragStartPositions = {};
    final points = _pointers.values.toList();
    _twoFingerStartMidpoint = (points[0] + points[1]) / 2;
    _twoFingerStartDistance = (points[0] - points[1]).distance;
    _twoFingerStartMatrix = _transformationController.value.clone();
  }

  /// Pan + pinça: a matriz nova leva o meio inicial para o meio
  /// atual, escalando pela razão das distâncias (zoom limitado à
  /// mesma faixa do modo Mover, 0,2–5).
  void _updateTwoFingerGesture() {
    if (_pointers.length < 2) return;
    final points = _pointers.values.toList();
    final midpoint = (points[0] + points[1]) / 2;
    final distance = (points[0] - points[1]).distance;
    var scale = _twoFingerStartDistance > 0
        ? distance / _twoFingerStartDistance
        : 1.0;
    final currentScale = _twoFingerStartMatrix.getMaxScaleOnAxis();
    final targetScale = (currentScale * scale).clamp(0.1, 10.0);
    scale = currentScale > 0 ? targetScale / currentScale : 1.0;
    final matrix = Matrix4.identity()
      ..translateByDouble(midpoint.dx, midpoint.dy, 0, 1)
      ..scaleByDouble(scale, scale, scale, 1)
      ..translateByDouble(
        -_twoFingerStartMidpoint.dx,
        -_twoFingerStartMidpoint.dy,
        0,
        1,
      )
      ..multiply(_twoFingerStartMatrix);
    _transformationController.value = matrix;
  }

  /// Borracha: remove os traços tocados. Um gesto empilha um único
  /// estado de desfazer (no primeiro traço apagado), então desfazer
  /// restaura tudo o que um arraste apagou.
  /// - Modo "Só a parte" ([_EraserMode.partial]): apaga só o pedaço
  ///   por onde a borracha passou — o traço é cortado ali e os
  ///   pedaços que sobraram continuam no lugar.
  /// - Modo "Tudo" ([_EraserMode.whole]): apaga o traço inteiro que
  ///   a borracha tocar.
  /// A borracha só apaga traços de caneta; texto e imagem se apagam
  /// pela seleção (toque com Selecionar e depois "Excluir").
  void _eraseAt(ui.Offset point) {
    // A borracha usa o mesmo tamanho do lápis. No modo "Só a
    // parte", o tanto apagado acompanha a espessura exatamente:
    // raio = metade da espessura escolhida, sem mínimo — fino
    // apaga pouco, grosso apaga muito. No modo "Tudo", um mínimo
    // de 4 mantém o toque alcançável nos tamanhos finos, já que
    // ali basta encostar no traço para apagá-lo inteiro.
    final tolerance = _eraserMode == _EraserMode.partial
        ? _width / 2
        : math.max(4.0, _width / 2);
    // O dedo anda entre um evento e outro: apagar só nos pontos
    // dos eventos deixava buracos ("hora apaga, hora não"),
    // principalmente com borracha fina e movimento rápido.
    // Apaga ao longo de todo o caminho desde o último ponto,
    // em passos menores que o raio da borracha.
    final from = _lastErasePoint ?? point;
    _lastErasePoint = point;
    final distance = (point - from).distance;
    final step = math.max(1.0, tolerance / 2);
    final steps = math.max(1, (distance / step).ceil());
    final samples = [
      for (var i = 0; i <= steps; i++)
        ui.Offset.lerp(from, point, i / steps)!,
    ];

    if (_eraserMode == _EraserMode.whole) {
      // Apagar componente: some o item inteiro tocado (traço,
      // texto, imagem, forma; grupo vai junto).
      final hitIds = <String>{};
      for (final sample in samples) {
        final hit = _elementIdAt(sample);
        if (hit != null) hitIds.addAll(_doc.expandGroups({hit}));
      }
      if (hitIds.isEmpty) return;
      if (!_erasingGesturePushed) {
        _history.push(_doc);
        _erasingGesturePushed = true;
      }
      setState(() {
        _doc = _doc.copyWith(
          strokes: _doc.strokes.where((s) => !hitIds.contains(s.id)).toList(),
          texts: _doc.texts.where((t) => !hitIds.contains(t.id)).toList(),
          images: _doc.images.where((i) => !hitIds.contains(i.id)).toList(),
          shapes: _doc.shapes.where((f) => !hitIds.contains(f.id)).toList(),
          groups: _doc.groups
              .where((g) => !g.memberIds.any(hitIds.contains))
              .toList(),
          order: _doc.orderWithout(hitIds),
        );
        _selectedIds = _selectedIds.difference(hitIds);
        _dirty = true;
      });
      _scheduleDraftSave();
      return;
    }

    // Só uma parte: o risco do dedo (curva incluída) fica
    // guardado nos traços que ele alcança e é recortado na
    // pintura — sulco fino em curva dentro de traço grosso
    // segue a curva, sem comer extremidade nem quina.
    var changed = false;
    final strokes = <FolhaStroke>[];
    for (final stroke in _doc.strokes) {
      final reached = samples.any(
        (sample) => strokeHitByPoint(stroke, sample, tolerance),
      );
      if (!reached) {
        strokes.add(stroke);
        continue;
      }
      changed = true;
      final erasures = [...stroke.erasures];
      final last = erasures.isEmpty ? null : erasures.last;
      if (last != null &&
          last.radius == tolerance &&
          last.points.isNotEmpty &&
          (last.points.last - from).distance < 0.001) {
        erasures[erasures.length - 1] = FolhaErasePath(
          points: [...last.points, point],
          radius: tolerance,
        );
      } else {
        erasures.add(
          FolhaErasePath(points: [from, point], radius: tolerance),
        );
      }
      strokes.add(stroke.copyWith(erasures: erasures));
    }
    if (!changed) return;
    if (!_erasingGesturePushed) {
      _history.push(_doc);
      _erasingGesturePushed = true;
    }
    setState(() {
      _doc = _doc.copyWith(strokes: strokes);
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _undo() {
    final previous = _history.undo(_doc);
    if (previous == null) return;
    setState(() {
      _doc = previous;
      // A seleção pode apontar para elementos que o desfazer removeu.
      _selectedIds = _selectedIds.where(_doc.hasElement).toSet();
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _redo() {
    final next = _history.redo(_doc);
    if (next == null) return;
    setState(() {
      _doc = next;
      _selectedIds = _selectedIds.where(_doc.hasElement).toSet();
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  // ---------------------------------------------------------------
  // Seleção (toque / laço), mover, redimensionar, girar
  // ---------------------------------------------------------------

  bool _hitText(FolhaTextBox box, ui.Offset point) =>
      textBoxBounds(box).inflate(4).contains(point);

  bool _hitImage(FolhaImage image, ui.Offset point) {
    final local = _rotateOffset(point - imageCenter(image), -image.rotation);
    return local.dx.abs() <= image.width / 2 + 4 &&
        local.dy.abs() <= image.height / 2 + 4;
  }

  bool _hitShape(FolhaShape shape, ui.Offset point) {
    final local = _rotateOffset(point - shapeCenter(shape), -shape.rotation);
    final tol = 8 + shape.strokeWidth / 2;
    return switch (shape.kind) {
      FolhaShapeKind.line =>
        local.dx.abs() <= shape.width / 2 + tol && local.dy.abs() <= tol,
      FolhaShapeKind.circle =>
        (local.dx * local.dx) /
                    ((shape.width / 2 + tol) * (shape.width / 2 + tol)) +
                (local.dy * local.dy) /
                    ((shape.height / 2 + tol) * (shape.height / 2 + tol)) <=
            1,
      FolhaShapeKind.triangle || FolhaShapeKind.square =>
        local.dx.abs() <= shape.width / 2 + tol &&
            local.dy.abs() <= shape.height / 2 + tol,
    };
  }

  /// Id do elemento mais à frente sob [point] (traços, textos,
  /// imagens e formas), ou null.
  String? _elementIdAt(ui.Offset point) {
    for (final element in _doc.orderedElements.reversed) {
      if (element is FolhaTextElement) {
        if (_hitText(element.box, point)) return element.box.id;
      } else if (element is FolhaImageElement) {
        if (_hitImage(element.image, point)) return element.image.id;
      } else if (element is FolhaShapeElement) {
        if (_hitShape(element.shape, point)) return element.shape.id;
      } else if (element is FolhaStrokeElement) {
        if (strokeHitByPoint(element.stroke, point, 8)) {
          return element.stroke.id;
        }
      }
    }
    return null;
  }

  /// Alça de seleção sob [point] (só para seleção única), ou null.
  _SelectionHandle? _handleAt(ui.Offset point, String id) {
    final radius = _handleRadius;
    if (_selectedIds.length > 1) {
      final rect = _selectionBounds;
      if (rect == null) return null;
      if ((point - rect.bottomRight).distance <= radius) {
        return _SelectionHandle.resize;
      }
      if ((point - rect.centerRight).distance <= radius) {
        return _SelectionHandle.stretchH;
      }
      if ((point - rect.bottomCenter).distance <= radius) {
        return _SelectionHandle.stretchV;
      }
      final rotate = rect.topCenter + ui.Offset(0, -(radius * 2 + 8));
      if ((point - rotate).distance <= radius) {
        return _SelectionHandle.rotate;
      }
      return null;
    }
    final element = _doc.elementById(id);
    if (element is FolhaTextElement) {
      final box = element.box;
      final rect = textBoxBounds(box);
      ui.Offset corner(double sx, double sy) =>
          rect.center +
          _rotateOffset(
            ui.Offset(sx * rect.width / 2, sy * rect.height / 2),
            box.rotation,
          );
      if ((point - corner(1, 1)).distance <= radius) {
        return _SelectionHandle.resize;
      }
      if ((point - corner(1, 0)).distance <= radius) {
        return _SelectionHandle.stretchH;
      }
      if ((point - corner(0, 1)).distance <= radius) {
        return _SelectionHandle.stretchV;
      }
      final rotate =
          corner(0, -1) +
          _rotateOffset(ui.Offset(0, -(radius * 2 + 8)), box.rotation);
      if ((point - rotate).distance <= radius) {
        return _SelectionHandle.rotate;
      }
      return null;
    }
    if (element is FolhaImageElement) {
      final image = element.image;
      if ((point - _imageCorner(image, 1, 1)).distance <= radius) {
        return _SelectionHandle.resize;
      }
      if ((point - _imageCorner(image, 1, 0)).distance <= radius) {
        return _SelectionHandle.stretchH;
      }
      if ((point - _imageCorner(image, 0, 1)).distance <= radius) {
        return _SelectionHandle.stretchV;
      }
      final rotate = _rotateHandlePosition(image, radius * 2 + 8);
      if ((point - rotate).distance <= radius) {
        return _SelectionHandle.rotate;
      }
      return null;
    }
    if (element is FolhaStrokeElement) {
      final rect = element.stroke.bounds;
      if ((point - rect.bottomRight).distance <= radius) {
        return _SelectionHandle.resize;
      }
      if ((point - rect.centerRight).distance <= radius) {
        return _SelectionHandle.stretchH;
      }
      if ((point - rect.bottomCenter).distance <= radius) {
        return _SelectionHandle.stretchV;
      }
      final rotate =
          rect.topCenter + ui.Offset(0, -(radius * 2 + 8));
      if ((point - rotate).distance <= radius) {
        return _SelectionHandle.rotate;
      }
      return null;
    }
    if (element is FolhaShapeElement) {
      final shape = element.shape;
      if (shape.kind == FolhaShapeKind.line) {
        final (a, b) = _lineEndpoints(shape);
        if ((point - a).distance <= radius) {
          return _SelectionHandle.endpointA;
        }
        if ((point - b).distance <= radius) {
          return _SelectionHandle.endpointB;
        }
        return null;
      }
      if ((point - _shapeCorner(shape, 1, 1)).distance <= radius) {
        return _SelectionHandle.resize;
      }
      if ((point - _shapeCorner(shape, 1, 0)).distance <= radius) {
        return _SelectionHandle.stretchH;
      }
      // Linha reta não tem altura para esticar: sem alça vertical
      // (o redimensionar dela já trava a altura do mesmo jeito).
      if (shape.kind != FolhaShapeKind.line &&
          (point - _shapeCorner(shape, 0, 1)).distance <= radius) {
        return _SelectionHandle.stretchV;
      }
      final rotate = _shapeRotateHandlePosition(shape, radius * 2 + 8);
      if ((point - rotate).distance <= radius) {
        return _SelectionHandle.rotate;
      }
      return null;
    }
    return null;
  }

  void _selectPointerDown(ui.Offset point) {
    // 1. Alças da seleção única.
    if (_selectedIds.isNotEmpty) {
      final handle = _handleAt(point, _selectedIds.first);
      if (handle != null) {
        _beginHandleGesture(handle, _selectedIds.first, point);
        return;
      }
    }
    // Lista funcional: tocar no quadradinho marca/desmarca.
    final hitForCheck = _elementIdAt(point);
    if (hitForCheck != null) {
      final box = _firstWhereOrNull(_doc.texts, (t) => t.id == hitForCheck);
      if (box != null && isFolhaChecklist(box.text)) {
        final local = point - box.position;
        if (local.dx >= 0 && local.dx <= box.fontSize * 1.2) {
          final index = (local.dy / (box.fontSize * 1.4)).floor();
          final lines = box.text.trim().split('\n');
          if (index >= 0 && index < lines.length) {
            final line = lines[index].trim();
            final checked = line[3] == 'x' || line[3] == 'X';
            lines[index] =
                '- [${checked ? ' ' : 'x'}] ${line.substring(6)}';
            _history.push(_doc);
            setState(() {
              _doc = _doc.copyWith(
                texts: _doc.texts
                    .map(
                      (t) => t.id == box.id
                          ? FolhaTextBox(
                              id: t.id,
                              position: t.position,
                              text: lines.join('\n'),
                              fontSize: t.fontSize,
                              color: t.color,
                              width: t.width,
                              opacity: t.opacity,
                      rotation: t.rotation,
                      scaleX: t.scaleX,
                      scaleY: t.scaleY,
                            )
                          : t,
                    )
                    .toList(),
              );
              _selectedIds = {box.id};
              _dirty = true;
            });
            _scheduleDraftSave();
            return;
          }
        }
      }
    }
    // 2. Toque num elemento: seleciona (e começa a mover).
    final hitId = _elementIdAt(point);
    if (hitId != null) {
      if (!_selectedIds.contains(hitId)) {
        setState(() => _selectedIds = _doc.expandGroups({hitId}));
      }
      _beginMoveGesture(point);
      return;
    }
    // 3. Espaço vazio: limpa a seleção e começa o laço.
    setState(() {
      _selectedIds = {};
      _lassoPoints = [point];
    });
  }

  void _selectPointerMove(ui.Offset point) {
    switch (_dragKind) {
      case _DragKind.none:
        // Laço em curso.
        if (_lassoPoints.isNotEmpty) {
          final last = _lassoPoints.last;
          if ((point - last).distanceSquared >= 16) {
            setState(() => _lassoPoints = [..._lassoPoints, point]);
          }
        }
        break;
      case _DragKind.move:
        final delta = point - _dragStart;
        if (!_dragPushed && delta.distance < 2) break;
        _applyMove(delta);
        break;
      case _DragKind.resize:
        _applyResize(point);
        break;
      case _DragKind.rotate:
        _applyRotate(point);
        break;
      case _DragKind.stretchH:
        _applyStretch(point, horizontal: true);
        break;
      case _DragKind.stretchV:
        _applyStretch(point, horizontal: false);
        break;
      case _DragKind.endpointA:
        _applyEndpoint(point, first: true);
        break;
      case _DragKind.endpointB:
        _applyEndpoint(point, first: false);
        break;
    }
  }

  void _beginMoveGesture(ui.Offset point) {
    _dragKind = _DragKind.move;
    _dragStart = point;
    _dragStartDoc = _doc;
    _dragPushed = false;
    _dragStartPositions = {
      for (final t in _doc.texts)
        if (_selectedIds.contains(t.id)) t.id: t.position,
      for (final i in _doc.images)
        if (_selectedIds.contains(i.id)) i.id: i.position,
      for (final f in _doc.shapes)
        if (_selectedIds.contains(f.id)) f.id: f.position,
      for (final t in _doc.strokes)
        if (_selectedIds.contains(t.id)) t.id: t.bounds.topLeft,
    };
  }

  void _beginHandleGesture(
    _SelectionHandle handle,
    String id,
    ui.Offset point,
  ) {
    _dragStart = point;
    _dragStartDoc = _doc;
    _dragPushed = false;
    _dragElementId = id;
    if (handle == _SelectionHandle.endpointA ||
        handle == _SelectionHandle.endpointB) {
      _dragKind = handle == _SelectionHandle.endpointA
          ? _DragKind.endpointA
          : _DragKind.endpointB;
    } else if (handle == _SelectionHandle.resize ||
        handle == _SelectionHandle.stretchH ||
        handle == _SelectionHandle.stretchV) {
      _dragKind = switch (handle) {
        _SelectionHandle.stretchH => _DragKind.stretchH,
        _SelectionHandle.stretchV => _DragKind.stretchV,
        _ => _DragKind.resize,
      };
      final element = _doc.elementById(id);
      if (_selectedIds.length > 1 && _selectionBounds != null) {
        final rect = _selectionBounds!;
        _dragCenter = rect.center;
        _dragStartDistance = (point - _dragCenter).distance;
        _dragStartWidth = rect.width;
        _dragStartHeight = rect.height;
      } else if (element is FolhaImageElement) {
        final image = element.image;
        _dragCenter = imageCenter(image);
        _dragStartDistance = (point - _dragCenter).distance;
        _dragStartWidth = image.width;
        _dragStartHeight = image.height;
      } else if (element is FolhaShapeElement) {
        final shape = element.shape;
        _dragCenter = shapeCenter(shape);
        _dragStartDistance = (point - _dragCenter).distance;
        _dragStartWidth = shape.width;
        _dragStartHeight = shape.height;
      } else if (element is FolhaStrokeElement) {
        final rect = element.stroke.bounds;
        _dragCenter = rect.center;
        _dragStartDistance = (point - _dragCenter).distance;
        _dragStartWidth = rect.width;
        _dragStartHeight = rect.height;
      } else if (element is FolhaTextElement) {
        final box = element.box;
        final rect = textBoxBounds(box);
        _dragCenter = rect.center;
        _dragStartDistance = (point - _dragCenter).distance;
        _dragStartWidth = rect.width;
        _dragStartHeight = rect.height;
      }
    } else {
      _dragKind = _DragKind.rotate;
      final element = _doc.elementById(id);
      if (_selectedIds.length > 1 && _selectionBounds != null) {
        _dragCenter = _selectionBounds!.center;
        _dragStartAngle = math.atan2(
          point.dy - _dragCenter.dy,
          point.dx - _dragCenter.dx,
        );
        _dragStartRotation = 0;
      } else if (element is FolhaImageElement) {
        final image = element.image;
        _dragCenter = imageCenter(image);
        _dragStartAngle = math.atan2(
          point.dy - _dragCenter.dy,
          point.dx - _dragCenter.dx,
        );
        _dragStartRotation = image.rotation;
      } else if (element is FolhaShapeElement) {
        final shape = element.shape;
        _dragCenter = shapeCenter(shape);
        _dragStartAngle = math.atan2(
          point.dy - _dragCenter.dy,
          point.dx - _dragCenter.dx,
        );
        _dragStartRotation = shape.rotation;
      } else if (element is FolhaTextElement) {
        _dragCenter = textBoxBounds(element.box).center;
        _dragStartAngle = math.atan2(
          point.dy - _dragCenter.dy,
          point.dx - _dragCenter.dx,
        );
        _dragStartRotation = element.box.rotation;
      } else if (element is FolhaStrokeElement) {
        _dragCenter = element.stroke.bounds.center;
        _dragStartAngle = math.atan2(
          point.dy - _dragCenter.dy,
          point.dx - _dragCenter.dx,
        );
        _dragStartRotation = 0;
      }
    }
  }

  /// Empilha o documento do início do gesto no desfazer, uma única
  /// vez por gesto (no primeiro movimento real).
  void _pushGestureOnce() {
    if (_dragPushed) return;
    final start = _dragStartDoc;
    if (start == null) return;
    _history.push(start);
    _dragPushed = true;
  }

  void _applyMove(ui.Offset delta) {
    final start = _dragStartDoc;
    if (start == null) return;
    _pushGestureOnce();
    setState(() {
      _doc = start.copyWith(
        strokes: start.strokes
            .map(
              (t) => _dragStartPositions.containsKey(t.id)
                  ? t.transformed((p) => p + delta)
                  : t,
            )
            .toList(),
        texts: start.texts
            .map(
              (t) => _dragStartPositions.containsKey(t.id)
                  ? FolhaTextBox(
                      position: _dragStartPositions[t.id]! + delta,
                      text: t.text,
                      fontSize: t.fontSize,
                      color: t.color,
                      width: t.width,
                      id: t.id,
                      opacity: t.opacity,
                      rotation: t.rotation,
                      scaleX: t.scaleX,
                      scaleY: t.scaleY,
                    )
                  : t,
            )
            .toList(),
        images: start.images
            .map(
              (i) => _dragStartPositions.containsKey(i.id)
                  ? FolhaImage(
                      fileName: i.fileName,
                      position: _dragStartPositions[i.id]! + delta,
                      width: i.width,
                      height: i.height,
                      rotation: i.rotation,
                      id: i.id,
                      opacity: i.opacity,
                    )
                  : i,
            )
            .toList(),
        shapes: start.shapes
            .map(
              (f) => _dragStartPositions.containsKey(f.id)
                  ? f.copyWith(
                      position: _dragStartPositions[f.id]! + delta,
                    )
                  : f,
            )
            .toList(),
      );
      _dirty = true;
    });
  }

  /// Arrastar uma extremidade da linha reta: a outra fica fixa,
  /// comprimento e orientação seguem os dois pontos.
  void _applyEndpoint(ui.Offset point, {required bool first}) {
    final start = _dragStartDoc;
    final id = _dragElementId;
    if (start == null || id == null) return;
    final shape = _firstWhereOrNull(start.shapes, (f) => f.id == id);
    if (shape == null || shape.kind != FolhaShapeKind.line) return;
    final (a, b) = _lineEndpoints(shape);
    final fixed = first ? b : a;
    final moving = point;
    final length = math.max(20.0, (moving - fixed).distance);
    final center = ui.Offset(
      (fixed.dx + moving.dx) / 2,
      (fixed.dy + moving.dy) / 2,
    );
    final rotation = math.atan2(
      (first ? fixed.dy - moving.dy : moving.dy - fixed.dy),
      (first ? fixed.dx - moving.dx : moving.dx - fixed.dx),
    );
    _pushGestureOnce();
    setState(() {
      _doc = start.copyWith(
        shapes: start.shapes
            .map(
              (f) => f.id == id
                  ? f.copyWith(
                      position: ui.Offset(
                        center.dx - length / 2,
                        center.dy - f.height / 2,
                      ),
                      width: length,
                      rotation: rotation,
                    )
                  : f,
            )
            .toList(),
      );
      _dirty = true;
    });
  }

  /// Transforma todos os itens selecionados (grupo ou vários)
  /// em torno do centro da seleção: redimensionar, esticar e
  /// rotacionar o conjunto como um único componente.
  void _transformSelection(
    FolhaDocument start,
    ui.Offset Function(ui.Offset) fn, {
    double scaleX = 1,
    double scaleY = 1,
    double rotationDelta = 0,
  }) {
    bool selected(String id) => _selectedIds.contains(id);
    setState(() {
      _doc = start.copyWith(
        strokes: start.strokes
            .map(
              (t) => selected(t.id)
                  ? t.transformed(fn, width: t.width * scaleX)
                  : t,
            )
            .toList(),
        texts: start.texts
            .map(
              (t) => selected(t.id)
                  ? FolhaTextBox(
                      id: t.id,
                      position: fn(t.position),
                      text: t.text,
                      fontSize: t.fontSize * scaleY,
                      color: t.color,
                      width: t.width == null ? null : t.width! * scaleX,
                      opacity: t.opacity,
                      rotation: t.rotation,
                      scaleX: t.scaleX,
                      scaleY: t.scaleY,
                    )
                  : t,
            )
            .toList(),
        images: start.images
            .map((i) {
              if (!selected(i.id)) return i;
              final center = fn(imageCenter(i));
              final w = i.width * scaleX;
              final h = i.height * scaleY;
              return FolhaImage(
                id: i.id,
                fileName: i.fileName,
                position: ui.Offset(center.dx - w / 2, center.dy - h / 2),
                width: w,
                height: h,
                rotation: i.rotation + rotationDelta,
                opacity: i.opacity,
              );
            })
            .toList(),
        shapes: start.shapes
            .map((f) {
              if (!selected(f.id)) return f;
              final center = fn(shapeCenter(f));
              final w = f.width * scaleX;
              final h = f.height * scaleY;
              return f.copyWith(
                position: ui.Offset(center.dx - w / 2, center.dy - h / 2),
                width: w,
                height: h,
                rotation: f.rotation + rotationDelta,
              );
            })
            .toList(),
      );
      _dirty = true;
    });
  }

  void _applyResize(ui.Offset point) {
    final start = _dragStartDoc;
    final id = _dragElementId;
    if (start == null || id == null) return;
    if (_selectedIds.length > 1) {
      if (_dragStartDistance <= 0) return;
      final scale = ((point - _dragCenter).distance / _dragStartDistance)
          .clamp(0.05, 50.0);
      if (!_dragPushed && (scale - 1).abs() < 0.01) return;
      _pushGestureOnce();
      _transformSelection(
        start,
        (p) => _dragCenter + (p - _dragCenter) * scale,
        scaleX: scale,
        scaleY: scale,
      );
      return;
    }
    final stroke = _firstWhereOrNull(start.strokes, (t) => t.id == id);
    if (stroke != null) {
      if (_dragStartDistance <= 0) return;
      final scale = ((point - _dragCenter).distance / _dragStartDistance)
          .clamp(0.05, 50.0);
      if (!_dragPushed && (scale - 1).abs() < 0.01) return;
      _pushGestureOnce();
      setState(() {
        _doc = start.copyWith(
          strokes: start.strokes
              .map(
                (t) => t.id == id
                    ? t.transformed(
                        (p) => _dragCenter + (p - _dragCenter) * scale,
                        width: t.width * scale,
                      )
                    : t,
              )
              .toList(),
        );
        _dirty = true;
      });
      return;
    }
    final image = _firstWhereOrNull(start.images, (i) => i.id == id);
    if (image != null) {
      // Imagem: escala proporcional ao centro (a alça afasta/aproxima
      // do centro).
      if (_dragStartDistance <= 0) return;
      final scale = ((point - _dragCenter).distance / _dragStartDistance)
          .clamp(0.05, 50.0);
      final newWidth = math.max(20.0, _dragStartWidth * scale);
      final newHeight = math.max(20.0, _dragStartHeight * scale);
      if (!_dragPushed && (newWidth - _dragStartWidth).abs() < 1) return;
      _pushGestureOnce();
      setState(() {
        _doc = start.copyWith(
          images: start.images
              .map(
                (i) => i.id == id
                    ? FolhaImage(
                        fileName: i.fileName,
                        position: ui.Offset(
                          _dragCenter.dx - newWidth / 2,
                          _dragCenter.dy - newHeight / 2,
                        ),
                        width: newWidth,
                        height: newHeight,
                        rotation: i.rotation,
                        id: i.id,
                      opacity: i.opacity,
                      )
                    : i,
              )
              .toList(),
        );
        _dirty = true;
      });
      return;
    }
    final shape = _firstWhereOrNull(start.shapes, (f) => f.id == id);
    if (shape != null) {
      // Forma: redimensionar na diagonal é proporcional, igual
      // ao da imagem (largura e altura crescem juntas, a partir
      // do centro). Esticar livre continua nas alças do meio.
      if (_dragStartDistance <= 0) return;
      final scale = ((point - _dragCenter).distance / _dragStartDistance)
          .clamp(0.05, 50.0);
      final newWidth = math.max(20.0, _dragStartWidth * scale);
      final newHeight = math.max(20.0, _dragStartHeight * scale);
      if (!_dragPushed && (newWidth - _dragStartWidth).abs() < 1) return;
      _pushGestureOnce();
      setState(() {
        _doc = start.copyWith(
          shapes: start.shapes
              .map(
                (f) => f.id == id
                    ? f.copyWith(
                        position: ui.Offset(
                          _dragCenter.dx - newWidth / 2,
                          _dragCenter.dy - newHeight / 2,
                        ),
                        width: newWidth,
                        height: newHeight,
                      )
                    : f,
              )
              .toList(),
        );
        _dirty = true;
      });
      return;
    }
    final text = _firstWhereOrNull(start.texts, (t) => t.id == id);
    if (text == null) return;
    // Texto igual à imagem: diagonal proporcional (fonte e
    // largura crescem juntas, centro fixo).
    if (_dragStartDistance <= 0) return;
    final scale = ((point - _dragCenter).distance / _dragStartDistance)
        .clamp(0.05, 50.0);
    if (!_dragPushed && (scale - 1).abs() < 0.01) return;
    _pushGestureOnce();
    setState(() {
      _doc = start.copyWith(
        texts: start.texts
            .map(
              (t) => t.id == id
                  ? FolhaTextBox(
                      position: ui.Offset(
                        _dragCenter.dx - _dragStartWidth * scale / 2,
                        _dragCenter.dy - _dragStartHeight * scale / 2,
                      ),
                      text: t.text,
                      fontSize: t.fontSize * scale,
                      color: t.color,
                      width: _dragStartWidth * scale,
                      id: t.id,
                      opacity: t.opacity,
                      rotation: t.rotation,
                      scaleX: t.scaleX,
                      scaleY: t.scaleY,
                    )
                  : t,
            )
            .toList(),
      );
      _dirty = true;
    });
  }

  /// Esticar só na horizontal ou só na vertical (alças do meio
  /// das bordas direita/inferior), centro fixo.
  void _applyStretch(ui.Offset point, {required bool horizontal}) {
    final start = _dragStartDoc;
    final id = _dragElementId;
    if (start == null || id == null) return;
    if (_selectedIds.length > 1) {
      final local = point - _dragCenter;
      final scaleX = horizontal
          ? (local.dx.abs() * 2 / _dragStartWidth).clamp(0.05, 50.0)
          : 1.0;
      final scaleY = horizontal
          ? 1.0
          : (local.dy.abs() * 2 / _dragStartHeight).clamp(0.05, 50.0);
      _pushGestureOnce();
      _transformSelection(
        start,
        (p) => ui.Offset(
          _dragCenter.dx + (p.dx - _dragCenter.dx) * scaleX,
          _dragCenter.dy + (p.dy - _dragCenter.dy) * scaleY,
        ),
        scaleX: scaleX,
        scaleY: scaleY,
      );
      return;
    }
    final stroke = _firstWhereOrNull(start.strokes, (t) => t.id == id);
    if (stroke != null) {
      final local = point - _dragCenter;
      final scaleX = horizontal
          ? (local.dx.abs() * 2 / _dragStartWidth).clamp(0.05, 50.0)
          : 1.0;
      final scaleY = horizontal
          ? 1.0
          : (local.dy.abs() * 2 / _dragStartHeight).clamp(0.05, 50.0);
      _pushGestureOnce();
      setState(() {
        _doc = start.copyWith(
          strokes: start.strokes
              .map(
                (t) => t.id == id
                    ? t.transformed(
                        (p) => ui.Offset(
                          _dragCenter.dx + (p.dx - _dragCenter.dx) * scaleX,
                          _dragCenter.dy + (p.dy - _dragCenter.dy) * scaleY,
                        ),
                      )
                    : t,
              )
              .toList(),
        );
        _dirty = true;
      });
      return;
    }
    final text = _firstWhereOrNull(start.texts, (t) => t.id == id);
    if (text != null) {
      // Achatar/alongar texto: horizontal muda a largura,
      // vertical muda o tamanho da fonte, centro fixo.
      final local = _rotateOffset(point - _dragCenter, -text.rotation);
      final scaleX = horizontal
          ? (local.dx.abs() * 2 / _dragStartWidth).clamp(0.05, 50.0)
          : 1.0;
      final scaleY = horizontal
          ? 1.0
          : (local.dy.abs() * 2 / _dragStartHeight).clamp(0.05, 50.0);
      _pushGestureOnce();
      setState(() {
        _doc = start.copyWith(
          texts: start.texts
              .map(
                (t) => t.id == id
                    ? FolhaTextBox(
                        position: ui.Offset(
                          _dragCenter.dx - _dragStartWidth * scaleX / 2,
                          _dragCenter.dy - _dragStartHeight * scaleY / 2,
                        ),
                        text: t.text,
                        fontSize: t.fontSize,
                        color: t.color,
                        width: t.width,
                        id: t.id,
                        opacity: t.opacity,
                        rotation: t.rotation,
                        scaleX: t.scaleX * scaleX,
                        scaleY: t.scaleY * scaleY,
                      )
                    : t,
              )
              .toList(),
        );
        _dirty = true;
      });
      return;
    }
    final image = _firstWhereOrNull(start.images, (i) => i.id == id);
    final shape = _firstWhereOrNull(start.shapes, (f) => f.id == id);
    if (image == null && shape == null) return;
    final rotation = image?.rotation ?? shape!.rotation;
    final local = _rotateOffset(point - _dragCenter, -rotation);
    final newWidth = horizontal
        ? math.max(20.0, local.dx.abs() * 2)
        : _dragStartWidth;
    // Linha reta: altura travada também aqui, como no redimensionar.
    final newHeight = horizontal || shape?.kind == FolhaShapeKind.line
        ? _dragStartHeight
        : math.max(20.0, local.dy.abs() * 2);
    final changed = horizontal
        ? (newWidth - _dragStartWidth).abs()
        : (newHeight - _dragStartHeight).abs();
    if (!_dragPushed && changed < 1) return;
    _pushGestureOnce();
    setState(() {
      _doc = start.copyWith(
        images: start.images
            .map(
              (i) => i.id == id
                  ? FolhaImage(
                      fileName: i.fileName,
                      position: ui.Offset(
                        _dragCenter.dx - newWidth / 2,
                        _dragCenter.dy - newHeight / 2,
                      ),
                      width: newWidth,
                      height: newHeight,
                      rotation: i.rotation,
                      id: i.id,
                      opacity: i.opacity,
                    )
                  : i,
            )
            .toList(),
        shapes: start.shapes
            .map(
              (f) => f.id == id
                  ? f.copyWith(
                      position: ui.Offset(
                        _dragCenter.dx - newWidth / 2,
                        _dragCenter.dy - newHeight / 2,
                      ),
                      width: newWidth,
                      height: newHeight,
                    )
                  : f,
            )
            .toList(),
      );
      _dirty = true;
    });
  }

  void _applyRotate(ui.Offset point) {
    final start = _dragStartDoc;
    final id = _dragElementId;
    if (start == null || id == null) return;
    final image = _firstWhereOrNull(start.images, (i) => i.id == id);
    final shape = _firstWhereOrNull(start.shapes, (f) => f.id == id);
    final stroke = _firstWhereOrNull(start.strokes, (t) => t.id == id);
    final text = _firstWhereOrNull(start.texts, (t) => t.id == id);
    if (image == null && shape == null && stroke == null && text == null) {
      return;
    }
    final angle = math.atan2(
      point.dy - _dragCenter.dy,
      point.dx - _dragCenter.dx,
    );
    final rotation = _dragStartRotation + (angle - _dragStartAngle);
    if (!_dragPushed && (rotation - _dragStartRotation).abs() < 0.02) return;
    _pushGestureOnce();
    if (_selectedIds.length > 1) {
      _transformSelection(
        start,
        (p) => _dragCenter + _rotateOffset(p - _dragCenter, rotation),
        rotationDelta: rotation,
      );
      return;
    }
    setState(() {
      _doc = start.copyWith(
        images: start.images
            .map(
              (i) => i.id == id
                  ? FolhaImage(
                      fileName: i.fileName,
                      position: i.position,
                      width: i.width,
                      height: i.height,
                      rotation: rotation,
                      id: i.id,
                      opacity: i.opacity,
                    )
                  : i,
            )
            .toList(),
        shapes: start.shapes
            .map((f) => f.id == id ? f.copyWith(rotation: rotation) : f)
            .toList(),
        texts: start.texts
            .map(
              (t) => t.id == id
                  ? FolhaTextBox(
                      position: t.position,
                      text: t.text,
                      fontSize: t.fontSize,
                      color: t.color,
                      width: t.width,
                      id: t.id,
                      opacity: t.opacity,
                      rotation: rotation,
                    )
                  : t,
            )
            .toList(),
        strokes: start.strokes
            .map(
              (t) => t.id == id
                  ? t.transformed(
                      (p) =>
                          _dragCenter +
                          _rotateOffset(p - _dragCenter, rotation),
                    )
                  : t,
            )
            .toList(),
      );
      _dirty = true;
    });
  }

  void _endSelectGesture() {
    if (_lassoPoints.length >= 3) {
      // Fecha o laço e seleciona os elementos com centro dentro dele.
      final polygon = [..._lassoPoints, _lassoPoints.first];
      final inside = <String>{};
      for (final text in _doc.texts) {
        if (_pointInPolygon(textBoxBounds(text).center, polygon)) {
          inside.add(text.id);
        }
      }
      for (final image in _doc.images) {
        if (_pointInPolygon(imageCenter(image), polygon)) {
          inside.add(image.id);
        }
      }
      for (final shape in _doc.shapes) {
        if (_pointInPolygon(shapeCenter(shape), polygon)) {
          inside.add(shape.id);
        }
      }
      for (final stroke in _doc.strokes) {
        if (_pointInPolygon(stroke.bounds.center, polygon)) {
          inside.add(stroke.id);
        }
      }
      setState(() {
        _selectedIds = _doc.expandGroups(inside);
        _lassoPoints = const [];
      });
    } else if (_lassoPoints.isNotEmpty) {
      // Toque curto no vazio: só limpa o laço (a seleção já foi limpa
      // no toque inicial).
      setState(() => _lassoPoints = const []);
    }
    final pushed = _dragPushed;
    _dragKind = _DragKind.none;
    _dragStartDoc = null;
    _dragPushed = false;
    _dragElementId = null;
    _dragStartPositions = {};
    if (pushed) _scheduleDraftSave();
  }

  // ---------------------------------------------------------------
  // Seleção: excluir e z-order
  // ---------------------------------------------------------------

  /// Duplica os itens selecionados (traço, texto, imagem e
  /// forma), deslocados um pouco para não ficarem escondidos
  /// atrás do original; a cópia fica selecionada.
  /// Ajusta a opacidade dos itens selecionados (traço, texto,
  /// imagem e forma), de 0% a 100%.
  Future<void> _editSelectionOpacity() async {
    if (_selectedIds.isEmpty) return;
    double currentOf() {
      for (final element in _doc.orderedElements) {
        if (!_selectedIds.contains(element.id)) continue;
        return switch (element) {
          FolhaStrokeElement(:final stroke) => stroke.opacity,
          FolhaTextElement(:final box) => box.opacity,
          FolhaImageElement(:final image) => image.opacity,
          FolhaShapeElement(:final shape) => shape.opacity,
        };
      }
      return 1;
    }

    var opacity = currentOf();
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => StandardDialog(
          icon: Icons.opacity_outlined,
          title: Text(tr('Opacidade')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${(opacity * 100).round()}%'),
              Slider(
                value: opacity,
                min: 0,
                max: 1,
                onChanged: (v) => setLocal(() => opacity = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Cancelar')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Salvar')),
            ),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    _history.push(_doc);
    setState(() {
      _doc = _doc.copyWith(
        strokes: _doc.strokes
            .map(
              (t) => _selectedIds.contains(t.id)
                  ? FolhaStroke(
                      id: t.id,
                      points: t.points,
                      color: t.color,
                      width: t.width,
                      flatStart: t.flatStart,
                      flatEnd: t.flatEnd,
                      erasures: t.erasures,
                      opacity: opacity,
                    )
                  : t,
            )
            .toList(),
        texts: _doc.texts
            .map(
              (t) => _selectedIds.contains(t.id)
                  ? FolhaTextBox(
                      id: t.id,
                      position: t.position,
                      text: t.text,
                      fontSize: t.fontSize,
                      color: t.color,
                      width: t.width,
                      opacity: opacity,
                    )
                  : t,
            )
            .toList(),
        images: _doc.images
            .map(
              (i) => _selectedIds.contains(i.id)
                  ? FolhaImage(
                      id: i.id,
                      fileName: i.fileName,
                      position: i.position,
                      width: i.width,
                      height: i.height,
                      rotation: i.rotation,
                      opacity: opacity,
                    )
                  : i,
            )
            .toList(),
        shapes: _doc.shapes
            .map(
              (f) => _selectedIds.contains(f.id)
                  ? f.copyWith(opacity: opacity)
                  : f,
            )
            .toList(),
      );
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _duplicateSelection() {
    if (_selectedIds.isEmpty) return;
    const offset = ui.Offset(24, 24);
    final newIds = <String>{};
    final strokes = [..._doc.strokes];
    final texts = [..._doc.texts];
    final images = [..._doc.images];
    final shapes = [..._doc.shapes];
    for (final element in _doc.orderedElements) {
      if (!_selectedIds.contains(element.id)) continue;
      switch (element) {
        case FolhaStrokeElement(:final stroke):
          final copy = stroke.transformed(
            (p) => p + offset,
            id: null,
          );
          // transformed mantém o id sem parâmetro: gera novo.
          final fresh = FolhaStroke(
            points: copy.points,
            color: copy.color,
            width: copy.width,
            flatStart: copy.flatStart,
            flatEnd: copy.flatEnd,
            erasures: copy.erasures,
            opacity: copy.opacity,
          );
          strokes.add(fresh);
          newIds.add(fresh.id);
        case FolhaTextElement(:final box):
          final copy = FolhaTextBox(
            position: box.position + offset,
            text: box.text,
            fontSize: box.fontSize,
            color: box.color,
            width: box.width,
            opacity: box.opacity,
                              rotation: box.rotation,
          );
          texts.add(copy);
          newIds.add(copy.id);
        case FolhaImageElement(:final image):
          final copy = FolhaImage(
            fileName: image.fileName,
            position: image.position + offset,
            width: image.width,
            height: image.height,
            rotation: image.rotation,
            opacity: image.opacity,
          );
          images.add(copy);
          newIds.add(copy.id);
        case FolhaShapeElement(:final shape):
          final copy = FolhaShape(
            kind: shape.kind,
            position: shape.position + offset,
            width: shape.width,
            height: shape.height,
            rotation: shape.rotation,
            strokeColor: shape.strokeColor,
            strokeWidth: shape.strokeWidth,
            fillColor: shape.fillColor,
            opacity: shape.opacity,
          );
          shapes.add(copy);
          newIds.add(copy.id);
      }
    }
    if (newIds.isEmpty) return;
    _history.push(_doc);
    setState(() {
      _doc = _doc.copyWith(
        strokes: strokes,
        texts: texts,
        images: images,
        shapes: shapes,
        order: [...(_doc.order ?? _doc.defaultOrder), ...newIds],
      );
      _selectedIds = newIds;
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  /// Retângulo que contém todos os itens selecionados.
  ui.Rect? get _selectionBounds {
    ui.Rect? bounds;
    void include(ui.Rect rect) {
      bounds = bounds == null ? rect : bounds!.expandToInclude(rect);
    }

    for (final element in _doc.orderedElements) {
      if (!_selectedIds.contains(element.id)) continue;
      switch (element) {
        case FolhaStrokeElement(:final stroke):
          include(stroke.bounds);
        case FolhaTextElement(:final box):
          include(textBoxBounds(box));
        case FolhaImageElement(:final image):
          include(imageBounds(image));
        case FolhaShapeElement(:final shape):
          include(shapeBounds(shape));
      }
    }
    return bounds;
  }

  bool get _selectionIsGroup =>
      _selectedIds.length > 1 &&
      _doc.groups.any(
        (g) =>
            g.memberIds.length == _selectedIds.length &&
            g.memberIds.every(_selectedIds.contains),
      );

  void _groupSelection() {
    if (_selectedIds.length < 2 || _selectionIsGroup) return;
    _history.push(_doc);
    setState(() {
      _doc = _doc.copyWith(
        groups: [
          ..._doc.groups.where(
            (g) => !g.memberIds.any(_selectedIds.contains),
          ),
          FolhaGroup(memberIds: _selectedIds.toList()),
        ],
      );
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _ungroupSelection() {
    final groups = _doc.groups
        .where((g) => g.memberIds.any(_selectedIds.contains))
        .toList();
    if (groups.isEmpty) return;
    _history.push(_doc);
    setState(() {
      _doc = _doc.copyWith(
        groups: _doc.groups.where((g) => !groups.contains(g)).toList(),
      );
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _deleteSelection() {
    if (_selectedIds.isEmpty) return;
    _history.push(_doc);
    final ids = Set.of(_selectedIds);
    setState(() {
      _doc = _doc.copyWith(
        texts: _doc.texts.where((t) => !ids.contains(t.id)).toList(),
        images: _doc.images.where((i) => !ids.contains(i.id)).toList(),
        shapes: _doc.shapes.where((f) => !ids.contains(f.id)).toList(),
        strokes: _doc.strokes.where((t) => !ids.contains(t.id)).toList(),
        groups: _doc.groups
            .map(
              (g) => FolhaGroup(
                id: g.id,
                memberIds: g.memberIds
                    .where((id) => !ids.contains(id))
                    .toList(),
              ),
            )
            .where((g) => g.memberIds.length > 1)
            .toList(),
        order: _doc.orderWithout(ids),
      );
      _selectedIds = {};
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _bringSelectionToFront() {
    if (_selectedIds.isEmpty) return;
    _history.push(_doc);
    final order = _doc.order ?? _doc.defaultOrder;
    final selected = _selectedIds.where(order.contains).toList();
    final missing = _selectedIds.where((id) => !order.contains(id));
    setState(() {
      _doc = _doc.copyWith(
        order: [
          ...order.where((id) => !_selectedIds.contains(id)),
          ...selected,
          ...missing,
        ],
      );
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _sendSelectionToBack() {
    if (_selectedIds.isEmpty) return;
    _history.push(_doc);
    final order = _doc.order ?? _doc.defaultOrder;
    final selected = _selectedIds.where(order.contains).toList();
    final missing = _selectedIds.where((id) => !order.contains(id));
    setState(() {
      _doc = _doc.copyWith(
        order: [
          ...selected,
          ...order.where((id) => !_selectedIds.contains(id)),
          ...missing,
        ],
      );
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  // ---------------------------------------------------------------
  // Caixas de texto
  // ---------------------------------------------------------------

  Future<void> _addTextBoxAt(ui.Offset point) async {
    if (_textMode == _TextMode.list) {
      final items = await showChecklistEditorDialog(context);
      if (items == null || !mounted) return;
      _insertTextContent(point, replaceChecklist('', items));
      return;
    }
    if (_textMode == _TextMode.table) {
      final rows = await showTableEditorDialog(context);
      if (rows == null || !mounted) return;
      _insertTextContent(point, tableToMarkdown(rows));
      return;
    }
    final result = await _showTextEditDialog(
      initialText: '',
      initialFontSize: _textFontSize,
      initialColor: _textColor ?? _color,
      title: tr('Nova caixa de texto'),
    );
    if (result == null || result.text.trim().isEmpty) return;
    if (!mounted) return;
    final box = FolhaTextBox(
      position: point,
      text: result.text,
      fontSize: result.fontSize,
      color: result.color,
    );
    _history.push(_doc);
    setState(() {
      _doc = _doc.copyWith(
        texts: [..._doc.texts, box],
        order: [...(_doc.order ?? _doc.defaultOrder), box.id],
      );
      _selectedIds = {box.id};
      // Acabou de adicionar: cai no modo Selecionar, com o item
      // já selecionado, para arrastar na hora.
      _tool = _FolhaTool.select;
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _insertTextContent(ui.Offset point, String content) {
    if (content.trim().isEmpty) return;
    final box = FolhaTextBox(
      position: point,
      text: content,
      fontSize: _textFontSize,
      color: _textColor ?? _color,
    );
    _history.push(_doc);
    setState(() {
      _doc = _doc.copyWith(
        texts: [..._doc.texts, box],
        order: [...(_doc.order ?? _doc.defaultOrder), box.id],
      );
      _selectedIds = {box.id};
      _tool = _FolhaTool.select;
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _replaceTextContent(FolhaTextBox box, String content) {
    _history.push(_doc);
    setState(() {
      _doc = _doc.copyWith(
        texts: _doc.texts
            .map(
              (t) => t.id == box.id
                  ? FolhaTextBox(
                      id: t.id,
                      position: t.position,
                      text: content,
                      fontSize: t.fontSize,
                      color: t.color,
                      width: t.width,
                      opacity: t.opacity,
                      rotation: t.rotation,
                      scaleX: t.scaleX,
                      scaleY: t.scaleY,
                    )
                  : t,
            )
            .toList(),
      );
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _editSelectedText() {
    if (_selectedIds.length != 1) return;
    final box = _firstWhereOrNull(
      _doc.texts,
      (t) => t.id == _selectedIds.single,
    );
    if (box == null) return;
    unawaited(_editTextBox(box));
  }

  Future<void> _editTextBox(FolhaTextBox box) async {
    if (isFolhaChecklist(box.text)) {
      final items = await showChecklistEditorDialog(
        context,
        initial: checklistItems(box.text),
      );
      if (items == null || !mounted) return;
      _replaceTextContent(box, replaceChecklist('', items));
      return;
    }
    if (isFolhaTable(box.text)) {
      final rows = await showTableEditorDialog(
        context,
        initial: folhaTableRows(box.text),
      );
      if (rows == null || !mounted) return;
      _replaceTextContent(box, tableToMarkdown(rows));
      return;
    }
    final result = await _showTextEditDialog(
      initialText: box.text,
      initialFontSize: box.fontSize,
      initialColor: box.color,
      title: tr('Editar texto'),
    );
    if (result == null) return;
    _history.push(_doc);
    setState(() {
      if (result.text.trim().isEmpty) {
        // Texto apagado por completo: remove a caixa.
        _doc = _doc.copyWith(
          texts: _doc.texts.where((t) => t.id != box.id).toList(),
          order: _doc.orderWithout([box.id]),
        );
        _selectedIds.remove(box.id);
      } else {
        _doc = _doc.copyWith(
          texts: _doc.texts
              .map(
                (t) => t.id == box.id
                    ? FolhaTextBox(
                        position: t.position,
                        text: result.text,
                        fontSize: result.fontSize,
                        color: result.color,
                        width: t.width,
                        id: t.id,
                      opacity: t.opacity,
                      rotation: t.rotation,
                      scaleX: t.scaleX,
                      scaleY: t.scaleY,
                      )
                    : t,
              )
              .toList(),
        );
      }
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  /// Diálogo de edição de uma caixa de texto: texto, tamanho da fonte
  /// e cor. Devolve null se cancelado.
  Future<_TextEditResult?> _showTextEditDialog({
    required String initialText,
    required double initialFontSize,
    required int initialColor,
    required String title,
  }) {
    return showDialog<_TextEditResult>(
      context: context,
      builder: (context) => _TextEditDialog(
        initialText: initialText,
        initialFontSize: initialFontSize,
        initialColor: initialColor,
        title: title,
      ),
    );
  }

  // ---------------------------------------------------------------
  // Imagens da galeria
  // ---------------------------------------------------------------

  /// Insere uma imagem da galeria no centro da área visível.
  ///
  /// PENDÊNCIA (Sprint 24, plano §9 item 1): colar imagem da área de
  /// transferência NÃO foi implementado — exige plugin (ex.:
  /// `super_clipboard`) e depende de aprovação do usuário, que não
  /// houve. O `Clipboard` do Flutter só trata texto. Quando (e se)
  /// aprovado, o ponto de entrada é aqui: ler os bytes da área de
  /// transferência e reutilizar o caminho abaixo, a partir de `raw`
  /// (reduzir, decodificar, criar o [FolhaImage] e empilhar o
  /// desfazer).
  /// Edita a imagem interna selecionada com o mesmo editor de
  /// imagem das anotações (girar, inverter, cortar, desenhar).
  /// O resultado entra como novo arquivo PNG dentro da folha,
  /// mantendo centro e largura; a altura acompanha a nova
  /// proporção (corte/giro mudam o aspecto). Desfazer volta à
  /// imagem anterior, cujos bytes continuam guardados.
  Future<void> _editSelectedImage() async {
    if (_selectedIds.length != 1) return;
    final image = _doc.images
        .where((i) => i.id == _selectedIds.single)
        .firstOrNull;
    if (image == null) return;
    final bytes = _imageBytes[image.fileName];
    if (bytes == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final edited = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        builder: (_) => ImageEditorScreen.bytes(initialBytes: bytes),
      ),
    );
    if (edited == null || !mounted) return;
    // Proporção nova para ajustar a altura sem deformar.
    double aspect = image.width / image.height;
    try {
      final codec = await ui.instantiateImageCodec(edited);
      try {
        final frame = await codec.getNextFrame();
        aspect = frame.image.width / frame.image.height;
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
    } catch (e) {
      debugPrint('FolhaEditorScreen._editSelectedImage: $e');
      return;
    }
    if (!mounted) return;
    final center = imageCenter(image);
    final newHeight = image.width / aspect;
    final fileName =
        'img_editada_${DateTime.now().microsecondsSinceEpoch}.png';
    _history.push(_doc);
    _imageBytes[fileName] = edited;
    setState(() {
      _doc = _doc.copyWith(
        images: [
          for (final i in _doc.images)
            if (i.id == image.id)
              FolhaImage(
                id: i.id,
                      opacity: i.opacity,
                fileName: fileName,
                position: ui.Offset(
                  center.dx - i.width / 2,
                  center.dy - newHeight / 2,
                ),
                width: i.width,
                height: newHeight,
                rotation: i.rotation,
              )
            else
              i,
        ],
      );
      _dirty = true;
    });
    await _decodeImagesForCurrentDoc();
    if (mounted) setState(() {});
    _scheduleDraftSave();
  }

  /// Botão Formas: triângulo, quadrado, círculo e linha reta.
  /// A forma entra no centro da área visível, já selecionada no
  /// modo Selecionar, com a cor/espessura atuais na borda e sem
  /// preenchimento.
  void _insertShape(FolhaShapeKind kind, [ui.Offset? at]) {

    final center = at ?? _viewportCenterScene();
    final width = kind == FolhaShapeKind.line ? 320.0 : 240.0;
    final height = kind == FolhaShapeKind.line ? 40.0 : 240.0;
    final shape = FolhaShape(
      kind: kind,
      position: ui.Offset(center.dx - width / 2, center.dy - height / 2),
      width: width,
      height: height,
      strokeColor: _color,
      strokeWidth: _width,
    );
    _history.push(_doc);
    setState(() {
      _doc = _doc.copyWith(
        shapes: [..._doc.shapes, shape],
        order: [...(_doc.order ?? _doc.defaultOrder), shape.id],
      );
      _selectedIds = {shape.id};
      _tool = _FolhaTool.select;
      _pendingShapeKind = null;
      _shapesPanelOpen = false;
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  /// Opções da forma selecionada: cor da borda, preenchimento
  /// (ou sem preenchimento) e espessura da borda.
  Future<void> _insertImageFromGallery() async {
    // Pílula imediata desde antes do seletor: ao selecionar, ele
    // fecha e o sistema ainda copia a imagem para o cache, e
    // depois ela é lida/reduzida/decodificada — tudo com a folha
    // visível e, sem isto, sem nenhum aviso de carregamento.
    // Cancelar/erro libera o token no finally.
    final loadingTask = BackgroundLoading.begin(
      tr('Carregando dados...'),
      showImmediately: true,
    );
    try {
      await _insertImageFromGalleryImpl();
    } finally {
      loadingTask.end();
    }
  }

  Future<void> _insertImageFromGalleryImpl() async {
    XFile? picked;
    try {
      picked = await ImagePicker().pickImage(source: ImageSource.gallery);
    } catch (e) {
      debugPrint('FolhaEditorScreen._insertImageFromGallery: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tr('Não foi possível abrir a galeria.'))),
        );
      return;
    }
    if (picked == null) return; // usuário cancelou
    try {
      // Tamanho antes de ler: imagem gigante é recusada nomeando o
      // limite, sem carregar o arquivo inteiro para a memória.
      final pickedSize = await File(picked.path).length();
      if (pickedSize > maxFolhaFileBytes) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                '${tr('Imagem grande demais para inserir na folha: passa do limite de')} '
                '${formatBytes(maxFolhaFileBytes)}.',
              ),
            ),
          );
        return;
      }
      final raw = await File(picked.path).readAsBytes();
      final resized = await downscaleImageBytes(raw);
      final decoded = await decodeFolhaImage(resized);
      if (decoded == null) throw FormatException(tr('Imagem inválida.'));
      final downscaled = !identical(resized, raw);
      final fileName =
          'img_${_uuid.v4()}${_imageExtension(picked.path, downscaled)}';
      final displayScale = math.min(
        1.0,
        _maxImageDisplaySide /
            math.max(decoded.width, decoded.height),
      );
      final displayWidth = decoded.width * displayScale;
      final displayHeight = decoded.height * displayScale;
      final center = _viewportCenterScene();
      final image = FolhaImage(
        fileName: fileName,
        position: ui.Offset(
          center.dx - displayWidth / 2,
          center.dy - displayHeight / 2,
        ),
        width: displayWidth,
        height: displayHeight,
      );
      _history.push(_doc);
      setState(() {
        _imageBytes = {..._imageBytes, fileName: resized};
        _decodedImages = {..._decodedImages, fileName: decoded};
        _doc = _doc.copyWith(
          images: [..._doc.images, image],
          order: [...(_doc.order ?? _doc.defaultOrder), image.id],
        );
        _selectedIds = {image.id};
        // Acabou de adicionar: cai no modo Selecionar, com a
        // imagem já selecionada, para arrastar na hora.
        _tool = _FolhaTool.select;
        _dirty = true;
      });
      _scheduleDraftSave();
    } catch (e) {
      debugPrint('FolhaEditorScreen._insertImageFromGallery: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tr('Não foi possível inserir a imagem.'))),
        );
    }
  }

  String _imageExtension(String path, bool downscaled) {
    // Imagem reduzida é sempre re-codificada em PNG (ver
    // [downscaleImageBytes]); sem redução, preserva a extensão original.
    if (downscaled) return '.png';
    final ext = p.extension(path).toLowerCase();
    return ext.isEmpty ? '.jpg' : ext;
  }

  /// Centro da área visível, em coordenadas da cena.
  ui.Offset _viewportCenterScene() {
    final inverse = Matrix4.tryInvert(_transformationController.value);
    if (inverse == null) return ui.Offset.zero;
    return MatrixUtils.transformPoint(
      inverse,
      ui.Offset(_viewportSize.width / 2, _viewportSize.height / 2),
    );
  }

  // ---------------------------------------------------------------
  // Rascunho
  // ---------------------------------------------------------------

  void _scheduleDraftSave() {
    _draftDebounce?.cancel();
    _draftDebounce = Timer(const Duration(milliseconds: 600), _saveDraftNow);
  }

  void _saveDraftNow() {
    unawaited(
      FolhaDraftStore.save(
        _draftKey,
        _doc.toManifestString(),
        // Invariante 67: nunca em disco em nota protegida.
        persistToDisk: !_protected,
        images: _imageBytes,
      ),
    );
  }

  // ---------------------------------------------------------------
  // Salvar / sair
  // ---------------------------------------------------------------

  Future<void> _saveThumbnail(Message message) async {
    try {
      final png = await renderFolhaThumbnailPng(
        _doc,
        images: _decodedImages,
      );
      final path = message.arquivoPath;
      if (png == null || path == null) return;
      final storage = ref.read(mediaStorageProvider);
      final thumb = await storage.thumbnailFileFor(path);
      await writeFolhaThumbnailBytes(thumb, png);
      // O caminho da miniatura é sempre o mesmo: sem tirar a versão
      // antiga do cache de imagens, a capa continuava mostrando o
      // desenho de antes da edição.
      await FileImage(thumb).evict();
    } catch (e) {
      // Best-effort: sem miniatura, a folha continua válida.
      debugPrint('FolhaEditorScreen._saveThumbnail: $e');
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_doc.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tr('Desenhe algo antes de salvar.'))),
        );
      return;
    }
    setState(() => _saving = true);
    _draftDebounce?.cancel();
    try {
      final bytes = encodeFolhaFile(_doc, images: _imageBytes);
      final repo = ref.read(conversationRepositoryProvider);
      if (widget.message == null) {
        // Folha nova: cria a anotação via appendMessages.
        final tmpDir = await getTemporaryDirectory();
        final tmp = File(
          p.join(tmpDir.path, '${_uuid.v4()}.$folhaExtension'),
        );
        await tmp.writeAsBytes(bytes, flush: true);
        try {
          final ids = await repo.appendMessages(
            widget.conversationId,
            [
              NewMessage.arquivo(
                tipo: MessageType.folha,
                arquivo: tmp,
                nomeOriginal: defaultFolhaFileName(DateTime.now()),
                mimeTypeOverride: folhaMimeType,
              ),
            ],
            envelopeId: widget.envelopeId,
          );
          final created = await repo.getMessagesByIds(ids);
          if (created.isNotEmpty) await _saveThumbnail(created.first);
        } finally {
          if (await tmp.exists()) await tmp.delete();
        }
      } else {
        // Folha existente: sobrescrita atômica, sem mudar data,
        // posição, tag ou atualizadoEm (invariante 48).
        await repo.updateAttachmentContent(
          widget.message!.id,
          Uint8List.fromList(bytes),
        );
        await _saveThumbnail(widget.message!);
      }
      await FolhaDraftStore.delete(_draftKey);
      if (!mounted) return;
      setState(() => _dirty = false);
      Navigator.pop(context, true);
    } catch (e) {
      debugPrint('Erro ao salvar folha: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tr('Não foi possível salvar a folha.'))),
        );
    }
  }

  Future<void> _confirmExit() async {
    if (!_dirty) {
      Navigator.pop(context, false);
      return;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.save_outlined,
        title: Text(tr('Alterações não salvas')),
        content: Text(tr('Deseja salvar as alterações nesta folha?')),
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
      _draftDebounce?.cancel();
      await FolhaDraftStore.delete(_draftKey);
      if (mounted) Navigator.pop(context, false);
    }
  }

  // ---------------------------------------------------------------
  // Viewport / culling
  // ---------------------------------------------------------------

  /// Retângulo visível em coordenadas da cena (para o culling), a
  /// partir da matriz atual: a matriz leva da cena para a tela, então
  /// é preciso invertê-la para levar um ponto da tela para a cena.
  Rect _visibleRectFor(Matrix4 matrix) {
    final inverse = Matrix4.tryInvert(matrix);
    if (inverse == null) {
      return const Rect.fromLTWH(0, 0, _canvasSize, _canvasSize);
    }
    final topLeft = MatrixUtils.transformPoint(inverse, ui.Offset.zero);
    final bottomRight = MatrixUtils.transformPoint(
      inverse,
      ui.Offset(_viewportSize.width, _viewportSize.height),
    );
    return Rect.fromPoints(topLeft, bottomRight);
  }

  void _centerCanvasIfNeeded() {
    if (_centered || _viewportSize == Size.zero) return;
    _centered = true;
    final origin = _doc.views[0];
    if (origin != null && origin.length == 16) {
      _transformationController.value = Matrix4.fromList(origin);
      return;
    }
    _transformationController.value = Matrix4.translationValues(
      (_viewportSize.width - _canvasSize) / 2,
      (_viewportSize.height - _canvasSize) / 2,
      0,
    );
  }

  // ---------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final title = widget.message?.arquivoNomeExibicao ?? tr('Nova folha');
    final size = MediaQuery.sizeOf(context);
    // Horizontal do app: ferramentas no trilho da borda direita
    // (padrão único dos editores, ver editor_tool_rail.dart),
    // faixa de opções fechável junto a ele e a folha com todo o
    // resto à esquerda, sem ser coberta. O cabeçalho continua o
    // mesmo (título, desfazer, refazer e salvar) e na vertical
    // a disposição de sempre fica intacta.
    final isLandscape = size.width > size.height && size.width >= 560;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _confirmExit();
      },
      child: Scaffold(
        appBar: _chromeHidden ? null : AppBar(
          title: Text(title, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(
              icon: const Icon(Icons.undo),
              tooltip: tr('Desfazer'),
              onPressed: _history.canUndo ? _undo : null,
            ),
            IconButton(
              icon: const Icon(Icons.redo),
              tooltip: tr('Refazer'),
              onPressed: _history.canRedo ? _redo : null,
            ),
            IconButton(
              icon: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check),
              tooltip: tr('Salvar'),
              onPressed: _saving ? null : _save,
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _loadError != null
            ? Center(child: Text(_loadError!))
            : isLandscape
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(child: _canvasArea(context)),
                        // A barra de seleção continua compacta, na
                        // base da folha (fora da área de gestos do
                        // canvas), como na vertical.

                      ],
                    ),
                  ),
                  if (!_chromeHidden && _landscapePanelOpen)
                    _landscapePanel(context),
                  if (!_chromeHidden) _landscapeRail(context),
                ],
              )
            : Column(
                children: [
                  Expanded(child: _canvasArea(context)),
                  if (!_chromeHidden) _buildToolbar(context),
                ],
              ),
      ),
    );
  }

  /// Área da folha (vertical e horizontal usam a mesma): o
  /// trilho e a faixa da horizontal ficam fora dela, então a
  /// área de gestos do canvas é só esta — girar o aparelho ou
  /// abrir/fechar a faixa só muda o tamanho dela, sem perder
  /// estado, transformação nem rascunho.
  Widget _canvasArea(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewportSize = Size(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        _centerCanvasIfNeeded();
        // O Listener fica FORA do InteractiveViewer, por
        // cima dele: o Listener de dentro era disputado
        // pelo reconhecedor de gestos do InteractiveViewer
        // (pan/zoom), que vencia a arena e cancelava o
        // toque no meio do traço — por isso nem desenhar
        // nem tocar para texto funcionavam mesmo com
        // HitTestBehavior.opaque. Fora, o Listener recebe
        // o toque cru antes de qualquer disputa, e a
        // conversão tela->cena é feita com toScene().
        // Enquanto a ferramenta não for Mover, o
        // InteractiveViewer fica com pan e zoom
        // desligados, para não roubar o gesto de desenho,
        // borracha, seleção ou texto; a locomoção com
        // dois dedos (pan + pinça) é feita à mão no
        // Listener, em qualquer ferramenta.
        return Container(
          color: Color(_doc.backgroundColor),
          child: Listener(
            behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          child: Stack(
            children: [
              InteractiveViewer(
            transformationController:
                _transformationController,
            boundaryMargin: const EdgeInsets.all(
              double.infinity,
            ),
            minScale: 0.1,
            maxScale: 10.0,
            panEnabled: _tool == _FolhaTool.pan,
            scaleEnabled: _tool == _FolhaTool.pan,
            // O pintor precisa do retângulo visível atual
            // para o culling: o `AnimatedBuilder` recria o
            // pintor a cada mudança de transformação (pan/
            // zoom), sem reconstruir o resto da tela.
            child: AnimatedBuilder(
              animation: _transformationController,
              builder: (context, _) {
                final scale = _transformationController.value
                    .getMaxScaleOnAxis();
                return RepaintBoundary(
                  child: SizedBox(
                    width: _canvasSize,
                    height: _canvasSize,
                    child: CustomPaint(
                      painter: _FolhaPainter(
                        document: _doc,
                        currentPoints: _currentPoints,
                        currentColor: _color,
                        currentWidth: _width,
                        viewport: _visibleRectFor(
                          _transformationController.value,
                        ),
                        images: _decodedImages,
                        selectedIds: _selectedIds,
                        lassoPoints: _lassoPoints,
                        scale: scale,
                      ),
                    ),
                  ),
                );
              },
            ),
              ),
              // Seleção por cima, em coordenadas de tela (ver
              // _SelectionOverlayPainter): sem serrilhar. No modo
              // sem ferramentas ela some junto com o resto; a
              // seleção em si continua valendo ao restaurar.
              if (!_chromeHidden)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _transformationController,
                    builder: (context, _) => CustomPaint(
                      painter: _SelectionOverlayPainter(
                        document: _doc,
                        selectedIds: _selectedIds,
                        matrix: _transformationController.value,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          ),
        );
      },
    );
  }

  /// Barra de ações da seleção: editar texto (só caixa única),
  /// z-order e excluir.
  Widget _buildSelectionToolbar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final singleText =
        _selectedIds.length == 1 &&
        _doc.texts.any((t) => t.id == _selectedIds.single);
    final singleImage =
        _selectedIds.length == 1 &&
        _doc.images.any((i) => i.id == _selectedIds.single);
    final singleShape =
        _selectedIds.length == 1 &&
        _doc.shapes.any((f) => f.id == _selectedIds.single);
    final count = _selectedIds.length;
    // Tabela de botões: todos visíveis no espaço dedicado,
    // quebrando em linhas, sem rolagem horizontal.
    final compact = ButtonStyle(
      visualDensity: VisualDensity.compact,
      minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 8),
      ),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 12.5)),
    );
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Wrap(
        direction: _isLandscape(context) ? Axis.vertical : Axis.horizontal,
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
            Text(
              count == 1 || _selectionIsGroup
                  ? tr('1 selecionado')
                  : '$count selecionados',
              style: const TextStyle(fontSize: 12.5),
            ),
            const SizedBox(width: 4),
            FilledButton.icon(
              style: compact,
              onPressed: () => setState(() {
                _selectedIds = {};
                _lassoPoints = const [];
              }),
              icon: const Icon(Icons.check, size: 16),
              label: const Text('OK'),
            ),
            if (singleText)
              TextButton.icon(
                style: compact,
                onPressed: _editSelectedText,
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: Text(tr('Editar')),
              ),
            if (singleImage)
              TextButton.icon(
                style: compact,
                onPressed: _editSelectedImage,
                icon: const Icon(Icons.tune_outlined, size: 16),
                label: Text(tr('Editar imagem')),
              ),
            if (singleShape)
              TextButton.icon(
                style: compact,
                onPressed: () => setState(() => _shapeConfigInSelection = true),
                icon: const Icon(Icons.palette_outlined, size: 16),
                label: Text(tr('Forma')),
              ),
            if (count > 1 && !_selectionIsGroup)
              TextButton.icon(
                style: compact,
                onPressed: _groupSelection,
                icon: const Icon(Icons.group_work_outlined, size: 16),
                label: Text(tr('Agrupar')),
              ),
            if (_doc.groups.any(
              (g) => g.memberIds.any(_selectedIds.contains),
            ))
              TextButton.icon(
                style: compact,
                onPressed: _ungroupSelection,
                icon: const Icon(Icons.group_off_outlined, size: 16),
                label: Text(tr('Desagrupar')),
              ),
            TextButton.icon(
              style: compact,
              onPressed: _editSelectionOpacity,
              icon: const Icon(Icons.opacity_outlined, size: 16),
              label: Text(tr('Opacidade')),
            ),
            TextButton.icon(
              style: compact,
              onPressed: _duplicateSelection,
              icon: const Icon(Icons.content_copy_outlined, size: 16),
              label: Text(tr('Duplicar')),
            ),
            TextButton.icon(
              style: compact,
              onPressed: _bringSelectionToFront,
              icon: const Icon(Icons.arrow_upward, size: 16),
              label: Text(tr('P/ frente')),
            ),
            TextButton.icon(
              style: compact,
              onPressed: _sendSelectionToBack,
              icon: const Icon(Icons.arrow_downward, size: 16),
              label: Text(tr('P/ trás')),
            ),
            TextButton.icon(
              style: compact,
              onPressed: _deleteSelection,
              icon: const Icon(Icons.delete_outline, size: 16),
              label: Text(tr('Excluir')),
            ),
        ],
      ),
    );
  }

  /// Painel das formas na parte inferior (onde ficam cores e
  /// espessura), sem pop-up: escolher a forma e, com uma forma
  /// selecionada, borda/preenchimento/espessura dela.
  /// Configuração da forma dentro do menu de seleção (borda,
  /// preenchimento, espessura), com o subbotão Forma para
  /// voltar às opções de seleção.
  Widget _buildShapeConfigInSelection(BuildContext context) {
    final shape = _selectedIds.length == 1
        ? _firstWhereOrNull(_doc.shapes, (f) => f.id == _selectedIds.single)
        : null;
    if (shape == null) {
      _shapeConfigInSelection = false;
      return _buildSelectionToolbar(context);
    }
    void applyShape(FolhaShape updated) {
      _history.push(_doc);
      setState(() {
        _doc = _doc.copyWith(
          shapes: _doc.shapes
              .map((f) => f.id == updated.id ? updated : f)
              .toList(),
        );
        _dirty = true;
      });
      _scheduleDraftSave();
    }

    if (_isLandscape(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _shapeColorGroup(
            context,
            label: tr('Borda'),
            current: shape.strokeColor,
            onToggle: () => applyShape(
              shape.strokeColor == null
                  ? shape.copyWith(strokeColor: 0xFF000000)
                  : shape.copyWith(clearStroke: true),
            ),
            onPick: (c) => applyShape(shape.copyWith(strokeColor: c)),
          ),
          if (shape.strokeColor != null) ...[
            const SizedBox(height: 8),
            Text(tr('Espessura')),
            Slider(
              value: shape.strokeWidth.clamp(1, 24),
              min: 1,
              max: 24,
              onChanged: (v) => applyShape(shape.copyWith(strokeWidth: v)),
            ),
          ],
          const SizedBox(height: 8),
          if (shape.kind != FolhaShapeKind.line)
            _shapeColorGroup(
              context,
              label: tr('Preenchimento'),
              current: shape.fillColor,
              onToggle: () => applyShape(
                shape.fillColor == null
                    ? shape.copyWith(fillColor: 0xFF000000)
                    : shape.copyWith(clearFill: true),
              ),
              onPick: (c) => applyShape(shape.copyWith(fillColor: c)),
            ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () =>
                setState(() => _shapeConfigInSelection = false),
            child: const Text('OK'),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            _shapeColorGroup(
              context,
              label: tr('Borda'),
              current: shape.strokeColor,
              onToggle: () => applyShape(
                shape.strokeColor == null
                    ? shape.copyWith(strokeColor: 0xFF000000)
                    : shape.copyWith(clearStroke: true),
              ),
              onPick: (c) => applyShape(shape.copyWith(strokeColor: c)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: shape.strokeColor != null
                  ? Row(
                      children: [
                        Text(tr('Espessura')),
                        Expanded(
                          child: Slider(
                            value: shape.strokeWidth.clamp(1, 24),
                            min: 1,
                            max: 24,
                            onChanged: (v) =>
                                applyShape(shape.copyWith(strokeWidth: v)),
                          ),
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            if (shape.kind != FolhaShapeKind.line)
              _shapeColorGroup(
                context,
                label: tr('Preenchimento'),
                current: shape.fillColor,
                onToggle: () => applyShape(
                  shape.fillColor == null
                      ? shape.copyWith(fillColor: 0xFF000000)
                      : shape.copyWith(clearFill: true),
                ),
                onPick: (c) => applyShape(shape.copyWith(fillColor: c)),
              )
            else
              const SizedBox.shrink(),
            const Spacer(),
            FilledButton.icon(
              onPressed: () =>
                  setState(() => _shapeConfigInSelection = false),
              icon: const Icon(Icons.check, size: 16),
              label: const Text('OK'),
            ),
          ],
        ),
      ],
    );
  }

  /// Painel da borracha no lugar das cores: Apagar traço ou
  /// Apagar componente, com a espessura embaixo.
  /// Painel de navegação: Origem e Vista 1-3. Botão de cima
  /// leva para a vista marcada (com ícone de localização ao
  /// lado do nome); botão de baixo marca a vista atual,
  /// sobrescrevendo a anterior.
  /// Subopções do Texto: Texto (padrão), Tabela e Lista, no
  /// mesmo padrão da conversa.
  bool _isLandscape(BuildContext context) =>
      MediaQuery.orientationOf(context) == Orientation.landscape;

  Widget _buildTextPanel(BuildContext context) {
    Widget modeButton(IconData icon, String label, _TextMode mode) {
      final selected = _textMode == mode;
      void onPressed() => setState(() => _textMode = mode);
      final labelWidget = Text(
        label,
        style: selected ? const TextStyle(fontWeight: FontWeight.bold) : null,
      );
      final style = FilledButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );
      final button = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: selected
              ? FilledButton.icon(
                  style: style,
                  onPressed: onPressed,
                  icon: Icon(icon, size: 18),
                  label: labelWidget,
                )
              : FilledButton.tonalIcon(
                  style: style,
                  onPressed: onPressed,
                  icon: Icon(icon, size: 18),
                  label: labelWidget,
                ),
        );
      return _isLandscape(context)
          ? SizedBox(width: double.infinity, child: button)
          : Expanded(child: button);
    }

    final extras = Row(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () async {
            final picked = await showColorWheelDialog(
              context,
              initialColor: Color(_textColor ?? _color),
            );
            if (picked == null || !mounted) return;
            setState(() {
              _textColor = picked.toARGB32();
              _registerColor(_textColor!);
            });
          },
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(_textColor ?? _color),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
                child: Icon(
                  Icons.palette_outlined,
                  size: 18,
                  color: Color(_textColor ?? _color).computeLuminance() > 0.5
                      ? Colors.black
                      : Colors.white,
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: Slider(
            value: _textFontSize,
            min: 2,
            max: 128,
            onChanged: (v) => setState(() => _textFontSize = v),
          ),
        ),
      ],
    );
    if (_isLandscape(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          modeButton(Icons.text_fields, tr('Texto'), _TextMode.text),
          modeButton(Icons.table_chart_outlined, tr('Tabela'), _TextMode.table),
          modeButton(Icons.checklist, tr('Lista'), _TextMode.list),
          extras,
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            modeButton(Icons.text_fields, tr('Texto'), _TextMode.text),
            modeButton(Icons.table_chart_outlined, tr('Tabela'), _TextMode.table),
            modeButton(Icons.checklist, tr('Lista'), _TextMode.list),
          ],
        ),
        extras,
      ],
    );
  }

  Widget _buildViewsPanel(BuildContext context) {
    final names = [tr('Origem'), tr('Vista 1'), tr('Vista 2'), tr('Vista 3')];
    if (_isLandscape(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < 4; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    flex: 7,
                    child: FilledButton.tonal(
                      onPressed: () => _goToView(i),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              names[i],
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (i == 0 || _doc.views[i] != null)
                            const Icon(Icons.place, size: 16),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    flex: 3,
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: () => _markView(i),
                      child: const Icon(Icons.edit_outlined, size: 18),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
    }
    return Row(
      children: [
        for (var i = 0; i < 4; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => _goToView(i),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              names[i],
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (i == 0 || _doc.views[i] != null)
                            const Icon(Icons.place, size: 16),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => _markView(i),
                      child: const Icon(Icons.edit_outlined, size: 18),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  void _markView(int index) {
    final views = [..._doc.views];
    views[index] = _transformationController.value.storage.toList();
    setState(() {
      _doc = _doc.copyWith(views: views);
      _dirty = true;
    });
    _scheduleDraftSave();
  }

  void _goToView(int index) {
    final view = _doc.views[index];
    if (view != null && view.length == 16) {
      _transformationController.value = Matrix4.fromList(view);
    } else if (index == 0) {
      _transformationController.value = Matrix4.translationValues(
        (_viewportSize.width - _canvasSize) / 2,
        (_viewportSize.height - _canvasSize) / 2,
        0,
      );
    }
  }

  Widget _buildEraserPanel(BuildContext context) {
    Widget modeButton(String label, _EraserMode mode) {
      final selected = _eraserMode == mode;
      void onPressed() => setState(() => _eraserMode = mode);
      final labelWidget = Text(
        label,
        style: selected ? const TextStyle(fontWeight: FontWeight.bold) : null,
      );
      final style = FilledButton.styleFrom(
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );
      final button = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: selected
              ? FilledButton.icon(
                  style: style,
                  onPressed: onPressed,
                  icon: const Icon(Icons.auto_fix_off_outlined, size: 18),
                  label: labelWidget,
                )
              : FilledButton.tonalIcon(
                  style: style,
                  onPressed: onPressed,
                  icon: const Icon(Icons.auto_fix_off_outlined, size: 18),
                  label: labelWidget,
                ),
        );
      return _isLandscape(context)
          ? SizedBox(width: double.infinity, child: button)
          : Expanded(child: button);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_isLandscape(context)) ...[
          modeButton(tr('Apagar traço'), _EraserMode.partial),
          modeButton(tr('Apagar componente'), _EraserMode.whole),
        ] else
          Row(
            children: [
              modeButton(tr('Apagar traço'), _EraserMode.partial),
              modeButton(tr('Apagar componente'), _EraserMode.whole),
            ],
          ),
        if (_isLandscape(context)) ...[
          Row(
            children: [
              const Icon(Icons.line_weight, size: 20),
              const SizedBox(width: 6),
              Expanded(child: Text(tr('Espessura'))),
              _widthPreview(),
              _widthValueText(),
            ],
          ),
          _widthSlider(),
        ] else
          SizedBox(
            height: 52,
            child: Row(
              children: [
                const Icon(Icons.line_weight, size: 20),
                const SizedBox(width: 6),
                Text(tr('Espessura')),
                const SizedBox(width: 8),
                _widthPreview(),
                Expanded(child: _widthSlider()),
                _widthValueText(),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildShapesPanel(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget kindButton(IconData icon, String label, FolhaShapeKind kind) {
      final selected = _pendingShapeKind == kind;
      void onPressed() => setState(() => _pendingShapeKind = kind);
      final labelWidget = Text(
        label,
        style: selected ? const TextStyle(fontWeight: FontWeight.bold) : null,
      );
      final button = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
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
      return _isLandscape(context)
          ? SizedBox(width: double.infinity, child: button)
          : Expanded(child: button);
    }

    if (_isLandscape(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          kindButton(Icons.change_history, tr('Triângulo'), FolhaShapeKind.triangle),
          kindButton(Icons.crop_square, tr('Quadrado'), FolhaShapeKind.square),
          kindButton(Icons.circle_outlined, tr('Círculo'), FolhaShapeKind.circle),
          kindButton(Icons.horizontal_rule, tr('Linha reta'), FolhaShapeKind.line),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            kindButton(
                Icons.change_history,
                tr('Triângulo'),
                FolhaShapeKind.triangle,
              ),
              kindButton(
                Icons.crop_square,
                tr('Quadrado'),
                FolhaShapeKind.square,
              ),
          ],
        ),
        Row(
          children: [
            kindButton(
                Icons.circle_outlined,
                tr('Círculo'),
                FolhaShapeKind.circle,
              ),
              kindButton(
                Icons.horizontal_rule,
                tr('Linha reta'),
                FolhaShapeKind.line,
              ),
          ],
        ),
      ],
    );
  }

  /// Grupo Borda/Preenchimento do esboço: botão clicável que
  /// alterna ter/não ter, e 3 cores — preto, última cor usada
  /// e selecionar cor (roda).
  Widget _shapeColorGroup(
    BuildContext context, {
    required String label,
    required int? current,
    required VoidCallback onToggle,
    required void Function(int) onPick,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final lastUsed = _recentColors.firstWhere(
      (c) => c != 0xFF000000,
      orElse: () => 0xFF2E7D32,
    );

    Widget dot(int color) {
      return GestureDetector(
        onTap: () {
          _registerColor(color);
          onPick(color);
        },
        child: Container(
          width: 22,
          height: 22,
          margin: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            color: Color(color),
            shape: BoxShape.circle,
            border: Border.all(
              color: current == color ? scheme.primary : scheme.outline,
              width: current == color ? 3 : 1,
            ),
          ),
        ),
      );
    }

    final toggleButton = FilledButton.tonal(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 40),
            textStyle: const TextStyle(fontSize: 13),
            backgroundColor: current != null
                ? scheme.primaryContainer
                : null,
            side: current != null
                ? BorderSide(color: scheme.primary, width: 2)
                : null,
          ),
          onPressed: onToggle,
          child: Text(label),
        );
    final colorDots = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        dot(0xFF000000),
        dot(0xFFFFFFFF),
        dot(lastUsed),
        GestureDetector(
          onTap: () async {
            final picked = await showColorWheelDialog(
              context,
              initialColor: Color(current ?? 0xFF000000),
              title: label,
            );
            if (picked != null) {
              _registerColor(picked.toARGB32());
              onPick(picked.toARGB32());
            }
          },
          child: Container(
            width: 32,
            height: 32,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Color(current ?? 0xFF000000),
              border: Border.all(color: scheme.outline),
            ),
            child: Icon(
              Icons.palette_outlined,
              size: 18,
              color: Color(current ?? 0xFF000000).computeLuminance() > 0.5
                  ? Colors.black
                  : Colors.white,
            ),
          ),
        ),
      ],
    );
    if (_isLandscape(context)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [toggleButton, const SizedBox(height: 4), colorDots],
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [toggleButton, colorDots],
    );
  }


  Widget _buildToolbar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      // A linha da espessura é a última da barra: sem a área segura
      // inferior ela ficava atrás dos botões de navegação do
      // Android na vertical e parecia não existir.
      child: SafeArea(
        top: false,
        left: false,
        right: false,
        child: ConstrainedBox(
          // Fonte máxima/altura curta: a barra rola em vez de
          // estourar e espremer a folha a zero.
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.55,
          ),
          child: SingleChildScrollView(
            child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _toolButton(Icons.draw_outlined, tr('Desenhar'), _FolhaTool.pen),
                _toolButton(_eraserIcon, tr('Borracha'), _FolhaTool.eraser),
                _toolButton(Icons.pan_tool_outlined, tr('Navegar'), _FolhaTool.pan),
                _toolButton(Icons.touch_app, tr('Selecionar'), _FolhaTool.select),
                _toolButton(Icons.text_fields, tr('Texto'), _FolhaTool.text),
                _imageButton(),
                _shapesButton(),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // No Selecionar com item escolhido, as operações de
          // seleção ocupam o lugar das cores e da espessura.
          // Com o painel de formas aberto, as opções das formas
          // ocupam esse mesmo lugar, sem pop-up.
          // Altura fixa, a mesma das opções de desenho (cores +
          // espessura): trocar de painel não muda a altura da
          // barra nem faz a folha pular.
          SizedBox(
            height: 104 + (MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0) - 1) * 24,
            child: _shapesPanelOpen
                ? SingleChildScrollView(child: _buildShapesPanel(context))
                : _tool == _FolhaTool.text
                ? SingleChildScrollView(child: _buildTextPanel(context))
                : _tool == _FolhaTool.pan
                ? SingleChildScrollView(child: _buildViewsPanel(context))
                : _tool == _FolhaTool.eraser
                ? SingleChildScrollView(child: _buildEraserPanel(context))
                : _tool == _FolhaTool.select && _selectedIds.isNotEmpty
                ? SingleChildScrollView(
                    child: _shapeConfigInSelection
                        ? _buildShapeConfigInSelection(context)
                        : _buildSelectionToolbar(context),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
          // A linha de cores + espessuras é mais larga que a tela do
          // celular (~470 px num aparelho de ~395 px): sem scroll ela
          // estourava 78 px à direita (RenderFlex overflow). Mesmo
          // padrão da linha de ferramentas acima: rola na horizontal.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: tr('Conta-gotas'),
                  icon: Icon(
                    Icons.colorize,
                    color: _eyedropper
                        ? Theme.of(context).colorScheme.primary
                        : null,
                  ),
                  onPressed: () =>
                      setState(() => _eyedropper = !_eyedropper),
                ),
                for (final c in _recentColors)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: _paletteColorChoice(c, scheme, target: 44),
                  ),
                // Cor personalizada da caneta: abre a roda de cores.
                // Sem cor personalizada, mostra o arco-íris; com ela,
                // mostra a cor escolhida (com a borda de selecionada).
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: _customColorChoice(scheme, target: 44),
                ),
                const SizedBox(width: 12),
                // Cor de fundo do papel: a amostra mostra a cor
                // atual; tocar abre a roda de cores.
                _paperColorButton(scheme),
              ],
            ),
          ),
          // Tamanho analógico do lápis: slider contínuo com prévia
          // (círculo do tamanho escolhido) e valor. A borracha usa
          // o mesmo tamanho para apagar.
          // Em fonte grande o rótulo + prévia + valor tomam a
          // linha e o slider vai para baixo, em largura cheia
          // (antes ele encolhia até sumir).
          if (MediaQuery.textScalerOf(context).scale(1) > 1.6) ...[
            Row(
              children: [
                const Icon(Icons.line_weight, size: 20),
                const SizedBox(width: 6),
                Expanded(child: Text(tr('Espessura'))),
                _widthPreview(),
                _widthValueText(),
              ],
            ),
            _widthSlider(),
          ] else
            Row(
              children: [
                const Icon(Icons.line_weight, size: 20),
                const SizedBox(width: 6),
                Text(tr('Espessura')),
                const SizedBox(width: 8),
                _widthPreview(),
                Expanded(child: _widthSlider()),
                _widthValueText(),
              ],
            ),
                    ],
                  ),
          ),
          ],
            ),
          ),
        ),
      ),
    );
  }

  /// Botão de ferramenta: a ferramenta em uso fica em destaque — botão
  /// cheio na cor primária, com o texto em negrito — e as outras ficam
  /// em tom suave, para dar para ver de relance qual está ativa.
  Widget _toolButton(IconData icon, String label, _FolhaTool tool) {
    final selected = _tool == tool && !_shapesPanelOpen;
    void onPressed() =>
        tool == _FolhaTool.pan ? _onNavigatePressed() : _selectTool(tool);
    final labelWidget = Text(
      label,
      style: selected
          ? const TextStyle(fontWeight: FontWeight.bold)
          : null,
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

  Widget _shapesButton() {
    void onPressed() => setState(() {
      _shapesPanelOpen = !_shapesPanelOpen;
      if (_shapesPanelOpen) _landscapePanelOpen = true;
    });
    final label = Text(
      tr('Formas'),
      style: _shapesPanelOpen
          ? const TextStyle(fontWeight: FontWeight.bold)
          : null,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: _shapesPanelOpen
          ? FilledButton.icon(
              onPressed: onPressed,
              icon: const Icon(Icons.category_outlined),
              label: label,
            )
          : FilledButton.tonalIcon(
              onPressed: onPressed,
              icon: const Icon(Icons.category_outlined),
              label: label,
            ),
    );
  }

  Widget _imageButton() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: FilledButton.tonalIcon(
        onPressed: _insertImageFromGallery,
        icon: const Icon(Icons.image_outlined),
        label: Text(tr('Imagem')),
      ),
    );
  }

  /// Ícone e rótulo do botão único da borracha: o modo atual fica
  /// sempre visível no próprio botão (ícone e texto mudam), sem
  /// botões filhos separados.
  IconData get _eraserIcon => _eraserMode == _EraserMode.partial
      ? Icons.blur_linear
      : Icons.delete_outline;
  /// Troca de ferramenta (vertical e trilho da horizontal usam a
  /// mesma). A borracha incorpora os antigos botões filhos: o
  /// primeiro toque seleciona a borracha no modo atual; tocar de
  /// novo, já com ela ativa, alterna entre apagar só uma parte e
  /// apagar tudo. O modo escolhido vale até alternar de novo.
  void _onNavigatePressed() {
    final now = DateTime.now();
    if (_tool == _FolhaTool.pan &&
        _lastNavigateTap != null &&
        now.difference(_lastNavigateTap!) <
            const Duration(milliseconds: 400)) {
      setState(() => _chromeHidden = true);
      _lastNavigateTap = null;
      return;
    }
    _lastNavigateTap = now;
    _selectTool(_FolhaTool.pan);
  }

  void _selectTool(_FolhaTool tool) {
    setState(() {
      if (tool == _FolhaTool.eraser && _tool != _FolhaTool.eraser) {
        _eraserMode = _EraserMode.partial;
      }
      _tool = tool;
      _shapesPanelOpen = false;
      _landscapePanelOpen = true;
      _shapeConfigInSelection = false;
      _lassoPoints = const [];
    });
  }

  /// Ponto de cor da paleta (vertical e faixa da horizontal):
  /// [visual] é o círculo desenhado, [target] o alvo de toque ao
  /// redor dele quando maior. Tocar escolhe a cor e volta para
  /// Desenhar, como sempre.
  Widget _paletteColorChoice(
    int color,
    ColorScheme scheme, {
    double visual = 28,
    double? target,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() {
        _color = color;
        _registerColor(color);
        _tool = _FolhaTool.pen;
      }),
      child: SizedBox(
        width: target ?? visual,
        height: target ?? visual,
        child: Center(
          child: Container(
            width: visual,
            height: visual,
            decoration: BoxDecoration(
              color: Color(color),
              shape: BoxShape.circle,
              border: _color == color
                  ? Border.all(color: scheme.primary, width: 3)
                  : Border.all(
                      color: color == 0xFFFFFFFF
                          ? scheme.outline
                          : scheme.outlineVariant,
                      width: color == 0xFFFFFFFF ? 1.5 : 1,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  /// Ponto da cor personalizada da caneta: abre a roda de cores.
  /// Sem cor personalizada, mostra o arco-íris; com ela, mostra a
  /// cor escolhida (com a borda de selecionada e o ✓).
  Widget _customColorChoice(
    ColorScheme scheme, {
    double visual = 28,
    double? target,
    double iconSize = 16,
  }) {
    return GestureDetector(
      key: const Key('folha_custom_color'),
      behavior: HitTestBehavior.opaque,
      onTap: _pickCustomPenColor,
      child: SizedBox(
        width: target ?? visual,
        height: target ?? visual,
        child: Center(
          child: Container(
            width: visual,
            height: visual,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Color(_color),
              border: Border.all(color: scheme.outline),
            ),
            child: Icon(
              Icons.palette_outlined,
              size: iconSize,
              color: Color(_color).computeLuminance() > 0.5
                  ? Colors.black
                  : Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  /// Cor de fundo do papel: a amostra mostra a cor atual; tocar
  /// abre a roda de cores.
  Widget _paperColorButton(ColorScheme scheme) {
    return TextButton.icon(
      key: const Key('folha_paper_color'),
      onPressed: _pickPaperColor,
      icon: Container(
        width: 20,
        height: 20,
        decoration: BoxDecoration(
          color: Color(_doc.backgroundColor),
          shape: BoxShape.circle,
          border: Border.all(color: scheme.outlineVariant),
        ),
      ),
      label: Text(tr('Fundo')),
    );
  }

  /// Prévia da espessura: círculo do tamanho escolhido, na cor
  /// atual da caneta.
  Widget _widthPreview() {
    return SizedBox(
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
    );
  }

  /// Slider analógico da espessura (a borracha usa o mesmo
  /// tamanho para apagar).
  Widget _widthSlider() {
    return Slider(
      key: const Key('folha_width_slider'),
      value: _width,
      min: _minWidth,
      max: _maxWidth,
      label: _width.toStringAsFixed(1).replaceAll('.', ','),
      onChanged: (value) => setState(() => _width = value),
    );
  }

  Widget _widthValueText() {
    // 36 fixo quebrava "12,0" em fonte grande.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5);
    return SizedBox(
      width: 36 * scale,
      child: Text(
        _width.toStringAsFixed(1).replaceAll('.', ','),
        textAlign: TextAlign.end,
        maxLines: 1,
      ),
    );
  }

  /// Trilho da horizontal: as mesmas ferramentas, na mesma ordem
  /// da barra da vertical (Desenhar, Borracha, Mover, Selecionar,
  /// Texto, Imagem), com rótulo sob o ícone. Desfazer, refazer e
  /// salvar continuam no cabeçalho, como já estavam. No fim, fixo
  /// fora da rolagem, o botão Cor abre/fecha a faixa de opções.
  Widget _landscapeRail(BuildContext context) {
    return EditorToolRail(
      // Fixo no fim do trilho, fora da rolagem: abrir/fechar a
      // faixa continua à vista mesmo com as ferramentas rolando.
      footer: EditorRailButton(
        icon: Icon(
          _landscapePanelOpen
              ? Icons.visibility_off_outlined
              : Icons.visibility_outlined,
        ),
        label: tr(_landscapePanelOpen ? 'Ocultar' : 'Mostrar'),
        tooltip: tr(_landscapePanelOpen ? 'Ocultar' : 'Mostrar'),
        selected: _landscapePanelOpen,
        onPressed: () =>
            setState(() => _landscapePanelOpen = !_landscapePanelOpen),
      ),
      children: [
        EditorRailButton(
          icon: const Icon(Icons.draw_outlined),
          label: tr('Desenhar'),
          selected: _tool == _FolhaTool.pen && !_shapesPanelOpen,
          onPressed: () => _selectTool(_FolhaTool.pen),
        ),
        EditorRailButton(
          icon: Icon(_eraserIcon),
          label: tr('Borracha'),
          tooltip: tr('Borracha'),
          selected: _tool == _FolhaTool.eraser && !_shapesPanelOpen,
          onPressed: () => _selectTool(_FolhaTool.eraser),
        ),
        EditorRailButton(
          icon: const Icon(Icons.pan_tool_outlined),
          label: tr('Navegar'),
          selected: _tool == _FolhaTool.pan && !_shapesPanelOpen,
          onPressed: _onNavigatePressed,
        ),
        EditorRailButton(
          icon: const Icon(Icons.touch_app),
          label: tr('Selecionar'),
          selected: _tool == _FolhaTool.select && !_shapesPanelOpen,
          onPressed: () => _selectTool(_FolhaTool.select),
        ),
        EditorRailButton(
          icon: const Icon(Icons.text_fields),
          label: tr('Texto'),
          selected: _tool == _FolhaTool.text && !_shapesPanelOpen,
          onPressed: () => _selectTool(_FolhaTool.text),
        ),
        EditorRailButton(
          icon: const Icon(Icons.image_outlined),
          label: tr('Imagem'),
          onPressed: _insertImageFromGallery,
        ),
        EditorRailButton(
          icon: const Icon(Icons.category_outlined),
          label: tr('Formas'),
          selected: _shapesPanelOpen,
          onPressed: () => setState(() {
          _shapesPanelOpen = !_shapesPanelOpen;
          if (_shapesPanelOpen) _landscapePanelOpen = true;
        }),
        ),
      ],
    );
  }

  /// Faixa de opções junto ao trilho na horizontal: a paleta +
  /// cor personalizada (roda de cores), o fundo do papel e a
  /// espessura — o mesmo conteúdo da barra da vertical, empilhado
  /// e com rolagem própria. Fechável pelo X ou pelo botão Cor do
  /// trilho; enquanto aberta, a folha encolhe à esquerda em vez
  /// de ficar coberta.
  Widget _landscapePanel(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final sectionTitle = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.bold,
    );
    if (_shapesPanelOpen) {
      return EditorRailSidePanel(
        child: SingleChildScrollView(child: _buildShapesPanel(context)),
      );
    }
    if (_tool == _FolhaTool.text) {
      return EditorRailSidePanel(child: _buildTextPanel(context));
    }
    if (_tool == _FolhaTool.pan) {
      return EditorRailSidePanel(child: _buildViewsPanel(context));
    }
    if (_tool == _FolhaTool.eraser) {
      return EditorRailSidePanel(child: _buildEraserPanel(context));
    }
    if (_tool == _FolhaTool.select && _selectedIds.isNotEmpty) {
      return EditorRailSidePanel(
        child: SingleChildScrollView(
          child: _shapeConfigInSelection
              ? _buildShapeConfigInSelection(context)
              : _buildSelectionToolbar(context),
        ),
      );
    }
    return EditorRailSidePanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('Cor'),
                  style: sectionTitle,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: tr('Fechar'),
                visualDensity: VisualDensity.compact,
                onPressed: () =>
                    setState(() => _landscapePanelOpen = false),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final c in _recentColors)
                _paletteColorChoice(c, scheme, visual: 32, target: 44),
              IconButton(
                tooltip: tr('Conta-gotas'),
                icon: Icon(
                  Icons.colorize,
                  color: _eyedropper ? scheme.primary : null,
                ),
                onPressed: () =>
                    setState(() => _eyedropper = !_eyedropper),
              ),
              Tooltip(
                message: tr('Cor personalizada'),
                child: _customColorChoice(
                  scheme,
                  visual: 32,
                  target: 44,
                  iconSize: 18,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: _paperColorButton(scheme),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.line_weight, size: 20),
              const SizedBox(width: 6),
              Expanded(child: Text(tr('Espessura'))),
              _widthPreview(),
              _widthValueText(),
            ],
          ),
          _widthSlider(),
        ],
      ),
    );
  }
}

/// Pintor do canvas: desenha só o que cruza a área visível (culling)
/// + o traço em curso + o laço de seleção + a seleção (contorno e
/// alças). O `RepaintBoundary` do pai isola o repaint do resto da tela.
class _FolhaPainter extends CustomPainter {
  final FolhaDocument document;
  final List<ui.Offset> currentPoints;
  final int currentColor;
  final double currentWidth;
  final Rect viewport;
  final Map<String, ui.Image> images;
  final Set<String> selectedIds;
  final List<ui.Offset> lassoPoints;

  /// Escala atual da cena (para espessuras e alças em px de tela).
  final double scale;

  const _FolhaPainter({
    required this.document,
    required this.currentPoints,
    required this.currentColor,
    required this.currentWidth,
    required this.viewport,
    required this.images,
    required this.selectedIds,
    required this.lassoPoints,
    required this.scale,
  });

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    canvas.drawRect(
      ui.Offset.zero & size,
      ui.Paint()..color = ui.Color(document.backgroundColor),
    );
    drawFolhaDocument(canvas, document, viewport: viewport, images: images);
    if (currentPoints.isNotEmpty) {
      final paint = ui.Paint()
        ..color = ui.Color(currentColor)
        ..strokeWidth = currentWidth
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round
        ..style = ui.PaintingStyle.stroke;
      if (currentPoints.length == 1) {
        canvas.drawCircle(currentPoints.first, currentWidth / 2, paint);
      } else {
        final path = ui.Path()
          ..moveTo(currentPoints.first.dx, currentPoints.first.dy);
        for (var i = 1; i < currentPoints.length; i++) {
          path.lineTo(currentPoints[i].dx, currentPoints[i].dy);
        }
        canvas.drawPath(path, paint);
      }
    }
    if (lassoPoints.length > 1) {
      final path = ui.Path()
        ..moveTo(lassoPoints.first.dx, lassoPoints.first.dy);
      for (var i = 1; i < lassoPoints.length; i++) {
        path.lineTo(lassoPoints[i].dx, lassoPoints[i].dy);
      }
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = const ui.Color(0xFF1565C0)
          ..strokeWidth = 1.5 / scale
          ..style = ui.PaintingStyle.stroke,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FolhaPainter old) =>
      old.document != document ||
      old.currentPoints != currentPoints ||
      old.currentColor != currentColor ||
      old.currentWidth != currentWidth ||
      old.viewport != viewport ||
      old.images != images ||
      old.selectedIds != selectedIds ||
      old.lassoPoints != lassoPoints ||
      old.scale != scale;
}

/// Seleção desenhada POR CIMA do InteractiveViewer, em
/// coordenadas de tela: dentro da cena ela era rasterizada junto
/// com o canvas gigante e ampliada como bitmap, serrilhando as
/// alças. Aqui cada quadro desenha na resolução da tela.
class _SelectionOverlayPainter extends CustomPainter {
  final FolhaDocument document;
  final Set<String> selectedIds;
  final Matrix4 matrix;

  const _SelectionOverlayPainter({
    required this.document,
    required this.selectedIds,
    required this.matrix,
  });

  ui.Offset _toScreen(ui.Offset scene) =>
      MatrixUtils.transformPoint(matrix, scene);

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    if (selectedIds.isEmpty) return;
    const blue = ui.Color(0xFF1565C0);
    final outlinePaint = ui.Paint()
      ..color = blue
      ..isAntiAlias = true
      ..strokeWidth = 1.5
      ..style = ui.PaintingStyle.stroke;

    void outlineCorners(List<ui.Offset> corners) {
      final path = ui.Path()
        ..moveTo(_toScreen(corners[0]).dx, _toScreen(corners[0]).dy);
      for (final corner in corners.skip(1)) {
        final p = _toScreen(corner);
        path.lineTo(p.dx, p.dy);
      }
      path.close();
      canvas.drawPath(path, outlinePaint);
    }

    // Grupo é um único item: só o quadrado do conjunto, sem
    // contorno para cada elemento interno.
    final isGroup =
        selectedIds.length > 1 &&
        document.groups.any(
          (g) =>
              g.memberIds.length == selectedIds.length &&
              g.memberIds.every(selectedIds.contains),
        );
    for (final id in isGroup ? const <String>{} : selectedIds) {
      final element = document.elementById(id);
      if (element == null) continue;
      if (element is FolhaTextElement) {
        final rect = textBoxBounds(element.box);
        outlineCorners([
          rect.topLeft,
          rect.topRight,
          rect.bottomRight,
          rect.bottomLeft,
        ]);
      } else if (element is FolhaImageElement) {
        final image = element.image;
        outlineCorners([
          _imageCorner(image, -1, -1),
          _imageCorner(image, 1, -1),
          _imageCorner(image, 1, 1),
          _imageCorner(image, -1, 1),
        ]);
      } else if (element is FolhaShapeElement) {
        final shape = element.shape;
        if (shape.kind == FolhaShapeKind.line) {
          // Linha reta: só os dois pontos das extremidades,
          // sem linha de seleção por cima.
        } else {
          outlineCorners([
            _shapeCorner(shape, -1, -1),
            _shapeCorner(shape, 1, -1),
            _shapeCorner(shape, 1, 1),
            _shapeCorner(shape, -1, 1),
          ]);
        }
      } else if (element is FolhaStrokeElement) {
        final rect = element.stroke.bounds;
        outlineCorners([
          rect.topLeft,
          rect.topRight,
          rect.bottomRight,
          rect.bottomLeft,
        ]);
      }
    }
    final element = selectedIds.length == 1
        ? document.elementById(selectedIds.single)
        : null;
    if (selectedIds.length == 1 && element == null) return;
    const radius = 15.0;
    final scale = matrix.getMaxScaleOnAxis();

    // Padrão de mercado (Figma/Canva): círculo branco sólido,
    // borda azul, sombra suave e ícone azul.
    void drawHandle(ui.Offset sceneCenter, {required _SelectionHandle kind}) {
      final center = _toScreen(sceneCenter);
      canvas.drawCircle(
        center + const ui.Offset(0, 1.5),
        radius,
        ui.Paint()
          ..color = const ui.Color(0x40000000)
          ..isAntiAlias = true
          ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 3),
      );
      canvas.drawCircle(
        center,
        radius,
        ui.Paint()
          ..color = const ui.Color(0xFFFFFFFF)
          ..isAntiAlias = true,
      );
      canvas.drawCircle(
        center,
        radius,
        ui.Paint()
          ..color = blue
          ..isAntiAlias = true
          ..strokeWidth = 2
          ..style = ui.PaintingStyle.stroke,
      );
      final iconPaint = ui.Paint()
        ..color = blue
        ..isAntiAlias = true
        ..strokeWidth = 2.4
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round
        ..style = ui.PaintingStyle.stroke;
      final r = radius * 0.52;
      if (kind == _SelectionHandle.endpointA ||
          kind == _SelectionHandle.endpointB) {
        canvas.drawCircle(
          center,
          3.5,
          ui.Paint()
            ..color = blue
            ..isAntiAlias = true,
        );
      } else if (kind == _SelectionHandle.stretchH ||
          kind == _SelectionHandle.stretchV) {
        // Seta dupla horizontal ou vertical.
        final horizontal = kind == _SelectionHandle.stretchH;
        final a = horizontal
            ? ui.Offset(center.dx - r, center.dy)
            : ui.Offset(center.dx, center.dy - r);
        final b = horizontal
            ? ui.Offset(center.dx + r, center.dy)
            : ui.Offset(center.dx, center.dy + r);
        canvas.drawLine(a, b, iconPaint);
        const h = 5.0;
        if (horizontal) {
          canvas.drawLine(a, a + const ui.Offset(h, -h), iconPaint);
          canvas.drawLine(a, a + const ui.Offset(h, h), iconPaint);
          canvas.drawLine(b, b + const ui.Offset(-h, -h), iconPaint);
          canvas.drawLine(b, b + const ui.Offset(-h, h), iconPaint);
        } else {
          canvas.drawLine(a, a + const ui.Offset(-h, h), iconPaint);
          canvas.drawLine(a, a + const ui.Offset(h, h), iconPaint);
          canvas.drawLine(b, b + const ui.Offset(-h, -h), iconPaint);
          canvas.drawLine(b, b + const ui.Offset(h, -h), iconPaint);
        }
      } else if (kind == _SelectionHandle.rotate) {
        canvas.drawArc(
          ui.Rect.fromCircle(center: center, radius: r),
          -0.4,
          4.4,
          false,
          iconPaint,
        );
        final tip =
            center + ui.Offset(r * math.cos(-0.4), r * math.sin(-0.4));
        const a = 5.5;
        canvas.drawLine(tip, tip + const ui.Offset(-a, -1), iconPaint);
        canvas.drawLine(tip, tip + const ui.Offset(1, a), iconPaint);
      } else {
        final a = ui.Offset(center.dx - r, center.dy - r);
        final b = ui.Offset(center.dx + r, center.dy + r);
        canvas.drawLine(a, b, iconPaint);
        const h = 6.0;
        canvas.drawLine(a, a + const ui.Offset(h, 0), iconPaint);
        canvas.drawLine(a, a + const ui.Offset(0, h), iconPaint);
        canvas.drawLine(b, b + const ui.Offset(-h, 0), iconPaint);
        canvas.drawLine(b, b + const ui.Offset(0, -h), iconPaint);
      }
    }

    final gap = (radius * 2 + 8) / (scale <= 0 ? 1 : scale);
    if (selectedIds.length > 1) {
      ui.Rect? bounds;
      for (final id in selectedIds) {
        final el = document.elementById(id);
        if (el == null) continue;
        final rect = switch (el) {
          FolhaStrokeElement(:final stroke) => stroke.bounds,
          FolhaTextElement(:final box) => textBoxBounds(box),
          FolhaImageElement(:final image) => imageBounds(image),
          FolhaShapeElement(:final shape) => shapeBounds(shape),
        };
        bounds = bounds == null ? rect : bounds.expandToInclude(rect);
      }
      if (bounds == null) return;
      final rect = bounds;
      outlineCorners([
        rect.topLeft,
        rect.topRight,
        rect.bottomRight,
        rect.bottomLeft,
      ]);
      drawHandle(rect.bottomRight, kind: _SelectionHandle.resize);
      drawHandle(rect.centerRight, kind: _SelectionHandle.stretchH);
      drawHandle(rect.bottomCenter, kind: _SelectionHandle.stretchV);
      final rotatePos = rect.topCenter + ui.Offset(0, -gap);
      canvas.drawLine(
        _toScreen(rect.topCenter),
        _toScreen(rotatePos),
        outlinePaint,
      );
      drawHandle(rotatePos, kind: _SelectionHandle.rotate);
      return;
    }
    if (element is FolhaTextElement) {
      final box = element.box;
      final rect = textBoxBounds(box);
      ui.Offset corner(double sx, double sy) =>
          rect.center +
          _rotateOffset(
            ui.Offset(sx * rect.width / 2, sy * rect.height / 2),
            box.rotation,
          );
      drawHandle(corner(1, 1), kind: _SelectionHandle.resize);
      drawHandle(corner(1, 0), kind: _SelectionHandle.stretchH);
      drawHandle(corner(0, 1), kind: _SelectionHandle.stretchV);
      final rotatePos =
          corner(0, -1) + _rotateOffset(ui.Offset(0, -gap), box.rotation);
      canvas.drawLine(
        _toScreen(corner(0, -1)),
        _toScreen(rotatePos),
        outlinePaint,
      );
      drawHandle(rotatePos, kind: _SelectionHandle.rotate);
    } else if (element is FolhaImageElement) {
      final image = element.image;
      drawHandle(_imageCorner(image, 1, 1), kind: _SelectionHandle.resize);
      drawHandle(_imageCorner(image, 1, 0), kind: _SelectionHandle.stretchH);
      drawHandle(_imageCorner(image, 0, 1), kind: _SelectionHandle.stretchV);
      final rotatePos = _rotateHandlePosition(image, gap);
      canvas.drawLine(
        _toScreen(_imageCorner(image, 0, -1)),
        _toScreen(rotatePos),
        outlinePaint,
      );
      drawHandle(rotatePos, kind: _SelectionHandle.rotate);
    } else if (element is FolhaStrokeElement) {
      final rect = element.stroke.bounds;
      drawHandle(rect.bottomRight, kind: _SelectionHandle.resize);
      drawHandle(rect.centerRight, kind: _SelectionHandle.stretchH);
      drawHandle(rect.bottomCenter, kind: _SelectionHandle.stretchV);
      final rotatePos = rect.topCenter + ui.Offset(0, -gap);
      canvas.drawLine(
        _toScreen(rect.topCenter),
        _toScreen(rotatePos),
        outlinePaint,
      );
      drawHandle(rotatePos, kind: _SelectionHandle.rotate);
    } else if (element is FolhaShapeElement) {
      final shape = element.shape;
      if (shape.kind == FolhaShapeKind.line) {
        final (a, b) = _lineEndpoints(shape);
        drawHandle(a, kind: _SelectionHandle.endpointA);
        drawHandle(b, kind: _SelectionHandle.endpointB);
        return;
      }
      drawHandle(_shapeCorner(shape, 1, 1), kind: _SelectionHandle.resize);
      drawHandle(_shapeCorner(shape, 1, 0), kind: _SelectionHandle.stretchH);
      drawHandle(_shapeCorner(shape, 0, 1), kind: _SelectionHandle.stretchV);
      final rotatePos = _shapeRotateHandlePosition(shape, gap);
      canvas.drawLine(
        _toScreen(_shapeCorner(shape, 0, -1)),
        _toScreen(rotatePos),
        outlinePaint,
      );
      drawHandle(rotatePos, kind: _SelectionHandle.rotate);
    }
  }

  @override
  bool shouldRepaint(covariant _SelectionOverlayPainter old) =>
      old.document != document ||
      old.selectedIds != selectedIds ||
      old.matrix != matrix;
}
