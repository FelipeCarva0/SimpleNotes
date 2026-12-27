import 'package:path/path.dart' as p;
import '../database/tables.dart' show MessageType;
import '../models/message.dart';

const createdTextDocumentMimeType = 'text/x-simple-note-document';

/// Limite técnico para exibir um SVG: ele é texto analisado inteiro
/// na memória (miniatura e visualizador). SVG maior que isto vira
/// ícone/aviso nomeando o limite, em vez de travar a nota ao rolar.
/// O arquivo continua guardado, compartilhável e abrível em outro
/// app; só a exibição interna é recusada.
const maxSvgBytes = 8 * 1024 * 1024;

enum FileKind {
  image,
  svg,
  video,
  audio,
  pdf,
  markdown,
  csv,
  xlsx,
  docx,
  epub,
  pptx,
  zip,
  html,
  presentation,
  text,
  code,
  folha,
  unsupported,
}

const _image = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'wbmp'};
const _video = {'mp4', 'm4v', 'mkv', 'webm', '3gp', 'mov', 'avi'};
const _audio = {
  'mp3', 'm4a', 'aac', 'wav', 'ogg', 'oga', 'opus', 'flac', 'amr', 'mid',
};
const _presentation = {'ppt', 'pps', 'ppsx', 'odp'};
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

/// Decide o visualizador pela extensão do arquivo físico; documentos de texto
/// criados no app mantêm o tipo textual mesmo com extensão personalizada.
FileKind fileKindOf(Message m) {
  final ext = _extOf(m);
  if (m.arquivoMimeType == createdTextDocumentMimeType) {
    if (ext == 'md' || ext == 'markdown') return FileKind.markdown;
    if (ext == 'csv' || ext == 'tsv') return FileKind.csv;
    if (ext == 'html' || ext == 'htm') return FileKind.html;
    if (_codeLanguages.containsKey(ext)) return FileKind.code;
    return FileKind.text;
  }
  if (ext == 'folha') return FileKind.folha;
  if (_image.contains(ext)) return FileKind.image;
  if (ext == 'svg') return FileKind.svg;
  if (_video.contains(ext)) return FileKind.video;
  if (_audio.contains(ext)) return FileKind.audio;
  if (ext == 'pdf') return FileKind.pdf;
  if (ext == 'md' || ext == 'markdown') return FileKind.markdown;
  if (ext == 'csv' || ext == 'tsv') return FileKind.csv;
  if (ext == 'xlsx' || ext == 'xlsm') return FileKind.xlsx;
  if (ext == 'docx') return FileKind.docx;
  if (ext == 'epub') return FileKind.epub;
  if (ext == 'pptx') return FileKind.pptx;
  if (ext == 'zip') return FileKind.zip;
  if (ext == 'html' || ext == 'htm') return FileKind.html;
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
    case MessageType.folha:
      // Sprint 23: a folha é um ZIP próprio; o visualizador genérico
      // não a abre (o editor é a tela da folha — Sprint 25 completa
      // a integração no `MessageContentView`).
      return FileKind.folha;
    default:
      return FileKind.unsupported;
  }
}

/// Linguagem para destaque de sintaxe, ou null se não for código conhecido.
String? codeLanguageOf(Message m) => _codeLanguages[_extOf(m)];
/// True se o arquivo é `.tsv` (delimitador fixo: tab).
bool isTsv(Message m) => _extOf(m) == 'tsv';

/// Sprint 11 (RF15): arquivos de texto, Markdown e código são editáveis.
/// Documentos de texto criados no app também aceitam extensão personalizada.
bool isEditable(Message m) {
  if (m.arquivoMimeType == createdTextDocumentMimeType) return true;
  if (_extOf(m) == 'rtf') return false;
  final k = fileKindOf(m);
  return k == FileKind.text ||
      k == FileKind.markdown ||
      k == FileKind.code ||
      k == FileKind.html;
}
