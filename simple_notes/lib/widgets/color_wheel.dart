import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../l10n/translations.dart';
import 'landscape_form_dialog.dart';

/// Converte uma [Color] opaca em hex `'#RRGGBB'` (maiúsculas), o mesmo
/// formato gravado em `Tags.cor` (ver `lib/utils/tag_colors.dart`).
/// O canal alfa é ignorado: a roda só trabalha com cores opacas.
String colorToHex(Color color) {
  final value = color.toARGB32();
  final r = (value >> 16) & 0xFF;
  final g = (value >> 8) & 0xFF;
  final b = value & 0xFF;
  return '#${r.toRadixString(16).padLeft(2, '0')}'
          '${g.toRadixString(16).padLeft(2, '0')}'
          '${b.toRadixString(16).padLeft(2, '0')}'
      .toUpperCase();
}

/// Roda de cores reutilizável, construída só com Flutter
/// ([CustomPainter] + [HSVColor], sem dependência nova).
///
/// - O disco é o plano matiz/saturação (ângulo = matiz, raio =
///   saturação); o [Slider] abaixo controla o valor/brilho.
/// - Mostra uma amostra da cor selecionada e o seu hex.
/// - [onChanged] dispara a cada movimento do dedo (ao vivo);
///   [onSelected] dispara quando o gesto termina (soltar o dedo ou
///   tocar), para quem só quer gravar a escolha final.
///
/// Uso (ex.: cor personalizada de tag, cor da caneta da Folha, cor
/// personalizada do tema — parte 2b):
/// ```dart
/// ColorWheel(
///   initialColor: Colors.red,
///   onChanged: (color) => setState(() => _color = color),
/// )
/// ```
class ColorWheel extends StatefulWidget {
  /// Cor inicial da roda.
  final Color initialColor;

  /// Diâmetro do disco, em px. Padrão 220.
  final double size;

  /// Mostra o controle de valor/brilho abaixo do disco. Padrão true.
  final bool showValueSlider;

  /// Mostra a amostra + hex da cor selecionada. Padrão true.
  final bool showHex;

  /// Chamado a cada movimento do dedo sobre a roda ou o slider.
  final ValueChanged<Color>? onChanged;

  /// Chamado quando o gesto de escolha termina (soltar o dedo).
  final ValueChanged<Color>? onSelected;

  const ColorWheel({
    super.key,
    this.initialColor = Colors.red,
    this.size = 220,
    this.showValueSlider = true,
    this.showHex = true,
    this.onChanged,
    this.onSelected,
  });

  @override
  State<ColorWheel> createState() => _ColorWheelState();
}

class _ColorWheelState extends State<ColorWheel> {
  /// Chave do disco: a posição do toque é convertida no RenderBox
  /// dele (o Column pode centralizar o disco, então a origem do
  /// widget inteiro não serve).
  final _wheelKey = GlobalKey();
  final _hexController = TextEditingController();
  bool _editingHex = false;
  late HSVColor _hsv;

  Color get _color => _hsv.toColor();

  @override
  void initState() {
    super.initState();
    _hsv = HSVColor.fromColor(widget.initialColor);
    _hexController.text = colorToHex(_color);
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  Color? _parseTypedColor(String text) {
    final raw = text.trim().replaceAll('#', '');
    if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(raw)) {
      return Color(0xFF000000 | int.parse(raw, radix: 16));
    }
    final parts = raw
        .split(RegExp(r'[,; ]+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.length == 3) {
      final values = parts.map(int.tryParse).toList();
      if (values.every((v) => v != null && v >= 0 && v <= 255)) {
        return Color.fromARGB(255, values[0]!, values[1]!, values[2]!);
      }
    }
    return null;
  }

  /// Aplica a cor digitada assim que ela fica válida, ainda
  /// durante a digitação: tocar em "Escolher" sem confirmar pelo
  /// teclado não pode perder a cor que já está escrita no campo.
  void _onTypedColorChanged(String text) {
    final parsed = _parseTypedColor(text);
    if (parsed == null) return;
    _update(HSVColor.fromColor(parsed));
  }

  void _applyTypedColor(String text) {
    final parsed = _parseTypedColor(text);
    if (parsed == null) {
      _hexController.text = colorToHex(_color);
      return;
    }
    _update(HSVColor.fromColor(parsed));
    _finishSelection();
  }

  @override
  void didUpdateWidget(covariant ColorWheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialColor != oldWidget.initialColor) {
      _hsv = HSVColor.fromColor(widget.initialColor);
      if (!_editingHex) _hexController.text = colorToHex(_color);
    }
  }

  /// Raio útil do disco (o centro do marcador fica dentro dele).
  double get _radius => widget.size / 2;

  void _updateFromPosition(Offset globalPosition) {
    final box =
        _wheelKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    // A posição local é relativa ao disco, com origem no canto
    // superior esquerdo dele.
    final local = box.globalToLocal(globalPosition);
    final center = Offset(_radius, _radius);
    final delta = local - center;
    final distance = delta.distance;
    final hue =
        (math.atan2(delta.dy, delta.dx) / (2 * math.pi)) % 1.0;
    final saturation = (distance / _radius).clamp(0.0, 1.0);
    _update(
      _hsv.withHue(hue * 360).withSaturation(saturation),
    );
  }

  void _update(HSVColor hsv) {
    if (hsv == _hsv) return;
    setState(() => _hsv = hsv);
    if (!_editingHex) _hexController.text = colorToHex(_color);
    widget.onChanged?.call(_color);
  }

  void _finishSelection() => widget.onSelected?.call(_color);

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          key: _wheelKey,
          width: widget.size,
          height: widget.size,
          child: GestureDetector(
            key: const Key('color_wheel_gesture'),
            behavior: HitTestBehavior.opaque,
            // onTapDown cobre o toque simples; onPanDown/onPanUpdate,
            // o arraste. Sem os três, um toque sem arrastar não
            // selecionaria nada.
            onTapDown: (details) =>
                _updateFromPosition(details.globalPosition),
            onTapUp: (_) => _finishSelection(),
            onPanDown: (details) =>
                _updateFromPosition(details.globalPosition),
            onPanUpdate: (details) =>
                _updateFromPosition(details.globalPosition),
            onPanEnd: (_) => _finishSelection(),
            child: CustomPaint(
              painter: _ColorWheelPainter(hsv: _hsv),
            ),
          ),
        ),
        if (widget.showValueSlider) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.brightness_6_outlined, size: 20),
              Expanded(
                child: Slider(
                  key: const Key('color_wheel_value'),
                  value: _hsv.value,
                  min: 0,
                  max: 1,
                  label: tr('Brilho ${(_hsv.value * 100).round()}%'),
                  onChanged: (v) => _update(_hsv.withValue(v)),
                  onChangeEnd: (_) => _finishSelection(),
                ),
              ),
            ],
          ),
        ],
        if (widget.showHex) ...[
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: _color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 110,
                child: TextField(
                  key: const Key('color_wheel_hex'),
                  controller: _hexController,
                  style: Theme.of(context).textTheme.titleMedium,
                  decoration: const InputDecoration(
                    isDense: true,
                    border: UnderlineInputBorder(),
                  ),
                  onTap: () => _editingHex = true,
                  onChanged: _onTypedColorChanged,
                  onSubmitted: (text) {
                    _editingHex = false;
                    _applyTypedColor(text);
                  },
                  onEditingComplete: () => _editingHex = false,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Pinta o disco HSV: varredura de matiz + branco no centro
/// (saturação 0) + escurecimento conforme o valor, e o marcador da
/// cor selecionada.
class _ColorWheelPainter extends CustomPainter {
  final HSVColor hsv;

  const _ColorWheelPainter({required this.hsv});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Matiz: varredura completa do círculo (0° = vermelho, à direita,
    // no mesmo sentido do atan2 usado no toque).
    final huePaint = Paint()
      ..shader = SweepGradient(
        colors: const [
          Color(0xFFFF0000), // vermelho
          Color(0xFFFFFF00), // amarelo
          Color(0xFF00FF00), // verde
          Color(0xFF00FFFF), // ciano
          Color(0xFF0000FF), // azul
          Color(0xFFFF00FF), // magenta
          Color(0xFFFF0000), // vermelho (fecha o círculo)
        ],
      ).createShader(rect);
    canvas.drawCircle(center, radius, huePaint);

    // Saturação: branco opaco no centro (saturação 0) sumindo até a
    // borda (saturação 1, cor pura).
    final saturationPaint = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
      ).createShader(rect);
    canvas.drawCircle(center, radius, saturationPaint);

    // Valor/brilho: preto por cima, tanto mais opaco quanto menor o
    // valor (valor 1 = sem escurecer).
    if (hsv.value < 1) {
      canvas.drawCircle(
        center,
        radius,
        Paint()..color = Colors.black.withValues(alpha: 1 - hsv.value),
      );
    }

    // Marcador da cor selecionada.
    final angle = hsv.hue * math.pi / 180;
    final marker = center +
        Offset(
          math.cos(angle) * hsv.saturation * radius,
          math.sin(angle) * hsv.saturation * radius,
        );
    canvas.drawCircle(
      marker,
      11,
      Paint()
        ..color = hsv.toColor()
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      marker,
      11,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    canvas.drawCircle(
      marker,
      13.5,
      Paint()
        ..color = Colors.black45
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _ColorWheelPainter old) =>
      old.hsv != hsv;
}

/// Diálogo com a roda de cores. Devolve a cor escolhida ao tocar em
/// "Escolher", ou null ao cancelar. A cor inicial é a já selecionada
/// (ex.: a cor atual da tag ou da caneta).
Future<Color?> showColorWheelDialog(
  BuildContext context, {
  required Color initialColor,
  String title = 'Cor personalizada',
}) {
  return showDialog<Color>(
    context: context,
    builder: (context) => _ColorWheelDialog(
      initialColor: initialColor,
      title: title,
    ),
  );
}

class _ColorWheelDialog extends StatefulWidget {
  final Color initialColor;
  final String title;

  const _ColorWheelDialog({required this.initialColor, required this.title});

  @override
  State<_ColorWheelDialog> createState() => _ColorWheelDialogState();
}

class _ColorWheelDialogState extends State<_ColorWheelDialog> {
  late Color _color;

  @override
  void initState() {
    super.initState();
    _color = widget.initialColor;
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height && size.width >= 560;
    // Na horizontal a roda encolhe pra caber inteira (disco +
    // brilho + amostra) abaixo do cabeçalho padrão, sem cortar a
    // parte de baixo nem precisar rolar. A reserva acompanha o
    // cabeçalho e os controles em fonte grande; na vertical o teto
    // é a largura do diálogo em tela estreita.
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final reserve = standardFormHeaderHeight(
          context,
          hasActions: true,
          titleText: widget.title,
        ) +
        28 +
        (scale > 1 ? (scale - 1) * 60 : 0) +
        89;
    final wheelSize = isLandscape
        ? (size.height - reserve).clamp(120.0, 220.0)
        : (size.width - 96).clamp(140.0, 220.0);
    return LandscapeFormDialog(
      icon: Icons.palette_outlined,
      title: Text(widget.title),
      content: Center(
        child: ColorWheel(
          initialColor: widget.initialColor,
          size: wheelSize,
          onChanged: (color) => setState(() => _color = color),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _color),
          child: Text(tr('Escolher')),
        ),
      ],
    );
  }
}
