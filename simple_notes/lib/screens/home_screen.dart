import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:async';
import 'dart:io';
import '../models/conversation.dart';
import '../providers/conversation_providers.dart';
import '../providers/security_providers.dart';
import '../security/unlock_flow.dart';
import '../utils/text_normalize.dart';
import 'chat_screen.dart';
import '../widgets/password_change_dialog.dart';
import '../widgets/password_setup_dialog.dart';
import '../widgets/unlock_dialog.dart';
import '../services/backup_service.dart';
import '../backup/backup_batch_state.dart';
import '../backup/backup_flow_guard.dart';
import '../backup/backup_preflight.dart';
import '../widgets/app_state_view.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';
import '../widgets/text_input_dialog.dart';
import '../utils/format.dart';
import '../l10n/translations.dart';
import '../widgets/structured_text.dart';
import '../widgets/background_loading.dart';
import '../database/tables.dart' show MessageType;
import '../folha/folha_thumbnail.dart';
import '../media/media_cache.dart';
import '../models/message.dart';
import '../widgets/landscape_form_dialog.dart';

/// RF06 — tela inicial: lista de todas as Notas, com busca por título
/// (RF06.1) e o CRUD de Nota (RF01).
///
/// Sprint 8: abertura de nota protegida passa pelo `runUnlockFlow`,
/// que decide entre biometria e senha automaticamente (biometria primeiro
/// se houver enrolamento). Menu ⋮ ganhou "Biometria" (ativar/desativar).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _searchController = TextEditingController();

  /// Ponto neutro não editável: ao sair da busca para navegar nas
  /// opções (⋮ da nota, folha de ações, abrir a nota), o foco vai
  /// para cá e o teclado encerra de vez — sem isto ele desce ao
  /// abrir o menu e volta a subir durante a navegação.
  final _blankFocus = FocusNode();

  void _dismissKeyboard() {
    FocusScope.of(context).requestFocus(_blankFocus);
  }
  bool _searching = false;
  String _query = '';

  /// Anti-reentrância do handler "Biometria" (não deixa abrir dois
  /// diálogos do menu em sequência antes do primeiro fechar).
  bool _biometricBusy = false;
  int _backupCurrent = 0;
  int _backupTotal = 0;

  /// Anti-reentrância do backup: dois toques não podem gerar dois
  /// backups ao mesmo tempo disputando disco/memória. A trava só
  /// recusa com diálogo do fluxo na tela ou atividade recente;
  /// espera pendurada depois do fim visível não prende o próximo
  /// backup (ver BackupFlowGuard).
  final _backupGuard = BackupFlowGuard();

  /// Fase de gravação no destino escolhido (salvar no dispositivo):
  /// o mesmo diálogo muda de "Criando backup" para "Salvando
  /// backup..." com progresso por bytes, sem fechar e reabrir.
  bool _backupSaving = false;
  int _backupSaveDone = 0;
  int _backupSaveTotal = 0;

  /// Bytes de mídia já escritos no ZIP: arquivo gigante avança por
  /// bytes mesmo com o contador de itens parado nele.
  int _backupBytesDone = 0;
  int _backupBytesTotal = 0;
  bool _backupFinalizing = false;

  /// Escrita direta no destino (o temporário bateu no limite de
  /// espaço/cota do aplicativo): o diálogo mostra a fase, a troca
  /// nunca é silenciosa.
  bool _backupDirect = false;
  bool _backupTemporaryFallback = false;

  /// Parte atual do backup em lote ("Parte 2 de 5"), quando ele
  /// está rodando: o diálogo de progresso mostra a parte e o
  /// andamento dentro dela.
  String? _backupPartLabel;

  /// Anti-reentrância da importação de ZIP: a pílula não bloqueia a
  /// tela, então sem isto dava para abrir o seletor de novo (e
  /// importar dois ZIPs ao mesmo tempo) enquanto o primeiro carrega.
  bool _zipImportBusy = false;

  List<({String value, String label, IconData icon})> _actionsFor(
    Conversation c,
  ) {
    final protected = c.protegidoPorSenha;
    final pinned = c.fixadaEm != null;
    return [
      (value: 'rename', label: tr('Renomear'), icon: Icons.edit_outlined),
      (
        value: 'pin',
        label: pinned ? tr('Desafixar') : tr('Fixar'),
        icon: pinned ? Icons.push_pin : Icons.push_pin_outlined,
      ),
      (value: 'backup', label: tr('Fazer backup'), icon: Icons.backup_outlined),
      if (!protected)
        (value: 'protect', label: tr('Definir senha'), icon: Icons.lock_outline),
      if (protected) ...[
        (value: 'change', label: tr('Trocar senha'), icon: Icons.password),
        (value: 'unprotect', label: tr('Remover senha'), icon: Icons.lock_open),
        (value: 'biometric', label: tr('Biometria'), icon: Icons.fingerprint),
      ],
      (value: 'delete', label: tr('Excluir'), icon: Icons.delete_outline),
    ];
  }

  Future<void> _runAction(String value, Conversation c) async {
    switch (value) {
      case 'rename':
        await _renameConversation(c.id, c.tituloExibido);
      case 'pin':
        await ref
            .read(conversationRepositoryProvider)
            .togglePinned(c.id, c.fixadaEm == null);
      case 'backup':
        await _backupConversation(c);
      case 'protect':
        await _protectConversation(c);
      case 'change':
        await _changeConversationPassword(c);
      case 'unprotect':
        await _unprotectConversation(c);
      case 'biometric':
        await _onBiometricPressed(c);
      case 'delete':
        await _deleteConversation(c.id, c.tituloExibido);
    }
  }

  Future<void> _showActionsSheet(Conversation c) async {
    _dismissKeyboard();
    final value = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
    showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  c.tituloExibido,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
              ),
              for (final a in _actionsFor(c))
                ListTile(
                  leading: Icon(a.icon),
                  title: Text(a.label),
                  onTap: () => Navigator.pop(ctx, a.value),
                ),
            ],
          ),
        ),
      ),
    );
    if (value == null || !mounted) return;
    await _runAction(value, c);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _blankFocus.dispose();
    super.dispose();
  }

  void _openSearch() => setState(() => _searching = true);

  void _closeSearch() {
    _searchController.clear();
    setState(() {
      _searching = false;
      _query = '';
    });
  }

  void _clearQuery() {
    _searchController.clear();
    setState(() => _query = '');
  }

  /// RF06.1 — filtra por título, ignorando maiúsculas e acentos.
  List<ConversationSummary> _filter(List<ConversationSummary> all) {
    final q = normalizeText(_query.trim());
    if (q.isEmpty) return all;
    return all
        .where((s) => normalizeText(s.conversation.tituloExibido).contains(q))
        .toList();
  }

  Future<void> _createConversation() async {
    final conversation = await ref
        .read(conversationRepositoryProvider)
        .create(titulo: 'Sem título', tituloAutomatico: true);
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(conversationId: conversation.id),
      ),
    );
    if (!mounted) return;
    await ref
        .read(conversationRepositoryProvider)
        .discardIfEmptyAutoTitled(conversation.id);
  }

  Future<void> _renameConversation(String id, String currentTitle) async {
    final newTitle = await showTextInputDialog(
      context,
      title: tr('Renomear nota'),
      initialText: currentTitle,
    );
    if (newTitle == null ||
        newTitle.isEmpty ||
        newTitle == currentTitle ||
        !mounted) {
      return;
    }
    await ref.read(conversationRepositoryProvider).updateTitulo(id, newTitle);
  }

  Future<void> _deleteConversation(String id, String titulo) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.delete_outline,
        title: Text(tr('Excluir nota?')),
        content: Text(
          tr('Isso vai apagar "$titulo" e todo o seu conteúdo permanentemente.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancelar')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    await ref.read(conversationRepositoryProvider).delete(id);
    // A chave biométrica da nota excluída não pode ficar no cofre.
    await ref.read(biometricUnlockProvider).disable(id);
  }

  /// Abertura de nota. Sprint 8: usa `runUnlockFlow` (biometria
  /// primeiro se houver enrolamento; senha como fallback).
  Future<void> _openConversation(Conversation conversation) async {
    _dismissKeyboard();
    final repo = ref.read(conversationRepositoryProvider);

    if (conversation.protegidoPorSenha && !repo.isUnlocked(conversation.id)) {
      final bio = ref.read(biometricUnlockProvider);
      final outcome = await runUnlockFlow(
        context: context,
        conversationId: conversation.id,
        conversationTitle: conversation.tituloExibido,
        repo: repo,
        bio: bio,
      );
      if (!mounted) return;
      if (outcome != UnlockOutcome.unlockedByBiometric &&
          outcome != UnlockOutcome.unlockedByPassword) {
        return; // cancelado (já avisado quando necessário)
      }
      // Chave já está na sessão; invalida o stream para a ChatScreen
      // receber decifrado.
      ref.invalidate(messagesStreamProvider(conversation.id));
    }

    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(conversationId: conversation.id),
      ),
    );
    if (!mounted) return;
    await ref
        .read(conversationRepositoryProvider)
        .discardIfEmptyAutoTitled(conversation.id);
  }

  Future<void> _protectConversation(Conversation conversation) async {
    final password = await showPasswordSetupDialog(
      context,
      conversationTitle: conversation.tituloExibido,
    );
    if (password == null || !mounted) return;

    final repo = ref.read(conversationRepositoryProvider);

    try {
      await repo.protectConversation(conversation.id, password);
      if (!mounted) return;
      ref.invalidate(messagesStreamProvider(conversation.id));
      _showSnack(tr('Nota protegida.'));
    } catch (e) {
      debugPrint('Erro ao proteger nota: $e');
      _showSnack(tr('Não foi possível proteger a nota.'));
    }
  }

  Future<void> _changeConversationPassword(Conversation conversation) async {
    final change = await showPasswordChangeDialog(
      context,
      conversationTitle: conversation.tituloExibido,
    );
    if (change == null || !mounted) return;

    final repo = ref.read(conversationRepositoryProvider);

    try {
      await repo.changeConversationPassword(
        conversation.id,
        change.oldPassword,
        change.newPassword,
      );
      // O cofre biométrico guardava a chave antiga: regrava a nova
      // (a sessão já está desbloqueada com ela) para a biometria não
      // devolver uma chave que não abre mais a nota.
      final newKey = repo.unlockedKeyOrNull(conversation.id);
      if (newKey != null) {
        await ref
            .read(biometricUnlockProvider)
            .updateKeyIfEnrolled(conversationId: conversation.id, key: newKey);
      }
      if (!mounted) return;
      ref.invalidate(messagesStreamProvider(conversation.id));
      _showSnack(tr('Senha alterada.'));
    } on StateError catch (e) {
      _showSnack(e.message);
    } catch (e) {
      debugPrint('Erro ao trocar senha: $e');
      _showSnack(tr('Não foi possível trocar a senha.'));
    }
  }

  Future<void> _unprotectConversation(Conversation conversation) async {
    // Pede a senha atual para confirmar (e para o repositório ter a chave
    // ao decifrar tudo de volta).
    final result = await showPasswordUnlockDialog(
      context,
      conversationTitle: conversation.tituloExibido,
      hasBiometricEnrollment: false,
      biometricAvailable: false,
      allowSetupBiometric: false,
    );
    if (!mounted) return;
    if (result is! PasswordUnlockResultPassword) return;
    final password = result.password;

    final repo = ref.read(conversationRepositoryProvider);

    try {
      await repo.unprotectConversation(conversation.id, password);
      if (!mounted) return;
      // Ao remover a proteção, o enrolamento biométrico perde sentido
      // (a chave não tem mais como ser usada). Limpamos.
      await ref.read(biometricUnlockProvider).disable(conversation.id);
      if (!mounted) return;
      ref.invalidate(messagesStreamProvider(conversation.id));
      _showSnack(tr('Proteção removida.'));
    } on StateError catch (e) {
      _showSnack(e.message);
    } catch (e) {
      debugPrint(tr('Erro ao remover proteção: $e'));
      _showSnack(tr('Não foi possível remover a proteção.'));
    }
  }

  /// Sprint 8 — ativar/desativar biometria a partir do menu ⋮.
  /// Se a chave ainda não está na sessão, abre o fluxo de desbloqueio
  /// (com `manageBiometrics`: permite biometria se já existe, esconde o
  /// link "Configurar biometria" no rodapé).
  Future<void> _onBiometricPressed(Conversation conversation) async {
    if (_biometricBusy) return;
    _biometricBusy = true;
    try {
      final repo = ref.read(conversationRepositoryProvider);
      final bio = ref.read(biometricUnlockProvider);

      if (!await bio.isAvailable()) {
        if (!mounted) return;
        _showSnack(tr('Biometria não disponível neste aparelho.'));
        return;
      }

      final enrolled = await bio.hasEnrollment(conversation.id);
      if (!mounted) return;

      if (!enrolled) {
        await runBiometricSetupFlow(
          context: context,
          conversationId: conversation.id,
          conversationTitle: conversation.tituloExibido,
          repo: repo,
          bio: bio,
        );
        return;
      }

      // Garante que a chave está na sessão (senão o enable não pode ser
      // feito, e o isUnlocked dos outros fluxos fica inconsistente).
      var key = repo.unlockedKeyOrNull(conversation.id);
      if (key == null) {
        if (!mounted) return;
        final outcome = await runUnlockFlow(
          context: context,
          conversationId: conversation.id,
          conversationTitle: conversation.tituloExibido,
          repo: repo,
          bio: bio,
          purpose: UnlockPurpose.manageBiometrics,
        );
        if (!mounted) return;
        if (outcome != UnlockOutcome.unlockedByBiometric &&
            outcome != UnlockOutcome.unlockedByPassword) {
          return;
        }
        key = repo.unlockedKeyOrNull(conversation.id);
        if (key == null) return; // defensivo
      }

      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => StandardDialog(
          icon: Icons.fingerprint,
          title: Text(tr('Desativar biometria?')),
          content: Text(
            tr('A senha continuará funcionando para abrir esta nota.'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Cancelar')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Desativar')),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      await bio.disable(conversation.id);
      if (!mounted) return;
      _showSnack(tr('Biometria desativada.'));
    } finally {
      _biometricBusy = false;
    }
  }

  Future<void> _backupConversation(Conversation conversation) async {
    final generation = _backupGuard.tryAcquire();
    if (generation == null) {
      _showSnack(tr('Já há um backup em andamento.'));
      return;
    }
    try {
      await _backupConversationInner(conversation, generation);
    } finally {
      // Libera em todo desfecho: sucesso, erro, cancelamento,
      // lote pausado para retomar depois (pausado não é rodando).
      _backupGuard.release(generation);
    }
  }

  Future<void> _backupConversationInner(
    Conversation conversation,
    int generation,
  ) async {
    bool current() => _backupGuard.isCurrent(generation);
    void touch() {
      if (current()) _backupGuard.touch();
    }
    final destination = await showDialog<BackupDestination>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.backup_outlined,
        title: Text(tr('Fazer backup')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              conversation.protegidoPorSenha
                  ? '${tr('Só os textos desta nota protegida são criptografados; mídia, tags, marcações e título vão em claro dentro do arquivo ZIP. ')}'
                        '${tr('Guarde o backup em um local seguro.')}'
                  : '${tr('A mídia será exportada em claro dentro do arquivo ZIP. ')}'
                        '${tr('Guarde o backup em um local seguro.')}',
            ),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.share_outlined),
              title: Text(tr('Compartilhar')),
              subtitle: Text(
                tr('Abre a folha de compartilhamento do sistema.'),
              ),
              onTap: () =>
                  Navigator.pop(context, BackupDestination.share),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.save_alt_outlined),
              title: Text(tr('Salvar no dispositivo')),
              subtitle: Text(
                '${tr('Escolher a pasta no gerenciador de arquivos do dispositivo.')} '
                '${tr('Se escolher um arquivo existente, ele será substituído.')}',
              ),
              onTap: () => Navigator.pop(
                context,
                BackupDestination.saveToDevice,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancelar')),
          ),
        ],
      ),
    );
    if (destination == null || !mounted) return;

    final repo = ref.read(conversationRepositoryProvider);

    // Nota protegida só exporta com a chave válida na sessão.
    // Conferido de verdade no banco (não só no objeto da lista) e
    // reconferido depois de qualquer ida ao sistema (seletor de
    // destino, tela de alocação): se a chave caiu no caminho —
    // re-bloqueio em background, janela de graça expirada — pede
    // senha/biometria de novo aqui, em vez de a exportação
    // recusar sem a tela pedir (relato 2026-12-28). Cancelar o
    // desbloqueio cancela o backup com aviso, sem gerar nada.
    Future<bool> ensureUnlocked() async {
      while (true) {
        if (!mounted) return false;
        final row = await repo.getConversationRowRaw(conversation.id);
        if (row?.protegidoPorSenha != true ||
            repo.isUnlocked(conversation.id)) {
          break;
        }
        if (!mounted) return false;
        final outcome = await runUnlockFlow(
          context: context,
          conversationId: conversation.id,
          conversationTitle: conversation.tituloExibido,
          repo: repo,
          bio: ref.read(biometricUnlockProvider),
        );
        if (!mounted) return false;
        if (outcome == UnlockOutcome.cancelled ||
            outcome == UnlockOutcome.wrongPassword) {
          _showSnack(tr('Backup cancelado.'));
          return false;
        }
        // biometricConfigured não coloca a chave na sessão:
        // o laço pede de novo, agora com biometria disponível.
      }
      return mounted;
    }

    if (!await ensureUnlocked()) return;

    // Destino escolhido antes de gerar o ZIP: cancelar o seletor
    // do sistema não gera arquivo à toa nem deixa aviso preso
    // (esperar o usuário no seletor não é carregamento).
    String? saveUri;
    if (destination == BackupDestination.saveToDevice) {
      try {
        saveUri = await ref
            .read(backupServiceProvider)
            .pickSaveDestination();
      } catch (e) {
        if (mounted) {
          _showSnack(
            tr('Não foi possível abrir o gerenciador de arquivos: $e'),
          );
        }
        return;
      }
      if (!mounted) return;
      if (saveUri == null) {
        _showSnack(tr('Backup cancelado.'));
        return;
      }
    }

    // Uma tentativa de exportação com o diálogo de progresso:
    // salvando, direto no destino de primeira (temporário só
    // como reserva se o provedor recusar abrir, com aviso no
    // diálogo). Compartilhando, temporário e o limite sobe como
    // BackupSpaceLimitException para o aviso abaixo.
    Future<BackupExportOutcome> runExport(
      BackupDestination exportDestination,
      String? exportSaveUri, {
      bool directOnly = false,
      BackupBatchPlan? batchPlan,
      int? batchPartIndex,
    }) async {
      _backupCurrent = 0;
      _backupTotal = 0;
      _backupSaving = false;
      _backupSaveDone = 0;
      _backupSaveTotal = 0;
      _backupBytesDone = 0;
      _backupBytesTotal = 0;
      _backupFinalizing = false;
      _backupDirect =
          directOnly ||
          exportDestination == BackupDestination.saveToDevice;
      _backupTemporaryFallback = false;
      _backupPartLabel = batchPlan == null || batchPartIndex == null
          ? null
          : '${tr('Parte')} $batchPartIndex ${tr('de')} '
                '${batchPlan.parts.length}';
      // Estado desta tentativa, não da tela: cancelar libera a
      // trava na hora e o próximo backup pode começar enquanto
      // esta tentativa encerra em segundo plano — o cancelamento
      // e o diálogo dela não podem vazar para a nova (nem a nova
      // descancelar esta ao zerar os campos compartilhados).
      var runCancelled = false;
      var runDialogShown = true;
      if (current()) {
        _backupGuard.setExportActive(true);
        _backupGuard.setDialogShown(true);
      }
      void Function(VoidCallback)? dialogProgress;
      // Rebuild do diálogo no máximo a cada 100 ms: progresso de
      // milhares de itens não pode inundar a thread principal (era
      // parte do congelamento em nota grande). Transições de fase
      // forçam o rebuild imediato.
      var lastDialogRefresh = DateTime.fromMillisecondsSinceEpoch(0);
      void refreshDialog({bool force = false}) {
        final now = DateTime.now();
        if (!force &&
            now.difference(lastDialogRefresh) <
                const Duration(milliseconds: 100)) {
          return;
        }
        lastDialogRefresh = now;
        dialogProgress?.call(() {});
      }

      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) {
            dialogProgress = setDialogState;
            // PopScope como no diálogo de restauração: sem ele, o
            // voltar do Android fecha o diálogo sem baixar a
            // marca dele, e o onPrepared depois desempilha a
            // rota errada (a Home) ao fechar o "diálogo".
            return PopScope(
              canPop: false,
              child: StandardDialog(
                icon: Icons.backup_outlined,
                title: Text(
                  tr(_backupSaving ? 'Salvando backup...' : 'Criando backup'),
                ),
                content: Text(
                  [
                    ?_backupPartLabel,
                    if (_backupTemporaryFallback)
                      tr(
                        'O destino recusou a gravação direta; '
                        'gerando arquivo temporário para salvar.',
                      )
                    else if (_backupDirect)
                      tr(
                        'Gravando direto no destino, sem arquivo '
                        'temporário.',
                      ),
                    _backupSaving
                        ? '${formatBytes(_backupSaveDone)} ${tr('de')} '
                              '${formatBytes(_backupSaveTotal)}'
                        : _backupFinalizing
                            ? tr('Finalizando backup...')
                            : _backupTotal == 0
                                ? tr('Preparando...')
                                : '$_backupCurrent ${tr('de')} '
                                      '$_backupTotal'
                                      '${_backupBytesTotal > 0 ? ' • ${formatBytes(_backupBytesDone)} ${tr('de')} ${formatBytes(_backupBytesTotal)}' : ''}',
                  ].join('\n'),
                ),
                actions: [
                  TextButton(
                    onPressed: () {
                      runCancelled = true;
                      runDialogShown = false;
                      // Cancelar é desfecho visível: a trava libera
                      // na hora, sem esperar a exportação encerrar
                      // nem prazo nenhum. A geração muda no próximo
                      // backup, então o finally desta tentativa não
                      // libera a trava dele nem mostra resultado
                      // por cima.
                      if (current()) _backupGuard.release(generation);
                      // Se já está gravando no destino (cópia ou
                      // escrita direta), para a gravação nativa; o
                      // parcial é apagado lá.
                      unawaited(
                        ref
                            .read(backupServiceProvider)
                            .cancelActiveBackup(),
                      );
                      Navigator.pop(dialogContext);
                    },
                    child: Text(tr('Cancelar')),
                  ),
                ],
              ),
            );
          },
        ),
      );

      void closeDialog() {
        if (current()) {
          _backupGuard.setExportActive(false);
          _backupGuard.setDialogShown(false);
        }
        if (mounted && runDialogShown) {
          runDialogShown = false;
          Navigator.of(context, rootNavigator: true).pop();
        }
      }

      try {
        final outcome = await ref
            .read(backupServiceProvider)
            .exportConversation(
              conversation.id,
              onProgress: (doneCount, total) {
                if (!current()) return;
                touch();
                _backupCurrent = doneCount;
                _backupTotal = total;
                // Só o diálogo reconstrói: setState na Home a cada
                // item (milhares) pesava à toa.
                refreshDialog();
              },
              onByteProgress: (done, total) {
                if (!current()) return;
                touch();
                _backupBytesDone = done;
                _backupBytesTotal = total;
                refreshDialog();
              },
              onFinalizing: () {
                if (!current()) return;
                touch();
                _backupFinalizing = true;
                refreshDialog(force: true);
              },
              onDirectWrite: () {
                if (!current()) return;
                touch();
                // Fase direta no mesmo diálogo, contador/bytes
                // monotônicos (o serviço segura o progresso).
                _backupDirect = true;
                _backupFinalizing = false;
                refreshDialog(force: true);
              },
              onTemporaryFallback: (_) {
                if (!current()) return;
                touch();
                // Provedor recusou abrir o destino: reserva
                // temporária avisada no diálogo, nunca troca em
                // silêncio. A fase de gravação vem no onPrepared.
                _backupDirect = false;
                _backupTemporaryFallback = true;
                _backupFinalizing = false;
                refreshDialog(force: true);
              },
              isCancelled: () => runCancelled,
              destination: exportDestination,
              saveUri: exportSaveUri,
              directOnly: directOnly,
              batchPlan: batchPlan,
              batchPartIndex: batchPartIndex,
              onSaveProgress: (done, total) {
                if (!current()) return;
                touch();
                _backupSaveDone = done;
                _backupSaveTotal = total;
                refreshDialog();
              },
              // ZIP pronto: compartilhando, fecha o diálogo antes da
              // folha do sistema (esperar o usuário nela não é
              // carregamento); salvando pelo temporário, o mesmo
              // diálogo vira a fase de gravação com progresso por
              // bytes. Na escrita direta não há essa virada: gerar
              // e gravar são a mesma fase.
              onPrepared: () {
                if (!mounted || !runDialogShown || !current()) return;
                touch();
                if (exportDestination ==
                    BackupDestination.saveToDevice) {
                  _backupSaving = true;
                  refreshDialog(force: true);
                } else {
                  // Folha do sistema: esperar o usuário e o
                  // resultado dela não é exportar. Diálogo fecha
                  // e a exportação marca inativa — se o resultado
                  // nunca voltar, a trava recupera pelo prazo em
                  // vez de prender para sempre.
                  runDialogShown = false;
                          _backupGuard.setExportActive(false);
                  _backupGuard.setDialogShown(false);
                  Navigator.of(context, rootNavigator: true).pop();
                }
              },
            );
        closeDialog();
        return outcome;
      } catch (_) {
        // Erro/cancelamento no meio: o diálogo de progresso fecha,
        // senão fica preso na tela com o aviso atrás dele.
        closeDialog();
        rethrow;
      }
    }

    void showOutcome(BackupExportOutcome outcome) {
      if (!mounted || !current()) return;
      touch();
      // A verdade do que aconteceu: folha fechada sem enviar não
      // é "Backup criado.".
      _showSnack(
        tr(switch (outcome) {
          BackupExportOutcome.savedToDevice =>
            'Backup salvo no dispositivo.',
          BackupExportOutcome.shared => 'Backup criado.',
          BackupExportOutcome.shareDismissed =>
            'Compartilhamento cancelado. O backup não foi enviado.',
        }),
      );
    }


    // Backup em lote/partes direto e retomável: caminho principal
    // da nota grande, decidido pelo preflight antes de gravar —
    // não mais só a adaptação depois do erro. Partes gravadas
    // direto no destino escolhido, sem temporário, uma por vez
    // com pausa para mover/compartilhar a parte e liberar a cota
    // antes da próxima. O estado do lote é persistido antes da
    // primeira parte e a cada parte conferida: fechar o
    // aplicativo ou parar entre partes retoma de onde parou, sem
    // refazer parte pronta; parte interrompida no meio não é
    // marcada e a retomada refaz só ela.
    Future<void> runBatch({
      BackupBatchState? resume,
      BackupPreflight? preflightInfo,
    }) async {
      final service = ref.read(backupServiceProvider);
      const store = BackupBatchStateStore();
      BackupBatchState state;
      if (resume != null) {
        state = resume;
        final done = state.completedIndexes.length;
        final next = state.nextPart;
        final proceed = await showDialog<bool>(
          context: context,
          builder: (context) => StandardDialog(
            icon: Icons.layers_outlined,
            title: Text(tr('Continuar backup em partes')),
            content: Text(
              '${tr('Este lote já tem')} $done ${tr('de')} '
              '${state.parts.length} ${tr('partes prontas')}. '
              '${tr('A próxima é a parte')} ${next?.index} '
              '${tr('de')} ${state.parts.length} '
              '(${tr('aproximadamente')} '
              '${formatBytes(next?.estimatedBytes ?? 0)}). '
              '${tr('As partes prontas não serão refeitas.')}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr('Agora não')),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(Icons.play_arrow_outlined),
                label: Text(tr('Continuar')),
              ),
            ],
          ),
        );
        if (proceed != true || !mounted) return;
      } else {
        BackupBatchPlan plan;
        try {
          plan = await service.planBatchExport(
            conversation.id,
            freeBytes: preflightInfo?.freeBytes,
            allocatableBytes: preflightInfo?.allocatableBytes,
          );
        } catch (error) {
          if (mounted) {
            _showSnack(tr('Não foi possível criar o backup: $error'));
          }
          return;
        }
        if (!mounted) return;
        state = BackupBatchState.fromPlan(
          conversationId: conversation.id,
          plan: plan,
        );
        final oversized = [
          for (final part in plan.parts) ...part.oversizedNames,
        ];
        final start = await showDialog<bool>(
          context: context,
          builder: (context) => StandardDialog(
            icon: Icons.backup_outlined,
            title: Text(tr('Backup em partes')),
            content: Text(
              '${preflightInfo == null ? '' : '${tr('A nota tem aproximadamente')} ${formatBytes(preflightInfo.estimatedBytes)} ${tr('e o Android libera aproximadamente')} ${formatBytes(preflightInfo.releasedBytes ?? 0)} ${tr('para o aplicativo neste volume, então ela não cabe inteira de uma vez.')}\n\n'}'
              '${tr('A nota será dividida em')} ${plan.parts.length} '
              '${tr('partes de até aproximadamente')} '
              '${formatBytes(plan.budgetBytes)}, '
              '${tr('o espaço que o Android libera para o aplicativo '
                  'agora, com margem. Cada parte é um ZIP de backup '
                  'válido gravado direto no destino; entre uma parte '
                  'e outra você pode mover ou compartilhar a parte '
                  'gerada e liberar espaço antes da próxima. Se '
                  'parar ou fechar o aplicativo, o lote continua de '
                  'onde parou. Para restaurar, escolha as partes uma '
                  'por vez, em qualquer ordem: elas recompõem a '
                  'mesma nota, sem duplicar.')}'
              '${oversized.isEmpty ? '' : '\n${tr('Atenção: esta anotação é maior que o espaço liberado e forma uma parte sozinha; ela pode não caber neste volume')}: ${oversized.join(', ')}.'}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr('Cancelar')),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(Icons.play_arrow_outlined),
                label: Text(tr('Começar')),
              ),
            ],
          ),
        );
        if (start != true || !mounted) return;
        await store.save(state);
      }

      final plan = state.toPlan();
      var generated = state.completedIndexes.length;
      for (final part in plan.parts) {
        if (!mounted) return;
        if (state.completedIndexes.contains(part.index)) continue;
        final partChoice = await showDialog<bool>(
          context: context,
          builder: (context) => StandardDialog(
            icon: Icons.layers_outlined,
            title: Text(
              '${tr('Parte')} ${part.index} ${tr('de')} ${part.total}',
            ),
            content: Text(
              '${tr('Tamanho aproximado desta parte')}: '
              '${formatBytes(part.estimatedBytes)}.\n'
              '${tr('Ela será gravada direto no destino que você '
                  'escolher, sem arquivo temporário.')}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr('Parar por aqui')),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(Icons.save_alt_outlined),
                label: Text(tr('Salvar no dispositivo')),
              ),
            ],
          ),
        );
        if (partChoice != true || !mounted) break;
        String? partUri;
        try {
          partUri = await service.pickSaveDestination(
            fileName: part.fileName,
          );
        } catch (error) {
          if (mounted) {
            _showSnack(
              tr(
                'Não foi possível abrir o gerenciador de arquivos: '
                '$error',
              ),
            );
          }
          break;
        }
        if (!mounted) return;
        if (partUri == null) break;
        // Pausa entre partes/seletor podem ter derrubado a chave
        // da nota protegida: pedir de novo antes de gravar a
        // parte, nunca deixar a exportação recusar sem pedido.
        if (!await ensureUnlocked()) {
          await service.discardPickedDestination(partUri);
          break;
        }
        try {
          final outcome = await runExport(
            BackupDestination.saveToDevice,
            partUri,
            directOnly: true,
            batchPlan: plan,
            batchPartIndex: part.index,
          );
          // Conferência da parte sem reler gigabytes: cada bloco
          // só é confirmado pelo lado nativo depois de gravado, o
          // fechamento do fluxo não deu erro e o total confirmado
          // chegou ao fim. O CRC de cada entrada já vai calculado
          // pelo escritor do ZIP.
          if (outcome != BackupExportOutcome.savedToDevice ||
              _backupSaveDone <= 0) {
            throw const BackupExportException(
              'A parte não foi conferida no destino.',
            );
          }
          state = state.copyWith(
            completedIndexes: {...state.completedIndexes, part.index},
            destinationKind: 'saveToDevice',
            lastDestinationUri: partUri,
          );
          await store.save(state);
          generated = state.completedIndexes.length;
        } on BackupCancelled {
          if (mounted) _showSnack(tr('Backup cancelado.'));
          break;
        } catch (error) {
          if (mounted) {
            _showSnack(tr('Não foi possível criar o backup: $error'));
          }
          break;
        }
        if (!mounted) return;
        if (state.nextPart != null) {
          final proceed = await showDialog<bool>(
            context: context,
            builder: (context) => StandardDialog(
              icon: Icons.check_circle_outline,
              title: Text(
                '${tr('Parte')} ${part.index} ${tr('de')} '
                '${part.total} ${tr('pronta')}',
              ),
              content: Text(
                tr(
                  'Mova ou compartilhe esta parte e apague a cópia '
                  'deste aparelho, se houver, para liberar espaço '
                  'antes da próxima. As partes já geradas não se '
                  'perdem se você parar por aqui: o lote continua '
                  'de onde parou.',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(tr('Parar por aqui')),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, true),
                  icon: const Icon(Icons.play_arrow_outlined),
                  label: Text(tr('Continuar')),
                ),
              ],
            ),
          );
          if (proceed != true || !mounted) break;
        }
      }
      if (state.isComplete) {
        await store.clear(conversation.id);
        if (mounted) {
          _showSnack(
            '${tr('Backup em partes')}: ${plan.parts.length} '
            '${tr('de')} ${plan.parts.length} '
            '${tr('partes geradas')}.',
          );
        }
      } else if (mounted && generated > 0) {
        _showSnack(
          '${tr('Backup em partes')}: $generated ${tr('de')} '
          '${plan.parts.length} ${tr('partes geradas')}. '
          '${tr('Ao fazer backup desta nota de novo, dá para '
              'continuar o lote de onde parou.')}',
        );
      }
    }

    Future<void> offerBatch(String reason) async {
      if (!mounted) return;
      final batch = await showDialog<bool>(
        context: context,
        builder: (context) => StandardDialog(
          icon: Icons.backup_outlined,
          title: Text(tr('Backup em partes')),
          content: Text(
            '$reason\n\n'
            '${tr('Dá para fazer o backup em partes: a nota é '
                'dividida em partes numeradas que cabem no espaço '
                'liberado, geradas uma por vez, e as partes '
                'recompõem a mesma nota ao restaurar, em qualquer '
                'ordem.')}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Cancelar')),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.layers_outlined),
              label: Text(tr('Fazer em partes')),
            ),
          ],
        ),
      );
      if (batch == true && mounted) await runBatch();
    }

    // A ida ao seletor pode ter derrubado a chave (background
    // além da janela de graça): reconferir antes de gravar.
    if (!await ensureUnlocked()) {
      if (saveUri != null) {
        await ref
            .read(backupServiceProvider)
            .discardPickedDestination(saveUri);
      }
      return;
    }

    // Lote em andamento desta nota: oferecer continuar de onde
    // parou ou começar outro, antes de qualquer gravação nova.
    const batchStore = BackupBatchStateStore();
    final savedBatch = await batchStore.load(conversation.id);
    if (!mounted) return;
    if (savedBatch != null && !savedBatch.isComplete) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => StandardDialog(
          icon: Icons.layers_outlined,
          title: Text(tr('Backup em partes em andamento')),
          content: Text(
            '${tr('Esta nota tem um backup em partes com')} '
            '${savedBatch.completedIndexes.length} ${tr('de')} '
            '${savedBatch.parts.length} ${tr('partes prontas')}. '
            '${tr('Continuar não refaz as partes prontas; começar '
                'outro descarta este lote.')}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('Cancelar')),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, 'new'),
              icon: const Icon(Icons.restart_alt_outlined),
              label: Text(tr('Começar outro')),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, 'resume'),
              icon: const Icon(Icons.play_arrow_outlined),
              label: Text(tr('Continuar o lote')),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == 'resume') {
        if (saveUri != null) {
          await ref
              .read(backupServiceProvider)
              .discardPickedDestination(saveUri);
        }
        await runBatch(resume: savedBatch);
        return;
      }
      if (choice != 'new') {
        if (saveUri != null) {
          await ref
              .read(backupServiceProvider)
              .discardPickedDestination(saveUri);
        }
        _showSnack(tr('Backup cancelado.'));
        return;
      }
      await batchStore.clear(conversation.id);
      if (!mounted) return;
    }

    // Preflight instantâneo: tamanho da nota pelo banco, cota e
    // alocável pelo Android, decisão de primeira — sem gravar
    // gigabytes numa tentativa condenada para só então adaptar.
    final preflight = await ref
        .read(backupServiceProvider)
        .preflight(
          conversation.id,
          destination: destination,
          saveUri: saveUri,
        );
    if (!mounted) return;
    var exportDestination = destination;
    if (preflight.path == BackupPath.batch) {
      if (destination == BackupDestination.saveToDevice) {
        // Não cabe inteira: plano em partes já aberto. O documento
        // vazio do seletor é descartado; cada parte escolhe o seu.
        if (saveUri != null) {
          await ref
              .read(backupServiceProvider)
              .discardPickedDestination(saveUri);
        }
        if (!mounted) return;
        await runBatch(preflightInfo: preflight);
        return;
      }
      // Compartilhar acima da cota: aviso imediato, sem gerar
      // nada antes, com salvar direto (quando cabe no alocável)
      // ou fazer em partes.
      final canDirect =
          preflight.allocatableBytes != null &&
          preflight.estimatedBytes <= preflight.allocatableBytes!;
      final shareChoice = await showDialog<String>(
        context: context,
        builder: (context) => StandardDialog(
          icon: Icons.backup_outlined,
          title: Text(tr('Backup grande demais para compartilhar')),
          content: Text(
            '${tr('A nota tem aproximadamente')} '
            '${formatBytes(preflight.estimatedBytes)} '
            '${tr('e o Android libera aproximadamente')} '
            '${formatBytes(preflight.releasedBytes ?? 0)} '
            '${tr('para o aplicativo neste volume. Para '
                'compartilhar, o backup precisa ser gerado dentro '
                'do aplicativo, e ele não cabe inteiro de uma vez.')}'
            '${canDirect ? ' ${tr('Salvando no dispositivo, ele é gravado direto no destino, sem ocupar esse espaço.')}' : ''}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('Cancelar')),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, 'batch'),
              icon: const Icon(Icons.layers_outlined),
              label: Text(tr('Fazer em partes')),
            ),
            if (canDirect)
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, 'save'),
                icon: const Icon(Icons.save_alt_outlined),
                label: Text(tr('Salvar no dispositivo')),
              ),
          ],
        ),
      );
      if (!mounted) return;
      if (shareChoice == 'batch') {
        await runBatch(preflightInfo: preflight);
        return;
      }
      if (shareChoice != 'save') {
        _showSnack(tr('Backup cancelado.'));
        return;
      }
      try {
        saveUri = await ref
            .read(backupServiceProvider)
            .pickSaveDestination();
      } catch (error) {
        if (mounted) {
          _showSnack(
            tr('Não foi possível abrir o gerenciador de arquivos: $error'),
          );
        }
        return;
      }
      if (!mounted) return;
      if (saveUri == null) {
        _showSnack(tr('Backup cancelado.'));
        return;
      }
      // Direto primeiro com reserva temporária se o provedor
      // recusar abrir: directOnly fica falso de propósito.
      exportDestination = BackupDestination.saveToDevice;
    }
    // BackupPath.direct: sem diálogo de confirmação — direto é o
    // caminho normal ao salvar, e a fase aparece no progresso.

    try {
      showOutcome(
        await runExport(exportDestination, saveUri),
      );
    } on BackupDirectWriteException catch (e) {
      // Escrita direta recusada por espaço/cota mesmo depois do
      // pedido de alocação: aviso com o caminho em partes.
      if (e.isSpace) {
        await offerBatch(tr('Não foi possível criar o backup: $e'));
      } else if (mounted) {
        _showSnack(tr('Não foi possível criar o backup: $e'));
      }
    } on BackupSpaceLimitException catch (e) {
      // Compartilhar bateu no limite e escrita direta não existe
      // para a folha do sistema: aviso claro com o caminho —
      // salvar direto no dispositivo, se o usuário quiser. Nunca
      // trocar de destino sem ele saber.
      if (!mounted) return;
      final shareChoice = await showDialog<String>(
        context: context,
        builder: (context) => StandardDialog(
          icon: Icons.backup_outlined,
          title: Text(tr('Backup grande demais para compartilhar')),
          content: Text(
            '${tr('Para compartilhar, o backup precisa ser gerado '
                'dentro do aplicativo, e ele tem aproximadamente')} '
            '${formatBytes(e.requiredBytes)}'
            '${e.freeBytes >= 0 ? ', ${tr('e há')} ${formatBytes(e.freeBytes)} ${tr('livres para o aplicativo')}' : ''}. '
            '${tr('Salvando no dispositivo, ele é gravado direto '
                'no destino, sem ocupar esse espaço.')}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('Cancelar')),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, 'batch'),
              icon: const Icon(Icons.layers_outlined),
              label: Text(tr('Fazer em partes')),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, 'save'),
              icon: const Icon(Icons.save_alt_outlined),
              label: Text(tr('Salvar no dispositivo')),
            ),
          ],
        ),
      );
      if (shareChoice == 'batch' && mounted) {
        await runBatch();
        return;
      }
      if (shareChoice != 'save' || !mounted) return;
      String? directUri;
      try {
        directUri = await ref
            .read(backupServiceProvider)
            .pickSaveDestination();
      } catch (error) {
        if (mounted) {
          _showSnack(
            tr('Não foi possível abrir o gerenciador de arquivos: $error'),
          );
        }
        return;
      }
      if (!mounted) return;
      if (directUri == null) {
        _showSnack(tr('Backup cancelado.'));
        return;
      }
      try {
        showOutcome(
          await runExport(
            BackupDestination.saveToDevice,
            directUri,
          ),
        );
      } on BackupDirectWriteException catch (error) {
        if (error.isSpace) {
          await offerBatch(
            tr('Não foi possível criar o backup: $error'),
          );
        } else if (mounted) {
          _showSnack(tr('Não foi possível criar o backup: $error'));
        }
      } on BackupCancelled {
        if (mounted) _showSnack(tr('Backup cancelado.'));
      } catch (error) {
        if (mounted) {
          _showSnack(tr('Não foi possível criar o backup: $error'));
        }
      }
    } on BackupCancelled {
      if (mounted) _showSnack(tr('Backup cancelado.'));
    } catch (e) {
      if (mounted) _showSnack(tr('Não foi possível criar o backup: $e'));
    }
  }

  /// Opção única do ícone de restauração: o usuário só escolhe o
  /// ZIP. Backup válido do app restaura direto, sem pergunta; ZIP
  /// qualquer ou com entradas inseguras pergunta antes de criar uma
  /// nota com os arquivos dele (pastas viram envelopes).
  Future<void> _showZipImportSheet() async {
    if (_zipImportBusy) {
      _showSnack(tr('Importação em andamento. Aguarde terminar.'));
      return;
    }
    _dismissKeyboard();
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.settings_backup_restore),
                title: Text(
                  tr('Restaurar backup ou criar nota de um ZIP'),
                ),
                subtitle: Text(
                  tr(
                    'Backup válido é restaurado direto. Outro ZIP '
                    'vira uma nota: pastas viram envelopes e as '
                    'datas são preservadas.',
                  ),
                ),
                onTap: () => Navigator.pop(ctx, 'import'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    await _importZip();
  }

  /// Confirmação quando o ZIP escolhido para restaurar não é um
  /// backup válido ou contém entradas inseguras. Cancelar não
  /// cria nada.
  Future<bool> _confirmCreateNoteFromZip(ZipImportProblem problem) async {
    final unsafe = problem == ZipImportProblem.unsafeEntries;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.archive_outlined,
        title: Text(
          tr(
            unsafe
                ? 'Este ZIP contém entradas inseguras'
                : 'Este ZIP não é um backup válido',
          ),
        ),
        content: Text(
          tr(
            unsafe
                ? 'O arquivo contém caminhos ou entradas inseguras. '
                      'Nada será escrito fora da biblioteca: caminhos '
                      'perigosos serão ajustados e links simbólicos '
                      'serão ignorados. Deseja criar uma nota com os '
                      'arquivos dele? As pastas viram envelopes e as '
                      'datas dos arquivos são preservadas.'
                : 'O arquivo escolhido não é um backup válido do '
                      'Envelo Notes. Deseja criar uma nota com os '
                      'arquivos dele? As pastas viram envelopes e as '
                      'datas dos arquivos são preservadas.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Criar nota')),
          ),
        ],
      ),
    );
    return confirm == true;
  }

  /// Importação unificada de ZIP, com aviso de carregamento do
  /// início ao fim do trabalho:
  ///
  /// - A pílula nasce ANTES de abrir o seletor, imediata (sem o
  ///   anti-flicker de 300 ms), com botão de cancelar. O ZIP é
  ///   aberto em fluxo pelo documento do sistema (SAF), sem copiar
  ///   o arquivo inteiro para o cache — era essa cópia do
  ///   file_picker que batia na cota com ENOSPC. O preflight de
  ///   espaço decide antes de extrair qualquer byte de mídia.
  /// - Análise/validação do ZIP (estrutura, manifesto) roda sob a
  ///   mesma pílula, só com spinner e rótulo; quando uma fase sabe
  ///   o total, o progresso vira "N de M" monotônico (fases em
  ///   sequência somam na mesma barra, nunca reiniciam).
  /// - Se precisar perguntar (ZIP que não é backup válido ou tem
  ///   entradas inseguras), a pílula morre antes do diálogo —
  ///   esperar o usuário não é carregamento — e renasce imediata
  ///   na confirmação, cobrindo a extração/importação. Recusar,
  ///   cancelar o seletor, erro e sucesso liberam o token.
  Future<void> _importZip() async {
    if (_zipImportBusy) {
      _showSnack(tr('Importação em andamento. Aguarde terminar.'));
      return;
    }
    _zipImportBusy = true;
    var creatingNote = false;
    var pickedFile = false;
    var importCancelled = false;
    PickedZip? pickedZip;
    BackgroundLoadingTask? beginLoading() => BackgroundLoading.begin(
      tr('Carregando dados...'),
      showImmediately: true,
      onCancel: () => importCancelled = true,
    );
    BackgroundLoadingTask? loadingTask = beginLoading();

    // Progresso por fases numa barra só: cada fase com total novo
    // (extrair, depois mover/gravar) entra depois da anterior, em
    // vez de reiniciar o "N de M". Fase sem total só troca o
    // rótulo e mantém a barra onde estava.
    var segmentBase = 0;
    var segmentTotal = 0;
    var segmentCurrent = 0;
    String? segmentMessage;
    void onProgress(BackupRestoreProgress next) {
      final task = loadingTask;
      if (task == null) return;
      if (next.total > 0) {
        if (next.current < segmentCurrent && segmentTotal > 0) {
          // O atual voltou: fase nova contando do zero (ex.:
          // extraiu N arquivos, agora move os mesmos N). O que a
          // fase anterior contou vira base, e a barra só anda
          // para a frente. Na criação da nota, extrair e gravar
          // já contam na mesma barra do serviço — o atual nunca
          // volta, então nada é somado duas vezes.
          segmentBase += segmentTotal;
          segmentCurrent = 0;
        }
        if (segmentMessage != next.message) {
          segmentMessage = next.message;
          segmentCurrent = next.current;
        } else if (next.current > segmentCurrent) {
          segmentCurrent = next.current;
        }
        segmentTotal = next.total;
        task.update(
          label: tr(next.message),
          current: segmentBase + next.current,
          total: segmentBase + next.total,
          // Arquivo único gigante: a contagem fica parada por
          // minutos; os bytes mostram o avanço real na pílula.
          progressText: next.bytesTotal > 0
              ? '${formatBytes(next.bytesDone)} ${tr('de')} '
                    '${formatBytes(next.bytesTotal)}'
              : null,
        );
      } else {
        task.update(
          label: tr(next.message),
          progressText: next.bytesTotal > 0
              ? '${formatBytes(next.bytesDone)} ${tr('de')} '
                    '${formatBytes(next.bytesTotal)}'
              : null,
        );
      }
    }

    try {
      pickedZip = await ref
          .read(backupServiceProvider)
          .pickZipForImport(
            onCopyProgress: (done, total) => onProgress(
              BackupRestoreProgress(
                message: 'Carregando dados...',
                bytesDone: done,
                bytesTotal: total,
              ),
            ),
          );
      if (pickedZip == null || !mounted) return;
      pickedFile = true;

      final result = await ref
          .read(backupServiceProvider)
          .importZip(
            pickedZip.file,
            zipName: pickedZip.name,
            isCancelled: () => importCancelled,
            onProgress: onProgress,
            fallbackTitle: tr('Nota do ZIP'),
            askBackupPassword: () async {
              // Backup protegido: senha da nota de origem antes
              // de extrair qualquer mídia. Pílula morre durante
              // a pergunta e renasce depois.
              loadingTask?.end();
              loadingTask = null;
              if (!mounted) return null;
              final result = await showPasswordUnlockDialog(
                context,
                conversationTitle: tr('Backup protegido'),
                allowSetupBiometric: false,
              );
              if (!mounted) return null;
              if (result is PasswordUnlockResultPassword) {
                creatingNote = true;
                segmentBase = 0;
                segmentTotal = 0;
                segmentCurrent = 0;
                segmentMessage = null;
                loadingTask = beginLoading();
                return result.password;
              }
              return null;
            },
            confirmCreateNote: (problem) async {
              // Esperar o usuário não é carregamento: a pílula
              // morre antes da pergunta e renasce na confirmação.
              loadingTask?.end();
              loadingTask = null;
              if (!mounted) return false;
              final confirmed = await _confirmCreateNoteFromZip(problem);
              if (confirmed && mounted) {
                creatingNote = true;
                segmentBase = 0;
                segmentTotal = 0;
                segmentCurrent = 0;
                segmentMessage = null;
                loadingTask = beginLoading();
              }
              return confirmed;
            },
          );
      if (!mounted) return;
      switch (result.outcome) {
        case ZipImportOutcome.restoredBackup:
          ref.invalidate(conversationsStreamProvider);
          _showSnack(tr('Backup restaurado como nova nota.'));
        case ZipImportOutcome.createdNote:
          ref.invalidate(conversationsStreamProvider);
          _showSnack(tr('Nota criada a partir do ZIP.'));
        case ZipImportOutcome.cancelled:
          // Cancelar = nada acontece (nenhuma nota foi criada).
          break;
      }
    } on BackupCancelled {
      if (mounted) _showSnack(tr('Restauração cancelada.'));
    } catch (e) {
      if (!mounted) return;
      final detail = e.toString().toLowerCase();
      if (e is BackupRestoreSpaceException ||
          e is BackupExportException) {
        // Erro já nomeado em português, com tamanhos e caminho.
        _showSnack(tr('$e'));
      } else if (!pickedFile) {
        _showSnack(tr('Não foi possível abrir o seletor de arquivos.'));
      } else if (detail.contains('password') ||
          detail.contains('encrypt') ||
          detail.contains('protegido por senha')) {
        // ZIP protegido por senha: erro claro, sem o texto cru do
        // decodificador.
        _showSnack(
          tr(
            'Este ZIP está protegido por senha e não pode ser '
            'importado.',
          ),
        );
      } else {
        _showSnack(
          tr(
            creatingNote
                ? 'Não foi possível criar a nota do ZIP: $e'
                : 'Não foi possível restaurar o backup: $e',
          ),
        );
      }
    } finally {
      loadingTask?.end();
      _zipImportBusy = false;
      await pickedZip?.close();
    }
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

  /// Menu ⋮ da tela principal em dois níveis (bottom sheet):
  /// nível 1 só tem "Ordenar" e "Exibir"; tocar numa delas mostra as
  /// opções daquela escolha, cada uma com seu ícone e um check na atual.
  /// Bottom sheet em vez de SubmenuButton/MenuAnchor: o app já usa
  /// bottom sheet para as ações da nota (_showActionsSheet), o
  /// submenu aninhado dentro de PopupMenuButton tem comportamento de
  /// foco/posicionamento frágil em toque, e a folha é testável com
  /// bombeamento fixo de quadros. Textos e ações são os mesmos de antes;
  /// só a apresentação mudou.
  Future<void> _showViewSortSheet() async {
    final settings = ref.read(settingsProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final sortOptions = <({
      ConversationSort value,
      String label,
      IconData icon,
    })>[
      (
        value: ConversationSort.activity,
        label: tr('Por atividade'),
        icon: Icons.history,
      ),
      (
        value: ConversationSort.title,
        label: tr('Por título'),
        icon: Icons.sort_by_alpha,
      ),
      (
        value: ConversationSort.created,
        label: tr('Por criação'),
        icon: Icons.calendar_today,
      ),
    ];
    final modeOptions = <({
      ConversationListMode value,
      String label,
      IconData icon,
    })>[
      (
        value: ConversationListMode.list,
        label: tr('Lista'),
        icon: Icons.view_list,
      ),
      (
        value: ConversationListMode.grid,
        label: tr('Grade'),
        icon: Icons.grid_view,
      ),
      (
        value: ConversationListMode.details,
        label: tr('Detalhes'),
        icon: Icons.article_outlined,
      ),
    ];

    String? level; // null = raiz ("Ordenar"/"Exibir"); 'sort' | 'mode'.
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
    showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          Widget optionTile({
            required String label,
            required IconData icon,
            required bool selected,
            required VoidCallback onTap,
          }) {
            return ListTile(
              leading: Icon(icon),
              title: Text(label),
              trailing: selected ? const Icon(Icons.check) : null,
              onTap: onTap,
            );
          }

          return SafeArea(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (level == null) ...[
                    ListTile(
                      leading: const Icon(Icons.sort),
                      title: Text(tr('Ordenar')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => setSheetState(() => level = 'sort'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.visibility_outlined),
                      title: Text(tr('Exibir')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => setSheetState(() => level = 'mode'),
                    ),
                  ] else ...[
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.arrow_back),
                          tooltip: tr('Voltar'),
                          onPressed: () =>
                              setSheetState(() => level = null),
                        ),
                        Expanded(
                          child: Text(
                            level == 'sort' ? tr('Ordenar') : tr('Exibir'),
                            style: Theme.of(ctx).textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    if (level == 'sort')
                      for (final option in sortOptions)
                        optionTile(
                          label: option.label,
                          icon: option.icon,
                          selected:
                              settings.conversationSort == option.value,
                          onTap: () {
                            settingsNotifier.update(
                              settings.copyWith(
                                conversationSort: option.value,
                              ),
                            );
                            Navigator.pop(ctx);
                          },
                        )
                    else
                      for (final option in modeOptions)
                        optionTile(
                          label: option.label,
                          icon: option.icon,
                          selected:
                              settings.conversationListMode == option.value,
                          onTap: () {
                            settingsNotifier.update(
                              settings.copyWith(
                                conversationListMode: option.value,
                              ),
                            );
                            Navigator.pop(ctx);
                          },
                        ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height && size.width >= 560;
    final fontScale = MediaQuery.textScalerOf(context).scale(1);
    // Altura de sempre até a fonte máxima do app (1,5: 48 na
    // horizontal, padrão na vertical); acima disso cresce para
    // título e campo de busca não cortarem na vertical.
    final double? toolbarHeight = isLandscape
        ? (fontScale <= 1.5 ? 48 : 32 * fontScale)
        : (fontScale <= 1.5 ? null : 36 * fontScale);
    if (!_searching) {
      return AppBar(
        toolbarHeight: toolbarHeight,
        title: const Text('Envelo Notes'),
        actions: [
          IconButton(
            icon: const Icon(Icons.more_vert),
            tooltip: tr('Visualizar e ordenar'),
            onPressed: _showViewSortSheet,
          ),
          IconButton(
            icon: const Icon(Icons.restore),
            tooltip: tr('Restaurar backup ou criar nota de um ZIP'),
            onPressed: _showZipImportSheet,
          ),
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: tr('Buscar nota'),
            onPressed: _openSearch,
          ),
        ],
      );
    }

    return AppBar(
      toolbarHeight: toolbarHeight,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        tooltip: tr('Fechar busca'),
        onPressed: _closeSearch,
      ),
      title: TextField(
        controller: _searchController,
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: tr('Buscar nota'),
          border: InputBorder.none,
        ),
        onChanged: (value) => setState(() => _query = value),
      ),
      actions: [
        if (_query.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: tr('Limpar'),
            onPressed: _clearQuery,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final summariesAsync = ref.watch(conversationSummariesProvider);
    final (conversationSort, conversationListMode) = ref.watch(
      settingsProvider.select(
        (s) => (s.conversationSort, s.conversationListMode),
      ),
    );

    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searching) _closeSearch();
      },
      child: Stack(
        children: [
          Scaffold(
            appBar: _buildAppBar(),
            body: Focus(
              focusNode: _blankFocus,
              child: summariesAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) {
                debugPrint('Falha ao carregar notas: $error');
                return AppStateView(
                  icon: Icons.cloud_off_outlined,
                  title: tr('Não foi possível carregar as notas'),
                  message: tr('Verifique e tente novamente.'),
                  isError: true,
                  action: FilledButton.tonalIcon(
                    onPressed: () =>
                        ref.invalidate(conversationSummariesProvider),
                    icon: const Icon(Icons.refresh),
                    label: Text(tr('Tentar novamente')),
                  ),
                );
              },
              data: (all) {
                if (all.isEmpty) {
                  return AppStateView(
                    icon: Icons.forum_outlined,
                    title: tr('Ainda não há notas'),
                    message:
                        tr('Crie uma nota para começar a guardar suas anotações.'),
                    action: FilledButton.icon(
                      onPressed: _createConversation,
                      icon: const Icon(Icons.add),
                      label: Text(tr('Criar nota')),
                    ),
                  );
                }
                // Cópia: ordenar não pode mutar a lista do provider.
                final conversations = [..._filter(all)];
                conversations.sort((a, b) {
                  final ap = a.conversation.fixadaEm;
                  final bp = b.conversation.fixadaEm;
                  if (ap != null && bp == null) return -1;
                  if (ap == null && bp != null) return 1;
                  if (ap != null && bp != null) {
                    final pinned = bp.compareTo(ap);
                    if (pinned != 0) return pinned;
                  }
                  switch (conversationSort) {
                    case ConversationSort.title:
                      return a.conversation.tituloExibido.toLowerCase().compareTo(
                        b.conversation.tituloExibido.toLowerCase(),
                      );
                    case ConversationSort.created:
                      return b.conversation.criadoEm.compareTo(
                        a.conversation.criadoEm,
                      );
                    case ConversationSort.activity:
                      return b.conversation.atualizadoEm.compareTo(
                        a.conversation.atualizadoEm,
                      );
                  }
                });
                if (conversations.isEmpty) {
                  return AppStateView(
                    icon: Icons.search_off,
                    title: tr('Nenhuma nota encontrada'),
                    message: tr('Tente buscar por outro título.'),
                    action: _query.isEmpty
                        ? null
                        : TextButton.icon(
                            onPressed: _clearQuery,
                            icon: const Icon(Icons.close),
                            label: Text(tr('Limpar busca')),
                          ),
                  );
                }
                if (conversationListMode ==
                    ConversationListMode.grid) {
                  final size = MediaQuery.sizeOf(context);
                  final isLandscape =
                      size.width > size.height && size.width >= 560;
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      // Horizontal: mais colunas para usar a largura
                      // sem esticar os cartões.
                      crossAxisCount: isLandscape
                          ? (size.width / 240).floor().clamp(3, 5)
                          : 2,
                      // A célula cresce em altura com o tamanho da
                      // fonte (textScaler): com proporção fixa, título
                      // + prévia estouravam a célula ("overflowed")
                      // com a fonte maior em telas estreitas. O teto
                      // acompanha além da fonte máxima do app (1,5)
                      // até 2,5, para a célula não parar de crescer
                      // justamente quando o texto continua crescendo.
                      childAspectRatio:
                          1.35 /
                          MediaQuery.textScalerOf(
                            context,
                          ).scale(1).clamp(1.0, 2.5),
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                    ),
                    itemCount: conversations.length,
                    itemBuilder: (context, index) {
                      final summary = conversations[index];
                      final c = summary.conversation;
                      return Card(
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => _openConversation(c),
                          onLongPress: () => _showActionsSheet(c),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 4, 4, 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    if (c.protegidoPorSenha)
                                      const Padding(
                                        padding: EdgeInsets.only(right: 4),
                                        child: Icon(
                                          Icons.lock_outline,
                                          size: 18,
                                        ),
                                      ),
                                    Expanded(
                                      child: Text(
                                        c.tituloExibido,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleMedium,
                                      ),
                                    ),
                                    if (c.fixadaEm != null)
                                      const Icon(Icons.push_pin, size: 18),
                                    PopupMenuButton<String>(
                                      onOpened: _dismissKeyboard,
                                      tooltip: tr('Opções'),
                                      icon: const Icon(
                                        Icons.more_vert,
                                        size: 20,
                                      ),
                                      padding: EdgeInsets.zero,
                                      onSelected: (v) => _runAction(v, c),
                                      itemBuilder: (_) => [
                                        for (final a in _actionsFor(c))
                                          PopupMenuItem(
                                            value: a.value,
                                            child: ListTile(
                                              leading: Icon(a.icon),
                                              title: Text(a.label),
                                              contentPadding: EdgeInsets.zero,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                                const Spacer(),
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child:
                                      !c.protegidoPorSenha &&
                                          summary.lastMessage != null &&
                                          summary.lastMessage!.tipo !=
                                              MessageType.texto
                                      ? _GridFilePreview(
                                          message: summary.lastMessage!,
                                        )
                                      : !c.protegidoPorSenha &&
                                          summary.lastPreview != null &&
                                          hasStructuredContent(
                                            summary.lastPreview!,
                                          )
                                      ? IgnorePointer(
                                          child: ClipRect(
                                            child: SizedBox(
                                              // Sem FittedBox: encolher a
                                              // prévia desfazia o tamanho
                                              // de fonte escolhido. A
                                              // janela da prévia cresce
                                              // com a fonte e o excesso
                                              // é recortado, como as
                                              // reticências do texto.
                                              height:
                                                  64 *
                                                  MediaQuery.textScalerOf(
                                                    context,
                                                  ).scale(1).clamp(1.0, 2.5),
                                              width: double.infinity,
                                              child: OverflowBox(
                                                alignment: Alignment.topLeft,
                                                minHeight: 0,
                                                maxHeight: double.infinity,
                                                child: StructuredTextView(
                                                  text: summary.lastPreview!,
                                                  style: const TextStyle(
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        )
                                      : Text(
                                          c.protegidoPorSenha
                                              ? tr('Conteúdo protegido')
                                              : summary
                                                        .lastPreview
                                                        ?.isNotEmpty ==
                                                    true
                                              ? summary.lastPreview!
                                              : tr(
                                                  '${summary.messageCount} anotações',
                                                ),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  );
                }
                final size = MediaQuery.sizeOf(context);
                final isLandscape =
                    size.width > size.height && size.width >= 560;
                Widget tileAt(int index) {
                    final summary = conversations[index];
                    final c = summary.conversation;
                    return _ConversationTile(
                      conversation: c,
                      summary: summary,
                      detailsMode:
                          conversationListMode ==
                          ConversationListMode.details,
                      // Na horizontal a célula tem altura fixa:
                      // título longo em várias linhas estouraria.
                      singleLineTitle: isLandscape,
                      onOpen: _openConversation,
                      onMenuOpened: _dismissKeyboard,
                      onLongPress: () => _showActionsSheet(c),
                      onRename: _renameConversation,
                      onDelete: _deleteConversation,
                      onProtect: _protectConversation,
                      onChangePassword: _changeConversationPassword,
                      onUnprotect: _unprotectConversation,
                      onBiometric: _onBiometricPressed,
                      onBackup: _backupConversation,
                      onTogglePin: (conversation) async {
                        await ref
                            .read(conversationRepositoryProvider)
                            .togglePinned(
                              conversation.id,
                              conversation.fixadaEm == null,
                            );
                      },
                    );
                }

                // Horizontal: lista e detalhes em duas colunas,
                // para a largura não virar linhas esticadas.
                if (isLandscape) {
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 88),
                    gridDelegate:
                        SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          // A altura acompanha a fonte: fixa, título
                          // + subtítulo estouravam com fonte maior.
                          // O teto vai além da fonte máxima do app
                          // (1,5) até 2,5, sem parar de acompanhar.
                          mainAxisExtent:
                              (conversationListMode ==
                                          ConversationListMode.details
                                      ? 88
                                      : 72) *
                                  MediaQuery.textScalerOf(context)
                                      .scale(1)
                                      .clamp(1.0, 2.5),
                          crossAxisSpacing: 8,
                        ),
                    itemCount: conversations.length,
                    itemBuilder: (context, index) => tileAt(index),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: conversations.length,
                  itemBuilder: (context, index) => tileAt(index),
                );
              },
              ),
            ),
            floatingActionButton: _searching
                ? null
                : FloatingActionButton(
                    heroTag: null,
                    onPressed: _createConversation,
                    tooltip: tr('Nova nota'),
                    child: const Icon(Icons.add),
                  ),
          ),
        ],
      ),
    );
  }
}

class _ConversationTile extends StatelessWidget {
  final Conversation conversation;
  final ConversationSummary summary;
  final bool detailsMode;
  final bool singleLineTitle;
  final Future<void> Function(Conversation) onOpen;
  final VoidCallback onMenuOpened;
  final VoidCallback onLongPress;
  final void Function(String id, String titulo) onRename;
  final void Function(String id, String titulo) onDelete;
  final Future<void> Function(Conversation) onProtect;
  final Future<void> Function(Conversation) onChangePassword;
  final Future<void> Function(Conversation) onUnprotect;
  final Future<void> Function(Conversation) onBiometric;
  final Future<void> Function(Conversation) onBackup;
  final Future<void> Function(Conversation) onTogglePin;

  const _ConversationTile({
    required this.conversation,
    required this.summary,
    required this.detailsMode,
    this.singleLineTitle = false,
    required this.onOpen,
    required this.onMenuOpened,
    required this.onLongPress,
    required this.onRename,
    required this.onDelete,
    required this.onProtect,
    required this.onChangePassword,
    required this.onUnprotect,
    required this.onBiometric,
    required this.onBackup,
    required this.onTogglePin,
  });

  @override
  Widget build(BuildContext context) {
    final protected = conversation.protegidoPorSenha;
    // Bug 3: se há anotações mas a prévia está vazia, não dizer
    // "Sem anotações" — mostrar só a contagem.
    // Detalhes mostra também o tamanho total atual da nota.
    final sizeLabel = formatBytes(summary.totalBytes);
    final subtitle = protected
        ? detailsMode
              ? '${tr('Conteúdo protegido')} · $sizeLabel'
              : tr('Conteúdo protegido')
        : detailsMode
        ? summary.messageCount == 0
              ? '${tr('Sem anotações')} · $sizeLabel'
              : '${summary.messageCount} ${summary.messageCount == 1 ? tr('anotação') : tr('anotações')} · $sizeLabel'
        : formatDate(conversation.atualizadoEm);
    // Detalhes: ícone + formato da última anotação, pra todos os
    // tipos (texto, lista, tabela e arquivos).
    final last = summary.lastMessage;
    final (formatIcon, formatLabel) = protected || last == null
        ? (null, null)
        : switch (last.tipo) {
            MessageType.texto =>
              isChecklistText(summary.lastPreview ?? '')
                  ? (Icons.checklist_outlined, tr('Lista de tarefas'))
                  : isTableText(summary.lastPreview ?? '')
                  ? (Icons.table_chart_outlined, tr('Tabela'))
                  : (Icons.notes_outlined, tr('Texto')),
            MessageType.imagem => (Icons.image_outlined, tr('Foto')),
            MessageType.video => (Icons.videocam_outlined, tr('Vídeo')),
            MessageType.audio => (Icons.audiotrack_outlined, tr('Áudio')),
            MessageType.envelope => (Icons.folder_outlined, tr('Envelope')),
            MessageType.folha => (Icons.description_outlined, tr('Folha')),
            MessageType.documento => (
              Icons.insert_drive_file_outlined,
              tr('Documento'),
            ),
          };

    return ListTile(
      leading: SizedBox(
        width: 44,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Icon(protected ? Icons.lock_outline : Icons.chat_bubble_outline),
            if (conversation.fixadaEm != null)
              const Positioned(
                right: 0,
                top: 2,
                child: Icon(Icons.push_pin, size: 16),
              ),
          ],
        ),
      ),
      title: Text(
        conversation.tituloExibido,
        maxLines: singleLineTitle ? 1 : null,
        overflow: singleLineTitle ? TextOverflow.ellipsis : null,
      ),
      subtitle: detailsMode && formatIcon != null
          ? Row(
              children: [
                Icon(formatIcon, size: 16),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '$formatLabel · $subtitle',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            )
          : Text(
              subtitle,
              maxLines: detailsMode ? 2 : 1,
              overflow: TextOverflow.ellipsis,
            ),
      onTap: () => onOpen(conversation),
      onLongPress: onLongPress,
      trailing: PopupMenuButton<String>(
        onOpened: onMenuOpened,
        onSelected: (value) {
          switch (value) {
            case 'rename':
              onRename(conversation.id, conversation.tituloExibido);
            case 'delete':
              onDelete(conversation.id, conversation.tituloExibido);
            case 'protect':
              onProtect(conversation);
            case 'change':
              // BUGFIX Sprint 8: este case estava vazio e caía no
              // 'biometric' por fall-through implícito. Cada case agora
              // tem seu próprio bloco.
              onChangePassword(conversation);
            case 'biometric':
              onBiometric(conversation);
            case 'unprotect':
              onUnprotect(conversation);
            case 'backup':
              onBackup(conversation);
            case 'pin':
              onTogglePin(conversation);
          }
        },
        itemBuilder: (context) => [
          // ITEM 5 — todo item de escolha tem ícone + texto (mesmos
          // ícones do sheet de ações, `_actionsFor`).
          PopupMenuItem(
            value: 'rename',
            child: ListTile(
              leading: Icon(Icons.edit_outlined),
              title: Text(tr('Renomear')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'pin',
            child: ListTile(
              leading: Icon(
                conversation.fixadaEm == null
                    ? Icons.push_pin_outlined
                    : Icons.push_pin,
              ),
              title: Text(
                conversation.fixadaEm == null ? tr('Fixar') : 'Desafixar',
              ),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          PopupMenuItem(
            value: 'backup',
            child: ListTile(
              leading: Icon(Icons.backup_outlined),
              title: Text(tr('Fazer backup')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
          if (!protected)
            PopupMenuItem(
              value: 'protect',
              child: ListTile(
                leading: Icon(Icons.lock_outline),
                title: Text(tr('Definir senha')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
          if (protected) ...[
            PopupMenuItem(
              value: 'change',
              child: ListTile(
                leading: Icon(Icons.password),
                title: Text(tr('Trocar senha')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: 'unprotect',
              child: ListTile(
                leading: Icon(Icons.lock_open),
                title: Text(tr('Remover senha')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: 'biometric',
              child: ListTile(
                leading: Icon(Icons.fingerprint),
                title: Text(tr('Biometria')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ],
          PopupMenuItem(
            value: 'delete',
            child: ListTile(
              leading: Icon(Icons.delete_outline),
              title: Text(tr('Excluir')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ],
      ),
    );
  }

}

/// Prévia da grade quando a última anotação é arquivo: foto e
/// folha mostram a imagem; os outros tipos, o ícone do tipo.
class _GridFilePreview extends ConsumerWidget {
  final Message message;
  const _GridFilePreview({required this.message});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    Widget framed(Widget child) => ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(height: 64, width: double.infinity, child: child),
    );
    switch (message.tipo) {
      case MessageType.folha:
        return framed(
          Align(
            alignment: Alignment.topLeft,
            child: FolhaThumbnail(message: message, width: 52, height: 64),
          ),
        );
      case MessageType.imagem:
        final path = message.arquivoPath;
        if (path == null) break;
        return framed(
          FutureBuilder<File>(
            future: ref.read(mediaStorageProvider).resolve(path),
            builder: (context, snap) => snap.hasData
                ? MediaFileImage(
                    snap.data!,
                    fit: BoxFit.cover,
                    cacheWidth: 300,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.image_outlined, size: 40),
                  )
                : const SizedBox.shrink(),
          ),
        );
      default:
        break;
    }
    final (icon, label) = switch (message.tipo) {
      MessageType.video => (Icons.videocam_outlined, tr('Vídeo')),
      MessageType.audio => (Icons.audiotrack_outlined, tr('Áudio')),
      MessageType.envelope => (Icons.folder_outlined, tr('Envelope')),
      MessageType.folha => (Icons.description_outlined, tr('Folha')),
      MessageType.imagem => (Icons.image_outlined, tr('Foto')),
      _ => (Icons.insert_drive_file_outlined, tr('Documento')),
    };
    return Row(
      children: [
        Icon(icon, size: 40, color: scheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      ],
    );
  }
}
