import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/conversation_providers.dart';
import '../repositories/new_message.dart';
import '../screens/chat_screen.dart';
import '../screens/destination_picker_screen.dart';
import '../services/attachment_service.dart';
import '../services/share_receiver.dart';
import '../l10n/translations.dart';
import 'background_loading.dart';

/// Sprint 7 (7.6) — recebe compartilhamento de outros apps.
///
/// Envolve a Home em `app.dart`. Escuta o `receive_sharing_intent`:
/// - App frio → `getInitialPayload` no primeiro frame.
/// - App aberto → `stream` em `initState`.
///
/// Ao receber payload (texto + arquivos), empilha a
/// [DestinationPickerScreen] no Navigator raiz. Escolhido o destino:
/// 1) se há texto, cria **primeiro** uma anotação de texto (S7-9);
/// 2) os arquivos viram anexos via `appendMessages` (bloco 7.3);
/// 3) volta para a Home e abre a [ChatScreen] do destino.
///
/// `finally`: apaga os arquivos do cache do plugin.
///
/// Se o app for para segundo plano enquanto o picker está aberto e a
/// sessão cair (Z1), o payload é descartado (não guardamos conteúdo de
/// terceiros em memória indefinidamente).
class ShareReceiverGate extends ConsumerStatefulWidget {
  final Widget child;
  const ShareReceiverGate({super.key, required this.child});

  @override
  ConsumerState<ShareReceiverGate> createState() => _ShareReceiverGateState();
}

class _ShareReceiverGateState extends ConsumerState<ShareReceiverGate> {
  static const _receiver = ShareReceiver();

  StreamSubscription<SharedPayload>? _sub;
  bool _busy = false;
  final List<SharedPayload> _queue = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initial());
    _sub = _receiver.stream.listen(_onPayload);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _initial() async {
    await _receiver.sweep();
    final payload = await _receiver.getInitialPayload();
    if (payload == null || !mounted) return;
    if (payload.isEmpty && payload.failedCount == 0) return;
    _onPayload(payload);
  }

  Future<void> _onPayload(SharedPayload payload) async {
    if (!mounted) return;
    if (payload.isEmpty) {
      // Nada chegou, mas houve falha de cópia (ex.: sem espaço
      // para o arquivo gigante): avisar em vez de silêncio.
      if (payload.failedCount > 0) _showFailed(payload.failedCount);
      return;
    }
    if (_busy) {
      // Já tratando outro: guarda para processar em seguida (não descarta).
      _queue.add(payload);
      return;
    }

    _busy = true;

    String? chatId;
    try {
      chatId = await _process(payload);
    } finally {
      // Roda ANTES de abrir a ChatScreen, para o gate nunca ficar preso.
      _busy = false;
      unawaited(_receiver.cleanupFiles(payload));
    }
    if (!mounted) return;

    if (chatId != null) {
      Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
      // Sem await: a rota fica aberta sem segurar o gate.
      unawaited(
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ChatScreen(conversationId: chatId!),
          ),
        ),
      );
    }

    if (_queue.isNotEmpty && mounted) {
      unawaited(_onPayload(_queue.removeAt(0)));
    }
  }

  /// Escolhe o destino e grava as anotações. Devolve o id da nota de
  /// destino, ou null se cancelou/falhou.
  Future<String?> _process(SharedPayload payload) async {
    // 1) Escolher destino.
    final destinationId = await Navigator.of(context, rootNavigator: true)
        .push<String>(
          MaterialPageRoute(
            builder: (_) => DestinationPickerScreen(
              title: tr('Salvar em'),
              subtitle: _subtitleFor(payload),
            ),
          ),
        );
    if (destinationId == null || !mounted) return null;

    // 2) Montar as anotações: texto primeiro (S7-9), depois arquivos.
    final items = await _buildItems(payload);
    if (items.isEmpty) {
      _showSnack(tr('Nada para salvar.'));
      return null;
    }

    // 3) Inserir no destino (appendMessages já alimenta o aviso
    // global com progresso; aqui só o rótulo da fase de preparo).
    final repo = ref.read(conversationRepositoryProvider);
    try {
      await BackgroundLoading.run(
        tr('Importando arquivos...'),
        (task) => repo.appendMessages(
          destinationId,
          items,
          nestedLoading: true,
          onProgress: (done) =>
              task.update(current: done, total: items.length),
          onFractionProgress: (fraction, text) =>
              task.update(fraction: fraction, progressText: text),
        ),
        total: items.length,
      );
    } catch (e) {
      debugPrint('Falha ao salvar compartilhamento: $e');
      _showSnack(tr('Não foi possível salvar o conteúdo compartilhado.'));
      return null;
    }
    if (!mounted) return null;
    if (payload.failedCount > 0) _showFailed(payload.failedCount);

    // 4) Confirma que o destino ainda existe.
    final destConv = await repo.getById(destinationId);
    if (!mounted || destConv == null) return null;
    return destinationId;
  }

  String _subtitleFor(SharedPayload p) {
    final n = p.files.length;
    if (p.text != null && n > 0) {
      return '$n ${n == 1 ? 'arquivo' : 'arquivos'} + texto';
    }
    if (n > 0) {
      return '$n ${n == 1 ? 'arquivo' : 'arquivos'}';
    }
    return tr('Texto');
  }

  Future<List<NewMessage>> _buildItems(SharedPayload payload) async {
    final items = <NewMessage>[];

    // Texto primeiro (S7-9).
    final text = payload.text?.trim();
    if (text != null && text.isNotEmpty) {
      items.add(NewMessage.texto(text));
    }

    // Depois os arquivos, com tipo inferido por MIME.
    for (final f in payload.files) {
      if (!await f.exists()) {
        debugPrint('ShareReceiverGate: arquivo ausente: ${f.path}');
        continue;
      }
      final tipo = AttachmentService.inferType(f.path);
      items.add(
        NewMessage.arquivo(
          tipo: tipo,
          arquivo: f,
          // Cópia temporária do app (cache/share_in): move, não copia.
          arquivoTemporario: true,
          nomeOriginal: f.uri.pathSegments.isNotEmpty
              ? f.uri.pathSegments.last
              : 'arquivo',
        ),
      );
    }

    return items;
  }

  void _showFailed(int count) {
    _showSnack(
      count == 1
          ? tr(
              'Não foi possível receber 1 arquivo. '
              'Verifique o espaço livre do aparelho.',
            )
          : '${tr('Não foi possível receber')} $count '
                '${tr('arquivos. Verifique o espaço livre do aparelho.')}',
    );
  }

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 5),
          dismissDirection: DismissDirection.horizontal,
        ),
      );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
