import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/calendar/mark_preview.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';

void main() {
  Message message({
    MessageType type = MessageType.texto,
    String? text,
    String? displayName,
    String? originalName,
  }) => Message(
    id: 'message-id',
    conversationId: 'conversation-id',
    position: 0,
    tipo: type,
    conteudoTexto: text,
    arquivoNomeExibicao: displayName,
    arquivoNomeOriginal: originalName,
    data: DateTime(2026),
  );

  test('normalizes whitespace and truncates to 28 characters', () {
    final preview = truncateCalendarPreview(
      '  Dia de feira\n   em Maracanaú e outros lugares  ',
    );

    expect(preview, 'Dia de feira em Maracanaú...');
    expect(preview.runes.length, calendarPreviewMaxCharacters);
  });

  test('uses message text or the preferred file name', () {
    expect(
      calendarMessageTitle(message(text: ' Texto da anotação ')),
      'Texto da anotação',
    );
    expect(
      calendarMessageTitle(
        message(
          type: MessageType.documento,
          displayName: 'Nota fiscal.pdf',
          originalName: 'arquivo_123.pdf',
        ),
      ),
      'Documento PDF',
    );
    expect(
      calendarMessageTitle(message(text: '- [ ] leite\n- [x] pão')),
      'Lista de tarefas',
    );
    expect(
      calendarMessageTitle(message(text: '| A | B |\n| --- | --- |\n| 1 | 2 |')),
      'Tabela',
    );
    expect(calendarMessageTitle(message(type: MessageType.imagem)), 'Foto');
    expect(calendarMessageTitle(message(type: MessageType.folha)), 'Folha');
  });
}
