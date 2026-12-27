import 'dart:math' as math;
import 'dart:ui';

import '../utils/file_kind.dart';

/// Lógica pura da edição de mídia (menu ⋮ do visualizador, corte de
/// imagem e recorte de vídeo), separada das telas para ser testável
/// sem aparelho: ordem das opções, geometria do retângulo de corte,
/// tamanho de saída das transformações e limites do recorte.

/// Opções do menu ⋮ do visualizador de uma anotação.
enum MediaMenuAction {
  editImage,
  editVideo,
  showInNote,
  extractZip,
  share,
  delete,
  search,
  readingMode,
  openExternal,
}

/// Tipos com pesquisa interna (mesma lista que o menu já tinha).
const searchableFileKinds = <FileKind>{
  FileKind.pdf,
  FileKind.text,
  FileKind.code,
  FileKind.markdown,
  FileKind.csv,
  FileKind.xlsx,
  FileKind.docx,
  FileKind.epub,
  FileKind.pptx,
  FileKind.zip,
  FileKind.html,
};

/// Opções do menu ⋮, na ordem da tela: editar (só imagem/vídeo),
/// mostrar na nota, extrair na nota (só ZIP dentro de uma nota),
/// compartilhar, excluir e, depois, as que já existiam (pesquisar
/// onde aplicável, modo leitura do PDF e abrir em outro app).
/// [inNote] falso (arquivo sem anotação, ex.: "Abrir com") esconde
/// mostrar/extrair/compartilhar/excluir, que dependem da anotação.
List<MediaMenuAction> mediaMenuActions({
  required FileKind kind,
  required bool inNote,
}) {
  return [
    if (kind == FileKind.image) MediaMenuAction.editImage,
    if (kind == FileKind.video) MediaMenuAction.editVideo,
    if (inNote) MediaMenuAction.showInNote,
    if (inNote && kind == FileKind.zip) MediaMenuAction.extractZip,
    if (inNote) MediaMenuAction.share,
    if (inNote) MediaMenuAction.delete,
    if (searchableFileKinds.contains(kind)) MediaMenuAction.search,
    if (kind == FileKind.pdf) MediaMenuAction.readingMode,
    MediaMenuAction.openExternal,
  ];
}

/// Índice que o swipe assume depois de excluir a mídia de [current]
/// restando [newLength] mídias: a seguinte ocupa o lugar; excluindo a
/// última da lista, volta uma; sem nenhuma, `null` (sai da tela).
int? indexAfterDelete(int current, int newLength) {
  if (newLength <= 0) return null;
  return math.max(0, math.min(current, newLength - 1));
}

// ---------------------------------------------------------------------
// Corte de imagem (retângulo normalizado 0..1 sobre a imagem exibida)
// ---------------------------------------------------------------------

/// Alça arrastada do retângulo de corte: cantos, bordas ou o miolo
/// (mover o retângulo inteiro).
enum CropHandle {
  topLeft,
  top,
  topRight,
  left,
  move,
  right,
  bottomLeft,
  bottom,
  bottomRight,
}

/// Menor lado do corte, em fração da imagem: evita retângulo de
/// largura/altura zero, impossível de recuperar arrastando.
const double minCropFraction = 0.05;

/// Mantém o retângulo dentro da imagem e com lado mínimo.
Rect clampCropRect(Rect rect, {double minSide = minCropFraction}) {
  var left = rect.left.clamp(0.0, 1.0 - minSide);
  var top = rect.top.clamp(0.0, 1.0 - minSide);
  var right = rect.right.clamp(left + minSide, 1.0);
  var bottom = rect.bottom.clamp(top + minSide, 1.0);
  // Se a borda direita/inferior estourou, puxa a oposta para dentro
  // mantendo o lado mínimo (retângulo encostado na borda).
  if (right - left < minSide) left = right - minSide;
  if (bottom - top < minSide) top = bottom - minSide;
  return Rect.fromLTRB(left, top, right, bottom);
}

/// Aplica o arrasto de [delta] (normalizado) à alça [handle] do
/// retângulo [rect], já limitado à imagem e ao lado mínimo.
Rect dragCropRect(Rect rect, CropHandle handle, Offset delta) {
  var left = rect.left;
  var top = rect.top;
  var right = rect.right;
  var bottom = rect.bottom;
  switch (handle) {
    case CropHandle.move:
      final dx = delta.dx.clamp(-left, 1.0 - right);
      final dy = delta.dy.clamp(-top, 1.0 - bottom);
      return Rect.fromLTRB(left + dx, top + dy, right + dx, bottom + dy);
    case CropHandle.topLeft:
      left += delta.dx;
      top += delta.dy;
    case CropHandle.top:
      top += delta.dy;
    case CropHandle.topRight:
      right += delta.dx;
      top += delta.dy;
    case CropHandle.left:
      left += delta.dx;
    case CropHandle.right:
      right += delta.dx;
    case CropHandle.bottomLeft:
      left += delta.dx;
      bottom += delta.dy;
    case CropHandle.bottom:
      bottom += delta.dy;
    case CropHandle.bottomRight:
      right += delta.dx;
      bottom += delta.dy;
  }
  // Arrastar uma borda para além da oposta para no lado mínimo, sem
  // inverter o retângulo.
  if (handle == CropHandle.left ||
      handle == CropHandle.topLeft ||
      handle == CropHandle.bottomLeft) {
    left = left.clamp(0.0, right - minCropFraction);
  }
  if (handle == CropHandle.right ||
      handle == CropHandle.topRight ||
      handle == CropHandle.bottomRight) {
    right = right.clamp(left + minCropFraction, 1.0);
  }
  if (handle == CropHandle.top ||
      handle == CropHandle.topLeft ||
      handle == CropHandle.topRight) {
    top = top.clamp(0.0, bottom - minCropFraction);
  }
  if (handle == CropHandle.bottom ||
      handle == CropHandle.bottomLeft ||
      handle == CropHandle.bottomRight) {
    bottom = bottom.clamp(top + minCropFraction, 1.0);
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

/// Qual alça está sob [point] (normalizado), dado o retângulo
/// [rect] e a tolerância [tolerance] (normalizada) ao redor das
/// bordas/cantos. Cantos vencem bordas; dentro do retângulo, mover;
/// fora, `null`.
CropHandle? cropHandleAt(Rect rect, Offset point, double tolerance) {
  bool near(double a, double b) => (a - b).abs() <= tolerance;
  final onLeft = near(point.dx, rect.left);
  final onRight = near(point.dx, rect.right);
  final onTop = near(point.dy, rect.top);
  final onBottom = near(point.dy, rect.bottom);
  final withinX = point.dx >= rect.left - tolerance &&
      point.dx <= rect.right + tolerance;
  final withinY = point.dy >= rect.top - tolerance &&
      point.dy <= rect.bottom + tolerance;
  if (!withinX || !withinY) return null;
  if (onTop && onLeft) return CropHandle.topLeft;
  if (onTop && onRight) return CropHandle.topRight;
  if (onBottom && onLeft) return CropHandle.bottomLeft;
  if (onBottom && onRight) return CropHandle.bottomRight;
  if (onTop) return CropHandle.top;
  if (onBottom) return CropHandle.bottom;
  if (onLeft) return CropHandle.left;
  if (onRight) return CropHandle.right;
  if (rect.contains(point)) return CropHandle.move;
  return null;
}

/// Retângulo de corte em pixels da imagem de [imageSize]: arredonda
/// para fora (não perde a borda escolhida) e garante ao menos 1 px.
Rect cropPixelRect(Rect normalized, Size imageSize) {
  final r = clampCropRect(normalized, minSide: 0);
  final left = (r.left * imageSize.width).floor().clamp(
    0,
    imageSize.width.toInt() - 1,
  );
  final top = (r.top * imageSize.height).floor().clamp(
    0,
    imageSize.height.toInt() - 1,
  );
  var right = (r.right * imageSize.width).ceil().clamp(
    left + 1,
    imageSize.width.toInt(),
  );
  var bottom = (r.bottom * imageSize.height).ceil().clamp(
    top + 1,
    imageSize.height.toInt(),
  );
  if (right <= left) right = left + 1;
  if (bottom <= top) bottom = top + 1;
  return Rect.fromLTRB(
    left.toDouble(),
    top.toDouble(),
    right.toDouble(),
    bottom.toDouble(),
  );
}

/// Tamanho de saída ao girar [size] por [quarterTurns] quartos de
/// volta (qualquer inteiro, inclusive negativo): ímpar troca os eixos.
Size rotatedSize(Size size, int quarterTurns) {
  return quarterTurns.isOdd ? Size(size.height, size.width) : size;
}

// ---------------------------------------------------------------------
// Recorte de vídeo (início/fim dentro da duração)
// ---------------------------------------------------------------------

/// Trecho escolhido do vídeo. Invariantes: `0 <= start < end <=
/// duration` e pelo menos [minTrimLength] de trecho (um recorte de
/// duração zero não gera arquivo válido).
class TrimRange {
  final Duration start;
  final Duration end;
  final Duration duration;

  const TrimRange._(this.start, this.end, this.duration);

  static const Duration minTrimLength = Duration(milliseconds: 500);

  /// Trecho inteiro do vídeo.
  factory TrimRange.full(Duration duration) =>
      TrimRange._(Duration.zero, duration, duration);

  /// Trecho [start]..[end] limitado à duração e ao comprimento
  /// mínimo. Duração menor que o mínimo devolve o vídeo inteiro.
  factory TrimRange.clamped({
    required Duration start,
    required Duration end,
    required Duration duration,
  }) {
    if (duration <= minTrimLength) return TrimRange.full(duration);
    var s = start.clamp(Duration.zero, duration - minTrimLength);
    var e = end.clamp(s + minTrimLength, duration);
    if (e - s < minTrimLength) {
      s = (e - minTrimLength).clamp(Duration.zero, duration);
    }
    return TrimRange._(s, e, duration);
  }

  Duration get length => end - start;

  /// True quando o trecho é o vídeo inteiro (nada a recortar).
  bool get isFull => start == Duration.zero && end == duration;

  TrimRange withStart(Duration value) =>
      TrimRange.clamped(start: value, end: end, duration: duration);

  TrimRange withEnd(Duration value) =>
      TrimRange.clamped(start: start, end: value, duration: duration);

  @override
  bool operator ==(Object other) =>
      other is TrimRange &&
      other.start == start &&
      other.end == end &&
      other.duration == duration;

  @override
  int get hashCode => Object.hash(start, end, duration);
}

/// Plano real do recorte sem re-encodar: o vídeo só pode começar num
/// quadro-chave, então o início efetivo ([actualStart], sondado no
/// nativo) pode ficar antes do início escolhido — e a duração do
/// arquivo salvo é `end - actualStart`, não `end - start`. A tela
/// mostra [expectedLength] para o tempo exibido bater com o salvo.
class TrimPlan {
  /// Início escolhido no controle.
  final Duration requestedStart;

  /// Início efetivo: quadro-chave onde o corte realmente começa.
  final Duration actualStart;
  final Duration end;

  const TrimPlan({
    required this.requestedStart,
    required this.actualStart,
    required this.end,
  });

  /// Duração esperada do arquivo salvo (dentro de ~1 quadro/áudio:
  /// a última amostra antes do fim dura até perto dele).
  Duration get expectedLength => end - actualStart;

  /// Quanto o quadro-chave antecipou o início escolhido.
  Duration get headExtra => requestedStart - actualStart;
}

/// Monta o plano limitando o início efetivo a `[0, end]`: sondagem
/// fora disso (arquivo trocado, nativo inconsistente) não pode gerar
/// duração negativa nem maior que o vídeo.
TrimPlan trimPlan({
  required Duration requestedStart,
  required Duration actualStart,
  required Duration end,
}) {
  return TrimPlan(
    requestedStart: requestedStart,
    actualStart: actualStart.clamp(Duration.zero, end),
    end: end,
  );
}

/// Margem de varredura depois do fim do trecho: amostras de vídeo em
/// ordem de decodificação (B-frames) têm PTS fora de ordem, então a
/// primeira amostra com PTS além do fim NÃO encerra a cópia — as
/// seguintes ainda podem pertencer ao trecho. Só para de varrer
/// quando o PTS passa do fim por esta margem (espelhado no nativo).
const Duration trimReorderMargin = Duration(seconds: 2);

/// PTS rebaseado de uma amostra, ou `null` se ela fica fora do
/// trecho: antes do início efetivo (áudio anterior ao quadro-chave,
/// B-frames apresentados antes dele — incluí-los sem as referências
/// era a travadinha no início) ou a partir do fim. Todas as faixas
/// rebaseiam pelo mesmo [actualStart], então o vídeo começa em ~0 e
/// o offset relativo áudio×vídeo se preserva.
Duration? rebasedSampleTime({
  required Duration sampleTime,
  required Duration actualStart,
  required Duration end,
}) {
  if (sampleTime < actualStart || sampleTime >= end) return null;
  return sampleTime - actualStart;
}

/// True quando a varredura de amostras pode parar: PTS além do fim
/// por mais que [trimReorderMargin] (nenhuma amostra seguinte, mesmo
/// fora de ordem, volta para dentro do trecho).
bool trimScanFinished({
  required Duration sampleTime,
  required Duration end,
}) {
  return sampleTime >= end + trimReorderMargin;
}

extension on Duration {
  Duration clamp(Duration min, Duration max) {
    if (this < min) return min;
    if (this > max) return max;
    return this;
  }
}
