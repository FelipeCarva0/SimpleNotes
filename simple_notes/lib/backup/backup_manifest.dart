import 'dart:convert';

const backupFormat = 'arquivo-backup';

// Sprint 21 — formato 4: acrescenta `modoVisualizacao` e
// `ocultarNomesMidia` (opcionais) à nota. A restauração continua
// aceitando formatos 1–3. `fixadaEm` NÃO entra no backup.
// Formato 5 (2026-12-28, revertido no mesmo dia por peso):
// backup de nota protegida cifrado — `backup-protegido.json`
// (cabeçalho público mínimo: salt, hash e DEK embrulhada),
// `manifest.enc` (manifesto cifrado com a chave da senha) e
// mídia cifrada. Não é mais gerado: backup novo, protegido ou
// comum, é formato 4 com mídia/tags/marcações/título em claro
// e só o texto cifrado. O formato 5 continua restaurando
// (pede a senha, decifra e a nota nasce protegida em claro),
// assim como os formatos 1–4.
const backupFormatVersion = 4;
const protectedBackupFormatVersion = 5;
const protectedBackupHeaderName = 'backup-protegido.json';
const protectedBackupManifestName = 'manifest.enc';

/// Nome efetivo da entrada: alguns compactadores prefixam `./`
/// em tudo (`./manifest.json`, `./media/foto.jpg`). Remover o
/// prefixo não abre brecha — `./../fora.txt` continua `../fora.txt`
/// e é rejeitado pelas checagens de sempre.
String normalizeBackupEntryName(String name) {
  var out = name;
  while (out.startsWith('./')) {
    out = out.substring(2);
  }
  return out;
}

bool isSafeEntryName(String rawName) {
  final name = normalizeBackupEntryName(rawName);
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
  if (name == 'manifest.json' ||
      name == protectedBackupHeaderName ||
      name == protectedBackupManifestName) {
    return true;
  }
  if (segments.length != 2 || segments.first != 'media') return false;
  // Só caracteres de controle são proibidos no nome da mídia:
  // `<>:"|?*` são legais no sistema de arquivos do Android e um
  // nome físico real pode contê-los (extensão vinda do arquivo
  // original); a proteção que importa é não escapar de `media/`,
  // garantida pelos segmentos acima.
  return !segments.last.contains(RegExp(r'[\x00-\x1F\x7F]'));
}

/// Entrada que não faz parte do backup mas também não o invalida:
/// pasta vazia segura (`media/` é o caso clássico — recompactar o
/// backup no gerenciador de arquivos/Explorer acrescenta a entrada
/// da pasta) e lixo que compactadores acrescentam (`.DS_Store`,
/// `__MACOSX/...`). Link simbólico nunca é ignorável. Ignorar é
/// só não extrair nem reprovar a estrutura; qualquer arquivo de
/// verdade fora de `manifest.json`/`media/<arquivo>` continua
/// fazendo o ZIP cair na pergunta de criar nota.
bool isIgnorableBackupEntry(
  String rawName, {
  required bool isFile,
  required bool isSymbolicLink,
}) {
  if (isSymbolicLink) return false;
  final name = normalizeBackupEntryName(rawName);
  if (!isFile) {
    // Entrada de pasta: segura se o caminho, sem a barra final,
    // não tenta escapar nem é absoluto/de unidade.
    if (!name.endsWith('/')) return false;
    final path = name.substring(0, name.length - 1);
    if (path.isEmpty || path.startsWith('/') || path.startsWith(r'\')) {
      return false;
    }
    if (RegExp(r'^[A-Za-z]:').hasMatch(path)) return false;
    if (path.contains(r'\')) return false;
    if (path.contains(RegExp(r'[\x00-\x1F\x7F]'))) return false;
    return path
        .split('/')
        .every(
          (segment) =>
              segment.isNotEmpty && segment != '.' && segment != '..',
        );
  }
  final segments = name.split('/');
  if (segments.first == '__MACOSX') return true;
  return segments.last == '.DS_Store';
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
  if (version is! int ||
      version < 1 ||
      version > protectedBackupFormatVersion) {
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
  // Backup em lote/partes: campo opcional; quando presente, parte
  // i de N do mesmo lote, com a nota de destino da restauração.
  // Backup comum não tem o campo.
  final part = map['part'];
  if (part != null) {
    if (part is! Map) {
      throw const FormatException('Parte do backup inválida no manifest.');
    }
    final index = part['index'];
    final total = part['total'];
    final batchId = part['batchId'];
    final restoreConversationId = part['restoreConversationId'];
    if (index is! int ||
        total is! int ||
        index < 1 ||
        total < 1 ||
        index > total ||
        batchId is! String ||
        batchId.isEmpty ||
        restoreConversationId is! String ||
        restoreConversationId.isEmpty) {
      throw const FormatException('Parte do backup inválida no manifest.');
    }
  }
  _validateContents(map);
  return map;
}

/// Validação campo a campo do conteúdo: sem ela, um manifest forjado ou
/// corrompido estourava casts crus no restore (TypeError) ou criava uma
/// nota permanentemente trancada (protegida sem salt/hash válidos).
/// Só rejeita o que um backup gerado pelo app nunca contém.
void _validateContents(Map<String, dynamic> map) {
  FormatException invalid(String what) =>
      FormatException('Backup inválido: $what.');

  final conversation = Map<String, dynamic>.from(map['conversation'] as Map);
  if (conversation['id'] is! String ||
      (conversation['id'] as String).isEmpty ||
      conversation['titulo'] is! String ||
      DateTime.tryParse('${conversation['criadoEm']}') == null ||
      DateTime.tryParse('${conversation['atualizadoEm']}') == null) {
    throw invalid('nota malformada');
  }
  final automaticTitle = conversation['tituloAutomatico'];
  if (automaticTitle != null && automaticTitle is! bool) {
    throw invalid('tituloAutomatico não é booleano');
  }
  final protectedFlag = conversation['protegidoPorSenha'];
  if (protectedFlag != null && protectedFlag is! bool) {
    throw invalid('protegidoPorSenha não é booleano');
  }
  if (protectedFlag == true) {
    final salt = conversation['salt'];
    final hash = conversation['senhaHash'];
    var saltOk = false;
    if (salt is String) {
      try {
        saltOk = base64Decode(salt).length == 16;
      } catch (_) {}
    }
    final hashOk =
        hash is String && RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hash);
    if (!saltOk || !hashOk) {
      throw invalid('nota protegida sem salt/hash válidos');
    }
  }

  void checkIds(List<dynamic> items, String what) {
    final seen = <String>{};
    for (final raw in items) {
      if (raw is! Map) throw invalid('$what malformado');
      final id = raw['id'];
      if (id is! String || id.isEmpty || !seen.add(id)) {
        throw invalid('ids de $what duplicados ou inválidos');
      }
    }
  }

  checkIds(map['tags'] as List, 'tags');
  final messages = map['messages'] as List;
  checkIds(messages, 'anotações');
  for (final raw in messages) {
    final message = Map<String, dynamic>.from(raw as Map);
    final tipo = message['tipo'];
    if (tipo is! int || tipo < 0 || tipo > 6) {
      throw invalid('tipo de anotação fora da faixa');
    }
    if (message['position'] is! int ||
        DateTime.tryParse('${message['data']}') == null) {
      throw invalid('anotação malformada');
    }
  }
  final marks = map['calendarMarks'] as List? ?? const [];
  checkIds(marks, 'marcações');
  for (final raw in marks) {
    final mark = Map<String, dynamic>.from(raw as Map);
    final hora = mark['horaMinutos'];
    if (DateTime.tryParse('${mark['data']}') == null ||
        (hora != null && (hora is! int || hora < 0 || hora >= 24 * 60))) {
      throw invalid('marcação malformada');
    }
  }
  checkIds(map['markReminders'] as List? ?? const [], 'lembretes');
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
