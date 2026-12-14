import '../database/tables.dart' show MessageType;
import '../models/message.dart';
import '../l10n/translations.dart';

const calendarPreviewMaxCharacters = 28;
const _calendarPreviewEllipsis = '...';

String calendarMessageTitle(Message message) {
  if (message.tipo == MessageType.texto ||
      message.tipo == MessageType.envelope) {
    final text = message.conteudoTexto?.trim();
    return text == null || text.isEmpty ? tr('Anotação') : text;
  }

  final displayName = message.arquivoNomeExibicao?.trim();
  if (displayName != null && displayName.isNotEmpty) return displayName;
  final originalName = message.arquivoNomeOriginal?.trim();
  return originalName == null || originalName.isEmpty ? tr('Arquivo') : originalName;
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
