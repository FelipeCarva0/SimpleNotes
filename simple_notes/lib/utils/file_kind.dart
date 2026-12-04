import 'package:path/path.dart' as p;
import '../database/tables.dart' show MessageType;
import '../models/message.dart';

enum FileKind {
  image,
  svg,
  video,
  audio,
  pdf,
  markdown,
  csv,
  presentation,
  text,
  code,
  unsupported,
}

const _image = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'wbmp'};
const _video = {'mp4', 'm4v', 'mkv', 'webm', '3gp', 'mov', 'avi'};
const _audio = {
  'mp3', 'm4a', 'aac', 'wav', 'ogg', 'oga', 'opus', 'flac', 'amr', 'mid',
};
const _presentation = {'ppt', 'pptx', 'pps', 'ppsx', 'odp'};
const _text = {'txt', 'tex', 'log', 'rtf'};

/// extensão -> id de linguagem do highlight.js (usado pelo flutter_highlight).
const _codeLanguages = <String, String>{
  'c': 'c', 'h': 'cpp', 'cpp': 'cpp', 'cc': 'cpp', 'hpp': 'cpp',
  'cs': 'cs', 'java': 'java', 'kt': 'kotlin', 'kts': 'kotlin',
  'py': 'python', 'dart': 'dart', 'js': 'javascript', 'jsx': 'javascript',
  'ts': 'typescript', 'tsx': 'typescript', 'go': 'go', 'rs': 'rust',
  'rb': 'ruby', 'php': 'php', 'swift': 'swift', 'sh': 'bash', 'bat': 'dos',
  'sql': 'sql', 'r': 'r', 'lua': 'lua', 'pl': 'perl', 'html': 'xml',
  'css': 'css', 'xml': 'xml', 'json': 'json', 'yaml': 'yaml', 'yml': 'yaml',
  'toml': 'ini', 'ini': 'ini', 'gradle': 'gradle', 'm': 'objectivec',
  'scala': 'scala', 'hs': 'haskell',
};

String _extOf(Message m) =>
    p.extension(m.arquivoPath ?? '').replaceFirst('.', '').toLowerCase();

/// Decide o visualizador pela extensão do arquivo FÍSICO (sempre em claro);
/// se não houver extensão conhecida, cai no `tipo` da mensagem.
FileKind fileKindOf(Message m) {
  final ext = _extOf(m);
  if (_image.contains(ext)) return FileKind.image;
  if (ext == 'svg') return FileKind.svg;
  if (_video.contains(ext)) return FileKind.video;
  if (_audio.contains(ext)) return FileKind.audio;
  if (ext == 'pdf') return FileKind.pdf;
  if (ext == 'md' || ext == 'markdown') return FileKind.markdown;
  if (ext == 'csv' || ext == 'tsv') return FileKind.csv;
  if (_presentation.contains(ext)) return FileKind.presentation;
  if (_text.contains(ext)) return FileKind.text;
  if (_codeLanguages.containsKey(ext)) return FileKind.code;

  switch (m.tipo) {
    case MessageType.imagem:
      return FileKind.image; // ex.: HEIC -> errorBuilder cai no fallback
    case MessageType.video:
      return FileKind.video;
    case MessageType.audio:
      return FileKind.audio;
    default:
      return FileKind.unsupported;
  }
}

/// Linguagem para destaque de sintaxe, ou null se não for código conhecido.
String? codeLanguageOf(Message m) => _codeLanguages[_extOf(m)];
/// True se o arquivo é `.tsv` (delimitador fixo: tab).
bool isTsv(Message m) => _extOf(m) == 'tsv';

/// Sprint 11 (RF15): editável = texto (exceto .rtf), Markdown e código.
/// Ficam fora: rtf, csv/tsv, pdf e mídia.
bool isEditable(Message m) {
  if (_extOf(m) == 'rtf') return false;
  final k = fileKindOf(m);
  return k == FileKind.text || k == FileKind.markdown || k == FileKind.code;
}