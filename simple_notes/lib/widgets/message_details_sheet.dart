import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../screens/file_viewer_screen.dart';
import '../screens/folha_editor_screen.dart';
import '../database/tables.dart' show MessageType;
import '../models/message.dart';
import '../models/tag.dart';
import '../providers/conversation_providers.dart';
import '../utils/format.dart';
import 'landscape_form_dialog.dart';
import 'tag_chip.dart';
import '../l10n/translations.dart';

/// Folha com todas as informações de uma Anotação. [position] é a posição
/// (1-based) na nota e [total] o número de anotações.
Future<void> showMessageDetailsSheet(
  BuildContext context, {
  required Message message,
  required Tag? tag,
  required int position,
  required int total,
  String? containerLabel,
  VoidCallback? onMarkInCalendar,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _MessageDetailsSheet(
      message: message,
      tag: tag,
      position: position,
      total: total,
      containerLabel: containerLabel,
      onMarkInCalendar: onMarkInCalendar,
    ),
  );
}

class _MessageDetailsSheet extends ConsumerWidget {
  final Message message;
  final Tag? tag;
  final int position;
  final int total;
  final String? containerLabel;
  final VoidCallback? onMarkInCalendar;

  const _MessageDetailsSheet({
    required this.message,
    required this.tag,
    required this.position,
    required this.total,
    required this.containerLabel,
    required this.onMarkInCalendar,
  });

  static String _typeLabel(MessageType t) {
    switch (t) {
      case MessageType.texto:
        return tr('Texto');
      case MessageType.imagem:
        return tr('Imagem');
      case MessageType.video:
        return tr('Vídeo');
      case MessageType.audio:
        return tr('Áudio');
      case MessageType.documento:
        return tr('Documento');
      case MessageType.envelope:
        return tr('Envelope');
      case MessageType.folha:
        return tr('Folha');
    }
  }

  void _openFile(BuildContext context) {
    if (message.arquivoPath == null) return;
    final nav = Navigator.of(context);
    nav.pop(); // fecha o sheet
    // Sprint 23: a folha não abre no visualizador genérico — abre no
    // editor de desenho (a folha é editável, diferente do visualizador
    // somente leitura do invariante 47). Usa o `NavigatorState`
    // capturado antes do `pop`, como o ramo do visualizador.
    if (message.tipo == MessageType.folha) {
      nav.push(
        MaterialPageRoute(
          builder: (_) => FolhaEditorScreen(
            conversationId: message.conversationId,
            message: message,
          ),
        ),
      );
      return;
    }
    nav.push(
      MaterialPageRoute(builder: (_) => FileViewerScreen(message: message)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isText = message.tipo == MessageType.texto;
    final isEnvelope = message.tipo == MessageType.envelope;
    final envelopeCount = isEnvelope
        ? ref.watch(envelopeItemCountProvider(message.id))
        : null;
    final text = message.conteudoTexto ?? '';
    final words = text
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .length;

    final rows = <Widget>[
      _InfoRow(tr('Tipo'), Text(_typeLabel(message.tipo))),
      _InfoRow(
        tr('Data'),
        Text(
          message.dataEditadaManualmente
              ? tr('${formatDate(message.data)} (editada manualmente)')
              : formatDate(message.data),
        ),
      ),
      _InfoRow(
        tr('Tag'),
        tag == null
            ? Text(tr('Sem tag'))
            : Align(
                alignment: Alignment.centerLeft,
                child: TagChip(
                tag: tag!,
                // O teto acompanha a fonte, sem passar da tela.
                maxWidth: (200 *
                        MediaQuery.textScalerOf(context)
                            .scale(1)
                            .clamp(1.0, 2.0))
                    .clamp(
                      200.0,
                      MediaQuery.sizeOf(context).width - 140 > 200
                          ? MediaQuery.sizeOf(context).width - 140
                          : 200.0,
                    ),
              ),
              ),
      ),
      _InfoRow(tr('Posição'), Text('${tr('Anotação')} $position ${tr('de')} $total')),
      _InfoRow(tr('Contêiner'), Text(containerLabel ?? tr('Nota'))),
      if (isText) ...[
        _InfoRow(tr('Caracteres'), Text('${text.length}')),
        _InfoRow(tr('Palavras'), Text('$words')),
      ] else if (isEnvelope) ...[
        _InfoRow(tr('Nome'), Text(message.conteudoTexto ?? '—')),
        _InfoRow(
          tr('Itens'),
          Text(
            envelopeCount!.when(
              data: (count) => '$count',
              loading: () => tr('Carregando...'),
              error: (_, _) => tr('Erro ao carregar'),
            ),
          ),
        ),
      ] else ...[
        _InfoRow(tr('Nome'), Text(message.arquivoNomeExibicao ?? '—')),
        _InfoRow(tr('Nome original'), Text(message.arquivoNomeOriginal ?? '—')),
        _InfoRow(tr('Formato'), Text(message.arquivoMimeType ?? '—')),
        _InfoRow(
          tr('Tamanho'),
          Text(
            message.arquivoTamanhoBytes == null
                ? '—'
                : formatBytes(message.arquivoTamanhoBytes),
          ),
        ),
      ],
    ];

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: (MediaQuery.sizeOf(context).height -
                  MediaQuery.viewInsetsOf(context).bottom -
                  24)
              .clamp(160.0, MediaQuery.sizeOf(context).height * 0.8),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('Detalhes da anotação'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              ...rows,
              if (onMarkInCalendar != null) ...[
                const SizedBox(height: 8),
                FilledButton.tonal(
                  onPressed: () {
                    Navigator.pop(context);
                    onMarkInCalendar?.call();
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.event_available_outlined),
                      const SizedBox(width: 8),
                      WrappingButtonLabel(
                        tr('Marcar no calendário'),
                        reserve: 160,
                      ),
                    ],
                  ),
                ),
              ],
              if (!isText && !isEnvelope && message.arquivoPath != null) ...[
                const SizedBox(height: 8),
                FilledButton.tonal(
                  onPressed: () => _openFile(context),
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
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final Widget value;
  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // A coluna do rótulo cresce com a fonte (110 em fonte normal),
    // sem passar de 40% da largura: antes "Nome original" quebrava
    // em 4 linhas estreitas e espremia o valor.
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final maxLabelWidth = MediaQuery.sizeOf(context).width * 0.4;
    final labelWidth = (110 * scale.clamp(1.0, 1.8))
        .clamp(110.0, maxLabelWidth > 110 ? maxLabelWidth : 110.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: labelWidth,
            child: Text(
              label,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ),
          Expanded(child: value),
        ],
      ),
    );
  }
}
