import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/file_viewers.dart';

void main() {
  group('deslize do modo leitura do PDF', () {
    test('deslize rápido pra esquerda vai pra próxima página', () {
      expect(
        pdfReadingSwipeDirection(
          const Offset(-120, 10),
          const Duration(milliseconds: 200),
        ),
        1,
      );
    });

    test('deslize rápido pra direita volta pra página anterior', () {
      expect(
        pdfReadingSwipeDirection(
          const Offset(120, -10),
          const Duration(milliseconds: 200),
        ),
        -1,
      );
    });

    test('arrastar devagar (seleção de texto) não vira a página', () {
      expect(
        pdfReadingSwipeDirection(
          const Offset(-160, 0),
          const Duration(milliseconds: 900),
        ),
        0,
      );
    });

    test('deslize curto não vira a página', () {
      expect(
        pdfReadingSwipeDirection(
          const Offset(-40, 0),
          const Duration(milliseconds: 150),
        ),
        0,
      );
    });

    test('gesto mais vertical que horizontal não vira a página', () {
      expect(
        pdfReadingSwipeDirection(
          const Offset(-80, 90),
          const Duration(milliseconds: 200),
        ),
        0,
      );
    });
  });
}
