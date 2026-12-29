import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/file_viewers.dart';

void main() {
  group('próximo resultado da pesquisa', () {
    test('sem atual, próximo vai pro primeiro', () {
      expect(nextMatchIndex(-1, 1, 5), 0);
    });

    test('sem atual, anterior vai pro último (não pro penúltimo)', () {
      expect(nextMatchIndex(-1, -1, 5), 4);
    });

    test('fila circular nos dois sentidos', () {
      expect(nextMatchIndex(4, 1, 5), 0);
      expect(nextMatchIndex(0, -1, 5), 4);
      expect(nextMatchIndex(2, 1, 5), 3);
    });

    test('sem resultados, fica sem atual', () {
      expect(nextMatchIndex(-1, 1, 0), -1);
      expect(nextMatchIndex(0, -1, 0), -1);
    });
  });

  group('ocorrências em texto e tabela', () {
    test('texto: linha e posição, sem caixa', () {
      expect(
        textMatches(['Casa azul', 'outra CASA casa'], 'casa'),
        [(0, 0), (1, 6), (1, 11)],
      );
    });

    test('trecho do resultado: contexto, quebra vira espaço', () {
      expect(
        searchSnippet('linha um\nlinha dois com Casa no meio', 24, 4),
        'linha um linha dois com Casa no meio',
      );
      final longo = '${'a' * 60} Casa ${'b' * 60}';
      final trecho = searchSnippet(longo, 61, 4);
      expect(trecho, startsWith('…'));
      expect(trecho, contains('Casa'));
      expect(trecho, endsWith('…'));
    });

    test('tabela: célula que contém o termo', () {
      expect(
        tableMatches([
          ['nome', 'cidade'],
          ['Ana', 'Casa Branca'],
        ], 'casa'),
        [(1, 1)],
      );
    });
  });

  group('salto horizontal da tabela', () {
    test('larguras e onde cada coluna começa', () {
      final widths = tableColumnWidths(
        [
          ['a', 'bb'],
          ['ccc', 'd'],
        ],
        header: true,
        colCount: 2,
      );
      // Mínimo de 64 por coluna; a segunda começa depois da
      // coluna de números (48) e da primeira coluna.
      expect(widths, [64, 64]);
      expect(tableColumnOffset(widths, 0), 48);
      expect(tableColumnOffset(widths, 1), 48 + 64);
    });
  });
}
