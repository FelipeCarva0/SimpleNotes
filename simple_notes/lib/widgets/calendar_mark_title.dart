import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../calendar/calendar_mark.dart';
import '../calendar/mark_preview.dart';
import '../l10n/translations.dart';
import '../providers/conversation_providers.dart';

/// Título resolvido de uma marcação, para a lista do calendário e
/// para os lembretes do quadro de horários (extraído da tela do
/// calendário para os dois reusarem a mesma regra): título dado
/// pelo usuário vale sempre; sem ele, o formato/início da
/// anotação — mas nota protegida e bloqueada nunca revela
/// conteúdo, só "Conteúdo protegido".
class CalendarMarkTitle extends ConsumerStatefulWidget {
  final CalendarMark mark;
  final TextStyle? style;
  final int maxLines;

  const CalendarMarkTitle({
    super.key,
    required this.mark,
    this.style,
    this.maxLines = 1,
  });

  @override
  ConsumerState<CalendarMarkTitle> createState() => _CalendarMarkTitleState();
}

class _CalendarMarkTitleState extends ConsumerState<CalendarMarkTitle> {
  late Future<String> _future;

  @override
  void initState() {
    super.initState();
    _future = _loadTitle();
  }

  @override
  void didUpdateWidget(CalendarMarkTitle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mark.id != widget.mark.id ||
        oldWidget.mark.conversationId != widget.mark.conversationId ||
        oldWidget.mark.messageId != widget.mark.messageId ||
        oldWidget.mark.title != widget.mark.title) {
      _future = _loadTitle();
    }
  }

  Future<String> _loadTitle() async {
    final mark = widget.mark;
    final conversationId = mark.conversationId;
    final messageId = mark.messageId;
    // Título dado pelo usuário na marcação vale sempre, tenha ela
    // vindo da nota ou sido criada no calendário.
    final customTitle = mark.title?.trim();
    if (customTitle != null && customTitle.isNotEmpty) return customTitle;
    if (conversationId == null || messageId == null) {
      return tr('Marcação');
    }

    final repository = ref.read(conversationRepositoryProvider);
    final conversation = await repository.getById(conversationId);
    if (conversation == null) return tr('Anotação indisponível');
    if (conversation.protegidoPorSenha &&
        !repository.isUnlocked(conversation.id)) {
      return tr('Conteúdo protegido');
    }

    final messages = await repository.getMessagesByIds([messageId]);
    if (messages.isEmpty) return tr('Anotação indisponível');
    return calendarMessageTitle(messages.first);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
    future: _future,
    builder: (context, snapshot) {
      final title = snapshot.hasError
          ? tr('Anotação indisponível')
          : snapshot.data ?? tr('Carregando anotação...');
      return Text(
        truncateCalendarPreview(title),
        maxLines: widget.maxLines,
        overflow: TextOverflow.ellipsis,
        style: widget.style,
      );
    },
  );
}
