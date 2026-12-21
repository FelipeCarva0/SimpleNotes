import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/utils/text_encoding.dart';

void main() {
  List<int> bytes(String value) => utf8.encode(value);

  DecodedText decodeValid(List<int> source) {
    final result = decodeForEdit(source);
    expect(result.refusal, isNull);
    return result.value!;
  }

  test('round trips LF line endings', () {
    final source = bytes('a\nb\n');
    final decoded = decodeValid(source);

    expect(decoded.crlf, isFalse);
    expect(encodeForSave(decoded.text, decoded), source);
  });

  test('preserves CRLF when edited', () {
    final source = bytes('a\r\nb\r\n');
    final decoded = decodeValid(source);

    expect(decoded.crlf, isTrue);
    expect(decoded.text, 'a\nb\n');
    expect(encodeForSave('a\nb\nc\n', decoded), bytes('a\r\nb\r\nc\r\n'));
  });

  test('preserves UTF-8 BOM', () {
    final source = [0xEF, 0xBB, 0xBF, ...bytes('olá\n')];
    final decoded = decodeValid(source);

    expect(decoded.hasBom, isTrue);
    expect(decoded.text, 'olá\n');
    expect(encodeForSave(decoded.text, decoded), source);
  });

  test('preserves absence of a final newline', () {
    final source = bytes('a\nb');
    final decoded = decodeValid(source);

    expect(encodeForSave(decoded.text, decoded), source);
  });

  test('round trips an empty file', () {
    final decoded = decodeValid([]);

    expect(decoded.text, isEmpty);
    expect(encodeForSave(decoded.text, decoded), isEmpty);
  });

  test('round trips UTF-8 text', () {
    final source = bytes('ação – ü\n');
    final decoded = decodeValid(source);

    expect(encodeForSave(decoded.text, decoded), source);
  });

  test('rejects invalid UTF-8', () {
    final result = decodeForEdit([0x61, 0xFF, 0xFE, 0x62]);

    expect(result.refusal, EditRefusal.invalidUtf8);
  });

  test('rejects binary content', () {
    final result = decodeForEdit([0x61, 0x00, 0x62]);

    expect(result.refusal, EditRefusal.binary);
  });

  test('rejects files larger than the edit limit', () {
    final result = decodeForEdit(List<int>.filled(kMaxEditBytes + 1, 0x61));

    expect(result.refusal, EditRefusal.tooLarge);
  });
}
