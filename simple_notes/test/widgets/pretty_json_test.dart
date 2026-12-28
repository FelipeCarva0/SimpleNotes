import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/file_viewers.dart';

void main() {
  group('prettyPrintJson', () {
    test('JSON minificado ganha quebras de linha e indentação', () {
      expect(
        prettyPrintJson('{"nome":"Ana","itens":[1,2],"ok":true}'),
        '{\n'
        '  "nome": "Ana",\n'
        '  "itens": [\n'
        '    1,\n'
        '    2\n'
        '  ],\n'
        '  "ok": true\n'
        '}',
      );
    });

    test('lista na raiz também formata', () {
      expect(prettyPrintJson('[1,{"a":2}]'), contains('\n  {\n'));
    });

    test('inválido e escalar devolvem null (mostra o bruto)', () {
      expect(prettyPrintJson('{quebrado'), isNull);
      expect(prettyPrintJson('123'), isNull);
      expect(prettyPrintJson('"texto"'), isNull);
      expect(prettyPrintJson(''), isNull);
    });
  });
}
