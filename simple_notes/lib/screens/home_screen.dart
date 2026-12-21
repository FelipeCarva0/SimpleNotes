import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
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
import '../widgets/app_state_view.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';
import '../widgets/text_input_dialog.dart';
import '../utils/format.dart';
import '../l10n/translations.dart';
import '../widgets/structured_text.dart';
import '../database/tables.dart' show MessageType;
import '../folha/folha_thumbnail.dart';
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
  bool _backupCancelled = false;
  bool _backupDialogShown = false;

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
        await _renameConversation(c.id, c.titulo);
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
        await _deleteConversation(c.id, c.titulo);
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
                  c.titulo,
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
        .where((s) => normalizeText(s.conversation.titulo).contains(q))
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
        conversationTitle: conversation.titulo,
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
      conversationTitle: conversation.titulo,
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
      conversationTitle: conversation.titulo,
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
      conversationTitle: conversation.titulo,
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
          conversationTitle: conversation.titulo,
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
          conversationTitle: conversation.titulo,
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
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.backup_outlined,
        title: Text(tr('Fazer backup')),
        content: Text(
          '${tr('A mídia será exportada em claro dentro do arquivo ZIP. ')}'
          'Guarde o backup em um local seguro.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Continuar')),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    final repo = ref.read(conversationRepositoryProvider);
    if (conversation.protegidoPorSenha && !repo.isUnlocked(conversation.id)) {
      final outcome = await runUnlockFlow(
        context: context,
        conversationId: conversation.id,
        conversationTitle: conversation.titulo,
        repo: repo,
        bio: ref.read(biometricUnlockProvider),
      );
      if (!mounted) return;
      if (outcome != UnlockOutcome.unlockedByBiometric &&
          outcome != UnlockOutcome.unlockedByPassword) {
        return;
      }
    }

    _backupCurrent = 0;
    _backupTotal = 0;
    _backupCancelled = false;
    _backupDialogShown = true;
    void Function(VoidCallback)? dialogProgress;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          dialogProgress = setDialogState;
          return StandardDialog(
            icon: Icons.backup_outlined,
            title: Text(tr('Criando backup')),
            content: Text(
              _backupTotal == 0
                  ? tr('Preparando...')
                  : '$_backupCurrent ${tr('de')} $_backupTotal',
            ),
            actions: [
              TextButton(
                onPressed: () {
                  _backupCancelled = true;
                  _backupDialogShown = false;
                  Navigator.pop(dialogContext);
                },
                child: Text(tr('Cancelar')),
              ),
            ],
          );
        },
      ),
    );

    try {
      await ref
          .read(backupServiceProvider)
          .exportConversation(
            conversation.id,
            onProgress: (current, total) {
              _backupCurrent = current;
              _backupTotal = total;
              if (mounted) setState(() {});
              dialogProgress?.call(() {});
            },
            isCancelled: () => _backupCancelled,
            // ZIP pronto: fecha o diálogo antes da folha do sistema
            // (esperar o usuário nela não é carregamento).
            onPrepared: () {
              if (mounted && _backupDialogShown) {
                _backupDialogShown = false;
                Navigator.of(context, rootNavigator: true).pop();
              }
            },
          );
      if (mounted && _backupDialogShown) {
        _backupDialogShown = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
      _showSnack('Backup criado.');
    } on BackupCancelled {
      if (mounted) _showSnack('Backup cancelado.');
    } catch (e) {
      if (mounted) _showSnack(tr('Não foi possível criar o backup: $e'));
    }
  }

  Future<void> _restoreBackup() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
      withData: false,
    );
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final path = picked.files.single.path;
    if (path == null) return;

    var progress = BackupRestoreProgress(
      message: tr('Preparando restauração...'),
    );
    StateSetter? updateProgress;
    var progressDialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          updateProgress = setDialogState;
          return PopScope(
            canPop: false,
            child: StandardDialog(
              icon: Icons.settings_backup_restore,
              title: Text(tr('Restaurando backup')),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${tr('A restauração está em andamento. Não feche o aplicativo ')}'
                    'nem interrompa este processo.',
                  ),
                  const SizedBox(height: 20),
                  LinearProgressIndicator(value: progress.fraction),
                  const SizedBox(height: 12),
                  Text(tr(progress.message)),
                  if (progress.total > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${progress.current} ${tr('de')} ${progress.total}',
                      textAlign: TextAlign.end,
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );

    try {
      await ref
          .read(backupServiceProvider)
          .restoreBackup(
            File(path),
            onProgress: (next) {
              progress = next;
              updateProgress?.call(() {});
            },
          );
      if (mounted && progressDialogOpen) {
        progressDialogOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (!mounted) return;
      ref.invalidate(conversationsStreamProvider);
      _showSnack(tr('Backup restaurado como nova nota.'));
    } catch (e) {
      if (mounted && progressDialogOpen) {
        progressDialogOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (!mounted) return;
      _showSnack(tr('Não foi possível restaurar o backup: $e'));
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
    if (!_searching) {
      return AppBar(
        toolbarHeight: isLandscape ? 48 : null,
        title: const Text('Envelo Notes'),
        actions: [
          IconButton(
            icon: const Icon(Icons.more_vert),
            tooltip: tr('Visualizar e ordenar'),
            onPressed: _showViewSortSheet,
          ),
          IconButton(
            icon: const Icon(Icons.restore),
            tooltip: tr('Restaurar backup'),
            onPressed: _restoreBackup,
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
      toolbarHeight: isLandscape ? 48 : null,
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
                      return a.conversation.titulo.toLowerCase().compareTo(
                        b.conversation.titulo.toLowerCase(),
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
                      // com a fonte maior em telas estreitas. Teto
                      // para a grade não deformar.
                      childAspectRatio:
                          1.35 /
                          MediaQuery.textScalerOf(
                            context,
                          ).scale(1).clamp(1.0, 1.25),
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
                                        c.titulo,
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
                                              height: 64,
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                alignment:
                                                    Alignment.topLeft,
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
                          // A altura acompanha a fonte do sistema:
                          // fixa, título + subtítulo estouravam com
                          // fonte maior.
                          mainAxisExtent:
                              (conversationListMode ==
                                          ConversationListMode.details
                                      ? 88
                                      : 72) *
                                  MediaQuery.textScalerOf(context)
                                      .scale(1)
                                      .clamp(1.0, 1.3),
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
    final subtitle = protected
        ? tr('Conteúdo protegido')
        : detailsMode
        ? summary.messageCount == 0
              ? tr('Sem anotações')
              : '${summary.messageCount} ${summary.messageCount == 1 ? tr('anotação') : tr('anotações')}'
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
        conversation.titulo,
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
              onRename(conversation.id, conversation.titulo);
            case 'delete':
              onDelete(conversation.id, conversation.titulo);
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
                ? Image.file(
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
