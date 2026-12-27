/// Plano puro (sem Flutter/IO) para transformar um ZIP qualquer em
/// nota: arquivos viram anotações na ordem das entradas e pastas
/// viram envelopes ANINHADOS (o modelo suporta: envelope é uma
/// anotação com `envelopeId` apontando para outro envelope).
///
/// Decisões:
/// - Pasta vazia vira envelope vazio (a estrutura do ZIP é
///   preservada, mesmo sem arquivos dentro).
/// - Nome duplicado em pastas diferentes (ou até na mesma pasta):
///   todos entram; o arquivo físico é sempre um uuid novo.
/// - Caminho perigoso nunca escapa: segmentos `..`/`.`/vazios,
///   barra inicial, letra de unidade e barras invertidas são
///   removidos/convertidos na sanitização, então `../fora.txt`
///   entra como `fora.txt` na raiz da nota. Link simbólico não
///   entra (conta como ignorado) — o alvo dele nunca é seguido.
/// - O envelope nasce no ponto em que a pasta aparece pela
///   primeira vez (entrada de pasta ou primeiro arquivo dentro
///   dela), mantendo a ordem das entradas em cada nível.
class ZipEntryDescriptor {
  final String name;
  final bool isFile;
  final bool isSymbolicLink;
  final int size;

  /// Data/hora gravada na entrada do ZIP (horário de parede, como
  /// o formato DOS guarda), ou `null` se ausente/inválida.
  final DateTime? modified;

  /// Índice da entrada no diretório central do ZIP quando a lista
  /// foi filtrada/rebaseada (extrair só uma pasta): o plano usa
  /// este índice para extrair, não a posição na lista filtrada.
  /// `-1` = a posição na lista já é o índice central.
  final int sourceIndex;

  const ZipEntryDescriptor({
    required this.name,
    required this.isFile,
    this.isSymbolicLink = false,
    this.size = 0,
    this.modified,
    this.sourceIndex = -1,
  });
}

/// Segmentos do caminho como o explorador de ZIP da tela mostra:
/// `\` vira `/`, `.`/vazios somem e `..` volta um nível (nunca
/// escapa da raiz). É esta normalização — e não a sanitização do
/// plano — que decide a que pasta uma entrada pertence na tela,
/// então é ela que o recorte por pasta usa.
List<String> zipViewerSegments(String name) {
  final parts = <String>[];
  for (final part in name.replaceAll(r'\', '/').split('/')) {
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else if (part.isNotEmpty && part != '.') {
      parts.add(part);
    }
  }
  return parts;
}

/// Recorta as entradas sob [folder] (pasta navegada no explorador,
/// `''` = raiz = tudo), rebaseando os nomes para relativos a ela:
/// o conteúdo da pasta vira a raiz do plano (a entrada da própria
/// pasta não vira envelope). A ordem do ZIP e o índice central de
/// cada entrada ([ZipEntryDescriptor.sourceIndex]) se preservam;
/// a sanitização de nomes perigosos continua sendo do plano.
List<ZipEntryDescriptor> zipEntriesUnderFolder(
  List<ZipEntryDescriptor> entries,
  String folder,
) {
  final folderSegments = zipViewerSegments(folder);
  final result = <ZipEntryDescriptor>[];
  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    final segments = zipViewerSegments(entry.name);
    if (segments.length <= folderSegments.length) continue;
    var under = true;
    for (var j = 0; j < folderSegments.length; j++) {
      if (segments[j] != folderSegments[j]) {
        under = false;
        break;
      }
    }
    if (!under) continue;
    final remaining = segments.sublist(folderSegments.length);
    result.add(
      ZipEntryDescriptor(
        name: '${remaining.join('/')}${entry.isFile ? '' : '/'}',
        isFile: entry.isFile,
        isSymbolicLink: entry.isSymbolicLink,
        size: entry.size,
        modified: entry.modified,
        sourceIndex: entry.sourceIndex >= 0 ? entry.sourceIndex : i,
      ),
    );
  }
  return result;
}

/// True se o nome da entrada tenta escapar da pasta de destino ou
/// é suspeito de outra forma (absoluto, unidade, barra invertida,
/// `..`, segmento vazio no meio, caractere de controle). Uma barra
/// final única é o jeito normal de marcar pasta e não é insegura.
bool isUnsafeZipEntryName(String name) {
  if (name.isEmpty) return true;
  if (name.startsWith('/') || name.startsWith(r'\')) return true;
  if (RegExp(r'^[A-Za-z]:').hasMatch(name)) return true;
  if (name.contains(r'\')) return true;
  if (name.contains(RegExp(r'[\x00-\x1F\x7F]'))) return true;
  var path = name;
  if (path.endsWith('/')) path = path.substring(0, path.length - 1);
  if (path.isEmpty) return true;
  return path
      .split('/')
      .any((segment) => segment.isEmpty || segment == '.' || segment == '..');
}

String _sanitizeSegment(String segment) {
  var out = segment.replaceAll(RegExp(r'[<>:"|?*\x00-\x1F\x7F]'), '_');
  out = out.trim();
  // Pontos/espaços no fim quebram em alguns sistemas de arquivos.
  out = out.replaceAll(RegExp(r'[. ]+$'), '');
  return out;
}

/// Converte o nome bruto da entrada em segmentos seguros de
/// caminho relativo. Lista vazia = nada aproveitável (ex.: a
/// entrada era só `../` ou caracteres inválidos).
List<String> sanitizeZipEntrySegments(String name) {
  var path = name.replaceAll(r'\', '/');
  // Letra de unidade do Windows (`C:/...`) sai fora.
  path = path.replaceFirst(RegExp(r'^[A-Za-z]:'), '');
  final segments = <String>[];
  for (final raw in path.split('/')) {
    if (raw.isEmpty || raw == '.' || raw == '..') continue;
    final segment = _sanitizeSegment(raw);
    if (segment.isEmpty || segment == '.' || segment == '..') continue;
    segments.add(segment);
  }
  return segments;
}

/// Título da nota criada do ZIP: nome do arquivo sem a extensão
/// `.zip`; se sobrar nada, [fallback].
String zipNoteTitle(String zipFileName, String fallback) {
  var base = zipFileName.replaceAll(r'\', '/').split('/').last;
  if (base.toLowerCase().endsWith('.zip')) {
    base = base.substring(0, base.length - 4);
  }
  final title = _sanitizeSegment(base);
  return title.isEmpty ? fallback : title;
}

class ZipNoteNode {
  /// Nome de exibição: arquivo ou pasta (último segmento seguro).
  final String name;
  final bool isEnvelope;

  /// Índice da entrada no ZIP (só arquivos; -1 em envelopes).
  final int entryIndex;
  final int size;
  /// Mutável só para a entrada explícita da pasta poder doar a
  /// data a um envelope que nasceu implícito por um arquivo.
  DateTime? modified;
  final List<ZipNoteNode> children = [];

  ZipNoteNode.file({
    required this.name,
    required this.entryIndex,
    required this.size,
    required this.modified,
  }) : isEnvelope = false;

  ZipNoteNode.envelope({required this.name, this.modified})
    : isEnvelope = true,
      entryIndex = -1,
      size = 0;

  /// Data do envelope: a da entrada da pasta, se houver; senão a
  /// mais antiga entre os filhos (recursivo). `null` = hoje.
  DateTime? get effectiveModified {
    if (modified != null) return modified;
    DateTime? earliest;
    for (final child in children) {
      final date = child.effectiveModified;
      if (date != null && (earliest == null || date.isBefore(earliest))) {
        earliest = date;
      }
    }
    return earliest;
  }
}

class ZipNotePlan {
  final List<ZipNoteNode> roots;
  final int fileCount;
  final int envelopeCount;

  /// Entradas que não entraram (links simbólicos e nomes sem
  /// nenhum segmento aproveitável).
  final int skippedCount;
  final int totalBytes;

  const ZipNotePlan({
    required this.roots,
    required this.fileCount,
    required this.envelopeCount,
    required this.skippedCount,
    required this.totalBytes,
  });

  int get annotationCount => fileCount + envelopeCount;
  bool get isEmpty => roots.isEmpty;

  /// Índices das entradas de arquivo, na ordem do ZIP.
  List<int> get fileEntryIndexes {
    final indexes = <int>[];
    void walk(List<ZipNoteNode> nodes) {
      for (final node in nodes) {
        if (node.isEnvelope) {
          walk(node.children);
        } else {
          indexes.add(node.entryIndex);
        }
      }
    }

    walk(roots);
    indexes.sort();
    return indexes;
  }
}

ZipNotePlan buildZipNotePlan(List<ZipEntryDescriptor> entries) {
  final roots = <ZipNoteNode>[];
  final envelopesByPath = <String, ZipNoteNode>{};
  var fileCount = 0;
  var skippedCount = 0;
  var totalBytes = 0;

  ZipNoteNode ensureEnvelope(List<String> segments, DateTime? modified) {
    final key = segments.join('/');
    final existing = envelopesByPath[key];
    if (existing != null) return existing;
    final node = ZipNoteNode.envelope(
      name: segments.last,
      modified: modified,
    );
    envelopesByPath[key] = node;
    if (segments.length == 1) {
      roots.add(node);
    } else {
      // Pasta-mãe implícita (sem entrada própria no ZIP): nasce
      // aqui, na primeira aparição de algo dentro dela.
      ensureEnvelope(segments.sublist(0, segments.length - 1), null)
          .children
          .add(node);
    }
    return node;
  }

  for (var i = 0; i < entries.length; i++) {
    final entry = entries[i];
    if (entry.isSymbolicLink) {
      skippedCount++;
      continue;
    }
    final segments = sanitizeZipEntrySegments(entry.name);
    if (segments.isEmpty) {
      if (entry.isFile) skippedCount++;
      continue;
    }
    if (!entry.isFile) {
      // Entrada de pasta: garante o envelope (mesmo vazio). Se ele
      // já nasceu implícito por um arquivo anterior, a data da
      // pasta é aproveitada se ainda não houver uma.
      final node = ensureEnvelope(segments, entry.modified);
      node.modified ??= entry.modified;
      continue;
    }
    final node = ZipNoteNode.file(
      name: segments.last,
      entryIndex: entry.sourceIndex >= 0 ? entry.sourceIndex : i,
      size: entry.size,
      modified: entry.modified,
    );
    fileCount++;
    totalBytes += entry.size;
    if (segments.length == 1) {
      roots.add(node);
    } else {
      ensureEnvelope(
        segments.sublist(0, segments.length - 1),
        null,
      ).children.add(node);
    }
  }

  return ZipNotePlan(
    roots: roots,
    fileCount: fileCount,
    envelopeCount: envelopesByPath.length,
    skippedCount: skippedCount,
    totalBytes: totalBytes,
  );
}
