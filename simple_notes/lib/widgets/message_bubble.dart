import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../folha/folha_thumbnail.dart';
import '../screens/file_viewer_screen.dart';
import '../screens/folha_editor_screen.dart';
import '../media/media_cache.dart';
import '../media/video_thumbnail_service.dart';
import '../database/tables.dart' show MessageType;
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../utils/format.dart';
import '../utils/file_kind.dart' show maxSvgBytes;
import '../models/tag.dart';
import 'audio_message_player.dart';
import 'inline_text_editor.dart';
import 'tag_ribbon.dart';
import 'highlighted_text.dart';
import 'structured_text.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import '../l10n/translations.dart';
/// Balão de uma Anotação (RF01/RF02). Ramifica por tipo (Sprint 2).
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

  /// Sprint 7 (7.2a) — se a anotação está marcada no modo seleção.
  /// Pinta o balão e desenha um ícone de check no canto.
  final bool selected;
  final bool moveTarget;
  final bool calendarMarked;

  /// Sprint 21 (RF25) — ocultar o nome (legenda) de foto, vídeo,
  /// folha e áudio no balão (o áudio mostra a faixa de barrinhas no
  /// lugar do nome). A busca continua achando pelo nome e os
  /// detalhes continuam mostrando o nome; só a renderização muda
  /// (invariante 66).
  final bool hideMediaName;

  /// Mídia em miniatura (configuração global): ligado, foto e vídeo
  /// aparecem com a prévia no balão; desligado, viram um cartão de
  /// ícone (como áudio/documento). A folha não muda: a miniatura é o
  /// conteúdo do desenho.
  final bool mediaThumbnail;

  /// Edição inline: quando não é `null` e a anotação é de texto, o
  /// balão vira um campo editável no lugar (ver [InlineTextEditor])
  /// em vez de abrir outra tela. O controller é do `ChatScreen`; as
  /// opções Cancelar/Salvar ficam na barra de edição, no lugar do
  /// campo de nova anotação — não aqui dentro.
  final TextEditingController? editController;

  /// Salvamento da edição em andamento: trava o campo do balão.
  final bool editSaving;

  /// Edição de lista/tabela tratada pela tela da nota (rascunho da
  /// alteração parcial). `null` = editor interno do
  /// `StructuredTextView`, sem rascunho.
  final Future<void> Function(Message message)? onStructuredEdit;

  const MessageBubble({
    super.key,
    required this.message,
    this.tag,
    this.onTap,
    this.highlight,
    this.selectionMode = false,
    this.selected = false,
    this.moveTarget = false,
    this.calendarMarked = false,
    this.hideMediaName = false,
    this.mediaThumbnail = true,
    this.editController,
    this.editSaving = false,
    this.onStructuredEdit,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // A folha é mídia como foto e vídeo: mesmo preenchimento fino do
    // balão (4 px) — antes ela caía no preenchimento de texto (12/8),
    // e a margem da folha no balão ficava desproporcional à da foto.
    // Com "Mídia em miniatura" desligado, foto e vídeo viram cartão de
    // ícone e usam o preenchimento de cartão de arquivo (12/8), como
    // áudio e documento.
    final isMedia =
        message.tipo == MessageType.folha ||
        (mediaThumbnail &&
            (message.tipo == MessageType.imagem ||
                message.tipo == MessageType.video));
    // O pin de marcação fica sobreposto no canto, sem reservar
    // calha: balão marcado e sem marcação têm o mesmo
    // preenchimento e a mesma geometria.
    final bubblePadding = isMedia
        ? const EdgeInsets.all(4)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 8);

    final screenSize = MediaQuery.sizeOf(context);
    final maxFactor =
        screenSize.width > screenSize.height && screenSize.width >= 560
        ? 0.62
        : 0.70;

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
                onTap: onTap,
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * maxFactor,
                  ),
                  margin: const EdgeInsets.symmetric(vertical: 3),
                  padding: bubblePadding,
                  decoration: BoxDecoration(
                    color: selected
                        ? scheme.secondaryContainer
                        : scheme.primaryContainer,
                    // Editando, as quinas ficam menos arredondadas
                    // (raio 8) para o campo interno não parecer
                    // espremido nas curvas do balão; fora da edição
                    // o balão é exatamente como sempre (raio 14).
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(
                        editController != null ? 8 : 14,
                      ),
                      topRight: Radius.circular(
                        editController != null ? 8 : 14,
                      ),
                      bottomLeft: Radius.circular(
                        editController != null ? 8 : 14,
                      ),
                      bottomRight: const Radius.circular(2),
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
                            _content(context, ref, scheme),
                            if (message.dataEditadaManualmente)
                              Padding(
                                padding: EdgeInsets.only(
                                  top: 3,
                                  right: isMedia ? 6 : 0,
                                ),
                                child: Tooltip(
                                  message: tr('Data editada manualmente'),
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
                      // Pin sobreposto no canto superior esquerdo,
                      // inteiro dentro do balão a 1px das bordas,
                      // por cima do conteúdo e sem deslocá-lo.
                      if (calendarMarked)
                        Positioned(
                          top: -bubblePadding.top + 1,
                          left: -bubblePadding.left + 1,
                          child: Semantics(
                            label: tr('Marcada no calendário'),
                            child: Transform.rotate(
                              angle: -0.45,
                              child: Icon(
                                Icons.push_pin_outlined,
                                size: 16,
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

  Widget _content(BuildContext context, WidgetRef ref, ColorScheme scheme) {
    final textStyle = TextStyle(color: scheme.onPrimaryContainer);
    switch (message.tipo) {
      case MessageType.texto:
        // Edição inline: o balão vira o campo editável no lugar; as
        // opções Cancelar/Salvar ficam na barra de edição (no lugar
        // do campo de nova anotação), não aqui dentro.
        if (editController != null) {
          return InlineTextEditor(
            controller: editController!,
            textStyle: textStyle,
            enabled: !editSaving,
          );
        }
        return StructuredTextView(
          text: message.conteudoTexto ?? '',
          style: textStyle,
          highlight: highlight,
          onChanged: selectionMode
              ? null
              : (newText) => ref
                    .read(conversationRepositoryProvider)
                    .updateMessageContent(message.id, newText),
          onEditChecklist: selectionMode || onStructuredEdit == null
              ? null
              : () => onStructuredEdit!(message),
          onEditTable: selectionMode || onStructuredEdit == null
              ? null
              : () => onStructuredEdit!(message),
        );
      case MessageType.imagem:
        // "Mídia em miniatura" desligado: cartão de ícone (como
        // áudio/documento), respeitando o ocultar nome.
        if (!mediaThumbnail) {
          return _FileCard(
            message: message,
            icon: Icons.image_outlined,
            highlight: highlight,
            hideName: hideMediaName,
            fallbackLabel: tr('Foto'),
          );
        }
        return _ImageContent(
          message: message,
          highlight: highlight,
          hideName: hideMediaName,
        );
      case MessageType.video:
        if (!mediaThumbnail) {
          return _FileCard(
            message: message,
            icon: Icons.videocam_outlined,
            highlight: highlight,
            hideName: hideMediaName,
            fallbackLabel: tr('Vídeo'),
          );
        }
        return _VideoContent(
          message: message,
          highlight: highlight,
          hideName: hideMediaName,
        );
      case MessageType.audio:
        // Áudio tocável no próprio balão (play/pausa inline); com
        // ocultar nome ativo, faixa de barrinhas no lugar do nome.
        return AudioMessageContent(
          message: message,
          hideName: hideMediaName,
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
      case MessageType.folha:
        // Sprint 25: miniatura no balão (gerada ao salvar; regenerada
        // sob demanda se faltar — encaminhar/duplicar/restaurar não
        // levam a miniatura junto); o toque abre o editor de desenho.
        // O nome segue o mesmo padrão de foto e vídeo (Sprint 21):
        // some quando ocultar nomes de mídia está ativo.
        return _FolhaContent(
          message: message,
          highlight: highlight,
          hideName: hideMediaName,
        );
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
      case 'html':
      case 'htm':
        return Icons.language_outlined;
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
                  maxLines: scaledMaxLines(context, 2),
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
          Flexible(
            child: Text(
              tr('Arquivo indisponível'),
              style: TextStyle(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------
// Folha (Sprint 25)
// ---------------------------------------------------------------------

/// Balão da folha: a miniatura aparece como uma folha de papel
/// (moldura branca com canto dobrado e selo "Folha", ver
/// [FolhaPaperFrame]), em formato retrato, + nome — para não ser
/// confundida com uma foto. O nome segue o mesmo padrão de foto e vídeo
/// (Sprint 21): é só o nome, some quando ocultar nomes de mídia está
/// ativo, e a busca continua achando pelo nome (invariante 66). O toque
/// na miniatura abre o editor de desenho (a folha é editável, diferente
/// do visualizador somente leitura — invariante 47). Arquivo ausente
/// mostra "Arquivo indisponível"; sem miniatura (folha vazia ou
/// inválida), o placeholder do [FolhaThumbnail].
class _FolhaContent extends ConsumerStatefulWidget {
  final Message message;
  final SearchHighlight? highlight;
  final bool hideName;
  const _FolhaContent({
    required this.message,
    this.highlight,
    this.hideName = false,
  });

  @override
  ConsumerState<_FolhaContent> createState() => _FolhaContentState();
}

class _FolhaContentState extends ConsumerState<_FolhaContent> {
  late Future<File?> _future;

  /// Versão da miniatura: quando o editor volta com "salvou", ela é
  /// incrementada para recriar o [FolhaThumbnail] e carregar a capa
  /// nova. Sem isso, editar e salvar não atualizava a capa: o widget
  /// era o mesmo, o future era o mesmo e o cache de imagens é por
  /// caminho — o desenho novo persistia na folha, mas a capa mostrava
  /// o desenho antigo. (Compartilhar da galeria atualizava por acaso,
  /// porque aquele caminho recriava a lista de anotações.)
  int _thumbVersion = 0;

  @override
  void initState() {
    super.initState();
    _future = _resolve();
  }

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
  void didUpdateWidget(covariant _FolhaContent old) {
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
    const width = 200.0;
    const height = 240.0;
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
                width: width,
                height: height,
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              );
            }
            if (snap.data == null) return const _MissingFile();
            return GestureDetector(
              onTap: _openEditor,
              child: FolhaThumbnail(
                key: ValueKey(_thumbVersion),
                message: widget.message,
                width: width,
                height: height,
              ),
            );
          },
        ),
        // Legenda igual à de foto e vídeo: só o nome, e some quando
        // ocultar nomes de mídia está ativo. Sem ela, o balão fica só
        // com a folha e o preenchimento fino (4 px), com as margens
        // iguais às da foto.
        if (caption.isNotEmpty && !widget.hideName) ...[
          const SizedBox(height: 4),
          _MediaCaption(
            caption: caption,
            highlight: widget.highlight,
            width: width,
          ),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------------
// Imagem
// ---------------------------------------------------------------------

class _ImageContent extends ConsumerStatefulWidget {
  final Message message;
  final SearchHighlight? highlight;
  final bool hideName;
  const _ImageContent({
    required this.message,
    this.highlight,
    this.hideName = false,
  });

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
            // SVG gigante é texto analisado inteiro na memória:
            // acima do limite, ícone no lugar da prévia (abrir a
            // anotação mostra o aviso com o limite nomeado).
            final isSvg =
                p.extension(file.path).toLowerCase() == '.svg' &&
                (widget.message.arquivoTamanhoBytes ?? 0) <= maxSvgBytes;
            final svgTooLarge =
                p.extension(file.path).toLowerCase() == '.svg' && !isSvg;

            final dpr = MediaQuery.of(context).devicePixelRatio;
            return ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: GestureDetector(
                onTap: () => openFileViewer(context, widget.message),
                child: svgTooLarge
                    ? const SizedBox(
                        width: size,
                        height: size,
                        child: Icon(Icons.image_outlined, size: 56),
                      )
                    : isSvg
                    ? SvgPicture.file(
                        file,
                        width: size,
                        height: size,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const _MissingFile(),
                      )
                    : MediaFileImage(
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
        if (caption.isNotEmpty && !widget.hideName) ...[
          const SizedBox(height: 4),
          _MediaCaption(
            caption: caption,
            highlight: widget.highlight,
            width: size,
          ),
        ],
      ],
    );
  }
}

class _VideoContent extends ConsumerStatefulWidget {
  final Message message;
  final SearchHighlight? highlight;
  final bool hideName;
  const _VideoContent({
    required this.message,
    this.highlight,
    this.hideName = false,
  });

  @override
  ConsumerState<_VideoContent> createState() => _VideoContentState();
}

class _VideoContentState extends ConsumerState<_VideoContent> {
  late Future<_VideoData?> _future;

  // Miniatura acompanhada: recortar o vídeo substitui o arquivo no
  // mesmo caminho e apaga a miniatura; sem ouvir a invalidação, o
  // future já resolvido mantinha a miniatura antiga no balão.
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
  void didUpdateWidget(covariant _VideoContent old) {
    super.didUpdateWidget(old);
    if (old.message.arquivoPath != widget.message.arquivoPath ||
        old.message.arquivoTamanhoBytes !=
            widget.message.arquivoTamanhoBytes) {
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
    _thumbPath = thumb.path;
    _thumbVersion = mediaFileVersion(thumb.path);
    final generated = await VideoThumbnailService.ensure(
      video: video,
      thumb: thumb,
    );
    return _VideoData(video, generated);
  }

  @override
  Widget build(BuildContext context) {
    const size = 200.0;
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
                        MediaFileImage(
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
        if (caption.isNotEmpty && !widget.hideName) ...[
          const SizedBox(height: 4),
          _MediaCaption(
            caption: caption,
            highlight: widget.highlight,
            width: size,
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

/// Legenda (nome do arquivo) sob a prévia de foto, vídeo e folha.
///
/// A largura é travada na largura da mídia ([width]): sem isso, um
/// nome muito longo e sem espaços (ex.: um UUID com extensão)
/// alargava a coluna — e, com ela, o balão — para além da prévia de
/// 200 px. Como a coluna alinha no fim, a prévia encostava à direita
/// e sobrava uma margem enorme e desproporcional à esquerda dela,
/// enquanto o nome quebrava numa largura maior que a da foto. Com a
/// trava, o nome quebra (até 2 linhas, com reticências) dentro da
/// largura da mídia e as margens do balão ficam iguais dos dois
/// lados. O alinhamento no fim preserva a posição do nome curto,
/// que já ficava encostado à direita, sob a prévia.
class _MediaCaption extends StatelessWidget {
  final String caption;
  final SearchHighlight? highlight;
  final double width;

  const _MediaCaption({
    required this.caption,
    required this.highlight,
    required this.width,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: highlightedText(
          caption,
          TextStyle(color: scheme.onPrimaryContainer, fontSize: 12),
          highlight,
          maxLines: scaledMaxLines(context, 2),
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.end,
        ),
      ),
    );
  }
}

/// Cartão de arquivo: ícone + nome + tamanho, tocável para abrir o
/// visualizador. Usado por documento e, com "Mídia em miniatura"
/// desligado, também por foto e vídeo — nesses, [hideName] troca o
/// nome pelo rótulo genérico ([fallbackLabel]: "Foto" ou "Vídeo"),
/// como no Caderno. O áudio tem widget próprio
/// ([AudioMessageContent], tocável no balão); documento nunca
/// oculta o nome.
class _FileCard extends ConsumerStatefulWidget {
  final Message message;
  final IconData icon;
  final SearchHighlight? highlight;
  final bool hideName;
  final String? fallbackLabel;

  const _FileCard({
    required this.message,
    required this.icon,
    this.highlight,
    this.hideName = false,
    this.fallbackLabel,
  });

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
    final rawName =
        widget.hideName ? null : widget.message.arquivoNomeExibicao;
    final name = (rawName == null || rawName.isEmpty)
        ? tr(widget.fallbackLabel ?? tr('Arquivo'))
        : rawName;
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
                      maxLines: scaledMaxLines(context, 2),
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
