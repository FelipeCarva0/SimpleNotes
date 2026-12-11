import 'dart:convert';

const backupFormat = 'arquivo-backup';

// Sprint 21 — formato 4: acrescenta `modoVisualizacao` e
// `ocultarNomesMidia` (opcionais) à conversa. A restauração continua
// aceitando formatos 1–3. `fixadaEm` NÃO entra no backup.
const backupFormatVersion = 4;

bool isSafeEntryName(String name) {
  if (name.isEmpty || name.startsWith('/') || name.startsWith(r'\')) {
    return false;
  }
  if (RegExp(r'^[A-Za-z]:').hasMatch(name)) return false;
  if (name.contains(r'\') || name.contains('\u0000')) return false;
  final segments = name.split('/');
  if (segments.any(
    (segment) => segment.isEmpty || segment == '.' || segment == '..',
  )) {
    return false;
  }
  if (name == 'manifest.json') return true;
  if (segments.length != 2 || segments.first != 'media') return false;
  return !segments.last.contains(RegExp(r'[<>:"|?*\x00-\x1F]'));
}

Map<String, dynamic> validateBackupManifest(
  Object? raw, {
  required int appSchema,
}) {
  if (raw is! Map) throw const FormatException('manifest.json inválido.');
  final map = Map<String, dynamic>.from(raw);
  if (map['format'] != backupFormat) {
    throw const FormatException('O arquivo não é um backup do SimpleNotes.');
  }
  final version = map['formatVersion'];
  if (version is! int || version < 1 || version > backupFormatVersion) {
    throw FormatException('Versão do backup não suportada: $version.');
  }
  final backupSchema = map['appSchema'];
  if (backupSchema is! int || backupSchema < 1) {
    throw const FormatException('appSchema inválido no backup.');
  }
  if (backupSchema > appSchema) {
    throw FormatException(
      'Este backup usa o schema $backupSchema, mais novo que o schema '
      '$appSchema deste aplicativo.',
    );
  }
  if (map['conversation'] is! Map ||
      map['tags'] is! List ||
      map['messages'] is! List ||
      map['missingFiles'] is! List) {
    throw const FormatException('Estrutura do manifest inválida.');
  }
  if (version >= 3 &&
      (map['calendarMarks'] is! List || map['markReminders'] is! List)) {
    throw const FormatException('Marcações inválidas no manifest.');
  }
  return map;
}

({
  Map<String, String> conversations,
  Map<String, String> tags,
  Map<String, String> messages,
  Map<String, String> calendarMarks,
  Map<String, String> markReminders,
})
remapBackupIds(Map<String, dynamic> manifest, String Function() uuid) {
  final conversation = Map<String, dynamic>.from(
    manifest['conversation'] as Map,
  );
  final oldConversationId = conversation['id'] as String;

  final conversationMap = <String, String>{oldConversationId: uuid()};
  final tagMap = <String, String>{};
  for (final raw in manifest['tags'] as List) {
    final tag = Map<String, dynamic>.from(raw as Map);
    final oldId = tag['id'] as String;
    tagMap[oldId] = uuid();
  }

  final messageMap = <String, String>{};
  for (final raw in manifest['messages'] as List) {
    final message = Map<String, dynamic>.from(raw as Map);
    final oldId = message['id'] as String;
    messageMap[oldId] = uuid();
  }

  final markMap = <String, String>{};
  for (final raw in (manifest['calendarMarks'] as List? ?? const [])) {
    final mark = Map<String, dynamic>.from(raw as Map);
    markMap[mark['id'] as String] = uuid();
  }
  final reminderMap = <String, String>{};
  for (final raw in (manifest['markReminders'] as List? ?? const [])) {
    final reminder = Map<String, dynamic>.from(raw as Map);
    reminderMap[reminder['id'] as String] = uuid();
  }

  return (
    conversations: conversationMap,
    tags: tagMap,
    messages: messageMap,
    calendarMarks: markMap,
    markReminders: reminderMap,
  );
}

Map<String, dynamic> decodeManifestBytes(List<int> bytes) =>
    jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
