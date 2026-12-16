import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/utils/file_kind.dart';

void main() {
  test('custom-extension documents are displayed and editable as text', () {
    final message = Message(
      id: 'document',
      conversationId: 'conversation',
      position: 0,
      tipo: MessageType.documento,
      arquivoPath: 'media/conversation/document.custom',
      arquivoMimeType: createdTextDocumentMimeType,
      data: DateTime(2026, 12, 7),
    );

    expect(fileKindOf(message), FileKind.text);
    expect(isEditable(message), isTrue);
  });

  test('ZIP e HTML abrem no visualizador interno', () {
    Message messageFor(String path) => Message(
      id: path,
      conversationId: 'conversation',
      position: 0,
      tipo: MessageType.documento,
      arquivoPath: path,
      data: DateTime(2026, 12, 15),
    );

    expect(fileKindOf(messageFor('media/nota/arquivo.zip')), FileKind.zip);
    expect(fileKindOf(messageFor('media/nota/pagina.html')), FileKind.html);
    expect(fileKindOf(messageFor('media/nota/pagina.htm')), FileKind.html);
    expect(isEditable(messageFor('media/nota/pagina.html')), isTrue);
  });
}
