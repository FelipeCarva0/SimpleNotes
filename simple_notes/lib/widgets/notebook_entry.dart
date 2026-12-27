import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path/path.dart' as p;
import '../media/media_cache.dart';
import '../media/video_thumbnail_service.dart';
import '../database/tables.dart' show MessageType;
import '../folha/folha_thumbnail.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../utils/format.dart';
import '../utils/file_kind.dart' show maxSvgBytes;
import '../utils/text_normalize.dart';
import 'audio_message_player.dart';
import 'highlighted_text.dart';
import 'structured_text.dart';
import 'inline_text_editor.dart';
import '../l10n/translations.dart';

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

  /// Ocultar a identificação de foto, vídeo, folha e áudio (RF25).
  /// No Caderno com miniatura ligada, ocultar esconde tudo: sem
  /// nome, sem rótulo genérico e sem tamanho — fica só a prévia
  /// grande. Com miniatura desligada, a linha compacta mostra só o
  /// tipo e a extensão (`foto.png`, `video.mp4`, `folha.folha`),
  /// sem o nome real e sem tamanho. O áudio, nos dois estados da
  /// miniatura, mostra botão de play/pausa + faixa de barrinhas +
  /// duração no lugar do nome. A busca continua achando pelo nome
  /// e os detalhes continuam mostrando o nome.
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

  /// Edição inline: quando não é `null` e a anotação é de texto, a
  /// linha vira um campo editável no lugar (ver [InlineTextEditor])
  /// em vez de abrir outra tela. O controller é do `ChatScreen`; as
  /// opções Cancelar/Salvar ficam na barra de edição, no lugar do
  /// campo de nova anotação — não aqui dentro.
  final TextEditingController? editController;

  /// Salvamento da edição em andamento: trava o campo da linha.
  final bool editSaving;

  /// Edição de lista/tabela tratada pela tela da nota (rascunho da
  /// alteração parcial). `null` = editor interno do
  /// `StructuredTextView`, sem rascunho.
  final Future<void> Function(Message message)? onStructuredEdit;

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
    this.onStructuredEdit,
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
          // Pin sobreposto no canto, sem reservar espaço na linha:
          // conteúdo marcado e sem marcação têm a mesma geometria.
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: _content(context, ref, textStyle)),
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
              if (calendarMarked)
                Positioned(
                  top: -1,
                  left: -3,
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
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, WidgetRef ref, TextStyle textStyle) {
    switch (message.tipo) {
      case MessageType.texto:
        // Edição inline: a linha vira o campo editável no lugar; as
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
          onChanged: (newText) => ref
              .read(conversationRepositoryProvider)
              .updateMessageContent(message.id, newText),
          onEditChecklist: onStructuredEdit == null
              ? null
              : () => onStructuredEdit!(message),
          onEditTable: onStructuredEdit == null
              ? null
              : () => onStructuredEdit!(message),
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
          fallbackLabel: tr('Vídeo'),
          hideName: hideMediaName,
          showThumbnail: mediaThumbnail,
          highlight: highlight,
        );
      case MessageType.audio:
        // Áudio tocável na própria linha (play/pausa inline); com
        // ocultar nome ativo, faixa de barrinhas no lugar do nome
        // — nos dois estados da miniatura (na configuração
        // compacta oculta, a faixa substitui o rótulo `audio.mp3`
        // só para o áudio).
        return AudioMessageContent(
          message: message,
          hideName: hideMediaName,
          highlight: highlight,
          notebook: true,
        );
      case MessageType.documento:
        return _FileLine(
          message: message,
          icon: Icons.insert_drive_file_outlined,
          highlight: highlight,
          compactHidden: hideMediaName && !mediaThumbnail,
        );
      case MessageType.envelope:
        return _EnvelopeLine(message: message, highlight: highlight);
      case MessageType.folha:
        // Sprint 25: miniatura regenerada sob demanda se faltar
        // (encaminhar/duplicar/restaurar não levam a miniatura
        // junto). "Mídia em miniatura" ligado: folha grande, como no
        // balão; desligado: miniatura pequena de sempre (folha nunca
        // vira só ícone). Com ocultar nomes ativo e miniatura
        // desligada, a moldura pequena fica à esquerda com o rótulo
        // genérico folha.folha, sem nome real e sem tamanho.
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
/// ativo e miniatura ligada, some a identificação inteira (nome e
/// tamanho): fica só a moldura grande — o selo "Folha" continua,
/// porque marca o tipo, não o arquivo. Com miniatura desligada e
/// ocultar ativo, a moldura pequena fica fixa à esquerda (36×36,
/// sem esticar) ao lado do rótulo genérico `folha.folha`, sem
/// tamanho. Sem miniatura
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
    if (hideName && showThumbnail) {
      // Ocultar nomes com a prévia grande esconde a identificação
      // inteira (nome e tamanho): fica só a moldura. O Align impede
      // que a largura forçada da linha estique a moldura.
      return Align(
        alignment: Alignment.centerLeft,
        child: FolhaThumbnail(
          message: message,
          width: _largeWidth,
          height: _largeHeight,
        ),
      );
    }
    if (hideName && !showThumbnail) {
      // Configuração compacta oculta: moldura pequena fixa à
      // esquerda (36×36 — dentro da Row ela recebe largura livre e
      // não estica) + rótulo genérico tipo.extensão, sem tamanho.
      final label = _genericFileLabel(message, 'folha');
      return Row(
        children: [
          FolhaThumbnail(message: message, width: 36, height: 36),
          const SizedBox(width: 8),
          Expanded(
            child: highlightedText(
              label,
              TextStyle(color: Theme.of(context).colorScheme.onSurface),
              _genericHighlight(label, highlight),
              maxLines: scaledMaxLines(context, 1),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      );
    }
    final name = message.arquivoNomeExibicao;
    final label = (name == null || name.isEmpty) ? tr('Folha') : name;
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
              maxLines: scaledMaxLines(context, 1),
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
/// como sempre foi. Com ocultar nomes ativo e miniatura ligada,
/// some a identificação inteira: a prévia grande fica só a imagem.
/// Com miniatura desligada e ocultar ativo, a linha mostra ícone
/// maior + rótulo genérico tipo.extensão (`foto.png`,
/// `video.mp4`), sem nome real e sem tamanho.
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
    final compactHidden = hideName && !showThumbnail;
    String? caption;
    if (compactHidden) {
      caption = _genericFileLabel(
        message,
        message.tipo == MessageType.video ? 'video' : 'foto',
      );
    } else if (!hideName) {
      final name = message.arquivoNomeExibicao;
      final label = (name == null || name.isEmpty) ? fallbackLabel : name;
      final size = formatBytes(message.arquivoTamanhoBytes);
      caption = size.isEmpty ? label : '$label  ·  $size';
    }
    // Com miniatura ligada e ocultar ativo, caption continua nula:
    // a prévia grande fica só a imagem, sem legenda nenhuma.
    if (!showThumbnail) {
      return _iconLine(
        context,
        icon: icon,
        caption: caption,
        highlight: compactHidden
            ? _genericHighlight(caption!, highlight)
            : highlight,
        iconSize: compactHidden ? 28 : 20,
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

/// Rótulo genérico da configuração compacta oculta do Caderno
/// (miniatura desligada + ocultar nome ligado): palavra do tipo +
/// extensão real do arquivo em minúsculas — `foto.png`,
/// `video.mp4`, `documento.pdf`, `folha.folha`. (O áudio, nessa
/// configuração, mostra a faixa de barrinhas em vez do rótulo.)
/// Sem extensão aproveitável, fica só a palavra do tipo. Nunca
/// usa o nome real nem mostra tamanho.
String _genericFileLabel(Message message, String typeWord) {
  for (final name in [
    message.arquivoNomeOriginal,
    message.arquivoPath,
    message.arquivoNomeExibicao,
  ]) {
    if (name == null || name.trim().isEmpty) continue;
    final extension = p.extension(name.trim()).replaceFirst('.', '');
    final normalized = extension.toLowerCase();
    if (RegExp(r'^[a-z0-9]+$').hasMatch(normalized)) {
      return '$typeWord.$normalized';
    }
  }
  return typeWord;
}

/// Destaque de busca para o rótulo genérico: os intervalos do
/// [SearchHighlight] apontam para o nome real exibido, não para o
/// rótulo — reaproveitá-los destacaria letras erradas (e vazaria
/// posição do nome oculto). Recalcula a partir da consulta sobre o
/// próprio rótulo; a ocorrência atual não é mapeável, então nenhuma
/// ganha o destaque forte. A busca continua achando pelo nome real.
SearchHighlight? _genericHighlight(String label, SearchHighlight? highlight) {
  if (highlight == null || highlight.query.trim().isEmpty) return null;
  final matches = findMatches(label, highlight.query);
  if (matches.isEmpty) return null;
  return SearchHighlight(matches: matches, query: highlight.query);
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
      maxLines: scaledMaxLines(context, 1),
      overflow: TextOverflow.ellipsis,
    ),
  );
}

/// Linha com ícone + identificação: o visual do Caderno com "Mídia
/// em miniatura" desligado (nome · tamanho, ou rótulo genérico
/// tipo.extensão com ícone maior quando ocultar nomes está ativo)
/// e o fallback quando a prévia grande não pode ser gerada (arquivo
/// ou miniatura ausente; nesse caso, com ocultar ativo, [caption]
/// vem nula e a linha fica só o ícone).
Widget _iconLine(
  BuildContext context, {
  required IconData icon,
  required String? caption,
  SearchHighlight? highlight,
  double iconSize = 20,
}) {
  final scheme = Theme.of(context).colorScheme;
  if (caption == null) {
    return Row(
      children: [Icon(icon, size: iconSize, color: scheme.onSurfaceVariant)],
    );
  }
  return Row(
    children: [
      Icon(icon, size: iconSize, color: scheme.onSurfaceVariant),
      const SizedBox(width: 8),
      Expanded(
        child: highlightedText(
          caption,
          TextStyle(color: scheme.onSurface),
          highlight,
          maxLines: scaledMaxLines(context, 1),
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

  // Prévia acompanhada (foto ou miniatura do vídeo): editar/recortar
  // substitui o arquivo no mesmo caminho; sem ouvir a invalidação,
  // o future resolvido e o provider por caminho mantinham a prévia
  // antiga no caderno.
  String? _previewPath;
  int _previewVersion = 0;

  @override
  void initState() {
    super.initState();
    mediaFileVersionSignal.addListener(_onMediaVersionChanged);
  }

  @override
  void dispose() {
    mediaFileVersionSignal.removeListener(_onMediaVersionChanged);
    super.dispose();
  }

  void _onMediaVersionChanged() {
    final path = _previewPath;
    if (path == null || mediaFileVersion(path) == _previewVersion) {
      return;
    }
    _previewVersion = mediaFileVersion(path);
    if (mounted && _started) setState(() => _future = _load());
  }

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
    if (old.message.arquivoPath != widget.message.arquivoPath ||
        old.message.arquivoTamanhoBytes !=
            widget.message.arquivoTamanhoBytes) {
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
      _previewPath = thumb.path;
      _previewVersion = mediaFileVersion(thumb.path);
      // Maior que os 440 do balão: aqui a prévia tem 280 de largura.
      // Se o balão já gerou a miniatura (440), ela é reaproveitada.
      final generated = await VideoThumbnailService.ensure(
        video: file,
        thumb: thumb,
        maxWidth: 560,
      );
      if (generated == null) return null;
      preview = generated;
    }

    _previewPath = preview.path;
    _previewVersion = mediaFileVersion(preview.path);
    if (p.extension(preview.path).toLowerCase() == '.svg') {
      // SVG gigante é texto analisado inteiro na memória: sem
      // prévia (linha com ícone), nunca travar a nota ao rolar.
      if (await preview.length() > maxSvgBytes) return null;
      return _PreviewData.svg(preview);
    }

    // Decodifica já no tamanho de exibição e mede a proporção, para
    // dimensionar a prévia sem cortar a imagem. Provider versionado:
    // conteúdo novo no mesmo caminho não reaproveita o cache antigo.
    final provider = ResizeImage(
      VersionedFileImage(preview, version: _previewVersion),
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

  const _PreviewData({this.provider, this.width, this.height}) : file = null;

  const _PreviewData.svg(File this.file)
      : provider = null,
        width = null,
        height = null;

  bool get isSvg => file != null;
}

/// Linha compacta de documento: ícone + nome + tamanho. O nome do
/// documento só é oculto na configuração compacta do Caderno
/// (miniatura desligada + ocultar nome ligado): aí a linha mostra
/// ícone maior + rótulo genérico tipo.extensão (`documento.pdf`),
/// sem nome real e sem tamanho. Fora dessa configuração, nada
/// muda. (O áudio tem widget próprio, [AudioMessageContent].)
class _FileLine extends StatelessWidget {
  final Message message;
  final IconData icon;
  final SearchHighlight? highlight;
  final bool compactHidden;

  const _FileLine({
    required this.message,
    required this.icon,
    this.highlight,
    this.compactHidden = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final String caption;
    final SearchHighlight? captionHighlight;
    if (compactHidden) {
      caption = _genericFileLabel(message, 'documento');
      captionHighlight = _genericHighlight(caption, highlight);
    } else {
      final name = message.arquivoNomeExibicao ?? tr('Arquivo');
      final size = formatBytes(message.arquivoTamanhoBytes);
      caption = size.isEmpty ? name : '$name  ·  $size';
      captionHighlight = highlight;
    }
    return Row(
      children: [
        Icon(
          icon,
          size: compactHidden ? 28 : 20,
          color: scheme.onSurfaceVariant,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: highlightedText(
            caption,
            TextStyle(color: scheme.onSurface),
            captionHighlight,
            maxLines: scaledMaxLines(context, 1),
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
            maxLines: scaledMaxLines(context, 1),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 8),
        // A contagem quebra de linha em fonte grande em vez de
        // espremer o nome do envelope até sumir.
        Flexible(
          child: Text(
            count.when(
              data: (value) => '$value ${value == 1 ? 'item' : 'itens'}',
              loading: () => '…',
              error: (_, _) => '',
            ),
            textAlign: TextAlign.end,
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 12,
            ),
          ),
        ),
        Icon(Icons.chevron_right, size: 18, color: scheme.onSurfaceVariant),
      ],
    );
  }
}
