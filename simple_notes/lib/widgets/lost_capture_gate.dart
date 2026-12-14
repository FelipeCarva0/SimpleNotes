import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/conversation_providers.dart';
import '../screens/chat_screen.dart';
import '../services/share_service.dart';
import '../services/edit_draft_store.dart';
import '../l10n/translations.dart';

/// Ao abrir o app, recupera uma foto/vídeo cuja captura foi interrompida
/// porque o Android encerrou o app enquanto a câmera estava aberta.
class LostCaptureGate extends ConsumerStatefulWidget {
  final Widget child;
  const LostCaptureGate({super.key, required this.child});

  @override
  ConsumerState<LostCaptureGate> createState() => _LostCaptureGateState();
}

class _LostCaptureGateState extends ConsumerState<LostCaptureGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recover();
      // As limpezas de arquivos temporários e a varredura de rascunhos
      // não são urgentes: adiadas para não disputar disco/CPU com a
      // Home carregando na abertura. O resultado final é o mesmo.
      Future.delayed(const Duration(seconds: 3), _cleanup);
    });
  }

  Future<void> _cleanup() async {
    if (!mounted) return;
    try {
      await ref.read(shareServiceProvider).cleanupOrphans();
    } catch (e) {
      debugPrint('Falha na limpeza de share_tmp: $e');
    }

    try {
      await ref.read(backupServiceProvider).cleanupOrphans();
    } catch (e) {
      debugPrint('Falha na limpeza de temporarios de backup: $e');
    }

    try {
      await EditDraftStore.sweep(
        ref.read(conversationRepositoryProvider).existingMessageIds,
      );
    } catch (e) {
      debugPrint(tr('Falha na varredura de rascunhos de edição: $e'));
    }
  }

  Future<void> _recover() async {
    // Bug 1 (Sprint 20): varredura na abertura do app. Notas "Sem
    // título" vazias que sobraram porque o processo morreu antes do
    // descarte ao voltar para a Home são descartadas aqui. Continua
    // imediata (uma consulta só) para a nota vazia não piscar na
    // Home e sumir segundos depois.
    try {
      await ref
          .read(conversationRepositoryProvider)
          .discardAllEmptyAutoTitled();
    } catch (e) {
      debugPrint(tr('Falha na varredura de notas sem título vazias: $e'));
    }

    final service = ref.read(attachmentServiceProvider);
    final repo = ref.read(conversationRepositoryProvider);

    try {
      final pending = await service.readPendingCapture();
      if (pending == null) return;
      final conversationId = pending.$1;
      final envelopeId = pending.$2;

      final picked = await service.retrieveLostCapture();
      await service.clearPendingCapture();
      if (picked == null) return; // usuário cancelou a câmera

      final conversation = await repo.getById(conversationId);
      if (conversation == null) return; // nota foi excluída

      await repo.sendAttachment(
        conversationId: conversationId,
        tipo: picked.tipo,
        file: picked.file,
        nomeOriginal: picked.nomeOriginal,
        envelopeId: envelopeId,
      );

      if (!mounted) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            conversationId: conversationId,
            envelopeId: envelopeId,
          ),
        ),
      );
    } catch (e) {
      debugPrint('Falha ao recuperar captura perdida: $e');
      await service.clearPendingCapture();
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
