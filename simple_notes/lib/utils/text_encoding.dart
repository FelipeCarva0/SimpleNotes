import 'dart:convert';
import 'dart:typed_data';

/// Limite de edição (o visualizador trunca em 1 MB; salvar truncado
/// destruiria o restante do arquivo).
const int kMaxEditBytes = 1024 * 1024;

const List<int> _bom = [0xEF, 0xBB, 0xBF];

enum EditRefusal { tooLarge, binary, invalidUtf8 }

/// Texto decodificado para edição + o que precisa ser reaplicado ao salvar.
/// [text] vem sempre com LF e sem BOM; a quebra de linha final (se havia)
/// continua no texto, então é preservada naturalmente.
class DecodedText {
  final String text;
  final bool hasBom;
  final bool crlf;
  const DecodedText({
    required this.text,
    required this.hasBom,
    required this.crlf,
  });
}

class EditDecodeResult {
  final DecodedText? value;
  final EditRefusal? refusal;
  const EditDecodeResult.ok(DecodedText this.value) : refusal = null;
  const EditDecodeResult.refused(EditRefusal this.refusal) : value = null;
}

EditDecodeResult decodeForEdit(List<int> bytes) {
  if (bytes.length > kMaxEditBytes) {
    return const EditDecodeResult.refused(EditRefusal.tooLarge);
  }
  // Byte nulo nos primeiros 4 KB => binário.
  if (bytes.take(4096).contains(0)) {
    return const EditDecodeResult.refused(EditRefusal.binary);
  }

  final hasBom = bytes.length >= 3 &&
      bytes[0] == _bom[0] &&
      bytes[1] == _bom[1] &&
      bytes[2] == _bom[2];

  final String raw;
  try {
    raw = utf8.decode(
      hasBom ? bytes.sublist(3) : bytes,
      allowMalformed: false,
    );
  } on FormatException {
    return const EditDecodeResult.refused(EditRefusal.invalidUtf8);
  }

  final crlfCount = '\r\n'.allMatches(raw).length;
  final lfOnlyCount = '\n'.allMatches(raw).length - crlfCount;

  return EditDecodeResult.ok(
    DecodedText(
      text: raw.replaceAll('\r\n', '\n'),
      hasBom: hasBom,
      crlf: crlfCount > lfOnlyCount,
    ),
  );
}

/// Reaplica line ending e BOM originais ao texto editado.
Uint8List encodeForSave(String text, DecodedText original) {
  var out = text.replaceAll('\r\n', '\n');
  if (original.crlf) out = out.replaceAll('\n', '\r\n');
  final body = utf8.encode(out);
  if (!original.hasBom) return Uint8List.fromList(body);
  return Uint8List.fromList([..._bom, ...body]);
}