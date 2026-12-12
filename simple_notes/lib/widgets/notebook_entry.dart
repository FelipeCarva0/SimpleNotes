import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
/// Mídia, documento e envelope aparecem como linhas compactas alinhadas
/// à esquerda. Seleção, mover, reordenar, detalhes, busca/destaque e
/// calendário (pin) continuam funcionando por fora deste widget — aqui
/// só muda a renderização (invariante 66: o modo não altera os dados).
class NotebookEntry extends ConsumerWidget {
  final Message message;
  final SearchHighlight? highlight;

  /// Em modo seleção, os toques internos são ignorados (a camada externa
  /// trata o toque); aqui só repassamos o que veio de fora, como no
  /// `MessageBubble`.
  final bool selectionMode;
  final bool selected;
  final bool calendarMarked;

  /// Ocultar o nome de foto e vídeo (RF25). A busca continua achando
  /// pelo nome e os detalhes continuam mostrando o nome.
  final bool hideMediaName;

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
          highlight: highlight,
        );
      case MessageType.video:
        return _MediaLine(
          message: message,
          icon: Icons.videocam_outlined,
          fallbackLabel: 'Vídeo',
          hideName: hideMediaName,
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
        // Sprint 25: linha com miniatura pequena (regenerada sob
        // demanda se faltar — encaminhar/duplicar/restaurar não levam
        // a miniatura junto). O nome segue o mesmo padrão de foto e
        // vídeo (Sprint 21): some quando ocultar nomes está ativo.
        return _FolhaLine(
          message: message,
          highlight: highlight,
          hideName: hideMediaName,
        );
    }
  }
}

/// Linha compacta de folha (Sprint 25): miniatura pequena em formato
/// de folha de papel (moldura branca com canto dobrado, ver
/// [FolhaPaperFrame]) + nome + tamanho — para não ser confundida com
/// uma foto, que no caderno nem tem miniatura. O nome segue o mesmo
/// padrão de foto e vídeo (Sprint 21): quando ocultar nomes está ativo,
/// mostra só o rótulo genérico "Folha" + tamanho. Sem miniatura (folha
/// vazia ou arquivo ausente), o placeholder do [FolhaThumbnail] ocupa
/// o lugar da imagem.
class _FolhaLine extends StatelessWidget {
  final Message message;
  final SearchHighlight? highlight;
  final bool hideName;

  const _FolhaLine({
    required this.message,
    this.highlight,
    this.hideName = false,
  });

  @override
  Widget build(BuildContext context) {
    final name = message.arquivoNomeExibicao;
    final label = (hideName || name == null || name.isEmpty)
        ? 'Folha'
        : name;
    final size = formatBytes(message.arquivoTamanhoBytes);
    return Row(
      children: [
        FolhaThumbnail(message: message, width: 36, height: 36),
        const SizedBox(width: 8),
        Expanded(
          child: highlightedText(
            size.isEmpty ? label : '$label  ·  $size',
            TextStyle(color: Theme.of(context).colorScheme.onSurface),
            highlight,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// Linha compacta de foto/vídeo: ícone + nome (ou rótulo genérico quando
/// o nome está oculto) + tamanho.
class _MediaLine extends StatelessWidget {
  final Message message;
  final IconData icon;
  final String fallbackLabel;
  final bool hideName;
  final SearchHighlight? highlight;

  const _MediaLine({
    required this.message,
    required this.icon,
    required this.fallbackLabel,
    required this.hideName,
    this.highlight,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final name = hideName ? null : message.arquivoNomeExibicao;
    final label = (name == null || name.isEmpty) ? fallbackLabel : name;
    final size = formatBytes(message.arquivoTamanhoBytes);
    return Row(
      children: [
        Icon(icon, size: 20, color: scheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: highlightedText(
            size.isEmpty ? label : '$label  ·  $size',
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
