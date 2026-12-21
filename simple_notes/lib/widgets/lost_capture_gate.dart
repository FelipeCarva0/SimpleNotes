import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/conversation_providers.dart';
import '../screens/chat_screen.dart';
import '../services/attachment_service.dart' show PendingCapture;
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
    final service = ref.read(attachmentServiceProvider);
    final repo = ref.read(conversationRepositoryProvider);

    // A captura pendente vem ANTES da varredura de notas vazias:
    // numa nota recém-criada, a foto/vídeo ainda não entrou, então
    // ela está vazia — varrer primeiro apagava a nota e a captura
    // era descartada junto (nota não encontrada).
    PendingCapture? pending;
    try {
      pending = await service.readPendingCapture();
    } catch (e) {
      debugPrint('Falha ao ler captura pendente: $e');
    }

    var recovered = false;
    String? recoveredConversationId;
    String? recoveredEnvelopeId;
    if (pending != null) {
      try {
        // Cópia já guardada dentro do app tem prioridade; sem ela,
        // busca o resultado perdido e guarda a cópia ANTES de
        // tentar salvar — o retrieveLostData só entrega uma vez,
        // então uma falha no salvamento não pode custar o arquivo.
        var picked = pending.stashed;
        if (picked == null) {
          final lost = await service.retrieveLostCapture();
          if (lost != null) {
            picked = await service.stashPendingCapture(
              pending.conversationId,
              envelopeId: pending.envelopeId,
              picked: lost,
            );
          }
        }

        if (picked == null) {
          // Usuário cancelou a câmera: nada a recuperar.
          await service.clearPendingCapture();
          pending = null;
        } else {
          // Se a nota sumiu (ex.: era nova, vazia, e foi descartada
          // ao voltar para a Home antes da recuperação), a captura
          // não é jogada fora: entra numa nota nova.
          var targetId = pending.conversationId;
          var targetEnvelopeId = pending.envelopeId;
          if (await repo.getById(targetId) == null) {
            final created = await repo.create(
              titulo: tr('Sem título'),
              tituloAutomatico: true,
            );
            targetId = created.id;
            targetEnvelopeId = null;
          }
          await repo.sendAttachment(
            conversationId: targetId,
            tipo: picked.tipo,
            file: picked.file,
            nomeOriginal: picked.nomeOriginal,
            envelopeId: targetEnvelopeId,
          );
          // Só limpa depois de salvar: se o salvamento falhar, o
          // registro e a cópia ficam para a próxima abertura.
          await service.clearPendingCapture();
          recovered = true;
          recoveredConversationId = targetId;
          recoveredEnvelopeId = targetEnvelopeId;
        }
      } catch (e) {
        // Não limpa: tenta de novo na próxima abertura, com a cópia
        // guardada (se já houver) e a nota protegida da varredura.
        debugPrint('Falha ao recuperar captura perdida: $e');
      }
    }

    // Bug 1 (Sprint 20): varredura na abertura do app. Notas "Sem
    // título" vazias que sobraram porque o processo morreu antes do
    // descarte ao voltar para a Home são descartadas aqui — exceto
    // a nota de uma captura ainda pendente.
    try {
      await repo.discardAllEmptyAutoTitled(
        keepId: recovered ? null : pending?.conversationId,
      );
    } catch (e) {
      debugPrint(tr('Falha na varredura de notas sem título vazias: $e'));
    }

    if (recovered && recoveredConversationId != null && mounted) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            conversationId: recoveredConversationId!,
            envelopeId: recoveredEnvelopeId,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
