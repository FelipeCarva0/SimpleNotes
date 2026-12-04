import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../screens/file_viewer_screen.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import '../database/tables.dart' show MessageType;
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../utils/format.dart';
import '../models/tag.dart';
import 'tag_ribbon.dart';
import 'highlighted_text.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;

/// Balão de uma Mensagem (RF01/RF02). Ramifica por tipo (Sprint 2).
///
/// Sprint 4 (RF05): recebe [highlight] para destacar ocorrências da busca
/// por palavra. Sprint 3 (RF04): o gesto de arrastar envolve este widget
/// por fora — o long-press não é tratado aqui.
class MessageBubble extends ConsumerWidget {
  final Message message;
  final Tag? tag;
  final VoidCallback? onTap;

  /// Destaque da busca por palavra (4.4). `null` = sem busca ativa.
  final SearchHighlight? highlight;

  /// Sprint 7 (7.2a) — modo seleção. Quando `true`, todos os toques
  /// internos (abrir arquivo, editar texto via `onTap`) são **ignorados**;
  /// o toque é tratado pela camada de seleção do `ChatScreen` (via
  /// `onTap` externo, que será sobrescrito lá). Ver bloco 7.2.
  final bool selectionMode;

  /// Sprint 7 (7.2a) — se a mensagem está marcada no modo seleção.
  /// Pinta o balão e desenha um ícone de check no canto.
  final bool selected;
  final bool moveTarget;
  final GlobalKey? hitTargetKey;
  final bool calendarMarked;

  const MessageBubble({
    super.key,
    required this.message,
    this.tag,
    this.onTap,
    this.highlight,
    this.selectionMode = false,
    this.selected = false,
    this.moveTarget = false,
    this.hitTargetKey,
    this.calendarMarked = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final isMedia =
        message.tipo == MessageType.imagem || message.tipo == MessageType.video;
    final bubblePadding = isMedia
        ? const EdgeInsets.all(4)
        : calendarMarked
        ? const EdgeInsets.fromLTRB(24, 8, 12, 8)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 8);

    final maxFactor = 0.70;

    return LayoutBuilder(
      builder: (context, constraints) {
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: Center(
                child: TagRibbon(date: message.data, tag: tag),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: GestureDetector(
                // Sprint 7 (7.2a): em modo seleção, o toque do balão é
                // tratado pela camada externa (ChatScreen); aqui, só
                // repassamos o que veio de fora.
                onTap: selectionMode ? onTap : onTap,
                child: Container(
                  key: hitTargetKey,
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * maxFactor,
                  ),
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  padding: bubblePadding,
                  decoration: BoxDecoration(
                    color: selected
                        ? scheme.secondaryContainer
                        : scheme.primaryContainer,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(14),
                      topRight: Radius.circular(14),
                      bottomLeft: Radius.circular(14),
                      bottomRight: Radius.circular(2),
                    ),
                    border: moveTarget
                        ? Border.all(color: scheme.primary, width: 3)
                        : null,
                  ),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Sprint 7 (7.2a): em modo seleção, ignora os toques
                      // internos (abrir arquivo, editar texto).
                      IgnorePointer(
                        ignoring: selectionMode,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _content(context, scheme),
                            if (message.dataEditadaManualmente)
                              Padding(
                                padding: EdgeInsets.only(
                                  top: 3,
                                  right: isMedia ? 6 : 0,
                                ),
                                child: Tooltip(
                                  message: 'Data editada manualmente',
                                  child: Icon(
                                    Icons.edit_calendar_outlined,
                                    size: 13,
                                    color: scheme.onPrimaryContainer.withValues(
                                      alpha: 0.7,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (calendarMarked)
                        Positioned(
                          top: -(bubblePadding.top + 10),
                          left: -(bubblePadding.left + 2),
                          child: Semantics(
                            label: 'Marcada no calendário',
                            child: Transform.rotate(
                              angle: -0.45,
                              child: Icon(
                                Icons.push_pin_outlined,
                                size: 14,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ),
                      // Sprint 7 (7.2a): ícone de "selecionado" no canto.
                      if (selected)
                        Positioned(
                          top: 0,
                          right: 0,
                          child: Container(
                            decoration: BoxDecoration(
                              color: scheme.primary,
                              shape: BoxShape.circle,
                            ),
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              Icons.check,
                              size: 14,
                              color: scheme.onPrimary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _content(BuildContext context, ColorScheme scheme) {
    final textStyle = TextStyle(color: scheme.onPrimaryContainer);
    switch (message.tipo) {
      case MessageType.texto:
        return highlightedText(
          message.conteudoTexto ?? '',
          textStyle,
          highlight,
        );
      case MessageType.imagem:
        return _ImageContent(message: message, highlight: highlight);
      case MessageType.video:
        return _VideoContent(message: message, highlight: highlight);
      case MessageType.audio:
        return _FileCard(
          message: message,
          icon: Icons.audiotrack_outlined,
          highlight: highlight,
        );
      case MessageType.documento:
        return _FileCard(
          message: message,
          icon: _documentIcon(message.arquivoNomeOriginal),
          highlight: highlight,
        );
      case MessageType.envelope:
        return _EnvelopeContent(message: message, highlight: highlight);
    }
  }

  static IconData _documentIcon(String? name) {
    final ext = (name ?? '').split('.').last.toLowerCase();
    switch (ext) {
      case 'pdf':
        return Icons.picture_as_pdf_outlined;
      case 'doc':
      case 'docx':
      case 'txt':
        return Icons.description_outlined;
      case 'xls':
      case 'xlsx':
      case 'csv':
        return Icons.table_chart_outlined;
      case 'zip':
      case 'rar':
        return Icons.folder_zip_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }
}

class _EnvelopeContent extends ConsumerWidget {
  final Message message;
  final SearchHighlight? highlight;

  const _EnvelopeContent({required this.message, this.highlight});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = Theme.of(context).colorScheme.onPrimaryContainer;
    final count = ref.watch(envelopeItemCountProvider(message.id));
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 180),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.folder_outlined, color: color, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                highlightedText(
                  message.conteudoTexto ?? 'Envelope',
                  TextStyle(color: color, fontWeight: FontWeight.w600),
                  highlight,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  count.when(
                    data: (value) => '$value itens',
                    loading: () => 'Carregando itens...',
                    error: (_, _) => 'Falha ao carregar os itens',
                  ),
                  style: TextStyle(color: color.withValues(alpha: 0.75)),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right, color: color),
        ],
      ),
    );
  }
}

class _MissingFile extends StatelessWidget {
  const _MissingFile();

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onPrimaryContainer;
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.broken_image_outlined, color: color),
          const SizedBox(width: 8),
          Text('Arquivo indisponível', style: TextStyle(color: color)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Imagem
// ---------------------------------------------------------------------

class _ImageContent extends ConsumerStatefulWidget {
  final Message message;
  final SearchHighlight? highlight;
  const _ImageContent({required this.message, this.highlight});

  @override
  ConsumerState<_ImageContent> createState() => _ImageContentState();
}

class _ImageContentState extends ConsumerState<_ImageContent> {
  late Future<File?> _future;

  @override
  void initState() {
    super.initState();
    _future = _resolve();
  }

  @override
  void didUpdateWidget(covariant _ImageContent old) {
    super.didUpdateWidget(old);
    if (old.message.arquivoPath != widget.message.arquivoPath) {
      _future = _resolve();
    }
  }

  Future<File?> _resolve() async {
    final path = widget.message.arquivoPath;
    if (path == null) return null;
    final storage = ref.read(mediaStorageProvider);
    final file = await storage.resolve(path);
    return await file.exists() ? file : null;
  }

  @override
  Widget build(BuildContext context) {
    const size = 200.0;
    final scheme = Theme.of(context).colorScheme;
    final caption = widget.message.arquivoNomeExibicao ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        FutureBuilder<File?>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SizedBox(
                width: size,
                height: size,
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              );
            }
            final file = snap.data;
            if (file == null) return const _MissingFile();
            final isSvg = p.extension(file.path).toLowerCase() == '.svg';

            final dpr = MediaQuery.of(context).devicePixelRatio;
            return ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: GestureDetector(
                onTap: () => openFileViewer(context, widget.message),
                child: isSvg
                    ? SvgPicture.file(
                        file,
                        width: size,
                        height: size,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const _MissingFile(),
                      )
                    : Image.file(
                        file,
                        width: size,
                        height: size,
                        fit: BoxFit.cover,
                        cacheWidth: (size * dpr).round(),
                        errorBuilder: (_, _, _) => const _MissingFile(),
                      ),
              ),
            );
          },
        ),
        if (caption.isNotEmpty) ...[
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: highlightedText(
              caption,
              TextStyle(color: scheme.onPrimaryContainer, fontSize: 12),
              widget.highlight,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ],
    );
  }
}

class _VideoContent extends ConsumerStatefulWidget {
  final Message message;
  final SearchHighlight? highlight;
  const _VideoContent({required this.message, this.highlight});

  @override
  ConsumerState<_VideoContent> createState() => _VideoContentState();
}

class _VideoContentState extends ConsumerState<_VideoContent> {
  late Future<_VideoData?> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant _VideoContent old) {
    super.didUpdateWidget(old);
    if (old.message.arquivoPath != widget.message.arquivoPath) {
      _future = _load();
    }
  }

  Future<_VideoData?> _load() async {
    final path = widget.message.arquivoPath;
    if (path == null) return null;
    final storage = ref.read(mediaStorageProvider);

    final video = await storage.resolve(path);
    if (!await video.exists()) return null;

    final thumb = await storage.thumbnailFileFor(path);
    if (!await thumb.exists()) {
      try {
        await VideoThumbnail.thumbnailFile(
          video: video.path,
          thumbnailPath: thumb.path,
          imageFormat: ImageFormat.JPEG,
          maxWidth: 440,
          quality: 70,
        );
      } catch (_) {
        // Sem thumbnail: segue com placeholder.
      }
    }
    return _VideoData(video, await thumb.exists() ? thumb : null);
  }

  @override
  Widget build(BuildContext context) {
    const size = 200.0;
    final scheme = Theme.of(context).colorScheme;
    final caption = widget.message.arquivoNomeExibicao ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        FutureBuilder<_VideoData?>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SizedBox(
                width: size,
                height: size,
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              );
            }
            final data = snap.data;
            if (data == null) return const _MissingFile();

            return ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: GestureDetector(
                onTap: () => openFileViewer(context, widget.message),
                child: SizedBox(
                  width: size,
                  height: size,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (data.thumb != null)
                        Image.file(
                          data.thumb!,
                          fit: BoxFit.cover,
                          cacheWidth: 440,
                          errorBuilder: (_, _, _) =>
                              const ColoredBox(color: Colors.black26),
                        )
                      else
                        const ColoredBox(color: Colors.black26),
                      const Center(
                        child: Icon(
                          Icons.play_circle_fill,
                          size: 56,
                          color: Colors.white70,
                        ),
                      ),
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: _Chip(
                          text: formatBytes(widget.message.arquivoTamanhoBytes),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        if (caption.isNotEmpty) ...[
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: highlightedText(
              caption,
              TextStyle(color: scheme.onPrimaryContainer, fontSize: 12),
              widget.highlight,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ],
    );
  }
}

class _VideoData {
  final File video;
  final File? thumb;
  const _VideoData(this.video, this.thumb);
}

class _Chip extends StatelessWidget {
  final String text;
  const _Chip({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 11),
      ),
    );
  }
}

class _FileCard extends ConsumerStatefulWidget {
  final Message message;
  final IconData icon;
  final SearchHighlight? highlight;
  const _FileCard({required this.message, required this.icon, this.highlight});

  @override
  ConsumerState<_FileCard> createState() => _FileCardState();
}

class _FileCardState extends ConsumerState<_FileCard> {
  late Future<File?> _future;

  @override
  void initState() {
    super.initState();
    _future = _resolve();
  }

  @override
  void didUpdateWidget(covariant _FileCard old) {
    super.didUpdateWidget(old);
    if (old.message.arquivoPath != widget.message.arquivoPath) {
      _future = _resolve();
    }
  }

  Future<File?> _resolve() async {
    final path = widget.message.arquivoPath;
    if (path == null) return null;
    final file = await ref.read(mediaStorageProvider).resolve(path);
    return await file.exists() ? file : null;
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onPrimaryContainer;
    final name = widget.message.arquivoNomeExibicao ?? 'Arquivo';
    final size = formatBytes(widget.message.arquivoTamanhoBytes);

    return FutureBuilder<File?>(
      future: _future,
      builder: (context, snap) {
        final file = snap.data;
        final missing =
            snap.connectionState == ConnectionState.done && file == null;
        if (missing) return const _MissingFile();

        return InkWell(
          onTap: file == null
              ? null
              : () => openFileViewer(context, widget.message),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 36, color: color),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    highlightedText(
                      name,
                      TextStyle(color: color, fontWeight: FontWeight.w500),
                      widget.highlight,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (size.isNotEmpty)
                      Text(
                        size,
                        style: TextStyle(
                          color: color.withValues(alpha: 0.7),
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
