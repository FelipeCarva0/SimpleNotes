import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/message.dart';
import '../models/tag.dart';
import 'highlighted_text.dart';
import 'message_bubble.dart';
import 'notebook_entry.dart';

/// Linha da lista da conversa (Sprint 21 — RF25), extraída do
/// `ChatScreen` sem mudança de comportamento.
///
/// Reúne os gestos por item (toque, long-press para mover, swipe de
/// tag/detalhes) e escolhe a renderização pelo modo:
/// - Padrão: `MessageBubble` (balão + `TagRibbon` com data e tag);
/// - Caderno: `NotebookEntry` (texto corrido, sem balão, sem data e sem
///   tag; mídia, documento e envelope como linhas compactas).
///
/// No modo Caderno o swipe de tag/detalhes fica desligado; tag e
/// detalhes passam pelo menu de seleção (`⋮`).
class ChatMessageRow extends StatelessWidget {
  final Message message;
  final Tag? tag;
  final SearchHighlight? highlight;

  /// Modo seleção ativo na conversa.
  final bool selecting;

  /// Esta mensagem está marcada na seleção.
  final bool selected;

  /// Esta mensagem é o alvo atual da busca por palavra.
  final bool highlighted;

  /// Linha sendo arrastada no modo mover (fica esmaecida).
  final bool dimmed;

  /// Long-press pode iniciar o mover (falso fora da seleção para itens
  /// não selecionados).
  final bool canDrag;

  /// Modo Caderno ativo (resolução conversa > global > Padrão).
  final bool notebook;

  /// Ocultar o nome de foto, vídeo, folha e áudio (conversa > global).
  final bool hideMediaName;

  /// Mídia em miniatura (configuração global): ligado, foto e vídeo
  /// aparecem com a prévia; desligado, só o ícone do arquivo. Vale
  /// para os dois modos de visualização.
  final bool mediaThumbnail;

  /// Esta mensagem é alvo de soltar num envelope durante o mover.
  final bool moveTarget;
  final GlobalKey? hitTargetKey;
  final bool calendarMarked;

  /// Toque em seleção (alternar marcação). `null` fora da seleção.
  final VoidCallback? onTap;

  /// Toque no conteúdo fora da seleção: editar texto, abrir envelope
  /// ou abrir o anexo. `null` em seleção.
  final VoidCallback? onContentTap;

  /// Edição inline em andamento nesta mensagem (controller do
  /// `ChatScreen`): desliga o swipe e o arrastar (o gesto não pode
  /// disputar com o campo de texto) e faz o balão/linha virar o
  /// campo editável no lugar. As opções Cancelar/Salvar ficam na
  /// barra de edição, no lugar do campo de nova mensagem.
  final TextEditingController? editController;

  /// Salvamento da edição em andamento: trava o campo do balão/linha.
  final bool editSaving;

  bool get editing => editController != null;

  final void Function(LongPressStartDetails)? onLongPressStart;
  final void Function(LongPressMoveUpdateDetails)? onLongPressMoveUpdate;
  final VoidCallback? onLongPressEnd;
  final VoidCallback? onLongPressCancel;

  /// Swipe para a direita (tag) e para a esquerda (detalhes) — só no
  /// modo Padrão.
  final VoidCallback onTagSwipe;
  final VoidCallback onDetailsSwipe;

  const ChatMessageRow({
    super.key,
    required this.message,
    this.tag,
    this.highlight,
    required this.selecting,
    required this.selected,
    required this.highlighted,
    required this.dimmed,
    required this.canDrag,
    required this.notebook,
    required this.hideMediaName,
    this.mediaThumbnail = true,
    required this.moveTarget,
    this.hitTargetKey,
    required this.calendarMarked,
    this.onTap,
    this.onContentTap,
    this.editController,
    this.editSaving = false,
    this.onLongPressStart,
    this.onLongPressMoveUpdate,
    this.onLongPressEnd,
    this.onLongPressCancel,
    required this.onTagSwipe,
    required this.onDetailsSwipe,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: selecting ? onTap : null,
      onLongPressStart: canDrag ? onLongPressStart : null,
      onLongPressMoveUpdate: canDrag ? onLongPressMoveUpdate : null,
      onLongPressEnd: canDrag ? (_) => onLongPressEnd?.call() : null,
      onLongPressCancel: canDrag ? onLongPressCancel : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        decoration: BoxDecoration(
          color: selected || highlighted
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.18)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Opacity(
          opacity: dimmed ? 0.35 : 1.0,
          child: notebook
              ? _notebookEntry()
              : Dismissible(
                  key: ValueKey(message.id),
                  // Sprint 7 (7.2a): swipe desligado durante a seleção;
                  // também desligado durante a edição inline.
                  direction: (selecting || editing)
                      ? DismissDirection.none
                      : DismissDirection.horizontal,
                  dismissThresholds: const {
                    DismissDirection.startToEnd: 0.25,
                    DismissDirection.endToStart: 0.25,
                  },
                  background: const _TagSwipeBackground(),
                  secondaryBackground: const _DetailsSwipeBackground(),
                  confirmDismiss: (direction) async {
                    HapticFeedback.lightImpact();
                    if (direction == DismissDirection.startToEnd) {
                      onTagSwipe();
                    } else {
                      onDetailsSwipe();
                    }
                    return false;
                  },
                  child: _standardBubble(),
                ),
        ),
      ),
    );
  }

  Widget _standardBubble() {
    return MessageBubble(
      message: message,
      tag: tag,
      highlight: highlight,
      // Sprint 7 (7.2a): em modo seleção, `onTap` do balão não deve
      // abrir editor de texto; o toque é tratado pelo GestureDetector
      // externo.
      onTap: selecting ? null : onContentTap,
      selectionMode: selecting,
      selected: selected,
      moveTarget: moveTarget,
      hitTargetKey: hitTargetKey,
      calendarMarked: calendarMarked,
      hideMediaName: hideMediaName,
      mediaThumbnail: mediaThumbnail,
      editController: editController,
      editSaving: editSaving,
    );
  }

  Widget _notebookEntry() {
    return NotebookEntry(
      message: message,
      highlight: highlight,
      selectionMode: selecting,
      selected: selected,
      calendarMarked: calendarMarked,
      hideMediaName: hideMediaName,
      mediaThumbnail: mediaThumbnail,
      onTap: selecting ? null : onContentTap,
      editController: editController,
      editSaving: editSaving,
    );
  }
}

/// Fundo revelado enquanto o balão é arrastado (RF04).
class _TagSwipeBackground extends StatelessWidget {
  const _TagSwipeBackground();

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.only(left: 20),
      child: Icon(
        Icons.label_outline,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}

/// Fundo revelado ao arrastar o balão para a esquerda (detalhes).
class _DetailsSwipeBackground extends StatelessWidget {
  const _DetailsSwipeBackground();

  @override
  Widget build(BuildContext context) {
    return Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: 20),
      child: Icon(
        Icons.info_outline,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}
