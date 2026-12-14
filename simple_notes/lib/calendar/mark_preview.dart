import '../database/tables.dart' show MessageType;
import '../models/message.dart';
import '../l10n/translations.dart';
import '../widgets/structured_text.dart' show isChecklistText, isTableText;

const calendarPreviewMaxCharacters = 28;
const _calendarPreviewEllipsis = '...';

String calendarMessageTitle(Message message) {
  // Na lista do calendário, só anotação de texto comum mostra o
  // início do texto. Lista, tabela e arquivos mostram o formato.
  switch (message.tipo) {
    case MessageType.texto:
      final text = message.conteudoTexto?.trim() ?? '';
      if (isChecklistText(text)) return tr('Lista de tarefas');
      if (isTableText(text)) return tr('Tabela');
      return text.isEmpty ? tr('Anotação') : text;
    case MessageType.imagem:
      return tr('Foto');
    case MessageType.video:
      return tr('Vídeo');
    case MessageType.audio:
      return tr('Áudio');
    case MessageType.folha:
      return tr('Folha');
    case MessageType.envelope:
      return tr('Envelope');
    case MessageType.documento:
      final name =
          message.arquivoNomeExibicao ?? message.arquivoNomeOriginal ?? '';
      final dot = name.lastIndexOf('.');
      final ext = dot >= 0 && dot < name.length - 1
          ? name.substring(dot + 1).toUpperCase()
          : '';
      return ext.isEmpty ? tr('Documento') : '${tr('Documento')} $ext';
  }
}

String truncateCalendarPreview(String value) {
  final normalized = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  final characters = normalized.runes.toList();
  if (characters.length <= calendarPreviewMaxCharacters) return normalized;

  final prefixLength =
      calendarPreviewMaxCharacters - _calendarPreviewEllipsis.length;
  return '${String.fromCharCodes(characters.take(prefixLength)).trimRight()}'
      '$_calendarPreviewEllipsis';
}
