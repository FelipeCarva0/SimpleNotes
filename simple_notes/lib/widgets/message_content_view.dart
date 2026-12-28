import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import '../media/media_cache.dart';
import '../media/video_thumbnail_service.dart';

import '../database/tables.dart' show MessageType;
import '../folha/folha_thumbnail.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../providers/security_providers.dart';
import '../screens/file_viewer_screen.dart';
import '../screens/folha_editor_screen.dart';
import '../utils/file_kind.dart';
import '../utils/format.dart';
import 'file_viewers.dart';
import 'highlighted_text.dart';
import '../l10n/translations.dart';
import 'landscape_form_dialog.dart';
import 'structured_text.dart';

/// Sprint 22 (RF26) — conteúdo de uma Anotação, reutilizável.
///
/// Extraído dos viewers de `file_viewers.dart` para ser usado no diálogo
/// de detalhes da marcação do calendário (e em qualquer outro lugar que
/// precise exibir uma anotação fora da nota).
///
/// Por tipo:
/// - texto: conteúdo completo e rolável;
/// - imagem/SVG: com zoom (reusa `ImageViewer`/`SvgViewer`);
/// - vídeo: miniatura + play, que abre o `FileViewerScreen`;
/// - áudio: player compacto (reusa `MediaViewer`, que pausa em segundo
///   plano);
/// - documento: ícone, nome, tamanho e abrir;
/// - envelope: nome e contagem de itens;
/// - folha: miniatura + abrir no editor (Sprint 25 — a folha é
///   editável, diferente do visualizador somente leitura, invariante
///   47; o toque abre o editor de desenho, não o visualizador);
/// - tipo desconhecido: cai em "Abrir arquivo".
///
/// Não desbloqueia nada por conta própria: quem exibe este widget já
/// deve ter garantido o desbloqueio (invariante 58). Lista e tabela
/// são editáveis aqui (checkbox e toque abrem o editor), salvando na
/// anotação como na nota; o resto é somente leitura.
class MessageContentView extends ConsumerStatefulWidget {
  final Message message;

  /// Ação de "abrir" (vídeo, documento, tipo desconhecido). Quando
  /// omitida, abre o `FileViewerScreen` da anotação.
  final VoidCallback? onOpenFile;

  const MessageContentView({
    super.key,
    required this.message,
    this.onOpenFile,
  });

  @override
  ConsumerState<MessageContentView> createState() =>
      _MessageContentViewState();
}

class _MessageContentViewState extends ConsumerState<MessageContentView> {
  /// Texto depois de marcar/desmarcar item (ou editar lista/
  /// tabela) aqui mesmo: a anotação chega como foto fixa de quem
  /// abriu (diálogo do calendário), sem stream para trazer o
  /// texto novo — sem guardar a edição, o checkbox salvava no
  /// banco mas a lista continuava mostrando o estado antigo.
  String? _editedText;

  @override
  void didUpdateWidget(covariant MessageContentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.id != widget.message.id) _editedText = null;
  }

  Future<void> _onTextChanged(String newText) async {
    final previous = _editedText;
    setState(() => _editedText = newText);
    try {
      await ref
          .read(conversationRepositoryProvider)
          .updateMessageContent(widget.message.id, newText);
    } catch (_) {
      if (!mounted) return;
      // Não salvou: volta ao estado anterior em vez de mostrar
      // marcado o que não gravou.
      if (_editedText == newText) {
        setState(() => _editedText = previous);
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tr('Não foi possível salvar a anotação.'))),
        );
    }
  }

  void _openFile(BuildContext context) {
    if (widget.onOpenFile != null) {
      widget.onOpenFile!();
      return;
    }
    openFileViewer(context, widget.message);
  }

  /// "Abrir em outro app", igual ao do `FileViewerScreen`: resolve via
  /// `MediaStorage` e roda dentro do escudo (invariante 35).
  Future<void> _openExternal(BuildContext context) async {
    final path = widget.message.arquivoPath;
    if (path == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final shield = ref.read(appLockShieldProvider);

    final file = await ref.read(mediaStorageProvider).resolve(path);
    if (!await file.exists()) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('Arquivo indisponível.'))));
      return;
    }

    final result = await shield.run(() => OpenFilex.open(file.path));
    if (result.type != ResultType.done) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(tr('Nenhum app disponível para abrir este arquivo.')),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    void onOpenExternal() => _openExternal(context);
    void openFile() => _openFile(context);

    if (message.tipo == MessageType.texto) {
      final text = _editedText ?? message.conteudoTexto ?? '';
      if (text.isEmpty) {
        return Text(tr('Anotação sem texto.'));
      }
      // Altura limitada: o texto rola dentro da caixa, sem estourar o
      // diálogo que contém este widget.
      return ConstrainedBox(
        // Em tela baixa (horizontal) a caixa encolhe e o texto rola
        // dentro dela, sem empurrar o diálogo para fora da tela.
        constraints: BoxConstraints(
          maxHeight: (MediaQuery.sizeOf(context).height * 0.45)
              .clamp(120.0, 260.0),
        ),
        child: SingleChildScrollView(
          child: hasStructuredContent(text)
              ? StructuredTextView(
                  text: text,
                  style: Theme.of(context).textTheme.bodyLarge ??
                      const TextStyle(),
                  onChanged: _onTextChanged,
                )
              : highlightedText(
                  text,
                  Theme.of(context).textTheme.bodyLarge ??
                      const TextStyle(),
                  null,
                  linkify: true,
                  selectable: true,
                ),
        ),
      );
    }

    if (message.tipo == MessageType.imagem) {
      return SizedBox(
        height: (MediaQuery.sizeOf(context).height * 0.55).clamp(160.0, 280.0),
        width: double.infinity,
        child: _ResolvedFile(
          message: message,
          builder: (context, file) =>
              fileKindOf(message) == FileKind.svg
              ? SvgViewer(file: file, onOpenExternal: onOpenExternal)
              : ImageViewer(file: file, onOpenExternal: onOpenExternal),
        ),
      );
    }

    if (message.tipo == MessageType.video) {
      return _VideoContentView(message: message, onOpenFile: openFile);
    }

    if (message.tipo == MessageType.audio) {
      return SizedBox(
        height: (MediaQuery.sizeOf(context).height * 0.55).clamp(160.0, 230.0),
        width: double.infinity,
        child: _ResolvedFile(
          message: message,
          builder: (context, file) => MediaViewer(
            file: file,
            isAudio: true,
            onOpenExternal: onOpenExternal,
          ),
        ),
      );
    }

    if (message.tipo == MessageType.documento) {
      return _DocumentContentView(message: message, onOpenFile: openFile);
    }

    if (message.tipo == MessageType.envelope) {
      return _EnvelopeContentView(message: message);
    }

    if (message.tipo == MessageType.folha) {
      return _FolhaContentView(message: message);
    }

    // Tipo desconhecido: "Abrir arquivo".
    return _OpenFileFallback(message: message, onOpenFile: openFile);
  }
}

/// Resolve o arquivo físico da anotação via `MediaStorage` (invariante 29)
/// e entrega o [File] ao [builder]; arquivo ausente vira aviso.
class _ResolvedFile extends ConsumerStatefulWidget {
  final Message message;
  final Widget Function(BuildContext context, File file) builder;
  const _ResolvedFile({required this.message, required this.builder});

  @override
  ConsumerState<_ResolvedFile> createState() => _ResolvedFileState();
}

class _ResolvedFileState extends ConsumerState<_ResolvedFile> {
  late final Future<File?> _future;

  @override
  void initState() {
    super.initState();
    _future = _resolve();
  }

  Future<File?> _resolve() async {
    final path = widget.message.arquivoPath;
    if (path == null) return null;
    final file = await ref.read(mediaStorageProvider).resolve(path);
    return await file.exists() ? file : null;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final file = snap.data;
        if (file == null) {
          return Center(child: Text(tr('Arquivo indisponível.')));
        }
        return widget.builder(context, file);
      },
    );
  }
}

/// Vídeo: miniatura (mesmo caminho do balão da nota) + play, que abre
/// o `FileViewerScreen`. Sem miniatura, segue com placeholder.
class _VideoContentView extends ConsumerStatefulWidget {
  final Message message;
  final VoidCallback onOpenFile;
  const _VideoContentView({required this.message, required this.onOpenFile});

  @override
  ConsumerState<_VideoContentView> createState() => _VideoContentViewState();
}

class _VideoContentViewState extends ConsumerState<_VideoContentView> {
  late Future<_VideoThumbData?> _future;

  // Como no balão: recortar o vídeo apaga a miniatura e substitui o
  // arquivo no mesmo caminho; ouvir a invalidação regenera a
  // miniatura em vez de manter a antiga nos detalhes.
  String? _thumbPath;
  int _thumbVersion = 0;

  @override
  void initState() {
    super.initState();
    mediaFileVersionSignal.addListener(_onMediaVersionChanged);
    _future = _load();
  }

  @override
  void dispose() {
    mediaFileVersionSignal.removeListener(_onMediaVersionChanged);
    super.dispose();
  }

  void _onMediaVersionChanged() {
    final path = _thumbPath;
    if (path == null || mediaFileVersion(path) == _thumbVersion) return;
    _thumbVersion = mediaFileVersion(path);
    if (mounted) setState(() => _future = _load());
  }

  @override
  void didUpdateWidget(covariant _VideoContentView old) {
    super.didUpdateWidget(old);
    if (old.message.arquivoPath != widget.message.arquivoPath ||
        old.message.arquivoTamanhoBytes !=
            widget.message.arquivoTamanhoBytes) {
      _future = _load();
    }
  }

  Future<_VideoThumbData?> _load() async {
    final path = widget.message.arquivoPath;
    if (path == null) return null;
    final storage = ref.read(mediaStorageProvider);

    final video = await storage.resolve(path);
    if (!await video.exists()) return null;

    final thumb = await storage.thumbnailFileFor(path);
    _thumbPath = thumb.path;
    _thumbVersion = mediaFileVersion(thumb.path);
    final generated = await VideoThumbnailService.ensure(
      video: video,
      thumb: thumb,
    );
    return _VideoThumbData(generated);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: (MediaQuery.sizeOf(context).height * 0.55).clamp(140.0, 220.0),
      width: double.infinity,
      child: FutureBuilder<_VideoThumbData?>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snap.data;
          if (data == null) {
            return Center(child: Text(tr('Arquivo indisponível.')));
          }
          return ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: GestureDetector(
              onTap: widget.onOpenFile,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (data.thumb != null)
                    MediaFileImage(
                      data.thumb!,
                      fit: BoxFit.cover,
                      cacheWidth: 440,
                      errorBuilder: (_, _, _) =>
                          const ColoredBox(color: Colors.black26),
                    )
                  else
                    const ColoredBox(color: Colors.black26),
                  Center(
                    child: IconButton(
                      icon: const Icon(Icons.play_circle_fill, size: 56),
                      color: Colors.white70,
                      tooltip: tr('Reproduzir'),
                      onPressed: widget.onOpenFile,
                    ),
                  ),
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: widget.message.arquivoTamanhoBytes == null
                        ? const SizedBox.shrink()
                        : Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              formatBytes(widget.message.arquivoTamanhoBytes),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _VideoThumbData {
  final File? thumb;
  const _VideoThumbData(this.thumb);
}

/// Documento: ícone, nome, tamanho e abrir.
class _DocumentContentView extends StatelessWidget {
  final Message message;
  final VoidCallback onOpenFile;
  const _DocumentContentView({required this.message, required this.onOpenFile});

  static IconData _icon(Message m) {
    switch (fileKindOf(m)) {
      case FileKind.pdf:
        return Icons.picture_as_pdf_outlined;
      case FileKind.presentation:
        return Icons.slideshow_outlined;
      case FileKind.zip:
        return Icons.folder_zip_outlined;
      case FileKind.html:
        return Icons.language_outlined;
      case FileKind.markdown:
      case FileKind.text:
      case FileKind.code:
      case FileKind.csv:
        return Icons.description_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name =
        message.arquivoNomeExibicao ?? message.arquivoNomeOriginal ?? tr('Arquivo');
    final size = message.arquivoTamanhoBytes;
    final nameColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          maxLines: scaledMaxLines(context, 2),
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        if (size != null)
          Text(
            formatBytes(size),
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
      ],
    );
    final openButton = FilledButton.tonal(
      onPressed: onOpenFile,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.open_in_new),
          const SizedBox(width: 8),
          WrappingButtonLabel(tr('Abrir arquivo'), reserve: 160),
        ],
      ),
    );
    // Em fonte grande o botão desce para baixo do nome: ao lado,
    // ele espremia o nome do documento até sumir.
    if (MediaQuery.textScalerOf(context).scale(1) > 1.35) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(_icon(message), size: 40, color: scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(child: nameColumn),
            ],
          ),
          const SizedBox(height: 8),
          openButton,
        ],
      );
    }
    return Row(
      children: [
        Icon(_icon(message), size: 40, color: scheme.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(child: nameColumn),
        const SizedBox(width: 8),
        openButton,
      ],
    );
  }
}

/// Envelope: nome e contagem de itens.
class _EnvelopeContentView extends ConsumerWidget {
  final Message message;
  const _EnvelopeContentView({required this.message});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final count = ref.watch(envelopeItemCountProvider(message.id));
    return Row(
      children: [
        Icon(Icons.folder_outlined, size: 20, color: scheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message.conteudoTexto ?? 'Envelope',
            maxLines: scaledMaxLines(context, 1),
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            count.when(
              data: (value) => '$value ${value == 1 ? 'item' : 'itens'}',
              loading: () => '…',
              error: (_, _) => '',
            ),
            textAlign: TextAlign.end,
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

/// Folha (Sprint 25): miniatura + nome/tamanho + abrir no editor de
/// desenho. O conteúdo aqui é somente leitura (não altera anotação,
/// arquivo, data nem `atualizadoEm`); a edição acontece na tela do
/// editor, aberta pelo toque na miniatura ou pelo botão. Quando o
/// editor volta com "salvou", a miniatura é recriada (mesmo motivo do
/// balão: sem isso o pop-up continuava com a capa antiga).
class _FolhaContentView extends ConsumerStatefulWidget {
  final Message message;
  const _FolhaContentView({required this.message});

  @override
  ConsumerState<_FolhaContentView> createState() => _FolhaContentViewState();
}

class _FolhaContentViewState extends ConsumerState<_FolhaContentView> {
  int _thumbVersion = 0;

  Future<void> _openEditor() async {
    final saved = await openFolhaEditor(context, message: widget.message);
    if (saved != true || !mounted) return;
    await evictFolhaThumbnail(
      ref.read(mediaStorageProvider),
      widget.message,
    );
    setState(() => _thumbVersion++);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final message = widget.message;
    final name =
        message.arquivoNomeExibicao ?? message.arquivoNomeOriginal ?? tr('Folha');
    final size = message.arquivoTamanhoBytes;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A largura precisa ser finita E conhecida sem medir o pai:
        // o pop-up é um AlertDialog, que mede o conteúdo pela largura
        // intrínseca. `double.infinity` estourava 'width.isFinite', e
        // o LayoutBuilder (tentativa anterior) também não funciona
        // aqui: ele não devolve dimensões intrínsecas
        // ("LayoutBuilder does not support returning intrinsic
        // dimensions") e o diálogo inteiro falhava sem mostrar a
        // folha. A largura é calculada da tela (diálogo = tela - 64
        // de margens, com folga) e fixada num SizedBox — medição
        // intrínseca devolve esse valor direto, sem depender do pai.
        Builder(
          builder: (context) {
            final width = (MediaQuery.sizeOf(context).width - 96)
                .clamp(200.0, 320.0)
                .toDouble();
            return SizedBox(
              height: 220,
              width: width,
              child: GestureDetector(
                onTap: _openEditor,
                child: FolhaThumbnail(
                  key: ValueKey(_thumbVersion),
                  message: message,
                  width: width,
                  height: 220,
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Icon(
              Icons.draw_outlined,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                size == null ? name : '$name  ·  ${formatBytes(size)}',
                maxLines: scaledMaxLines(context, 1),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        FilledButton.tonal(
          onPressed: _openEditor,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.draw_outlined),
              const SizedBox(width: 8),
              WrappingButtonLabel(tr('Abrir no editor'), reserve: 160),
            ],
          ),
        ),
      ],
    );
  }
}

/// Tipo desconhecido: só "Abrir arquivo".
class _OpenFileFallback extends StatelessWidget {
  final Message message;
  final VoidCallback onOpenFile;
  const _OpenFileFallback({required this.message, required this.onOpenFile});

  @override
  Widget build(BuildContext context) {
    final name =
        message.arquivoNomeExibicao ?? message.arquivoNomeOriginal ?? tr('Arquivo');
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.insert_drive_file_outlined, size: 40),
        const SizedBox(height: 8),
        Text(
          name,
          maxLines: scaledMaxLines(context, 2),
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        FilledButton.tonal(
          onPressed: onOpenFile,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.open_in_new),
              const SizedBox(width: 8),
              WrappingButtonLabel(tr('Abrir arquivo'), reserve: 160),
            ],
          ),
        ),
      ],
    );
  }
}
