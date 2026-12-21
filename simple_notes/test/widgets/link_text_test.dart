import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/highlighted_text.dart';
import 'package:simple_notes/widgets/structured_text.dart';

void main() {
  group('findTextLinks', () {
    test('reconhece URL completa e tira pontuação do fim', () {
      final links = findTextLinks('Veja https://example.com/a?x=1.');

      expect(links, hasLength(1));
      expect(links.single.uri.toString(), 'https://example.com/a?x=1');
    });

    test('reconhece www e domínio sem esquema', () {
      final links = findTextLinks(
        '(www.exemplo.com.br/teste) e google.com/search?q=flutter',
      );

      expect(
        links.map((link) => link.uri.toString()),
        [
          'https://www.exemplo.com.br/teste',
          'https://google.com/search?q=flutter',
        ],
      );
    });

    test('não confunde e-mail, arquivo e versão com site', () {
      final links = findTextLinks(
        'user@mail.example.com foto.png arquivo.com.txt versão 1.2.3',
      );

      expect(links, isEmpty);
    });

    test('href relativo não vira site externo', () {
      expect(externalUriForHref('/pagina'), isNull);
      expect(externalUriForHref('#trecho'), isNull);
      expect(
        externalUriForHref('www.example.com')?.toString(),
        'https://www.example.com',
      );
    });
  });

  testWidgets('tocar no link não dispara o toque da anotação', (tester) async {
    var parentTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => parentTaps++,
            child: highlightedText(
              'https://example.com',
              const TextStyle(),
              null,
              linkify: true,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('https://example.com'));
    await tester.pump();

    expect(parentTaps, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('link em checklist não abre o editor da lista', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StructuredTextView(
            text: '- [ ] https://example.com',
            style: const TextStyle(),
            onChanged: (_) {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('https://example.com'));
    await tester.pump();

    expect(find.text('Lista de tarefas'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
