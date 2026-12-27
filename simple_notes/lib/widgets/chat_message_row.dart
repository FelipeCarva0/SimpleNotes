import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/translations.dart';
import '../models/message.dart';
import '../models/tag.dart';
import 'highlighted_text.dart';
import 'message_bubble.dart';
import 'notebook_entry.dart';

/// Linha da lista da nota (Sprint 21 — RF25), extraída do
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

  /// Modo seleção ativo na nota.
  final bool selecting;

  /// Esta anotação está marcada na seleção.
  final bool selected;

  /// Esta anotação é o alvo atual da busca por palavra.
  final bool highlighted;

  /// Linha sendo arrastada no modo mover (fica esmaecida).
  final bool dimmed;

  /// Long-press pode iniciar o mover (falso fora da seleção para itens
  /// não selecionados).
  final bool canDrag;

  /// Modo Caderno ativo (resolução nota > global > Padrão).
  final bool notebook;

  /// Ocultar o nome de foto, vídeo, folha e áudio (nota > global).
  final bool hideMediaName;

  /// Mídia em miniatura (configuração global): ligado, foto e vídeo
  /// aparecem com a prévia; desligado, só o ícone do arquivo. Vale
  /// para os dois modos de visualização.
  final bool mediaThumbnail;

  /// Esta anotação é alvo de soltar num envelope durante o mover.
  final bool moveTarget;
  final bool calendarMarked;

  /// Toque em seleção (alternar marcação). `null` fora da seleção.
  final VoidCallback? onTap;

  /// Toque no conteúdo fora da seleção: editar texto, abrir envelope
  /// ou abrir o anexo. `null` em seleção.
  final VoidCallback? onContentTap;

  /// Edição inline em andamento nesta anotação (controller do
  /// `ChatScreen`): desliga o swipe e o arrastar (o gesto não pode
  /// disputar com o campo de texto) e faz o balão/linha virar o
  /// campo editável no lugar. As opções Cancelar/Salvar ficam na
  /// barra de edição, no lugar do campo de nova anotação.
  final TextEditingController? editController;

  /// Salvamento da edição em andamento: trava o campo do balão/linha.
  final bool editSaving;

  /// Edição de lista/tabela tratada pela tela da nota (rascunho da
  /// alteração parcial), repassada ao balão/linha.
  final Future<void> Function(Message message)? onStructuredEdit;

  /// Há uma edição desta anotação não salva (rascunho pendente):
  /// mostra o indicador discreto embaixo do balão/linha, com
  /// continuar de onde parou ou descartar e voltar ao original.
  final bool pendingEditDraft;
  final VoidCallback? onResumeEditDraft;
  final VoidCallback? onDiscardEditDraft;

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
    required this.calendarMarked,
    this.onTap,
    this.onContentTap,
    this.editController,
    this.editSaving = false,
    this.onStructuredEdit,
    this.pendingEditDraft = false,
    this.onResumeEditDraft,
    this.onDiscardEditDraft,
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
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              notebook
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
              if (pendingEditDraft && !editing)
                _PendingEditDraftBar(
                  notebook: notebook,
                  onResume: onResumeEditDraft,
                  onDiscard: onDiscardEditDraft,
                ),
            ],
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
      calendarMarked: calendarMarked,
      hideMediaName: hideMediaName,
      mediaThumbnail: mediaThumbnail,
      editController: editController,
      editSaving: editSaving,
      onStructuredEdit: onStructuredEdit,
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
      onStructuredEdit: onStructuredEdit,
    );
  }
}

/// Indicador discreto de edição não salva, embaixo da anotação:
/// ícone + "Edição não salva" e as duas saídas — continuar de onde
/// parou ou descartar a alteração e voltar ao original. Alinhado ao
/// balão (direita no Padrão, esquerda no Caderno).
class _PendingEditDraftBar extends StatelessWidget {
  final bool notebook;
  final VoidCallback? onResume;
  final VoidCallback? onDiscard;

  const _PendingEditDraftBar({
    required this.notebook,
    this.onResume,
    this.onDiscard,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      fontStyle: FontStyle.italic,
    );
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final resumeButton = TextButton.icon(
      onPressed: onResume,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      icon: const Icon(Icons.edit_outlined, size: 15),
      label: Text(tr('Continuar')),
    );
    final discardButton = TextButton.icon(
      onPressed: onDiscard,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 8),
      ),
      icon: const Icon(Icons.close, size: 15),
      label: Text(tr('Descartar')),
    );
    // Em fonte grande os dois botões sozinhos já passam da largura:
    // o rótulo fica numa linha e os botões descem, quebrando com
    // Wrap se nem lado a lado couberem.
    if (scale > 1.35) {
      return Padding(
        padding: const EdgeInsets.only(top: 2, bottom: 4),
        child: Column(
          crossAxisAlignment:
              notebook ? CrossAxisAlignment.start : CrossAxisAlignment.end,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.edit_note_outlined,
                  size: 15,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Flexible(child: Text(tr('Edição não salva'), style: style)),
              ],
            ),
            Wrap(
              alignment: notebook ? WrapAlignment.start : WrapAlignment.end,
              children: [resumeButton, discardButton],
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 4),
      child: Row(
        mainAxisAlignment: notebook
            ? MainAxisAlignment.start
            : MainAxisAlignment.end,
        children: [
          Icon(
            Icons.edit_note_outlined,
            size: 15,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 4),
          Flexible(child: Text(tr('Edição não salva'), style: style)),
          resumeButton,
          discardButton,
        ],
      ),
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
