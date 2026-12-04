import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/utils/text_encoding.dart';

void main() {
  List<int> b(String s) => utf8.encode(s);

  DecodedText ok(List<int> bytes) {
    final r = decodeForEdit(bytes);
    expect(r.refusal, isNull);
    return r.value!;
  }

  test('LF simples: roundtrip idêntico', () {
    final bytes = b('a\nb\n');
    final d = ok(bytes);
    expect(d.crlf, false);
    expect(encodeForSave(d.text, d), bytes);
  });

  test('CRLF é detectado, editado como LF e reaplicado', () {
    final bytes = b('a\r\nb\r\n');
    final d = ok(bytes);
    expect(d.crlf, true);
    expect(d.text, 'a\nb\n');
    expect(encodeForSave('a\nb\nc\n', d), b('a\r\nb\r\nc\r\n'));
    expect(encodeForSave(d.text, d), bytes);
  });

  test('BOM é preservado', () {
    final bytes = [0xEF, 0xBB, 0xBF, ...b('oi\n')];
    final d = ok(bytes);
    expect(d.hasBom, true);
    expect(d.text, 'oi\n');
    expect(encodeForSave(d.text, d), bytes);
  });

  test('sem quebra final: continua sem', () {
    final bytes = b('a\nb');
    final d = ok(bytes);
    expect(encodeForSave(d.text, d), bytes);
  });

  test('arquivo vazio', () {
    final d = ok(<int>[]);
    expect(d.text, '');
    expect(encodeForSave('', d), isEmpty);
  });

  test('acentos UTF-8 sobrevivem', () {
    final bytes = b('ação – ü\n');
    expect(encodeForSave(ok(bytes).text, ok(bytes)), bytes);
  });

  test('UTF-8 inválido é recusado', () {
    final r = decodeForEdit([0x61, 0xFF, 0xFE, 0x62]);
    expect(r.refusal, EditRefusal.invalidUtf8);
  });

  test('binário (byte nulo) é recusado', () {
    final r = decodeForEdit([0x61, 0x00, 0x62]);
    expect(r.refusal, EditRefusal.binary);
  });

  test('acima de 1 MB é recusado', () {
    final r = decodeForEdit(List<int>.filled(kMaxEditBytes + 1, 0x61));
    expect(r.refusal, EditRefusal.tooLarge);
  });
}