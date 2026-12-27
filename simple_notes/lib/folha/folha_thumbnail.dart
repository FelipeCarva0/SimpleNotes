import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../storage/media_storage.dart';
import 'folha_document.dart';

/// Sprint 25 (RF27 — Folha III) — miniatura e exportação PNG da folha.
///
/// A miniatura já era gerada ao salvar o editor (Sprint 23) em
/// `media_thumbs`; aqui ela passa a ser **exibida** (balão, caderno,
/// pop-up do calendário) e **regenerada sob demanda** quando falta.
/// Encaminhar, duplicar ou restaurar um backup cria um arquivo físico
/// novo sem miniatura, e a exibição não pode depender de o editor ter
/// sido aberto depois — por isso [ensureFolhaThumbnail] gera a
/// miniatura na primeira exibição (best-effort, como a geração ao
/// salvar).
///
/// O PNG de compartilhamento usa o mesmo desenho (a área com conteúdo),
/// com teto de resolução de [folhaExportMaxDimension] px no lado maior.
/// Não há exportação em PDF: o projeto não tem dependência de geração
/// de PDF (só o visualizador `pdfrx`) e a Sprint 25 não acrescenta
/// dependência nova — o compartilhamento entrega o PNG.

/// Teto de resolução do PNG exportado ao compartilhar uma folha
/// (lado maior, em px).
const folhaExportMaxDimension = 2048;

/// Lê o arquivo `.folha` da anotação e decodifica o ZIP com as imagens
/// embutidas. Devolve null se o caminho for nulo, o arquivo não existir
/// ou o conteúdo for inválido.
Future<FolhaArchive?> _readFolhaArchive(
  MediaStorage storage,
  Message message,
) async {
  final path = message.arquivoPath;
  if (path == null) return null;
  try {
    final file = await storage.resolve(path);
    if (!await file.exists()) return null;
    // Tamanho antes de ler: miniatura não pode carregar um arquivo
    // gigante inteiro só de exibir a anotação (o teto da folha é
    // conferido de novo dentro de decodeFolhaArchive).
    if (await file.length() > maxFolhaFileBytes) return null;
    return decodeFolhaArchive(await file.readAsBytes());
  } catch (_) {
    return null;
  }
}

/// Decodifica os bytes das imagens embutidas para desenhar; bytes
/// inválidos são ignorados (a imagem some do desenho, o resto fica).
Future<Map<String, ui.Image>> _decodeImages(
  Map<String, Uint8List> bytes,
) async {
  final decoded = <String, ui.Image>{};
  for (final entry in bytes.entries) {
    final image = await decodeFolhaImage(entry.value);
    if (image != null) decoded[entry.key] = image;
  }
  return decoded;
}

/// Tira a miniatura da folha do cache de imagens do Flutter. Sem
/// isso, depois de o arquivo da miniatura ser regravado (editar e
/// salvar a folha reescreve o mesmo `media_thumbs/*.jpg`), um
/// `Image.file` novo continuava mostrando os bytes antigos, porque o
/// cache é por caminho — e a capa não atualizava. Best-effort.
Future<void> evictFolhaThumbnail(
  MediaStorage storage,
  Message message,
) async {
  final path = message.arquivoPath;
  if (path == null) return;
  try {
    final thumb = await storage.thumbnailFileFor(path);
    if (await thumb.exists()) await FileImage(thumb).evict();
  } catch (_) {
    // Best-effort: sem miniatura nova, a capa só não atualiza.
  }
}

/// Gerações de miniatura em curso, por caminho da folha: balão,
/// caderno e pop-up do calendário podem pedir a mesma miniatura ao
/// mesmo tempo (e o editor grava a dele ao salvar). Sem deduplicar,
/// duas escritas simultâneas no mesmo arquivo se intercalavam e o
/// PNG saía corrompido — e como a miniatura "existia", nunca era
/// regenerada: a folha ficava sem desenho na nota para sempre.
final _thumbnailInFlight = <String, Future<File?>>{};

/// Grava os bytes de uma miniatura de forma atômica: escreve num
/// temporário único na mesma pasta e renomeia sobre o destino. Quem
/// lê nunca vê um arquivo pela metade, mesmo com outra gravação
/// simultânea (editor × exibição).
Future<void> writeFolhaThumbnailBytes(File thumb, Uint8List bytes) async {
  final tmp = File(
    '${thumb.path}.${DateTime.now().microsecondsSinceEpoch}'
    '.${identityHashCode(bytes)}.tmp',
  );
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(thumb.path);
  } catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {}
    rethrow;
  }
}

/// True se o arquivo parece uma imagem íntegra (PNG ou JPEG com
/// tamanho plausível). Miniatura vazia/corrompida — de uma escrita
/// interrompida ou concorrente — não conta como miniatura.
Future<bool> _thumbnailLooksValid(File thumb) async {
  try {
    final length = await thumb.length();
    if (length < 64) return false;
    final head = await thumb.openRead(0, 4).first;
    final isPng =
        head.length >= 4 &&
        head[0] == 0x89 &&
        head[1] == 0x50 &&
        head[2] == 0x4E &&
        head[3] == 0x47;
    final isJpeg = head.length >= 2 && head[0] == 0xFF && head[1] == 0xD8;
    return isPng || isJpeg;
  } catch (_) {
    return false;
  }
}

/// Garante a miniatura da folha em `media_thumbs`: se já existir,
/// íntegra e mais nova que a folha, devolve o arquivo; senão,
/// renderiza o documento (lado maior com no máximo 440 px, como ao
/// salvar) e grava a miniatura. Devolve null se a folha estiver
/// vazia, o arquivo estiver ausente ou a renderização falhar — quem
/// exibe usa um placeholder nesse caso.
///
/// A validação conserta folhas antigas cuja miniatura ficou vazia
/// ou corrompida (escrita concorrente/interrompida): antes, bastar
/// o arquivo existir para nunca mais regenerar. A comparação de
/// datas cobre caminhos que substituem o `.folha` sem apagar a
/// miniatura (ex.: restauração sobre o mesmo caminho).
Future<File?> ensureFolhaThumbnail(
  MediaStorage storage,
  Message message,
) {
  final path = message.arquivoPath;
  if (path == null) return Future.value(null);
  final inFlight = _thumbnailInFlight[path];
  if (inFlight != null) return inFlight;
  final future = _ensureFolhaThumbnail(storage, message, path);
  _thumbnailInFlight[path] = future;
  return future.whenComplete(() => _thumbnailInFlight.remove(path));
}

Future<File?> _ensureFolhaThumbnail(
  MediaStorage storage,
  Message message,
  String path,
) async {
  try {
    final thumb = await storage.thumbnailFileFor(path);
    if (await thumb.exists() && await _thumbnailLooksValid(thumb)) {
      final folhaFile = await storage.resolve(path);
      final folhaModified = await folhaFile.lastModified();
      final thumbModified = await thumb.lastModified();
      if (!folhaModified.isAfter(thumbModified)) return thumb;
    }
    final archive = await _readFolhaArchive(storage, message);
    if (archive == null || archive.document.isEmpty) return null;
    final images = await _decodeImages(archive.images);
    final png = await renderFolhaThumbnailPng(
      archive.document,
      images: images,
    );
    if (png == null) return null;
    await writeFolhaThumbnailBytes(thumb, png);
    // A miniatura é nova, mas pode haver uma versão antiga dela no
    // cache de imagens (mesmo caminho, conteúdo novo).
    await FileImage(thumb).evict();
    return thumb;
  } catch (_) {
    // Best-effort: sem miniatura, a folha continua válida.
    return null;
  }
}

/// Cor de fundo do papel da folha (para a moldura acompanhar o
/// desenho). Cache por caminho+tamanho: ler o manifesto a cada
/// exibição custaria abrir o ZIP; o tamanho muda a cada salvar.
final _backgroundColorCache = <String, int>{};

Future<int> folhaBackgroundColor(
  MediaStorage storage,
  Message message,
) async {
  final path = message.arquivoPath;
  if (path == null) return FolhaDocument.defaultBackgroundColor;
  final key = '$path|${message.arquivoTamanhoBytes}';
  final cached = _backgroundColorCache[key];
  if (cached != null) return cached;
  final archive = await _readFolhaArchive(storage, message);
  final color =
      archive?.document.backgroundColor ??
      FolhaDocument.defaultBackgroundColor;
  if (_backgroundColorCache.length > 200) _backgroundColorCache.clear();
  _backgroundColorCache[key] = color;
  return color;
}

/// Renderiza o documento da folha para PNG (a área com conteúdo),
/// com o lado maior limitado a [maxDimension] px. Devolve null se a
/// folha estiver vazia, o arquivo estiver ausente ou for inválido.
/// Usado pelo compartilhamento (exportação PNG).
Future<Uint8List?> renderFolhaExportPng(
  MediaStorage storage,
  Message message, {
  int maxDimension = folhaExportMaxDimension,
}) async {
  final archive = await _readFolhaArchive(storage, message);
  if (archive == null || archive.document.isEmpty) return null;
  final images = await _decodeImages(archive.images);
  return renderFolhaThumbnailPng(
    archive.document,
    maxDimension: maxDimension,
    images: images,
  );
}

/// Nome do PNG exportado ao compartilhar: o nome de exibição da folha
/// com a extensão trocada por `.png` (`Folha 20261211-075938.folha` →
/// `Folha 20261211-075938.png`).
String folhaExportFileName(Message message) {
  final display = message.arquivoNomeExibicao?.trim().isNotEmpty == true
      ? message.arquivoNomeExibicao!.trim()
      : message.arquivoNomeOriginal?.trim().isNotEmpty == true
      ? message.arquivoNomeOriginal!.trim()
      : 'Folha';
  final stem = p.basenameWithoutExtension(display);
  return '${stem.isEmpty ? 'Folha' : stem}.png';
}

/// Moldura de "folha de papel" para a miniatura: fundo branco, borda
/// fina, sombra suave e o canto superior direito dobrado — para a folha
/// não ser confundida com uma foto. A miniatura antiga (PNG com fundo
/// transparente) também aparece sobre o branco, então o visual vale
/// mesmo para folhas salvas antes do fundo branco no PNG.
class FolhaPaperFrame extends StatelessWidget {
  final Widget child;
  final double width;
  final double height;

  /// Cor do papel (fundo escolhido na folha; branco nas antigas).
  final Color paperColor;

  const FolhaPaperFrame({
    super.key,
    required this.child,
    required this.width,
    required this.height,
    this.paperColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = (width * 0.05).clamp(4.0, 10.0);
    final fold = (width * 0.16).clamp(10.0, 30.0);
    final showBadge = width >= 100;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: paperColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Stack(
          fit: StackFit.expand,
          children: [
            child,
            // Canto dobrado (orelha) no canto superior direito.
            Positioned(
              top: 0,
              right: 0,
              child: CustomPaint(
                size: Size(fold, fold),
                painter: _FoldedCornerPainter(),
              ),
            ),
            // Selo "Folha" no canto inferior esquerdo (só nos
            // tamanhos grandes; na miniatura de 36 px do caderno a
            // moldura + a dobra já diferenciam da foto).
            if (showBadge)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xDD1B1B1B),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.draw_outlined,
                        size: 12,
                        color: Colors.white,
                      ),
                      SizedBox(width: 3),
                      Text(
                        'Folha',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Triângulo do canto dobrado: a dobra em cinza claro e a linha da
/// dobra em cinza um pouco mais escuro.
class _FoldedCornerPainter extends CustomPainter {
  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    final fold = ui.Paint()..color = const ui.Color(0xFFE0E0E0);
    canvas.drawPath(
      ui.Path()
        ..moveTo(0, size.height)
        ..lineTo(size.width, 0)
        ..lineTo(size.width, size.height)
        ..close(),
      fold,
    );
    canvas.drawLine(
      ui.Offset(0, size.height),
      ui.Offset(size.width, 0),
      ui.Paint()
        ..color = const ui.Color(0xFFBDBDBD)
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Miniatura da folha (gera sob demanda se faltar, ver
/// [ensureFolhaThumbnail]), sempre dentro da moldura de papel
/// ([FolhaPaperFrame]). Enquanto carrega, ou se não houver miniatura
/// (folha vazia, arquivo ausente ou inválido), mostra um placeholder
/// com o ícone de desenho sobre o papel. O desenho é mostrado inteiro
/// ([BoxFit.contain]) sobre o fundo branco, como o conteúdo de uma
/// folha — diferente da foto, que preenche o quadro cortando as bordas.
class FolhaThumbnail extends ConsumerStatefulWidget {
  final Message message;
  final double width;
  final double height;
  final BoxFit fit;

  const FolhaThumbnail({
    super.key,
    required this.message,
    required this.width,
    required this.height,
    this.fit = BoxFit.contain,
  });

  @override
  ConsumerState<FolhaThumbnail> createState() => _FolhaThumbnailState();
}

class _FolhaThumbnailState extends ConsumerState<FolhaThumbnail> {
  late Future<(File?, int)> _future;

  Future<(File?, int)> _load() async {
    final storage = ref.read(mediaStorageProvider);
    final file = await ensureFolhaThumbnail(storage, widget.message);
    final color = await folhaBackgroundColor(storage, widget.message);
    return (file, color);
  }

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant FolhaThumbnail old) {
    super.didUpdateWidget(old);
    // Antes só o caminho do arquivo era comparado: editar e salvar a
    // folha reescreve o mesmo arquivo (mesmo caminho) e só muda o
    // tamanho — o future nunca era refeito e a capa ficava com a
    // miniatura antiga. O tamanho muda a cada salvar (o ZIP muda com o
    // desenho), então ele também invalida a miniatura.
    if (old.message.id != widget.message.id ||
        old.message.arquivoPath != widget.message.arquivoPath ||
        old.message.arquivoTamanhoBytes !=
            widget.message.arquivoTamanhoBytes) {
      _future = _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(File?, int)>(
      future: _future,
      builder: (context, snap) {
        final paperColor = Color(
          snap.data?.$2 ?? FolhaDocument.defaultBackgroundColor,
        );
        return FolhaPaperFrame(
          width: widget.width,
          height: widget.height,
          paperColor: paperColor,
          child: Builder(
            builder: (context) {
              if (snap.connectionState != ConnectionState.done) {
                return const Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                );
              }
              final file = snap.data?.$1;
              if (file == null) {
                return _FolhaThumbnailPlaceholder(
                  size: (widget.height * 0.6).clamp(16.0, 28.0),
                );
              }
              // A chave é a data de modificação do arquivo: quando a
              // miniatura é regravada, o Image novo carrega os bytes
              // novos em vez de reutilizar o widget (e o cache) antigo.
              return Image.file(
                file,
                key: ValueKey(_fileVersion(file)),
                width: widget.width,
                height: widget.height,
                fit: widget.fit,
                errorBuilder: (_, _, _) => _FolhaThumbnailPlaceholder(
                  size: (widget.height * 0.6).clamp(16.0, 28.0),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// Versão do arquivo para a chave do [Image]: a data de modificação
/// em milissegundos, ou 0 se não der para ler (arquivo apagado no
/// meio do caminho).
int _fileVersion(File file) {
  try {
    return file.lastModifiedSync().millisecondsSinceEpoch;
  } catch (_) {
    return 0;
  }
}

class _FolhaThumbnailPlaceholder extends StatelessWidget {
  final double size;
  const _FolhaThumbnailPlaceholder({required this.size});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Icon(
        Icons.draw_outlined,
        size: size,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}
