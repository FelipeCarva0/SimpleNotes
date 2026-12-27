import 'dart:convert';
import 'dart:io';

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
    Future<File> writeZip(List<int> bytes) async {
      final dir = await Directory.systemTemp.createTemp('envelo_zip_test_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/arquivo.zip');
      await file.writeAsBytes(bytes, flush: true);
      return file;
    }

    test('lista entradas normalizadas pelo diretório central', () async {
      final archive = Archive()
        ..addFile(ArchiveFile('pasta/nota.txt', 4, utf8.encode('nota')))
        ..addFile(ArchiveFile('pasta/sub/pagina.html', 9, utf8.encode('<p>oi</p>')))
        ..addFile(ArchiveFile('../fora.txt', 4, utf8.encode('fora')));
      final file = await writeZip(ZipEncoder().encode(archive));

      final entries = await readZipEntries(file);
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

    test('sem teto de quantidade de entradas', () async {
      final archive = Archive();
      for (var i = 0; i < 10001; i++) {
        archive.addFile(ArchiveFile('pasta/item$i.txt', 1, [65]));
      }
      final file = await writeZip(ZipEncoder().encode(archive));

      final entries = await readZipEntries(file);
      expect(entries.length, 10001);
    });
  });

  group('documentos em contêiner', () {
    test('imagem embutida grande demais vira aviso, resto abre', () {
      final blocks = parseDocx({
        'word/document.xml': utf8.encode(
          '<w:body><w:p><w:r><w:t>Olá</w:t></w:r>'
          '<a:blip r:embed="rId1"/></w:p></w:body>',
        ),
        'word/_rels/document.xml.rels': utf8.encode(
          '<Relationship Id="rId1" Target="media/foto.png"/>',
        ),
        // Lista vazia = imagem não extraída por passar do limite.
        'word/media/foto.png': const [],
      });

      expect(blocks.map((b) => b.plainText), contains('Olá'));
      expect(
        blocks.any((b) => b.plainText.contains('grande demais')),
        isTrue,
      );
      expect(blocks.whereType<DocxImage>(), isEmpty);
    });
  });
}
