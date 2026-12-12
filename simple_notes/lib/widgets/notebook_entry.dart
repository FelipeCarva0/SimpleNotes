import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import 'package:video_thumbnail/video_thumbnail.dart';
import '../database/tables.dart' show MessageType;
import '../folha/folha_thumbnail.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../utils/format.dart';
import 'highlighted_text.dart';
import 'inline_text_editor.dart';

/// Linha do modo Caderno (Sprint 21 — RF25): texto corrido ocupando a
/// tela toda, alinhado à esquerda, sem balão, sem data e sem tag.
///
/// Documento e envelope aparecem como linhas compactas alinhadas à
/// esquerda. Foto, vídeo e folha seguem a configuração "Mídia em
/// miniatura": ligado, aparecem em prévia grande no fluxo do texto
/// (visíveis sem abrir); desligado, foto e vídeo viram linha com
/// ícone e a folha fica na miniatura pequena. Seleção, mover,
/// reordenar, detalhes, busca/destaque e calendário (pin) continuam
/// funcionando por fora deste widget — aqui só muda a renderização
/// (invariante 66: o modo não altera os dados).
class NotebookEntry extends ConsumerWidget {
  final Message message;
  final SearchHighlight? highlight;

  /// Em modo seleção, os toques internos são ignorados (a camada externa
  /// trata o toque); aqui só repassamos o que veio de fora, como no
  /// `MessageBubble`.
  final bool selectionMode;
  final bool selected;
  final bool calendarMarked;

  /// Ocultar a identificação de foto, vídeo e folha (RF25). No
  /// Caderno, ocultar esconde tudo: sem nome, sem rótulo genérico e
  /// sem tamanho — fica só a prévia, o ícone ou a moldura da folha.
  /// A busca continua achando pelo nome e os detalhes continuam
  /// mostrando o nome.
  final bool hideMediaName;

  /// Mídia em miniatura (configuração global): ligado, foto e vídeo
  /// aparecem em prévia GRANDE no fluxo do texto (até 280 de largura
  /// e 320 de altura, proporção preservada) e a folha em tamanho de
  /// balão (200×240); desligado, foto e vídeo viram linha com ícone
  /// e a folha fica na miniatura pequena (36×36).
  final bool mediaThumbnail;

  /// Toque no conteúdo fora da seleção: editar texto, abrir envelope ou
  /// abrir o anexo. `null` em seleção (o toque é tratado por fora).
  final VoidCallback? onTap;

  /// Edição inline: quando não é `null` e a mensagem é de texto, a
  /// linha vira um campo editável no lugar (ver [InlineTextEditor])
  /// em vez de abrir outra tela. O controller é do `ChatScreen`; as
  /// opções Cancelar/Salvar ficam na barra de edição, no lugar do
  /// campo de nova mensagem — não aqui dentro.
  final TextEditingController? editController;

  /// Salvamento da edição em andamento: trava o campo da linha.
  final bool editSaving;

  const NotebookEntry({
    super.key,
    required this.message,
    this.highlight,
    this.selectionMode = false,
    this.selected = false,
    this.calendarMarked = false,
    this.hideMediaName = false,
    this.mediaThumbnail = true,
    this.onTap,
    this.editController,
    this.editSaving = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final textStyle = TextStyle(color: scheme.onSurface);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? scheme.secondaryContainer : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: IgnorePointer(
          ignoring: selectionMode,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (calendarMarked)
                Padding(
                  padding: const EdgeInsets.only(right: 4, top: 2),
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
              Expanded(child: _content(context, textStyle)),
              if (selected)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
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
    );
  }

  Widget _content(BuildContext context, TextStyle textStyle) {
    switch (message.tipo) {
      case MessageType.texto:
        // Edição inline: a linha vira o campo editável no lugar; as
        // opções Cancelar/Salvar ficam na barra de edição (no lugar
        // do campo de nova mensagem), não aqui dentro.
        if (editController != null) {
          return InlineTextEditor(
            controller: editController!,
            textStyle: textStyle,
            enabled: !editSaving,
          );
        }
        return highlightedText(
          message.conteudoTexto ?? '',
          textStyle,
          highlight,
        );
      case MessageType.imagem:
        return _MediaLine(
          message: message,
          icon: Icons.image_outlined,
          fallbackLabel: 'Foto',
          hideName: hideMediaName,
          showThumbnail: mediaThumbnail,
          highlight: highlight,
        );
      case MessageType.video:
        return _MediaLine(
          message: message,
          icon: Icons.videocam_outlined,
          fallbackLabel: 'Vídeo',
          hideName: hideMediaName,
          showThumbnail: mediaThumbnail,
          highlight: highlight,
        );
      case MessageType.audio:
        return _FileLine(
          message: message,
          icon: Icons.audiotrack_outlined,
          highlight: highlight,
        );
      case MessageType.documento:
        return _FileLine(
          message: message,
          icon: Icons.insert_drive_file_outlined,
          highlight: highlight,
        );
      case MessageType.envelope:
        return _EnvelopeLine(message: message, highlight: highlight);
      case MessageType.folha:
        // Sprint 25: miniatura regenerada sob demanda se faltar
        // (encaminhar/duplicar/restaurar não levam a miniatura
        // junto). "Mídia em miniatura" ligado: folha grande, como no
        // balão; desligado: miniatura pequena de sempre (folha nunca
        // vira só ícone). Com ocultar nomes ativo, some a
        // identificação inteira (nome e tamanho): fica só a moldura.
        return _FolhaLine(
          message: message,
          highlight: highlight,
          hideName: hideMediaName,
          showThumbnail: mediaThumbnail,
        );
    }
  }
}

/// Folha no Caderno (Sprint 25), em formato de folha de papel
/// (moldura branca com canto dobrado, ver [FolhaPaperFrame]) — a
/// moldura a diferencia da foto. Com "Mídia em miniatura" ligado, a
/// folha aparece GRANDE no fluxo do texto (200×240, o mesmo tamanho
/// do balão do Padrão, com o selo "Folha" da moldura) e legenda
/// embaixo; desligado, continua a miniatura pequena de 36×36 com o
/// nome ao lado (folha nunca vira só ícone). Com ocultar nomes
/// ativo, some a identificação inteira (nome e tamanho) nos dois
/// estados: fica só a moldura — o selo "Folha" da folha grande
/// continua, porque marca o tipo, não o arquivo. Sem miniatura
/// (folha vazia ou arquivo ausente), o placeholder do
/// [FolhaThumbnail] ocupa o lugar da imagem.
class _FolhaLine extends StatelessWidget {
  final Message message;
  final SearchHighlight? highlight;
  final bool hideName;
  final bool showThumbnail;

  const _FolhaLine({
    required this.message,
    this.highlight,
    this.hideName = false,
    this.showThumbnail = true,
  });

  /// Tamanho grande (ligado): o mesmo do balão do Padrão.
  static const double _largeWidth = 200;
  static const double _largeHeight = 240;

  @override
  Widget build(BuildContext context) {
    // Ocultar nomes no Caderno esconde a identificação inteira
    // (nome e tamanho): fica só a moldura, grande ou pequena.
    if (hideName) {
      return showThumbnail
          ? FolhaThumbnail(
              message: message,
              width: _largeWidth,
              height: _largeHeight,
            )
          : FolhaThumbnail(message: message, width: 36, height: 36);
    }
    final name = message.arquivoNomeExibicao;
    final label = (name == null || name.isEmpty) ? 'Folha' : name;
    final size = formatBytes(message.arquivoTamanhoBytes);
    final caption = size.isEmpty ? label : '$label  ·  $size';
    if (!showThumbnail) {
      return Row(
        children: [
          FolhaThumbnail(message: message, width: 36, height: 36),
          const SizedBox(width: 8),
          Expanded(
            child: highlightedText(
              caption,
              TextStyle(color: Theme.of(context).colorScheme.onSurface),
              highlight,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FolhaThumbnail(
          message: message,
          width: _largeWidth,
          height: _largeHeight,
        ),
        const SizedBox(height: 4),
        _previewCaption(context, caption, highlight, _largeWidth),
      ],
    );
  }
}

/// Foto/vídeo no Caderno: com "Mídia em miniatura" ligado, prévia
/// GRANDE no fluxo do texto (ver [_LargeMediaPreview]), visível sem
/// abrir; desligado, linha compacta com ícone + nome + tamanho,
/// como sempre foi. Com ocultar nomes ativo, some a identificação
/// inteira (nome e tamanho) nos dois estados: a prévia grande fica
/// só a imagem e a linha fica só o ícone.
class _MediaLine extends StatelessWidget {
  final Message message;
  final IconData icon;
  final String fallbackLabel;
  final bool hideName;
  final bool showThumbnail;
  final SearchHighlight? highlight;

  const _MediaLine({
    required this.message,
    required this.icon,
    required this.fallbackLabel,
    required this.hideName,
    this.showThumbnail = true,
    this.highlight,
  });

  @override
  Widget build(BuildContext context) {
    // Ocultar nomes no Caderno esconde a identificação inteira
    // (nome e tamanho): legenda nula, sem rótulo genérico.
    String? caption;
    if (!hideName) {
      final name = message.arquivoNomeExibicao;
      final label = (name == null || name.isEmpty) ? fallbackLabel : name;
      final size = formatBytes(message.arquivoTamanhoBytes);
      caption = size.isEmpty ? label : '$label  ·  $size';
    }
    if (!showThumbnail) {
      return _iconLine(
        context,
        icon: icon,
        caption: caption,
        highlight: highlight,
      );
    }
    return _LargeMediaPreview(
      message: message,
      icon: icon,
      caption: caption,
      highlight: highlight,
    );
  }
}

/// Legenda pequena sob a prévia grande (foto/vídeo/folha no Caderno
/// com "Mídia em miniatura" ligado): nome · tamanho, na largura da
/// prévia, com o destaque de busca.
Widget _previewCaption(
  BuildContext context,
  String text,
  SearchHighlight? highlight,
  double width,
) {
  return SizedBox(
    width: width,
    child: highlightedText(
      text,
      TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 12,
      ),
      highlight,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

/// Linha com ícone + identificação (nome · tamanho): o visual do
/// Caderno com "Mídia em miniatura" desligado e o fallback quando a
/// prévia grande não pode ser gerada (arquivo ou miniatura ausente).
/// Com ocultar nomes ativo, [caption] vem nula e a linha fica só o
/// ícone — sem nome, sem rótulo genérico, sem tamanho.
Widget _iconLine(
  BuildContext context, {
  required IconData icon,
  required String? caption,
  SearchHighlight? highlight,
}) {
  final scheme = Theme.of(context).colorScheme;
  if (caption == null) {
    return Row(
      children: [Icon(icon, size: 20, color: scheme.onSurfaceVariant)],
    );
  }
  return Row(
    children: [
      Icon(icon, size: 20, color: scheme.onSurfaceVariant),
      const SizedBox(width: 8),
      Expanded(
        child: highlightedText(
          caption,
          TextStyle(color: scheme.onSurface),
          highlight,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}

/// Prévia GRANDE de foto/vídeo no Caderno ("Mídia em miniatura"
/// ligado): a mídia aparece no fluxo do texto, alinhada à esquerda,
/// grande o bastante para ser vista sem abrir — largura máxima de
/// 280 (maior que os 200 do balão do Padrão) e altura máxima de 320,
/// preservando a proporção: foto vertical fica mais estreita em vez
/// de dominar a tela, sem corte. Cantos arredondados como na prévia
/// do balão; vídeo com selo de play. Legenda pequena embaixo
/// (nome · tamanho; com ocultar nomes ativo, a legenda vem nula e
/// fica só a imagem). Reaproveita a mesma resolução de
/// arquivo/miniatura do balão (`mediaStorageProvider`,
/// `thumbnailFileFor` com geração sob demanda). Arquivo ou miniatura
/// ausente cai para a linha com ícone — nunca quebra a entrada. O
/// toque continua sendo o da entrada inteira (abre o visualizador);
/// em modo seleção, o `IgnorePointer` de fora bloqueia como nas
/// demais linhas.
class _LargeMediaPreview extends ConsumerStatefulWidget {
  final Message message;
  final IconData icon;

  /// Identificação sob a prévia (nome · tamanho), já resolvida de
  /// fora. `null` = ocultar nomes ativo: sem legenda nenhuma.
  final String? caption;
  final SearchHighlight? highlight;

  const _LargeMediaPreview({
    required this.message,
    required this.icon,
    required this.caption,
    this.highlight,
  });

  static const double maxWidth = 280;
  static const double maxHeight = 320;

  @override
  ConsumerState<_LargeMediaPreview> createState() =>
      _LargeMediaPreviewState();
}

class _LargeMediaPreviewState extends ConsumerState<_LargeMediaPreview> {
  late Future<_PreviewData?> _future;
  double _dpr = 1;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dpr = MediaQuery.of(context).devicePixelRatio;
    if (!_started) {
      _started = true;
      _future = _load();
    }
  }

  @override
  void didUpdateWidget(covariant _LargeMediaPreview old) {
    super.didUpdateWidget(old);
    if (old.message.arquivoPath != widget.message.arquivoPath) {
      _future = _load();
    }
  }

  /// Arquivo a exibir e tamanho de exibição: a própria foto, ou a
  /// miniatura do vídeo (gerada sob demanda, como no balão). `null`
  /// = sem prévia (arquivo ausente ou miniatura não gerada): a
  /// entrada mostra a linha com ícone.
  Future<_PreviewData?> _load() async {
    final path = widget.message.arquivoPath;
    if (path == null) return null;
    final storage = ref.read(mediaStorageProvider);
    final file = await storage.resolve(path);
    if (!await file.exists()) return null;

    var preview = file;
    if (widget.message.tipo == MessageType.video) {
      final thumb = await storage.thumbnailFileFor(path);
      if (!await thumb.exists()) {
        try {
          await VideoThumbnail.thumbnailFile(
            video: file.path,
            thumbnailPath: thumb.path,
            imageFormat: ImageFormat.JPEG,
            // Maior que os 440 do balão: aqui a prévia tem 280 de
            // largura. Se o balão já gerou a miniatura (440), ela é
            // reaproveitada como está.
            maxWidth: 560,
            quality: 70,
          );
        } catch (_) {
          // Sem thumbnail: a entrada cai para a linha com ícone.
        }
      }
      if (!await thumb.exists()) return null;
      preview = thumb;
    }

    if (p.extension(preview.path).toLowerCase() == '.svg') {
      return _PreviewData.svg(preview);
    }

    // Decodifica já no tamanho de exibição e mede a proporção, para
    // dimensionar a prévia sem cortar a imagem.
    final provider = ResizeImage(
      FileImage(preview),
      width: (_LargeMediaPreview.maxWidth * _dpr).round(),
    );
    final decoded = await _decodeSize(provider);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
      return null;
    }
    final aspect = decoded.width / decoded.height;
    var width = _LargeMediaPreview.maxWidth;
    var height = width / aspect;
    if (height > _LargeMediaPreview.maxHeight) {
      height = _LargeMediaPreview.maxHeight;
      width = height * aspect;
    }
    return _PreviewData(provider: provider, width: width, height: height);
  }

  /// Dimensões da imagem decodificada (para a proporção), ou `null`
  /// se a decodificação falhar.
  Future<Size?> _decodeSize(ImageProvider provider) {
    final completer = Completer<Size?>();
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        if (!completer.isCompleted) {
          completer.complete(
            Size(info.image.width.toDouble(), info.image.height.toDouble()),
          );
        }
      },
      onError: (_, _) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    stream.addListener(listener);
    return completer.future;
  }

  @override
  Widget build(BuildContext context) {
    final caption = widget.caption;
    return FutureBuilder<_PreviewData?>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          // Carregando: caixa de espera já com a legenda (a busca
          // encontra o nome mesmo antes de a imagem chegar) — sem
          // legenda quando ocultar nomes está ativo.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _placeholder(context),
              if (caption != null) ...[
                const SizedBox(height: 4),
                _previewCaption(
                  context,
                  caption,
                  widget.highlight,
                  _LargeMediaPreview.maxWidth,
                ),
              ],
            ],
          );
        }
        final data = snap.data;
        if (data == null) {
          // Sem prévia: linha com ícone, igual ao estado desligado
          // (só o ícone, se ocultar nomes estiver ativo).
          return _iconLine(
            context,
            icon: widget.icon,
            caption: caption,
            highlight: widget.highlight,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                children: [
                  if (data.isSvg)
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: _LargeMediaPreview.maxWidth,
                        maxHeight: _LargeMediaPreview.maxHeight,
                      ),
                      child: SvgPicture.file(
                        data.file!,
                        width: _LargeMediaPreview.maxWidth,
                        fit: BoxFit.contain,
                        alignment: Alignment.centerLeft,
                        errorBuilder: (_, _, _) => _placeholder(context),
                      ),
                    )
                  else
                    Image(
                      image: data.provider!,
                      width: data.width,
                      height: data.height,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => _placeholder(context),
                    ),
                  if (widget.message.tipo == MessageType.video)
                    const Positioned.fill(
                      child: Center(
                        child: Icon(
                          Icons.play_circle_fill,
                          size: 56,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (caption != null) ...[
              const SizedBox(height: 4),
              _previewCaption(
                context,
                caption,
                widget.highlight,
                data.isSvg ? _LargeMediaPreview.maxWidth : data.width!,
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _placeholder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: _LargeMediaPreview.maxWidth,
      height: 210,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Center(
        child: Icon(widget.icon, size: 40, color: scheme.onSurfaceVariant),
      ),
    );
  }
}

/// Prévia grande já resolvida: ou a imagem decodificada no tamanho
/// de exibição (foto/vídeo), ou o arquivo SVG (dimensionado pelo
/// próprio widget, com os mesmos tetos de largura e altura).
class _PreviewData {
  final ImageProvider? provider;
  final double? width;
  final double? height;
  final File? file;

  const _PreviewData({this.provider, this.width, this.height, this.file});

  const _PreviewData.svg(File this.file)
      : provider = null,
        width = null,
        height = null;

  bool get isSvg => file != null;
}

/// Linha compacta de áudio/documento: ícone + nome + tamanho.
/// O nome de áudio e documento nunca é oculto (RF25 só oculta foto e vídeo).
class _FileLine extends StatelessWidget {
  final Message message;
  final IconData icon;
  final SearchHighlight? highlight;

  const _FileLine({
    required this.message,
    required this.icon,
    this.highlight,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = message.arquivoNomeExibicao ?? 'Arquivo';
    final size = formatBytes(message.arquivoTamanhoBytes);
    return Row(
      children: [
        Icon(icon, size: 20, color: scheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: highlightedText(
            size.isEmpty ? name : '$name  ·  $size',
            TextStyle(color: scheme.onSurface),
            highlight,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// Linha compacta de envelope: ícone + nome + contagem de itens.
class _EnvelopeLine extends ConsumerWidget {
  final Message message;
  final SearchHighlight? highlight;

  const _EnvelopeLine({required this.message, this.highlight});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final count = ref.watch(envelopeItemCountProvider(message.id));
    return Row(
      children: [
        Icon(Icons.folder_outlined, size: 20, color: scheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: highlightedText(
            message.conteudoTexto ?? 'Envelope',
            TextStyle(color: scheme.onSurface, fontWeight: FontWeight.w600),
            highlight,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          count.when(
            data: (value) => '$value ${value == 1 ? 'item' : 'itens'}',
            loading: () => '…',
            error: (_, _) => '',
          ),
          style: TextStyle(
            color: scheme.onSurfaceVariant,
            fontSize: 12,
          ),
        ),
        Icon(Icons.chevron_right, size: 18, color: scheme.onSurfaceVariant),
      ],
    );
  }
}
