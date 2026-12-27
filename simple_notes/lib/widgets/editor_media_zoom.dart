import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Borda mínima ao redor da mídia nos editores de foto e vídeo:
/// a mídia nunca encosta nas laterais da área dela (vertical ou
/// horizontal), sem invadir trilho/faixa nem controles, que ficam
/// fora desta área. Vale também ampliado: a pinça recorta dentro
/// da borda, que continua visível.
const editorMediaMargin = 12.0;

/// Faixa da pinça nos editores: a mesma do visualizador de mídia
/// (`_Zoomable` em file_viewers.dart) — 1 é a mídia inteira
/// cabendo na área (com a borda acima), sem encolher abaixo disso,
/// e 6 é o teto da ampliação.
const editorMediaMinScale = 1.0;
const editorMediaMaxScale = 6.0;

/// Área da mídia dos editores de foto e vídeo: borda mínima de
/// [editorMediaMargin] em volta e ampliação com dois dedos
/// (pinça) + pan, só de visualização — não altera arquivo, corte
/// nem traços.
///
/// Mesmo desenho da Folha: o `Listener` fica FORA do
/// `InteractiveViewer` (pan/zoom dele desligados), recebe o toque
/// cru antes de qualquer disputa de gesto e a locomoção de dois
/// dedos é feita à mão aqui. Um dedo é de quem usa: os callbacks
/// de ponteiro recebem o evento e o ponto já convertido para as
/// coordenadas da cena (a área dentro da borda, sem a ampliação),
/// então desenhar/cortar ampliado acerta o mesmo ponto da mídia
/// que sem ampliar. O segundo dedo vira pinça: [onTwoFingerStart]
/// avisa para descartar o gesto de um dedo em curso (traço em
/// andamento, arrasto de corte) e nenhum dedo volta a agir sozinho
/// até todos soltarem.
///
/// [mediaRectFor] diz onde a mídia cabe na cena (retângulo
/// centrado, sem corte) para o pan não perder a mídia de vista:
/// eixo em que a mídia ampliada é maior que a área, ela cobre a
/// área; eixo em que é menor, fica centrada. Sem ele, vale a cena
/// inteira. Girar o aparelho ou abrir/fechar a faixa só muda o
/// tamanho da área: a ampliação fica e o pan é reencaixado.
///
/// [onTap] é o toque curto de um dedo (pausar/retomar o vídeo),
/// sem brigar com a pinça: arrastar além da tolerância ou pôr o
/// segundo dedo cancela o toque. Com
/// [panWithOneFingerWhenZoomed], arrastar um dedo já ampliado
/// navega (vídeo); sem ele, um dedo é sempre da ferramenta
/// (desenhar/cortar na foto) e navegar é com os dois dedos, como
/// na Folha.
class EditorMediaZoom extends StatefulWidget {
  /// Matriz da ampliação, de quem usa: é ela que converte tela
  /// para cena e voltar ao enquadramento é `value = identity`
  /// (ex.: depois de girar/inverter/cortar a foto).
  final TransformationController controller;
  final Widget child;

  /// Retângulo da mídia dentro da cena de tamanho dado, ou `null`
  /// enquanto ele ainda não é conhecido.
  final Rect? Function(Size sceneSize)? mediaRectFor;

  /// Gesto de um dedo, com o ponto em coordenadas da cena.
  final void Function(PointerDownEvent event, Offset scenePoint)?
      onPointerDown;
  final void Function(PointerMoveEvent event, Offset scenePoint)?
      onPointerMove;
  final void Function(PointerUpEvent event, Offset scenePoint)? onPointerUp;
  final void Function(PointerCancelEvent event, Offset scenePoint)?
      onPointerCancel;

  /// Segundo dedo desceu: descartar o gesto de um dedo em curso.
  final VoidCallback? onTwoFingerStart;

  /// Toque curto de um dedo, sem arrastar.
  final VoidCallback? onTap;

  /// Arrastar um dedo já ampliado navega em vez de agir.
  final bool panWithOneFingerWhenZoomed;

  const EditorMediaZoom({
    super.key,
    required this.controller,
    required this.child,
    this.mediaRectFor,
    this.onPointerDown,
    this.onPointerMove,
    this.onPointerUp,
    this.onPointerCancel,
    this.onTwoFingerStart,
    this.onTap,
    this.panWithOneFingerWhenZoomed = false,
  });

  @override
  State<EditorMediaZoom> createState() => _EditorMediaZoomState();
}

class _EditorMediaZoomState extends State<EditorMediaZoom> {
  /// Tolerância do toque curto (a mesma do reconhecedor de toque
  /// do Flutter): arrastar além disso é pan/ferramenta, não toque.
  static const _tapSlop = 18.0;
  static const _tapTimeout = Duration(milliseconds: 500);

  /// Ponteiros na tela (id -> posição na área com borda), para o
  /// gesto de dois dedos.
  final Map<int, Offset> _pointers = {};

  /// True enquanto o gesto de dois dedos está ativo: nenhum dedo
  /// age sozinho até todos soltarem.
  bool _twoFingerGesture = false;
  Offset _twoFingerStartMidpoint = Offset.zero;
  double _twoFingerStartDistance = 0;
  Matrix4 _twoFingerStartMatrix = Matrix4.identity();

  int? _singlePointer;
  Offset _singleDownPosition = Offset.zero;
  Duration _singleDownTime = Duration.zero;

  Size _sceneSize = Size.zero;

  /// Ponto da área (com borda) -> ponto da janela da cena (sem a
  /// borda), que é onde a matriz da ampliação atua.
  Offset _viewportPoint(Offset local) =>
      local - const Offset(editorMediaMargin, editorMediaMargin);

  Offset _scenePoint(Offset local) =>
      widget.controller.toScene(_viewportPoint(local));

  void _onPointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = _viewportPoint(event.localPosition);
    if (_pointers.length == 2) {
      // Segundo dedo: vira pinça + pan. Quem usa descarta o gesto
      // de um dedo em curso no callback, sem aplicar nada dele.
      _beginTwoFingerGesture();
      return;
    }
    if (_twoFingerGesture || _singlePointer != null) return;
    _singlePointer = event.pointer;
    _singleDownPosition = event.localPosition;
    _singleDownTime = event.timeStamp;
    widget.onPointerDown?.call(event, _scenePoint(event.localPosition));
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_pointers.containsKey(event.pointer)) {
      _pointers[event.pointer] = _viewportPoint(event.localPosition);
    }
    if (_twoFingerGesture) {
      _updateTwoFingerGesture();
      return;
    }
    if (event.pointer != _singlePointer) return;
    if (widget.panWithOneFingerWhenZoomed &&
        widget.controller.value.getMaxScaleOnAxis() >
            editorMediaMinScale + 0.01) {
      // Já ampliado, arrastar um dedo navega; o toque curto
      // continua valendo pelo limite de distância na subida.
      // Translação por fora da matriz: o dedo arrasta em pixels
      // da tela, não da cena ampliada.
      final matrix = Matrix4.identity()
        ..translateByDouble(event.delta.dx, event.delta.dy, 0, 1)
        ..multiply(widget.controller.value);
      widget.controller.value = _clamped(matrix);
    }
    widget.onPointerMove?.call(event, _scenePoint(event.localPosition));
  }

  void _onPointerUp(PointerUpEvent event) {
    _pointers.remove(event.pointer);
    if (_twoFingerGesture) {
      // Só sai do modo dois dedos quando todos soltarem: o dedo
      // que sobra não volta a agir no meio do caminho.
      if (_pointers.isEmpty) {
        _twoFingerGesture = false;
        _singlePointer = null;
      }
      return;
    }
    if (event.pointer != _singlePointer) return;
    _singlePointer = null;
    widget.onPointerUp?.call(event, _scenePoint(event.localPosition));
    final isTap =
        (event.localPosition - _singleDownPosition).distance <= _tapSlop &&
        event.timeStamp - _singleDownTime <= _tapTimeout;
    if (isTap) widget.onTap?.call();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _pointers.remove(event.pointer);
    if (_twoFingerGesture) {
      if (_pointers.isEmpty) {
        _twoFingerGesture = false;
        _singlePointer = null;
      }
      return;
    }
    if (event.pointer != _singlePointer) return;
    _singlePointer = null;
    widget.onPointerCancel?.call(event, _scenePoint(event.localPosition));
  }

  /// Início da pinça: guarda o ponto de partida (meio, distância
  /// e matriz) e avisa quem usa para descartar o gesto em curso.
  void _beginTwoFingerGesture() {
    _twoFingerGesture = true;
    widget.onTwoFingerStart?.call();
    final points = _pointers.values.toList();
    _twoFingerStartMidpoint = (points[0] + points[1]) / 2;
    _twoFingerStartDistance = (points[0] - points[1]).distance;
    _twoFingerStartMatrix = widget.controller.value.clone();
  }

  /// Pinça + pan: a matriz nova leva o meio inicial para o meio
  /// atual, escalando pela razão das distâncias dentro da faixa
  /// [editorMediaMinScale]–[editorMediaMaxScale], e o pan é
  /// reencaixado para a mídia não sair de vista.
  void _updateTwoFingerGesture() {
    if (_pointers.length < 2) return;
    final points = _pointers.values.toList();
    final midpoint = (points[0] + points[1]) / 2;
    final distance = (points[0] - points[1]).distance;
    var scale = _twoFingerStartDistance > 0
        ? distance / _twoFingerStartDistance
        : 1.0;
    final currentScale = _twoFingerStartMatrix.getMaxScaleOnAxis();
    final targetScale = (currentScale * scale).clamp(
      editorMediaMinScale,
      editorMediaMaxScale,
    );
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
    widget.controller.value = _clamped(matrix);
  }

  /// Reencaixa escala e pan: escala dentro da faixa e mídia sem
  /// sair de vista (cobre a área no eixo em que é maior, centrada
  /// no eixo em que é menor). Em 1× isso é o enquadramento de
  /// sempre, mídia inteira e centrada com a borda em volta.
  Matrix4 _clamped(Matrix4 matrix) {
    final scene = _sceneSize;
    if (scene.isEmpty) return matrix;
    var scale = matrix.getMaxScaleOnAxis();
    var tx = matrix.storage[12];
    var ty = matrix.storage[13];
    final clampedScale = scale.clamp(
      editorMediaMinScale,
      editorMediaMaxScale,
    );
    if (clampedScale != scale && scale > 0) {
      // Escala cortada no limite mantendo o centro da área fixo.
      final ratio = clampedScale / scale;
      tx = scene.width / 2 - ratio * (scene.width / 2 - tx);
      ty = scene.height / 2 - ratio * (scene.height / 2 - ty);
      scale = clampedScale;
    }
    final media =
        widget.mediaRectFor?.call(scene) ?? (Offset.zero & scene);
    tx = _clampAxis(tx, media.left, media.width, scene.width, scale);
    ty = _clampAxis(ty, media.top, media.height, scene.height, scale);
    return Matrix4.identity()
      ..translateByDouble(tx, ty, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
  }

  double _clampAxis(
    double translation,
    double mediaStart,
    double mediaLength,
    double viewportLength,
    double scale,
  ) {
    if (mediaLength * scale <= viewportLength) {
      // Mídia menor que a área neste eixo: centrada, sem pan.
      return viewportLength / 2 - scale * (mediaStart + mediaLength / 2);
    }
    // Mídia maior: cobre a área, sem mostrar além das bordas dela.
    final min = viewportLength - scale * (mediaStart + mediaLength);
    final max = -scale * mediaStart;
    return translation.clamp(min, max);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final sceneSize = Size(
          math.max(0, constraints.maxWidth - editorMediaMargin * 2),
          math.max(0, constraints.maxHeight - editorMediaMargin * 2),
        );
        if (_sceneSize != Size.zero && _sceneSize != sceneSize) {
          // Área mudou (girar o aparelho, abrir/fechar a faixa):
          // a ampliação fica, o pan reencaixa no tamanho novo.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            widget.controller.value = _clamped(widget.controller.value);
          });
        }
        _sceneSize = sceneSize;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          child: Padding(
            padding: const EdgeInsets.all(editorMediaMargin),
            child: InteractiveViewer(
              transformationController: widget.controller,
              boundaryMargin: const EdgeInsets.all(double.infinity),
              minScale: editorMediaMinScale,
              maxScale: editorMediaMaxScale,
              // Pan/zoom do InteractiveViewer desligados: quem
              // move a matriz é a pinça manual acima, para um dedo
              // continuar sendo da ferramenta/toque.
              panEnabled: false,
              scaleEnabled: false,
              child: SizedBox.fromSize(size: sceneSize, child: widget.child),
            ),
          ),
        );
      },
    );
  }
}
