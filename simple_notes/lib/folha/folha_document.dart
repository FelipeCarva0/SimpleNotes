import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';

/// Sprint 23 (RF27 — Folha I) — modelo do arquivo `.folha`.
/// Sprint 24 (RF27 — Folha II) — caixas de texto, imagens, seleção e
/// z-order: cada elemento tem um `id` estável e o documento guarda a
/// ordem de pintura (`order`), para trazer para frente / enviar para
/// trás sobreviver ao salvar e reabrir.
///
/// Um `.folha` é um **ZIP** com:
/// - `manifest.json`: versão, traços de caneta, caixas de texto e imagens;
/// - `images/`: arquivos de imagem embutidos (copiados, nunca
///   referenciados — Sprint 24).
///
/// O arquivo é salvo via `MediaStorage` com caminho relativo e a anotação
/// é criada via `appendMessages` (metadados cifrados em nota
/// protegida; bytes em claro, como no D7 — invariante 68).

/// MIME guardado em `Messages.arquivoMimeType` para folhas.
const folhaMimeType = 'application/x-simple-notes-folha';

/// Extensão do arquivo da folha (sem o ponto).
const folhaExtension = 'folha';

/// Nome de exibição padrão de uma folha nova.
String defaultFolhaFileName(DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'Folha ${now.year}${two(now.month)}${two(now.day)}-'
      '${two(now.hour)}${two(now.minute)}${two(now.second)}.$folhaExtension';
}

/// Gerador de ids estáveis para os elementos da folha (traços, textos
/// e imagens). O `id` identifica o elemento no `order` do documento
/// (z-order) e na seleção do editor; por isso precisa sobreviver ao
/// salvar e reabrir — ele é persistido no manifesto. Arquivos antigos
/// (Sprint 23) não têm `id`: um novo é gerado na leitura.
int _nextElementId = 0;

String _newElementId(String prefix) => '$prefix${_nextElementId++}';

/// Observa um `id` lido de arquivo e avança o contador para além dele,
/// para ids gerados depois nunca colidirem com ids já persistidos.
void _observeElementId(String id) {
  final match = RegExp(r'(\d+)$').firstMatch(id);
  if (match == null) return;
  final n = int.tryParse(match.group(1)!);
  if (n != null && n >= _nextElementId) _nextElementId = n + 1;
}

/// Um traço de caneta: pontos simplificados, cor ARGB e espessura.
///
/// Os pontos são **imutáveis** depois de criados (o editor acumula os
/// pontos do traço em curso numa lista à parte e só cria o [FolhaStroke]
/// ao soltar o dedo). O [bounds] é calculado na construção e usado pelo
/// culling do pintor — com milhares de traços, só desenhar o que está na
/// área visível.
/// Risco da borracha parcial sobre um traço: caminho do dedo e
/// raio. Guardado no próprio traço e recortado na pintura
/// (BlendMode.clear), então um risco fino em curva dentro de um
/// traço grosso abre um sulco seguindo a curva — cortar só a
/// linha central não conseguia isso.
class FolhaErasePath {
  final List<ui.Offset> points;
  final double radius;
  const FolhaErasePath({required this.points, required this.radius});

  Map<String, Object?> toJson() => {
    'radius': radius,
    'points': points.map((p) => [p.dx, p.dy]).toList(),
  };

  static FolhaErasePath fromJson(Map<String, Object?> json) {
    final radius = json['radius'];
    final rawPoints = json['points'];
    if (radius is! num ||
        !radius.isFinite ||
        radius <= 0 ||
        rawPoints is! List ||
        rawPoints.isEmpty ||
        rawPoints.length > 100000) {
      throw const FormatException('Borracha inválida no manifesto.');
    }
    final points = <ui.Offset>[];
    for (final raw in rawPoints) {
      if (raw is! List ||
          raw.length != 2 ||
          raw[0] is! num ||
          raw[1] is! num ||
          !(raw[0] as num).isFinite ||
          !(raw[1] as num).isFinite) {
        throw const FormatException('Ponto inválido no manifesto.');
      }
      points.add(
        ui.Offset((raw[0] as num).toDouble(), (raw[1] as num).toDouble()),
      );
    }
    return FolhaErasePath(points: points, radius: radius.toDouble());
  }
}

double _opacityOf(Map<String, Object?> json) {
  final v = json['opacity'];
  return v is num && v.isFinite ? v.toDouble().clamp(0.0, 1.0) : 1.0;
}

int _withOpacity(int color, double opacity) =>
    (color & 0x00FFFFFF) | ((opacity.clamp(0.0, 1.0) * 255).round() << 24);

class FolhaStroke {
  final String id;
  final List<ui.Offset> points;
  final int color;
  final double width;
  final ui.Rect bounds;

  /// Ponta reta (corte da borracha parcial) em vez de redonda.
  final bool flatStart;
  final bool flatEnd;
  final List<FolhaErasePath> erasures;
  final double opacity;

  FolhaStroke({
    String? id,
    required this.points,
    required this.color,
    required this.width,
    this.flatStart = false,
    this.flatEnd = false,
    this.erasures = const [],
    this.opacity = 1,
  }) : id = id ?? _newElementId('s'),
       bounds = _boundsOf(points, width);

  /// Cópia com todos os pontos (e riscos de borracha)
  /// transformados: mover, duplicar, girar e esticar um traço
  /// selecionado.
  FolhaStroke transformed(
    ui.Offset Function(ui.Offset) fn, {
    String? id,
    double? width,
  }) => FolhaStroke(
    id: id ?? this.id,
    points: points.map(fn).toList(),
    color: color,
    width: width ?? this.width,
    flatStart: flatStart,
    flatEnd: flatEnd,
    erasures: erasures
        .map(
          (e) => FolhaErasePath(points: e.points.map(fn).toList(), radius: e.radius),
        )
        .toList(),
    opacity: opacity,
  );

  FolhaStroke copyWith({List<FolhaErasePath>? erasures}) => FolhaStroke(
    id: id,
    points: points,
    color: color,
    width: width,
    flatStart: flatStart,
    flatEnd: flatEnd,
    erasures: erasures ?? this.erasures,
    opacity: opacity,
  );

  static ui.Rect _boundsOf(List<ui.Offset> points, double width) {
    if (points.isEmpty) return ui.Rect.zero;
    var minX = points.first.dx;
    var maxX = minX;
    var minY = points.first.dy;
    var maxY = minY;
    for (final p in points) {
      if (p.dx < minX) minX = p.dx;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dy > maxY) maxY = p.dy;
    }
    final half = width / 2;
    return ui.Rect.fromLTRB(minX - half, minY - half, maxX + half, maxY + half);
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'color': color,
    'width': width,
    'points': points.map((p) => [p.dx, p.dy]).toList(),
    if (flatStart) 'flatStart': true,
    if (flatEnd) 'flatEnd': true,
    if (erasures.isNotEmpty)
      'erasures': erasures.map((e) => e.toJson()).toList(),
    if (opacity < 1) 'opacity': opacity,
  };

  static FolhaStroke fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final color = json['color'];
    final width = json['width'];
    final rawPoints = json['points'];
    if (color is! int ||
        width is! num ||
        !width.isFinite ||
        width <= 0 ||
        width > 1000 ||
        rawPoints is! List ||
        rawPoints.length > 100000) {
      throw const FormatException('Traço inválido no manifesto da folha.');
    }
    if (id is String && id.isNotEmpty) _observeElementId(id);
    final points = <ui.Offset>[];
    for (final raw in rawPoints) {
      if (raw is! List ||
          raw.length != 2 ||
          raw[0] is! num ||
          raw[1] is! num ||
          !(raw[0] as num).isFinite ||
          !(raw[1] as num).isFinite) {
        throw const FormatException('Ponto inválido no manifesto da folha.');
      }
      points.add(ui.Offset((raw[0] as num).toDouble(), (raw[1] as num).toDouble()));
    }
    if (points.isEmpty) {
      throw const FormatException('Traço sem pontos no manifesto da folha.');
    }
    return FolhaStroke(
      id: id is String && id.isNotEmpty ? id : null,
      points: points,
      color: color,
      width: width.toDouble(),
      flatStart: json['flatStart'] == true,
      flatEnd: json['flatEnd'] == true,
      opacity: _opacityOf(json),
      erasures: json['erasures'] is List
          ? (json['erasures'] as List)
                .map((e) => FolhaErasePath.fromJson(e as Map<String, Object?>))
                .toList()
          : const [],
    );
  }
}

/// Largura máxima de quebra de uma caixa de texto sem largura
/// definida pela alça: texto curto ocupa só o próprio tamanho e
/// texto longo quebra aqui, em vez de virar uma linha infinita.
const folhaTextBoxMaxWidth = 480.0;

/// Caixa de texto da folha (Sprint 24).
///
/// [position] é o canto superior esquerdo. [width] é a largura de
/// quebra de linha: quando definida (pela alça de redimensionar), o
/// texto refluí nela; quando `null`, a caixa acompanha o conteúdo
/// até [folhaTextBoxMaxWidth], quebrando linha a partir daí.
/// Arquivos antigos não têm `width` — decodificam com `null`.
class FolhaTextBox {
  final String id;
  final ui.Offset position;
  final String text;
  final double fontSize;
  final int color;
  final double? width;
  final double opacity;
  final double rotation;
  final double scaleX;
  final double scaleY;

  FolhaTextBox({
    String? id,
    required this.position,
    required this.text,
    required this.fontSize,
    required this.color,
    this.width,
    this.opacity = 1,
    this.rotation = 0,
    this.scaleX = 1,
    this.scaleY = 1,
  }) : id = id ?? _newElementId('t');

  Map<String, Object?> toJson() => {
    'id': id,
    'x': position.dx,
    'y': position.dy,
    'text': text,
    'fontSize': fontSize,
    'color': color,
    if (width != null) 'width': width,
    if (opacity < 1) 'opacity': opacity,
    if (rotation != 0) 'rotation': rotation,
    if (scaleX != 1) 'scaleX': scaleX,
    if (scaleY != 1) 'scaleY': scaleY,
  };

  static FolhaTextBox fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final x = json['x'];
    final y = json['y'];
    final text = json['text'];
    final fontSize = json['fontSize'];
    final color = json['color'];
    final width = json['width'];
    if (x is! num ||
        !x.isFinite ||
        y is! num ||
        !y.isFinite ||
        text is! String ||
        fontSize is! num ||
        !fontSize.isFinite ||
        fontSize <= 0 ||
        fontSize > 1000 ||
        color is! int ||
        (width != null &&
            (width is! num || !width.isFinite || width <= 0))) {
      throw const FormatException(
        'Caixa de texto inválida no manifesto da folha.',
      );
    }
    if (id is String && id.isNotEmpty) _observeElementId(id);
    return FolhaTextBox(
      id: id is String && id.isNotEmpty ? id : null,
      position: ui.Offset(x.toDouble(), y.toDouble()),
      text: text,
      fontSize: fontSize.toDouble(),
      color: color,
      width: (width as num?)?.toDouble(),
      opacity: _opacityOf(json),
    );
  }
}

/// Imagem embutida na folha (Sprint 24).
/// O arquivo vive dentro do ZIP em `images/<nome>`; nunca referenciado
/// (copiado para dentro do `.folha` ao inserir).
///
/// [position] é o canto superior esquerdo **antes** da rotação; a
/// rotação ([rotation], em radianos) gira em torno do centro da imagem.
class FolhaImage {
  final String id;
  final String fileName;
  final ui.Offset position;
  final double width;
  final double height;
  final double rotation;
  final double opacity;

  FolhaImage({
    String? id,
    required this.fileName,
    required this.position,
    required this.width,
    required this.height,
    this.rotation = 0,
    this.opacity = 1,
  }) : id = id ?? _newElementId('i');

  Map<String, Object?> toJson() => {
    'id': id,
    'file': fileName,
    'x': position.dx,
    'y': position.dy,
    'width': width,
    'height': height,
    'rotation': rotation,
    if (opacity < 1) 'opacity': opacity,
    if (rotation != 0) 'rotation': rotation,
  };

  static FolhaImage fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final file = json['file'];
    final x = json['x'];
    final y = json['y'];
    final width = json['width'];
    final height = json['height'];
    final rotation = json['rotation'];
    if (file is! String ||
        file.isEmpty ||
        x is! num ||
        !x.isFinite ||
        y is! num ||
        !y.isFinite ||
        width is! num ||
        !width.isFinite ||
        width <= 0 ||
        width > 100000 ||
        height is! num ||
        !height.isFinite ||
        height <= 0 ||
        height > 100000 ||
        (rotation != null && (rotation is! num || !rotation.isFinite))) {
      throw const FormatException('Imagem inválida no manifesto da folha.');
    }
    if (id is String && id.isNotEmpty) _observeElementId(id);
    return FolhaImage(
      id: id is String && id.isNotEmpty ? id : null,
      fileName: file,
      position: ui.Offset(x.toDouble(), y.toDouble()),
      width: width.toDouble(),
      height: height.toDouble(),
      rotation: (rotation as num?)?.toDouble() ?? 0,
      opacity: _opacityOf(json),
    );
  }
}

enum FolhaShapeKind { triangle, square, circle, line }

/// Forma geométrica da folha: triângulo, quadrado, círculo ou
/// linha reta. [position] é o canto superior esquerdo antes da
/// rotação (gira em torno do centro, como a imagem). Borda com
/// [strokeColor]/[strokeWidth]; [fillColor] null = sem
/// preenchimento (linha reta nunca preenche).
class FolhaShape {
  final String id;
  final FolhaShapeKind kind;
  final ui.Offset position;
  final double width;
  final double height;
  final double rotation;
  final int? strokeColor;
  final double strokeWidth;
  final int? fillColor;
  final double opacity;

  FolhaShape({
    String? id,
    required this.kind,
    required this.position,
    required this.width,
    required this.height,
    this.rotation = 0,
    this.strokeColor = 0xFF000000,
    this.strokeWidth = 4,
    this.fillColor,
    this.opacity = 1,
  }) : id = id ?? _newElementId('f');

  FolhaShape copyWith({
    ui.Offset? position,
    double? width,
    double? height,
    double? rotation,
    int? strokeColor,
    bool clearStroke = false,
    double? strokeWidth,
    int? fillColor,
    bool clearFill = false,
    double? opacity,
  }) => FolhaShape(
    id: id,
    kind: kind,
    position: position ?? this.position,
    width: width ?? this.width,
    height: height ?? this.height,
    rotation: rotation ?? this.rotation,
    strokeColor: clearStroke ? null : strokeColor ?? this.strokeColor,
    strokeWidth: strokeWidth ?? this.strokeWidth,
    fillColor: clearFill ? null : (fillColor ?? this.fillColor),
    opacity: opacity ?? this.opacity,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'x': position.dx,
    'y': position.dy,
    'width': width,
    'height': height,
    'rotation': rotation,
    if (strokeColor != null) 'strokeColor': strokeColor,
    'strokeWidth': strokeWidth,
    if (fillColor != null) 'fillColor': fillColor,
    if (opacity < 1) 'opacity': opacity,
    if (rotation != 0) 'rotation': rotation,
  };

  static FolhaShape fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final kind = FolhaShapeKind.values
        .where((k) => k.name == json['kind'])
        .firstOrNull;
    final x = json['x'];
    final y = json['y'];
    final width = json['width'];
    final height = json['height'];
    final rotation = json['rotation'];
    final strokeColor = json['strokeColor'];
    final strokeWidth = json['strokeWidth'];
    final fillColor = json['fillColor'];
    if (kind == null ||
        x is! num ||
        !x.isFinite ||
        y is! num ||
        !y.isFinite ||
        width is! num ||
        !width.isFinite ||
        width <= 0 ||
        width > 100000 ||
        height is! num ||
        !height.isFinite ||
        height <= 0 ||
        height > 100000 ||
        (rotation != null && (rotation is! num || !rotation.isFinite)) ||
        (strokeColor != null && strokeColor is! int) ||
        (strokeWidth != null &&
            (strokeWidth is! num || !strokeWidth.isFinite)) ||
        (fillColor != null && fillColor is! int)) {
      throw const FormatException('Forma inválida no manifesto da folha.');
    }
    if (id is String && id.isNotEmpty) _observeElementId(id);
    return FolhaShape(
      id: id is String && id.isNotEmpty ? id : null,
      kind: kind,
      position: ui.Offset(x.toDouble(), y.toDouble()),
      width: width.toDouble(),
      height: height.toDouble(),
      rotation: (rotation as num?)?.toDouble() ?? 0,
      strokeColor: strokeColor as int?,
      strokeWidth: (strokeWidth as num?)?.toDouble() ?? 4,
      fillColor: fillColor as int?,
      opacity: _opacityOf(json),
    );
  }
}

ui.Offset shapeCenter(FolhaShape shape) => ui.Offset(
  shape.position.dx + shape.width / 2,
  shape.position.dy + shape.height / 2,
);

ui.Rect shapeBounds(FolhaShape shape) {
  final center = shapeCenter(shape);
  final cos = math.cos(shape.rotation).abs();
  final sin = math.sin(shape.rotation).abs();
  final halfWidth = shape.width / 2 * cos + shape.height / 2 * sin;
  final halfHeight = shape.width / 2 * sin + shape.height / 2 * cos;
  return ui.Rect.fromLTRB(
    center.dx - halfWidth,
    center.dy - halfHeight,
    center.dx + halfWidth,
    center.dy + halfHeight,
  );
}

/// Um elemento da folha na ordem de pintura (do fundo para a frente).
/// É a unidade do z-order e da seleção do editor.
sealed class FolhaElement {
  const FolhaElement();
  String get id;
}

class FolhaStrokeElement extends FolhaElement {
  final FolhaStroke stroke;
  const FolhaStrokeElement(this.stroke);
  @override
  String get id => stroke.id;
}

class FolhaTextElement extends FolhaElement {
  final FolhaTextBox box;
  const FolhaTextElement(this.box);
  @override
  String get id => box.id;
}

class FolhaImageElement extends FolhaElement {
  final FolhaImage image;
  const FolhaImageElement(this.image);
  @override
  String get id => image.id;
}

class FolhaShapeElement extends FolhaElement {
  final FolhaShape shape;
  const FolhaShapeElement(this.shape);
  @override
  String get id => shape.id;
}

/// Centro de uma imagem (pivô da rotação).
ui.Offset imageCenter(FolhaImage image) => ui.Offset(
  image.position.dx + image.width / 2,
  image.position.dy + image.height / 2,
);

/// Retângulo alinhado aos eixos que contém a imagem (girada).
ui.Rect imageBounds(FolhaImage image) {
  final center = imageCenter(image);
  final cos = math.cos(image.rotation).abs();
  final sin = math.sin(image.rotation).abs();
  final halfWidth = image.width / 2 * cos + image.height / 2 * sin;
  final halfHeight = image.width / 2 * sin + image.height / 2 * cos;
  return ui.Rect.fromLTRB(
    center.dx - halfWidth,
    center.dy - halfHeight,
    center.dx + halfWidth,
    center.dy + halfHeight,
  );
}

/// Parágrafo pronto para desenhar/medir uma caixa de texto. Largura de
/// quebra: [FolhaTextBox.width] quando definida, senão
/// [folhaTextBoxMaxWidth] — a caixa acompanha o texto e só quebra
/// quando ele passa desse limite.
ui.Paragraph buildTextParagraph(FolhaTextBox box) {
  final builder = ui.ParagraphBuilder(
    ui.ParagraphStyle(
      textAlign: ui.TextAlign.left,
      textDirection: ui.TextDirection.ltr,
    ),
  );
  builder.pushStyle(
    ui.TextStyle(
        color: ui.Color(_withOpacity(box.color, box.opacity)),
        fontSize: box.fontSize,
      ),
  );
  builder.addText(box.text);
  final paragraph = builder.build();
  paragraph.layout(
    ui.ParagraphConstraints(width: box.width ?? folhaTextBoxMaxWidth),
  );
  return paragraph;
}


/// Lista/tabela dentro da folha: mesmo formato da conversa
/// (checklist `- [ ] item`, tabela markdown), renderizados
/// como lista/tabela de verdade, não texto cru.
bool isFolhaChecklist(String text) =>
    text.trim().isNotEmpty &&
    text
        .trim()
        .split('\n')
        .every((l) => RegExp(r'^- \[( |x|X)\] ').hasMatch(l.trim()));

bool isFolhaTable(String text) {
  final lines = text.trim().split('\n');
  return lines.length >= 2 &&
      lines.first.trim().startsWith('|') &&
      RegExp(r'^\|[\s:\-|]+\|$').hasMatch(lines[1].trim());
}

List<List<String>> folhaTableRows(String text) {
  final rows = <List<String>>[];
  for (final line in text.trim().split('\n')) {
    final t = line.trim();
    if (!t.startsWith('|')) continue;
    if (RegExp(r'^\|[\s:\-|]+\|$').hasMatch(t)) continue;
    rows.add(
      t
          .substring(1, t.endsWith('|') ? t.length - 1 : t.length)
          .split('|')
          .map((c) => c.trim())
          .toList(),
    );
  }
  return rows;
}

double _measureText(String text, double fontSize, {bool bold = false}) {
  final builder = ui.ParagraphBuilder(
    ui.ParagraphStyle(textDirection: ui.TextDirection.ltr),
  );
  builder.pushStyle(
    ui.TextStyle(
      fontSize: fontSize,
      fontWeight: bold ? ui.FontWeight.bold : ui.FontWeight.normal,
    ),
  );
  builder.addText(text);
  final paragraph = builder.build();
  paragraph.layout(const ui.ParagraphConstraints(width: double.infinity));
  return paragraph.longestLine;
}

ui.Size folhaStructuredSize(FolhaTextBox box) {
  final em = box.fontSize;
  if (isFolhaChecklist(box.text)) {
    var width = 0.0;
    final lines = box.text.trim().split('\n');
    for (final line in lines) {
      final item = line.trim().substring(6);
      width = math.max(width, em * 1.4 + _measureText(item, em));
    }
    return ui.Size(width, lines.length * em * 1.4);
  }
  final rows = folhaTableRows(box.text);
  final cols = rows.fold(0, (m, r) => math.max(m, r.length));
  var width = 0.0;
  for (var c = 0; c < cols; c++) {
    var colWidth = 0.0;
    for (var r = 0; r < rows.length; r++) {
      if (c < rows[r].length) {
        colWidth = math.max(
          colWidth,
          _measureText(rows[r][c], em, bold: r == 0),
        );
      }
    }
    width += colWidth + em;
  }
  return ui.Size(width, rows.length * em * 1.6);
}

void drawFolhaStructured(ui.Canvas canvas, FolhaTextBox box) {
  final em = box.fontSize;
  final color = ui.Color(_withOpacity(box.color, box.opacity));
  final origin = box.position;

  ui.Paragraph paragraphOf(String text, {bool bold = false}) {
    final builder = ui.ParagraphBuilder(
      ui.ParagraphStyle(textDirection: ui.TextDirection.ltr),
    );
    builder.pushStyle(
      ui.TextStyle(
        color: color,
        fontSize: em,
        fontWeight: bold ? ui.FontWeight.bold : ui.FontWeight.normal,
      ),
    );
    builder.addText(text);
    final paragraph = builder.build();
    paragraph.layout(const ui.ParagraphConstraints(width: double.infinity));
    return paragraph;
  }

  if (isFolhaChecklist(box.text)) {
    final lines = box.text.trim().split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      final checked = line[3] == 'x' || line[3] == 'X';
      final y = origin.dy + i * em * 1.4;
      final square = ui.Rect.fromLTWH(
        origin.dx,
        y + em * 0.15,
        em * 0.9,
        em * 0.9,
      );
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(square, ui.Radius.circular(em * 0.15)),
        ui.Paint()
          ..color = checked ? color : ui.Color(_withOpacity(0xFFFFFFFF, box.opacity))
          ..style = ui.PaintingStyle.fill,
      );
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(square, ui.Radius.circular(em * 0.15)),
        ui.Paint()
          ..color = color
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = math.max(1.5, em * 0.07),
      );
      if (checked) {
        final check = ui.Path()
          ..moveTo(square.left + em * 0.18, square.center.dy)
          ..lineTo(square.left + em * 0.38, square.bottom - em * 0.2)
          ..lineTo(square.right - em * 0.15, square.top + em * 0.18);
        canvas.drawPath(
          check,
          ui.Paint()
            ..color = ui.Color(_withOpacity(0xFFFFFFFF, box.opacity))
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = math.max(2, em * 0.11)
            ..strokeCap = ui.StrokeCap.round
            ..strokeJoin = ui.StrokeJoin.round,
        );
      }
      canvas.drawParagraph(
        paragraphOf(line.substring(6)),
        ui.Offset(origin.dx + em * 1.4, y),
      );
    }
    return;
  }

  final rows = folhaTableRows(box.text);
  final cols = rows.fold(0, (m, r) => math.max(m, r.length));
  final colWidths = <double>[];
  for (var c = 0; c < cols; c++) {
    var colWidth = 0.0;
    for (var r = 0; r < rows.length; r++) {
      if (c < rows[r].length) {
        colWidth = math.max(
          colWidth,
          _measureText(rows[r][c], em, bold: r == 0),
        );
      }
    }
    colWidths.add(colWidth + em);
  }
  final rowHeight = em * 1.6;
  final totalWidth = colWidths.fold(0.0, (a, b) => a + b);
  final border = ui.Paint()
    ..color = color
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = math.max(1.2, em * 0.05);
  for (var r = 0; r < rows.length; r++) {
    final y = origin.dy + r * rowHeight;
    if (r == 0) {
      canvas.drawRect(
        ui.Rect.fromLTWH(origin.dx, y, totalWidth, rowHeight),
        ui.Paint()
          ..color = ui.Color(_withOpacity(box.color, box.opacity * 0.12)),
      );
    }
    var x = origin.dx;
    for (var c = 0; c < cols; c++) {
      canvas.drawRect(
        ui.Rect.fromLTWH(x, y, colWidths[c], rowHeight),
        border,
      );
      if (c < rows[r].length) {
        canvas.drawParagraph(
          paragraphOf(rows[r][c], bold: r == 0),
          ui.Offset(x + em * 0.5, y + em * 0.25),
        );
      }
      x += colWidths[c];
    }
  }
}

/// Retângulo ocupado por uma caixa de texto na cena.
ui.Rect textBoxBounds(FolhaTextBox box) {
  if (box.text.isEmpty) {
    return ui.Rect.fromLTWH(
      box.position.dx,
      box.position.dy,
      0,
      box.fontSize,
    );
  }
  if (isFolhaChecklist(box.text) || isFolhaTable(box.text)) {
    final size = folhaStructuredSize(box);
    return ui.Rect.fromLTWH(
      box.position.dx,
      box.position.dy,
      size.width * box.scaleX,
      size.height * box.scaleY,
    );
  }
  final paragraph = buildTextParagraph(box);
  // `paragraph.width` é a largura da restrição, não a do texto:
  // usar a linha mais longa para a caixa acompanhar o conteúdo,
  // sem retângulo de seleção/toque gigante em volta de texto curto.
  return ui.Rect.fromLTWH(
    box.position.dx,
    box.position.dy,
    math.min(paragraph.longestLine, box.width ?? folhaTextBoxMaxWidth) *
        box.scaleX,
    paragraph.height * box.scaleY,
  );
}

/// Documento completo de uma folha.
///
/// [order] guarda os ids dos elementos na ordem de pintura (do fundo
/// para a frente); `null` significa a ordem padrão — traços, textos e
/// imagens, na ordem das listas. Arquivos antigos (Sprint 23) não têm
/// `order` e decodificam com `null`.
/// Grupo de itens da folha: selecionar um membro seleciona o
/// grupo inteiro, que se comporta como um único componente.
class FolhaGroup {
  final String id;
  final List<String> memberIds;
  FolhaGroup({String? id, required this.memberIds})
    : id = id ?? _newElementId('g');

  Map<String, Object?> toJson() => {'id': id, 'members': memberIds};

  static FolhaGroup fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final members = json['members'];
    if (members is! List) {
      throw const FormatException('Grupo inválido no manifesto.');
    }
    if (id is String && id.isNotEmpty) _observeElementId(id);
    return FolhaGroup(
      id: id is String && id.isNotEmpty ? id : null,
      memberIds: members.whereType<String>().toList(),
    );
  }
}

class FolhaDocument {
  final List<FolhaStroke> strokes;
  final List<FolhaTextBox> texts;
  final List<FolhaImage> images;
  final List<FolhaShape> shapes;
  final List<FolhaGroup> groups;

  /// Vistas marcadas (Origem, Vista 1-3): matriz de
  /// transformação guardada, null = não marcada.
  final List<List<double>?> views;
  final List<String>? order;

  /// Cor de fundo do papel (ARGB). Branco é o padrão histórico:
  /// folhas antigas, sem o campo no manifesto, abrem com fundo
  /// branco, e o campo só é gravado quando a cor não é branco —
  /// o formato continua v1 e leitores antigos ignoram o campo.
  final int backgroundColor;

  static const defaultBackgroundColor = 0xFFFFFFFF;

  const FolhaDocument({
    this.strokes = const [],
    this.texts = const [],
    this.images = const [],
    this.shapes = const [],
    this.groups = const [],
    this.views = const [null, null, null, null],
    this.order,
    this.backgroundColor = defaultBackgroundColor,
  });

  bool get isEmpty =>
      strokes.isEmpty && texts.isEmpty && images.isEmpty && shapes.isEmpty;

  /// Ordem padrão (a ordem das listas) como lista de ids.
  List<String> get defaultOrder => [
    for (final s in strokes) s.id,
    for (final t in texts) t.id,
    for (final i in images) i.id,
    for (final f in shapes) f.id,
  ];

  /// Elementos na ordem de pintura (do fundo para a frente). Ids da
  /// [order] que não existem mais são ignorados; elementos sem entrada
  /// na ordem vão para o fim, na ordem padrão das listas.
  List<FolhaElement> get orderedElements {
    final byId = <String, FolhaElement>{};
    for (final s in strokes) {
      byId[s.id] = FolhaStrokeElement(s);
    }
    for (final t in texts) {
      byId[t.id] = FolhaTextElement(t);
    }
    for (final i in images) {
      byId[i.id] = FolhaImageElement(i);
    }
    for (final f in shapes) {
      byId[f.id] = FolhaShapeElement(f);
    }
    final result = <FolhaElement>[];
    final seen = <String>{};
    final order = this.order;
    if (order != null) {
      for (final id in order) {
        final element = byId[id];
        if (element != null && seen.add(id)) result.add(element);
      }
    }
    for (final s in strokes) {
      if (seen.add(s.id)) result.add(FolhaStrokeElement(s));
    }
    for (final t in texts) {
      if (seen.add(t.id)) result.add(FolhaTextElement(t));
    }
    for (final i in images) {
      if (seen.add(i.id)) result.add(FolhaImageElement(i));
    }
    for (final f in shapes) {
      if (seen.add(f.id)) result.add(FolhaShapeElement(f));
    }
    return result;
  }

  FolhaElement? elementById(String id) {
    for (final element in orderedElements) {
      if (element.id == id) return element;
    }
    return null;
  }

  /// Grupo que contém [id], ou null.
  FolhaGroup? groupOf(String id) {
    for (final group in groups) {
      if (group.memberIds.contains(id)) return group;
    }
    return null;
  }

  /// Expande ids para os grupos inteiros a que pertencem.
  Set<String> expandGroups(Iterable<String> ids) {
    final result = {...ids};
    for (final group in groups) {
      if (group.memberIds.any(result.contains)) {
        result.addAll(group.memberIds.where(hasElement));
      }
    }
    return result;
  }

  bool hasElement(String id) =>
      strokes.any((s) => s.id == id) ||
      texts.any((t) => t.id == id) ||
      images.any((i) => i.id == id) ||
      shapes.any((f) => f.id == id);

  /// Nova ordem com [id] no topo (fim da lista = frente).
  List<String> orderWithOnTop(String id) {
    final next = [...(order ?? defaultOrder)]..remove(id);
    next.add(id);
    return next;
  }

  /// Nova ordem sem os [ids] (para remoções).
  List<String> orderWithout(Iterable<String> ids) {
    final remove = ids.toSet();
    return (order ?? defaultOrder)
        .where((id) => !remove.contains(id))
        .toList();
  }

  /// Retângulo que contém todos os traços, textos e imagens (ou
  /// [ui.Rect.zero] se vazia). Usado pela miniatura.
  ui.Rect get contentBounds {
    ui.Rect? bounds;
    void include(ui.Rect rect) {
      bounds = bounds == null ? rect : bounds!.expandToInclude(rect);
    }

    for (final stroke in strokes) {
      include(stroke.bounds);
    }
    for (final text in texts) {
      include(textBoxBounds(text));
    }
    for (final image in images) {
      include(imageBounds(image));
    }
    for (final shape in shapes) {
      include(shapeBounds(shape));
    }
    return bounds ?? ui.Rect.zero;
  }

  Map<String, Object?> toManifestJson() => {
    'version': 1,
    'strokes': strokes.map((s) => s.toJson()).toList(),
    'texts': texts.map((t) => t.toJson()).toList(),
    'images': images.map((i) => i.toJson()).toList(),
    if (shapes.isNotEmpty) 'shapes': shapes.map((f) => f.toJson()).toList(),
    if (groups.isNotEmpty) 'groups': groups.map((g) => g.toJson()).toList(),
    if (views.any((v) => v != null))
      'views': views.map((v) => v).toList(),
    if (order != null) 'order': order,
    if (backgroundColor != defaultBackgroundColor)
      'backgroundColor': backgroundColor,
  };

  String toManifestString() => jsonEncode(toManifestJson());

  static FolhaDocument fromManifestJson(Map<String, Object?> json) {
    final version = json['version'];
    if (version != 1) {
      throw FormatException(
        'Versão de folha não suportada: $version.',
      );
    }
    final rawStrokes = json['strokes'];
    final rawTexts = json['texts'];
    final rawImages = json['images'];
    if (rawStrokes is! List || rawTexts is! List || rawImages is! List) {
      throw const FormatException('Manifesto da folha incompleto.');
    }
    if (rawStrokes.length > 20000 ||
        rawTexts.length > 5000 ||
        rawImages.length > 5000) {
      throw const FormatException('Folha com elementos demais.');
    }
    // A ordem é tolerante: entrada malformada é ignorada e a ordem
    // padrão assume (não se perde o conteúdo por causa dela).
    List<String>? order;
    final rawOrder = json['order'];
    if (rawOrder is List) {
      order = rawOrder.whereType<String>().toList();
    }
    // Fundo tolerante, como a ordem: campo ausente ou malformado
    // vira branco, sem perder o conteúdo.
    final rawBackground = json['backgroundColor'];
    final backgroundColor =
        rawBackground is int &&
                rawBackground >= 0 &&
                rawBackground <= 0xFFFFFFFF
            ? rawBackground
            : defaultBackgroundColor;
    return FolhaDocument(
      backgroundColor: backgroundColor,
      strokes: rawStrokes
          .map((e) => FolhaStroke.fromJson(e as Map<String, Object?>))
          .toList(),
      texts: rawTexts
          .map((e) => FolhaTextBox.fromJson(e as Map<String, Object?>))
          .toList(),
      images: rawImages
          .map((e) => FolhaImage.fromJson(e as Map<String, Object?>))
          .toList(),
      shapes: json['shapes'] is List
          ? (json['shapes'] as List)
                .map((e) => FolhaShape.fromJson(e as Map<String, Object?>))
                .toList()
          : const [],
      views: json['views'] is List
          ? [
              for (var i = 0; i < 4; i++)
                i < (json['views'] as List).length &&
                        (json['views'] as List)[i] is List
                    ? ((json['views'] as List)[i] as List)
                          .whereType<num>()
                          .map((e) => e.toDouble())
                          .toList()
                    : null,
            ]
          : const [null, null, null, null],
      groups: json['groups'] is List
          ? (json['groups'] as List)
                .map((e) => FolhaGroup.fromJson(e as Map<String, Object?>))
                .toList()
          : const [],
      order: order,
    );
  }

  static FolhaDocument fromManifestString(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Manifesto da folha inválido.');
    }
    return fromManifestJson(decoded);
  }

  FolhaDocument copyWith({
    List<FolhaStroke>? strokes,
    List<FolhaTextBox>? texts,
    List<FolhaImage>? images,
    List<FolhaShape>? shapes,
    List<FolhaGroup>? groups,
    List<List<double>?>? views,
    List<String>? order,
    int? backgroundColor,
  }) => FolhaDocument(
    strokes: strokes ?? this.strokes,
    texts: texts ?? this.texts,
    images: images ?? this.images,
    shapes: shapes ?? this.shapes,
    groups: groups ?? this.groups,
    views: views ?? this.views,
    order: order ?? this.order,
    backgroundColor: backgroundColor ?? this.backgroundColor,
  );
}

/// Resultado da leitura de um `.folha`: o documento e os bytes das
/// imagens embutidas (por nome de arquivo, sem o prefixo `images/`).
typedef FolhaArchive = ({
  FolhaDocument document,
  Map<String, Uint8List> images,
});

/// Serializa o documento para os bytes do arquivo `.folha` (ZIP).
/// [images] traz os bytes das imagens por nome de arquivo; só entram
/// no ZIP os arquivos referenciados por [doc.images] — o resto é
/// ignorado (é o que permite o editor guardar bytes de imagens já
/// removidas por um desfazer sem inflar o arquivo).
Uint8List encodeFolhaFile(
  FolhaDocument doc, {
  Map<String, Uint8List> images = const {},
}) {
  final manifest = utf8.encode(doc.toManifestString());
  final archive = Archive()
    ..addFile(ArchiveFile('manifest.json', manifest.length, manifest));
  final referenced = doc.images.map((i) => i.fileName).toSet();
  for (final entry in images.entries) {
    if (!referenced.contains(entry.key)) continue;
    final bytes = entry.value;
    archive.addFile(
      ArchiveFile('images/${entry.key}', bytes.length, bytes),
    );
  }
  // ZipEncoder().encode devolve List<int> não-nulo nesta versão do
  // pacote archive, então não há checagem de null aqui.
  final encoded = ZipEncoder().encode(archive);
  return Uint8List.fromList(encoded);
}

/// Desserializa os bytes de um `.folha` com as imagens embutidas.
/// Lança [FormatException] se o arquivo não for um ZIP válido com
/// `manifest.json` versão 1.
/// Tetos de leitura de um `.folha` vindo de fora (compartilhamento,
/// restauração): sem eles, um ZIP malicioso descomprimia sem limite
/// para a memória — e a miniatura dispara essa leitura só de exibir a
/// anotação. Os valores são generosos para qualquer folha real.
const _maxFolhaFileBytes = 64 * 1024 * 1024;

/// Limite técnico do arquivo `.folha` para abrir/editar/miniatura:
/// o documento é analisado em memória. Quem lê do disco confere o
/// tamanho ANTES de ler (stat), para um arquivo gigante renomeado
/// para `.folha` não ser carregado inteiro só para ser recusado.
const maxFolhaFileBytes = _maxFolhaFileBytes;
const _maxFolhaEntries = 512;
const _maxFolhaManifestBytes = 16 * 1024 * 1024;
const _maxFolhaImageBytes = 32 * 1024 * 1024;
const _maxFolhaTotalBytes = 128 * 1024 * 1024;

FolhaArchive decodeFolhaArchive(List<int> bytes) {
  if (bytes.length > _maxFolhaFileBytes) {
    throw const FormatException('Arquivo .folha grande demais.');
  }
  Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('Arquivo .folha inválido (não é um ZIP).');
  }
  if (archive.files.length > _maxFolhaEntries) {
    throw const FormatException('Arquivo .folha com entradas demais.');
  }
  var totalBytes = 0;
  for (final file in archive.files) {
    totalBytes += file.size;
    if (totalBytes > _maxFolhaTotalBytes) {
      throw const FormatException('Arquivo .folha grande demais.');
    }
  }
  final manifestFile = archive.findFile('manifest.json');
  if (manifestFile == null) {
    throw const FormatException(
      'Arquivo .folha inválido (sem manifest.json).',
    );
  }
  if (manifestFile.size > _maxFolhaManifestBytes) {
    throw const FormatException('Manifesto da folha grande demais.');
  }
  final content = utf8.decode(manifestFile.content as List<int>);
  final document = FolhaDocument.fromManifestString(content);
  final images = <String, Uint8List>{};
  for (final file in archive.files) {
    if (!file.name.startsWith('images/')) continue;
    final name = file.name.substring('images/'.length);
    if (name.isEmpty || name.contains('/')) continue;
    if (file.size > _maxFolhaImageBytes) {
      throw const FormatException('Imagem da folha grande demais.');
    }
    images[name] = Uint8List.fromList(file.content as List<int>);
  }
  return (document: document, images: images);
}

/// Desserializa os bytes de um `.folha`. Lança [FormatException] se o
/// arquivo não for um ZIP válido com `manifest.json` versão 1.
/// (Imagens embutidas são descartadas aqui; use [decodeFolhaArchive]
/// quando precisar delas.)
FolhaDocument decodeFolhaFile(List<int> bytes) =>
    decodeFolhaArchive(bytes).document;

/// Lado maior máximo de uma imagem ao inserir na folha (Sprint 24).
/// Acima disso a imagem é reduzida, para o `.folha` não inflar.
const folhaMaxImageSide = 1600;

/// Reduz [bytes] (qualquer formato decodificável) para o lado maior
/// ter no máximo [maxSide] px. Se já couber, devolve **os mesmos bytes**
/// (a mesma instância, sem recompressão). A redução re-codifica em PNG;
/// o formato original só é preservado quando não há redução.
Future<Uint8List> downscaleImageBytes(
  Uint8List bytes, {
  int maxSide = folhaMaxImageSide,
}) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final width = image.width;
  final height = image.height;
  image.dispose();
  if (math.max(width, height) <= maxSide) return bytes;
  final scale = maxSide / math.max(width, height);
  final targetWidth = math.max(1, (width * scale).round());
  final targetHeight = math.max(1, (height * scale).round());
  final smallCodec = await ui.instantiateImageCodec(
    bytes,
    targetWidth: targetWidth,
    targetHeight: targetHeight,
  );
  final smallFrame = await smallCodec.getNextFrame();
  final small = smallFrame.image;
  final data = await small.toByteData(format: ui.ImageByteFormat.png);
  small.dispose();
  if (data == null) {
    throw StateError('Não foi possível reduzir a imagem.');
  }
  return data.buffer.asUint8List();
}

/// Decodifica os bytes de uma imagem embutida para desenhar no canvas.
/// Devolve null se os bytes não forem uma imagem válida.
Future<ui.Image?> decodeFolhaImage(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  } catch (_) {
    return null;
  }
}

/// Simplificação de pontos: guarda o primeiro ponto e depois só os que
/// estão a pelo menos [minDistance] do último guardado (sempre guarda o
/// último). É o que mantém o documento leve com milhares de traços: o
/// dedo gera dezenas de pontos por segundo e a maioria é redundante.
List<ui.Offset> simplifyPoints(
  List<ui.Offset> points, {
  double minDistance = 2.0,
}) {
  if (points.length <= 2) return List.of(points);
  final kept = <ui.Offset>[points.first];
  var last = points.first;
  for (var i = 1; i < points.length - 1; i++) {
    final p = points[i];
    final dx = p.dx - last.dx;
    final dy = p.dy - last.dy;
    if (dx * dx + dy * dy >= minDistance * minDistance) {
      kept.add(p);
      last = p;
    }
  }
  kept.add(points.last);
  return kept;
}

/// Culling: só os traços cujo [FolhaStroke.bounds] cruza [viewport].
/// Chamado pelo pintor a cada frame; com milhares de traços fora da
/// tela, o custo do desenho fica proporcional ao que se vê.
List<FolhaStroke> visibleStrokes(
  List<FolhaStroke> strokes,
  ui.Rect viewport,
) {
  return strokes.where((s) => s.bounds.overlaps(viewport)).toList();
}

/// Distância de um ponto a um segmento (para a borracha).
double _distanceToSegment(ui.Offset p, ui.Offset a, ui.Offset b) {
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  final lenSq = dx * dx + dy * dy;
  var t = 0.0;
  if (lenSq > 0) {
    t = ((p.dx - a.dx) * dx + (p.dy - a.dy) * dy) / lenSq;
    t = t.clamp(0.0, 1.0);
  }
  final closest = ui.Offset(a.dx + t * dx, a.dy + t * dy);
  final ex = p.dx - closest.dx;
  final ey = p.dy - closest.dy;
  return math.sqrt(ex * ex + ey * ey);
}

/// True se o traço passa a até [tolerance] do [point].
bool strokeHitByPoint(FolhaStroke stroke, ui.Offset point, double tolerance) {
  if (!stroke.bounds
      .inflate(tolerance)
      .contains(point)) {
    return false;
  }
  final points = stroke.points;
  if (points.length == 1) {
    final d = (points.first - point).distance;
    return d <= tolerance + stroke.width / 2;
  }
  for (var i = 0; i < points.length - 1; i++) {
    if (_distanceToSegment(point, points[i], points[i + 1]) <=
        tolerance + stroke.width / 2) {
      return true;
    }
  }
  return false;
}

/// Apaga só a parte do [stroke] que passa pela borracha em [point]:
/// devolve os pedaços que sobraram (0 se o traço foi apagado por
/// inteiro, 1 se nada foi apagado — nesse caso devolve o próprio
/// traço, com o mesmo id — ou 2+ se o traço foi cortado no meio).
/// Os pontos são adensados antes do corte (no máximo 2 unidades entre
/// eles), para um segmento longo não ser apagado além do círculo da
/// borracha só porque seus extremos estão fora dele. Cada pedaço vira
/// Borracha "só uma parte": apaga somente onde o dedo passa.
/// O círculo da borracha tem raio [tolerance] (metade da
/// espessura escolhida) e o corte é geométrico exato: cada
/// segmento é recortado na interseção com o círculo, os pontos
/// originais fora dele ficam intactos (quinas preservadas, sem
/// densificar nem simplificar) e as pontas cortadas nascem
/// retas ([FolhaStroke.flatStart]/[FolhaStroke.flatEnd]), sem a
/// ponta redonda invadir o buraco nem apagar além do dedo.
List<FolhaStroke> eraseStrokePart(
  FolhaStroke stroke,
  ui.Offset point,
  double tolerance,
) {
  final radius = tolerance;
  final points = stroke.points;
  if (points.isEmpty) return const [];
  if (points.length == 1) {
    return (points.first - point).distance <= radius ? const [] : [stroke];
  }
  final parts = <({List<ui.Offset> points, bool flatStart, bool flatEnd})>[];
  var run = <ui.Offset>[];
  var runFlatStart = stroke.flatStart;

  void closeRun(bool flatEnd) {
    if (run.length >= 2) {
      parts.add((points: run, flatStart: runFlatStart, flatEnd: flatEnd));
    }
    run = <ui.Offset>[];
  }

  for (var i = 0; i < points.length - 1; i++) {
    final a = points[i];
    final b = points[i + 1];
    // Intervalos do segmento [0,1] fora do círculo.
    final outside = _segmentOutsideCircle(a, b, point, radius);
    if (outside.isEmpty) {
      closeRun(true);
      runFlatStart = true;
      continue;
    }
    for (final (t0, t1) in outside) {
      final start = ui.Offset.lerp(a, b, t0)!;
      final end = ui.Offset.lerp(a, b, t1)!;
      if (t0 > 0) {
        // Nasce de um corte: ponta reta.
        closeRun(true);
        runFlatStart = true;
      }
      if (run.isEmpty) {
        run.add(start);
      } else if ((run.last - start).distance > 0.001) {
        run.add(start);
      }
      if ((run.last - end).distance > 0.001) run.add(end);
      if (t1 < 1) {
        closeRun(true);
        runFlatStart = true;
      }
    }
  }
  closeRun(stroke.flatEnd);
  if (parts.isEmpty) return const [];
  // Nada apagado: devolve o traço original, sem trocar o id.
  if (parts.length == 1 &&
      parts.first.points.length == points.length &&
      !parts.first.flatStart &&
      !parts.first.flatEnd) {
    return [stroke];
  }
  return parts
      .map(
        (part) => FolhaStroke(
          points: part.points,
          color: stroke.color,
          width: stroke.width,
          flatStart: part.flatStart,
          flatEnd: part.flatEnd,
        ),
      )
      .toList();
}

/// Intervalos de t em [0,1] onde o segmento a→b está fora do
/// círculo (centro, raio), por interseção exata segmento-círculo.
List<(double, double)> _segmentOutsideCircle(
  ui.Offset a,
  ui.Offset b,
  ui.Offset center,
  double radius,
) {
  final d = b - a;
  final f = a - center;
  final aa = d.dx * d.dx + d.dy * d.dy;
  if (aa == 0) {
    return f.distance > radius ? const [(0.0, 1.0)] : const [];
  }
  final bb = 2 * (f.dx * d.dx + f.dy * d.dy);
  final cc = f.dx * f.dx + f.dy * f.dy - radius * radius;
  final disc = bb * bb - 4 * aa * cc;
  if (disc <= 0) {
    // Sem cruzamento: ou tudo dentro, ou tudo fora.
    return cc > 0 ? const [(0.0, 1.0)] : const [];
  }
  final root = math.sqrt(disc);
  final tEnter = (-bb - root) / (2 * aa);
  final tExit = (-bb + root) / (2 * aa);
  final result = <(double, double)>[];
  if (tEnter > 0) result.add((0.0, math.min(tEnter, 1.0)));
  if (tExit < 1) result.add((math.max(tExit, 0.0), 1.0));
  return result.where((iv) => iv.$2 > iv.$1).toList();
}

/// Desfazer/refazer do editor, com pilha limitada (estados completos do
/// documento; cada estado guarda só pontos simplificados, então o custo
/// em memória é proporcional ao desenho, não aos eventos de ponteiro).
class FolhaHistory {
  static const int maxStates = 100;

  final List<List<FolhaStroke>> _undo = [];
  final List<List<FolhaStroke>> _redo = [];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  int get undoDepth => _undo.length;
  int get redoDepth => _redo.length;

  /// Registra o estado **antes** de uma mutação.
  void push(List<FolhaStroke> before) {
    _undo.add(List.of(before));
    if (_undo.length > maxStates) _undo.removeAt(0);
    _redo.clear();
  }

  List<FolhaStroke>? undo(List<FolhaStroke> current) {
    if (_undo.isEmpty) return null;
    _redo.add(List.of(current));
    return _undo.removeLast();
  }

  List<FolhaStroke>? redo(List<FolhaStroke> current) {
    if (_redo.isEmpty) return null;
    _undo.add(List.of(current));
    return _redo.removeLast();
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}

/// Desfazer/refazer do editor sobre o documento **inteiro** (Sprint 24).
///
/// Cobre traços, textos, imagens, mover, redimensionar, girar, remover
/// e z-order: cada operação empilha o documento anterior (imutável, só
/// referências — o custo é proporcional ao número de elementos, não aos
/// eventos de ponteiro). Pilha limitada a 100 estados, como
/// [FolhaHistory].
class FolhaDocumentHistory {
  static const int maxStates = 100;

  final List<FolhaDocument> _undo = [];
  final List<FolhaDocument> _redo = [];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  int get undoDepth => _undo.length;
  int get redoDepth => _redo.length;

  /// Registra o estado **antes** de uma mutação.
  void push(FolhaDocument before) {
    _undo.add(before);
    if (_undo.length > maxStates) _undo.removeAt(0);
    _redo.clear();
  }

  FolhaDocument? undo(FolhaDocument current) {
    if (_undo.isEmpty) return null;
    _redo.add(current);
    return _undo.removeLast();
  }

  FolhaDocument? redo(FolhaDocument current) {
    if (_redo.isEmpty) return null;
    _undo.add(current);
    return _redo.removeLast();
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}

/// Desenha um documento num [Canvas]. Quando [viewport] é informado, só
/// desenha o que cruza a área visível (culling). [images] traz as
/// imagens decodificadas por nome de arquivo (`images/<nome>`); imagens
/// sem bytes decodificados são ignoradas. Usado pelo pintor do editor e
/// pela geração da miniatura.
void drawFolhaDocument(
  ui.Canvas canvas,
  FolhaDocument doc, {
  ui.Rect? viewport,
  Map<String, ui.Image> images = const {},
}) {
  // Traços com culling (só eles são numerosos): pré-filtra antes de
  // percorrer a ordem de pintura.
  final visibleStrokeIds = viewport == null
      ? null
      : visibleStrokes(doc.strokes, viewport).map((s) => s.id).toSet();
  for (final element in doc.orderedElements) {
    if (element is FolhaStrokeElement) {
      final stroke = element.stroke;
      if (visibleStrokeIds != null &&
          !visibleStrokeIds.contains(stroke.id)) {
        continue;
      }
      _drawStroke(canvas, stroke);
    } else if (element is FolhaTextElement) {
      final box = element.box;
      if (box.text.isEmpty) continue;
      final paragraph = buildTextParagraph(box);
      if (viewport != null && !textBoxBounds(box).overlaps(viewport)) {
        continue;
      }
      canvas.save();
      canvas.translate(box.position.dx, box.position.dy);
      canvas.scale(box.scaleX, box.scaleY);
      canvas.translate(-box.position.dx, -box.position.dy);
      if (box.rotation != 0) {
        final bounds = textBoxBounds(box);
        canvas.translate(bounds.center.dx, bounds.center.dy);
        canvas.rotate(box.rotation);
        canvas.translate(-bounds.center.dx, -bounds.center.dy);
      }
      if (isFolhaChecklist(box.text) || isFolhaTable(box.text)) {
        drawFolhaStructured(canvas, box);
      } else {
        canvas.drawParagraph(paragraph, box.position);
      }
      canvas.restore();
    } else if (element is FolhaImageElement) {
      final image = element.image;
      final uiImage = images[image.fileName];
      if (uiImage == null) continue;
      if (viewport != null && !imageBounds(image).overlaps(viewport)) {
        continue;
      }
      final center = imageCenter(image);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(image.rotation);
      canvas.drawImageRect(
        uiImage,
        ui.Rect.fromLTWH(
          0,
          0,
          uiImage.width.toDouble(),
          uiImage.height.toDouble(),
        ),
        ui.Rect.fromLTWH(
          -image.width / 2,
          -image.height / 2,
          image.width,
          image.height,
        ),
        ui.Paint()
          ..color = ui.Color(_withOpacity(0xFFFFFFFF, image.opacity)),
      );
      canvas.restore();
    } else if (element is FolhaShapeElement) {
      final shape = element.shape;
      if (viewport != null && !shapeBounds(shape).overlaps(viewport)) {
        continue;
      }
      final center = shapeCenter(shape);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(shape.rotation);
      final rect = ui.Rect.fromLTWH(
        -shape.width / 2,
        -shape.height / 2,
        shape.width,
        shape.height,
      );
      final path = ui.Path();
      switch (shape.kind) {
        case FolhaShapeKind.triangle:
          path
            ..moveTo(0, rect.top)
            ..lineTo(rect.right, rect.bottom)
            ..lineTo(rect.left, rect.bottom)
            ..close();
        case FolhaShapeKind.square:
          path.addRect(rect);
        case FolhaShapeKind.circle:
          path.addOval(rect);
        case FolhaShapeKind.line:
          path
            ..moveTo(rect.left, rect.center.dy)
            ..lineTo(rect.right, rect.center.dy);
      }
      if (shape.fillColor != null && shape.kind != FolhaShapeKind.line) {
        canvas.drawPath(
          path,
          ui.Paint()
            ..color = ui.Color(_withOpacity(shape.fillColor!, shape.opacity)),
        );
      }
      if (shape.strokeColor != null) {
        canvas.drawPath(
        path,
        ui.Paint()
          ..color = ui.Color(_withOpacity(shape.strokeColor!, shape.opacity))
          ..strokeWidth = shape.strokeWidth
          ..strokeCap = ui.StrokeCap.round
          ..strokeJoin = ui.StrokeJoin.round
          ..style = ui.PaintingStyle.stroke,
        );
      }
      canvas.restore();
    }
  }
}

void _drawStroke(ui.Canvas canvas, FolhaStroke stroke) {
  if (stroke.erasures.isNotEmpty) {
    // Camada própria: desenha o traço e apaga os riscos da
    // borracha com BlendMode.clear, seguindo a curva do dedo.
    canvas.saveLayer(stroke.bounds.inflate(2), ui.Paint());
    _drawStrokeInk(canvas, stroke);
    final clear = ui.Paint()
      ..blendMode = ui.BlendMode.clear
      ..isAntiAlias = true
      ..strokeCap = ui.StrokeCap.round
      ..strokeJoin = ui.StrokeJoin.round
      ..style = ui.PaintingStyle.stroke;
    for (final erasure in stroke.erasures) {
      clear.strokeWidth = erasure.radius * 2;
      if (erasure.points.length == 1) {
        canvas.drawCircle(
          erasure.points.first,
          erasure.radius,
          ui.Paint()
            ..blendMode = ui.BlendMode.clear
            ..isAntiAlias = true,
        );
        continue;
      }
      final path = ui.Path()
        ..moveTo(erasure.points.first.dx, erasure.points.first.dy);
      for (final point in erasure.points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(path, clear);
    }
    canvas.restore();
    return;
  }
  _drawStrokeInk(canvas, stroke);
}

void _drawStrokeInk(ui.Canvas canvas, FolhaStroke stroke) {
  final flat = stroke.flatStart || stroke.flatEnd;
  final paint = ui.Paint()
    ..color = ui.Color(_withOpacity(stroke.color, stroke.opacity))
    ..strokeWidth = stroke.width
    ..strokeCap = flat ? ui.StrokeCap.butt : ui.StrokeCap.round
    ..strokeJoin = ui.StrokeJoin.round
    ..style = ui.PaintingStyle.stroke;
  final points = stroke.points;
  if (points.length == 1) {
    canvas.drawCircle(points.first, stroke.width / 2, paint);
    return;
  }
  final path = ui.Path()..moveTo(points.first.dx, points.first.dy);
  for (var i = 1; i < points.length; i++) {
    path.lineTo(points[i].dx, points[i].dy);
  }
  canvas.drawPath(path, paint);
  // Ponta não cortada continua redonda mesmo com a outra reta.
  final capPaint = ui.Paint()
    ..color = ui.Color(_withOpacity(stroke.color, stroke.opacity));
  if (flat && !stroke.flatStart) {
    canvas.drawCircle(points.first, stroke.width / 2, capPaint);
  }
  if (flat && !stroke.flatEnd) {
    canvas.drawCircle(points.last, stroke.width / 2, capPaint);
  }
}

/// Renderiza o documento para um PNG (miniatura em `media_thumbs`,
/// lado maior com no máximo [maxDimension] px). Devolve null se o
/// documento estiver vazio. [images] traz as imagens decodificadas por
/// nome de arquivo; sem elas, as imagens não aparecem na miniatura.
/// Best-effort: quem chama ignora falhas.
Future<Uint8List?> renderFolhaThumbnailPng(
  FolhaDocument doc, {
  int maxDimension = 440,
  Map<String, ui.Image> images = const {},
}) async {
  if (doc.isEmpty) return null;
  final bounds = doc.contentBounds.inflate(12);
  final scale =
      maxDimension / math.max(bounds.width, bounds.height);
  final width = math.max(1, (bounds.width * scale).round());
  final height = math.max(1, (bounds.height * scale).round());
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.scale(scale, scale);
  canvas.translate(-bounds.left, -bounds.top);
  // Fundo do papel na cor escolhida (branco nas folhas antigas):
  // sem ele o PNG saía transparente e, no modo escuro, o desenho
  // aparecia sobre o fundo escuro do balão, parecendo foto.
  canvas.drawRect(bounds, ui.Paint()..color = ui.Color(doc.backgroundColor));
  drawFolhaDocument(canvas, doc, images: images);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  picture.dispose();
  image.dispose();
  return byteData?.buffer.asUint8List();
}
