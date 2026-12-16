import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/file_viewers.dart';

void main() {
  group('HTML', () {
    test('renderiza título, formatação, lista, tabela e ignora script', () {
      final blocks = parseHtml('''
        <html>
          <head><title>Minha página</title><style>p { color: red; }</style></head>
          <body>
            <script>alert('não roda')</script>
            <p>Olá <strong>mundo</strong> e <em>nota</em>.</p>
            <ul><li>Primeiro</li><li>Segundo</li></ul>
            <ol><li>Um</li><li>Dois</li></ol>
            <table><tr><th>Nome</th><th>Valor</th></tr>
            <tr><td>Ana</td><td>10</td></tr></table>
            <p><a href="https://example.com">Site</a></p>
          </body>
        </html>
      ''');

      final texts = blocks.map((b) => b.plainText).toList();
      expect(texts.first, 'Minha página');
      expect(texts, contains('Olá mundo e nota.'));
      expect(texts, contains('Primeiro'));
      expect(texts, contains('1. Um'));
      expect(texts.any((t) => t.contains('Ana')), isTrue);
      expect(texts.any((t) => t.contains('https://example.com')), isTrue);
      expect(texts.any((t) => t.contains('não roda')), isFalse);
      expect(texts.any((t) => t.contains('color: red')), isFalse);

      final paragraph = blocks.whereType<DocxParagraph>().firstWhere(
        (b) => b.plainText == 'Olá mundo e nota.',
      );
      expect(paragraph.runs.any((r) => r.text == 'mundo' && r.bold), isTrue);
      expect(paragraph.runs.any((r) => r.text == 'nota' && r.italic), isTrue);
    });

    test('imagem remota vira texto alternativo, sem baixar nada', () {
      final blocks = parseHtml(
        '<p>Antes</p><img src="https://example.com/foto.png" alt="Foto da nota">',
      );
      expect(blocks.map((b) => b.plainText), contains('[Foto da nota]'));
    });
  });

  group('ZIP', () {
    test('lista entradas normalizadas sem extrair para o disco', () {
      final archive = Archive()
        ..addFile(ArchiveFile('pasta/nota.txt', 4, utf8.encode('nota')))
        ..addFile(ArchiveFile('pasta/sub/pagina.html', 9, utf8.encode('<p>oi</p>')))
        ..addFile(ArchiveFile('../fora.txt', 4, utf8.encode('fora')));
      final bytes = ZipEncoder().encode(archive);

      final entries = parseZipEntries(bytes);
      expect(
        entries.map((e) => e.path),
        containsAll(['pasta/nota.txt', 'pasta/sub/pagina.html', 'fora.txt']),
      );
      expect(entries.every((e) => !e.path.contains('..')), isTrue);
      expect(
        entries.firstWhere((e) => e.path == 'pasta/nota.txt').size,
        4,
      );
    });
  });
}
