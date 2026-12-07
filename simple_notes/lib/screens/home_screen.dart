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
import 'calendar_screen.dart';

/// RF06 — tela inicial: lista de todas as Conversas, com busca por título
/// (RF06.1) e o CRUD de Conversa (RF01).
///
/// Sprint 8: abertura de conversa protegida passa pelo `runUnlockFlow`,
/// que decide entre biometria e senha automaticamente (biometria primeiro
/// se houver enrolamento). Menu ⋮ ganhou "Biometria" (ativar/desativar).
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _searchController = TextEditingController();
  bool _searching = false;
  String _query = '';

  /// Anti-reentrância do handler "Biometria" (não deixa abrir dois
  /// diálogos do menu em sequência antes do primeiro fechar).
  bool _biometricBusy = false;
  int _backupCurrent = 0;
  int _backupTotal = 0;
  bool _backupCancelled = false;
  bool _backupDialogShown = false;

  @override
  void dispose() {
    _searchController.dispose();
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
  List<Conversation> _filter(List<Conversation> all) {
    final q = normalizeText(_query.trim());
    if (q.isEmpty) return all;
    return all.where((c) => normalizeText(c.titulo).contains(q)).toList();
  }

  Future<void> _createConversation() async {
    final controller = TextEditingController();
    final titulo = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Nova conversa'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Título'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Criar'),
          ),
        ],
      ),
    );

    if (titulo == null || titulo.isEmpty || !mounted) return;

    final conversation = await ref
        .read(conversationRepositoryProvider)
        .create(titulo: titulo);
    if (!mounted) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(conversationId: conversation.id),
      ),
    );
  }

  Future<void> _renameConversation(String id, String currentTitle) async {
    final controller = TextEditingController(text: currentTitle);
    final newTitle = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Renomear conversa'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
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
      builder: (context) => AlertDialog(
        title: const Text('Excluir conversa?'),
        content: Text(
          'Isso vai apagar "$titulo" e todo o seu conteúdo permanentemente.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    await ref.read(conversationRepositoryProvider).delete(id);
  }

  /// Abertura de conversa. Sprint 8: usa `runUnlockFlow` (biometria
  /// primeiro se houver enrolamento; senha como fallback).
  Future<void> _openConversation(Conversation conversation) async {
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
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(conversationId: conversation.id),
      ),
    );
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
      _showSnack('Conversa protegida.');
    } catch (e) {
      debugPrint('Erro ao proteger conversa: $e');
      _showSnack('Não foi possível proteger a conversa.');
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
      if (!mounted) return;
      ref.invalidate(messagesStreamProvider(conversation.id));
      _showSnack('Senha alterada.');
    } on StateError catch (e) {
      _showSnack(e.message);
    } catch (e) {
      debugPrint('Erro ao trocar senha: $e');
      _showSnack('Não foi possível trocar a senha.');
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
      _showSnack('Proteção removida.');
    } on StateError catch (e) {
      _showSnack(e.message);
    } catch (e) {
      debugPrint('Erro ao remover proteção: $e');
      _showSnack('Não foi possível remover a proteção.');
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
        _showSnack('Biometria não disponível neste aparelho.');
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

      final enrolled = await bio.hasEnrollment(conversation.id);
      if (!mounted) return;

      if (enrolled) {
        final confirm = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Desativar biometria?'),
            content: const Text(
              'A senha continuará funcionando para abrir esta conversa.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Desativar'),
              ),
            ],
          ),
        );
        if (confirm != true || !mounted) return;
        await bio.disable(conversation.id);
        if (!mounted) return;
        _showSnack('Biometria desativada.');
        return;
      }

      // Ativar.
      final ok = await bio.enable(conversationId: conversation.id, key: key);
      if (!mounted) return;
      _showSnack(
        ok
            ? 'Biometria ativada. Você pode desbloquear esta conversa com a digital.'
            : 'Biometria não ativada.',
      );
    } finally {
      _biometricBusy = false;
    }
  }

  Future<void> _backupConversation(Conversation conversation) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Fazer backup'),
        content: const Text(
          'A mídia será exportada em claro dentro do arquivo ZIP. '
          'Guarde o backup em um local seguro.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continuar'),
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
          return AlertDialog(
            title: const Text('Criando backup'),
            content: Text(
              _backupTotal == 0
                  ? 'Preparando...'
                  : '$_backupCurrent de $_backupTotal',
            ),
            actions: [
              TextButton(
                onPressed: () {
                  _backupCancelled = true;
                  _backupDialogShown = false;
                  Navigator.pop(dialogContext);
                },
                child: const Text('Cancelar'),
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
          );
      if (mounted && _backupDialogShown) {
        _backupDialogShown = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
      _showSnack('Backup criado.');
    } on BackupCancelled {
      if (mounted) _showSnack('Backup cancelado.');
    } catch (e) {
      if (mounted) _showSnack('Não foi possível criar o backup: $e');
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

    var progress = const BackupRestoreProgress(
      message: 'Preparando restauração...',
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
            child: AlertDialog(
              title: const Text('Restaurando backup'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'A restauração está em andamento. Não feche o aplicativo '
                    'nem interrompa este processo.',
                  ),
                  const SizedBox(height: 20),
                  LinearProgressIndicator(value: progress.fraction),
                  const SizedBox(height: 12),
                  Text(progress.message),
                  if (progress.total > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${progress.current} de ${progress.total}',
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
      _showSnack('Backup restaurado como nova conversa.');
    } catch (e) {
      if (mounted && progressDialogOpen) {
        progressDialogOpen = false;
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (!mounted) return;
      _showSnack('Não foi possível restaurar o backup: $e');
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

  PreferredSizeWidget _buildAppBar() {
    if (!_searching) {
      return AppBar(
        title: const Text('Arquivo'),
        actions: [
          IconButton(
            icon: const Icon(Icons.calendar_month_outlined),
            tooltip: 'Calendário',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CalendarScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.restore),
            tooltip: 'Restaurar backup',
            onPressed: _restoreBackup,
          ),
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: 'Buscar conversa',
            onPressed: _openSearch,
          ),
        ],
      );
    }

    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        tooltip: 'Fechar busca',
        onPressed: _closeSearch,
      ),
      title: TextField(
        controller: _searchController,
        autofocus: true,
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          hintText: 'Buscar conversa',
          border: InputBorder.none,
        ),
        onChanged: (value) => setState(() => _query = value),
      ),
      actions: [
        if (_query.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Limpar',
            onPressed: _clearQuery,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final conversationsAsync = ref.watch(conversationsStreamProvider);

    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searching) _closeSearch();
      },
      child: Stack(
        children: [
          Scaffold(
            appBar: _buildAppBar(),
            body: conversationsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) {
                debugPrint('Falha ao carregar conversas: $error');
                return AppStateView(
                  icon: Icons.cloud_off_outlined,
                  title: 'Não foi possível carregar as conversas',
                  message: 'Verifique e tente novamente.',
                  isError: true,
                  action: FilledButton.tonalIcon(
                    onPressed: () =>
                        ref.invalidate(conversationsStreamProvider),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Tentar novamente'),
                  ),
                );
              },
              data: (all) {
                if (all.isEmpty) {
                  return AppStateView(
                    icon: Icons.forum_outlined,
                    title: 'Ainda não há conversas',
                    message:
                        'Crie uma conversa para começar a guardar suas mensagens.',
                    action: FilledButton.icon(
                      onPressed: _createConversation,
                      icon: const Icon(Icons.add),
                      label: const Text('Criar conversa'),
                    ),
                  );
                }
                final conversations = _filter(all);
                if (conversations.isEmpty) {
                  return AppStateView(
                    icon: Icons.search_off,
                    title: 'Nenhuma conversa encontrada',
                    message: 'Tente buscar por outro título.',
                    action: _query.isEmpty
                        ? null
                        : TextButton.icon(
                            onPressed: _clearQuery,
                            icon: const Icon(Icons.close),
                            label: const Text('Limpar busca'),
                          ),
                  );
                }
                return ListView.builder(
                  itemCount: conversations.length,
                  itemBuilder: (context, index) {
                    final c = conversations[index];
                    return _ConversationTile(
                      conversation: c,
                      onOpen: _openConversation,
                      onRename: _renameConversation,
                      onDelete: _deleteConversation,
                      onProtect: _protectConversation,
                      onChangePassword: _changeConversationPassword,
                      onUnprotect: _unprotectConversation,
                      onBiometric: _onBiometricPressed,
                      onBackup: _backupConversation,
                    );
                  },
                );
              },
            ),
            floatingActionButton: _searching
                ? null
                : FloatingActionButton(
                    onPressed: _createConversation,
                    tooltip: 'Nova conversa',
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
  final Future<void> Function(Conversation) onOpen;
  final void Function(String id, String titulo) onRename;
  final void Function(String id, String titulo) onDelete;
  final Future<void> Function(Conversation) onProtect;
  final Future<void> Function(Conversation) onChangePassword;
  final Future<void> Function(Conversation) onUnprotect;
  final Future<void> Function(Conversation) onBiometric;
  final Future<void> Function(Conversation) onBackup;

  const _ConversationTile({
    required this.conversation,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
    required this.onProtect,
    required this.onChangePassword,
    required this.onUnprotect,
    required this.onBiometric,
    required this.onBackup,
  });

  @override
  Widget build(BuildContext context) {
    final protected = conversation.protegidoPorSenha;

    return ListTile(
      leading: Icon(protected ? Icons.lock_outline : Icons.chat_bubble_outline),
      title: Text(conversation.titulo),
      subtitle: Text(_formatDate(conversation.atualizadoEm)),
      onTap: () => onOpen(conversation),
      trailing: PopupMenuButton<String>(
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
          }
        },
        itemBuilder: (context) => [
          const PopupMenuItem(value: 'rename', child: Text('Renomear')),
          const PopupMenuItem(value: 'backup', child: Text('Fazer backup')),
          if (!protected)
            const PopupMenuItem(value: 'protect', child: Text('Definir senha')),
          if (protected) ...[
            const PopupMenuItem(value: 'change', child: Text('Trocar senha')),
            const PopupMenuItem(
              value: 'unprotect',
              child: Text('Remover senha'),
            ),
            const PopupMenuItem(value: 'biometric', child: Text('Biometria')),
          ],
          const PopupMenuItem(value: 'delete', child: Text('Excluir')),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year}';
  }
}
