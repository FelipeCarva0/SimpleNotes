import 'package:flutter/material.dart';
import '../models/tag.dart';
import '../utils/format.dart';
import '../utils/tag_colors.dart';

/// Faixa que passa por trás da anotação, ocupando toda a largura da linha.
///
/// Canto esquerdo: título da Tag (se houver) e, logo abaixo, a data da
/// anotação em letra pequena. Sem Tag, a faixa não tem fundo colorido e o
/// título fica vazio, mas a data permanece na MESMA posição (padronização).
class TagRibbon extends StatelessWidget {
  final DateTime date;
  final Tag? tag;

  const TagRibbon({super.key, required this.date, this.tag});

  /// Espessura padronizada da faixa: 3 px menor que o balão
  /// mínimo. O balão mínimo é o de texto de uma linha —
  /// preenchimento vertical de 8 + 8 e uma linha de texto de
  /// 20 px na fonte em 100% (a linha acompanha o `textScaler`,
  /// o preenchimento não). Toda tag tem esta altura, com ou sem
  /// tag, em qualquer tamanho de fonte.
  static double heightForScale(double scale) => 13 + 20 * scale;

  /// Recuo da ponta direita da faixa: sem ele, o canto quadrado
  /// da faixa vazava à direita do balão, aparecendo nas curvas
  /// dos cantos arredondados dele. Com o recuo, a ponta termina
  /// escondida atrás do balão (que tem no mínimo ~42 px de
  /// largura, bem mais que o recuo).
  static const double rightInset = 12;

  /// Linha reservada do título quando não há tag (11 × 1.1), para a
  /// data ficar na mesma posição com e sem tag.
  static const double _titleLineHeight = 12.1;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tag = this.tag;
    final color = tag != null ? tagColorFromHex(tag.cor) : null;
    // Acompanha a fonte das configurações (0.85–1.5); o teto
    // evita exagero fora dessa faixa.
    final fontScale = MediaQuery.textScalerOf(context).scale(1).clamp(0.5, 2.5);

    final baseText = color == null
        ? scheme.onSurfaceVariant
        : (ThemeData.estimateBrightnessForColor(color) == Brightness.dark
            ? Colors.white
            : Colors.black87);

    return LayoutBuilder(
      builder: (context, constraints) {
        // O rótulo acompanha a fonte: em 25% fixos a data
        // (dd/mm/aaaa) era cortada com a fonte máxima. Em 100%
        // continua 25%, como sempre.
        final labelMaxWidth =
            constraints.maxWidth * (0.25 * fontScale).clamp(0.25, 0.6);

        return Container(
          height: heightForScale(fontScale),
          width: double.infinity,
          margin: const EdgeInsets.only(right: rightInset),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.only(left: 8),
          decoration: color == null
              ? null
              : BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(4),
                ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: labelMaxWidth),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (tag != null)
                  Text(
                    tag.nome,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: baseText,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                    ),
                  )
                else
                  // Reserva a linha do título (escalada com a fonte,
                  // igual ao título de verdade) para a data ficar no
                  // mesmo lugar com e sem tag.
                  SizedBox(height: _titleLineHeight * fontScale),
                Text(
                  formatDate(date),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: baseText.withValues(alpha: 0.75),
                    fontSize: 9,
                    fontWeight: FontWeight.w400,
                    height: 1.1,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}