import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart' show ShareResultStatus;
import '../media/media_cache.dart';
import '../media/media_edit_logic.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../providers/security_providers.dart';
import '../services/share_service.dart';
import '../utils/file_kind.dart';
import '../utils/format.dart';
import '../widgets/background_loading.dart';
import '../widgets/file_viewers.dart';
import '../widgets/landscape_form_dialog.dart';
import 'package:path/path.dart' as p;
import '../repositories/new_message.dart';
import '../services/attachment_service.dart';
import '../services/backup_service.dart'
    show BackupCancelled, ZipExtractSummary;
import '../services/open_with_receiver.dart';
import 'chat_screen.dart';
import 'destination_picker_screen.dart';
import 'file_editor_screen.dart';
import 'image_editor_screen.dart';
import 'video_trim_screen.dart';
import '../l10n/translations.dart';

/// Pedido de "Mostrar na nota": o visualizador fecha devolvendo o id
/// da anotação e [openFileViewer] publica aqui; a tela da nota que
/// estiver aberta escuta, rola até a anotação e a destaca (mesmo
/// mecanismo da busca). O pedido é limpo no quadro seguinte, para
/// não sobrar para uma nota aberta depois.
typedef ShowInNoteRequest = ({
  String conversationId,
  String? envelopeId,
  String messageId,
});

final showInNoteSignal = ValueNotifier<ShowInNoteRequest?>(null);

/// Ponto único de entrada para abrir o anexo de uma anotação.
Future<void> openFileViewer(BuildContext context, Message message) async {
  FocusManager.instance.primaryFocus?.unfocus();
  final showId = await Navigator.of(context).push<String>(
    MaterialPageRoute(builder: (_) => FileViewerScreen(message: message)),
  );
  if (showId == null) return;
  final request = (
    conversationId: message.conversationId,
    envelopeId: message.envelopeId,
    messageId: showId,
  );
  showInNoteSignal.value = request;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (showInNoteSignal.value == request) {
      showInNoteSignal.value = null;
    }
  });
}

/// Tipos que participam do swipe entre mídias: só foto e vídeo.
/// Áudio não aparece deslizando (abre sozinho, direto). PDF, texto e
/// código ficam de fora: têm rolagem/zoom próprios que brigariam
/// com o PageView.
bool _isSwipeable(Message m) {
  switch (fileKindOf(m)) {
    case FileKind.image:
    case FileKind.svg:
    case FileKind.video:
      return true;
    default:
      return false;
  }
}

class FileViewerScreen extends ConsumerStatefulWidget {
  final Message message;
  const FileViewerScreen({super.key, required this.message});

  @override
  ConsumerState<FileViewerScreen> createState() => _FileViewerScreenState();
}

class _FileViewerScreenState extends ConsumerState<FileViewerScreen>
    with WidgetsBindingObserver {
  List<Message> _items = const [];
  int _index = 0;
  PageController? _pageController;
  bool _ready = false;
  bool _zoomed = false;
  bool _focused = false; // toque na foto/vídeo: tela cheia, sem barras
  // Versão por anotação: sobe só na página editada, para recarregá-la
  // sem recriar as vizinhas do swipe (controller de vídeo, zoom e
  // foco das outras mídias ficam como estão).
  final Map<String, int> _pageVersions = {};
  bool _busyAction = false; // compartilhar/excluir em andamento
  // Pasta navegada no explorador do ZIP ('' = raiz): escopo de
  // "Extrair na nota". Sem setState ao mudar — o menu lê ao abrir.
  String _zipFolder = '';
  bool _extractingZip = false;
  bool _extractZipCancelled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pageController?.dispose();
    // Sair da tela ainda no foco não pode deixar o app sem as
    // barras do sistema.
    if (_focused) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  /// Foco em tela cheia de verdade: além de sumir a barra do app,
  /// somem as barras do sistema (relógio/bateria e navegação),
  /// como no WhatsApp. Deslizar conserva o foco; tocar de novo sai.
  void _toggleFocused() {
    setState(() => _focused = !_focused);
    SystemChrome.setEnabledSystemUIMode(
      _focused ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  /// Monta a "playlist": todas as mídias da nota, em ordem de
  /// `position`. Se a anotação aberta não é mídia (ou algo falhar), abre
  /// só ela.
  Future<void> _load() async {
    var items = <Message>[widget.message];
    var index = 0;

    if (_isSwipeable(widget.message)) {
      try {
        final all = await ref
            .read(conversationRepositoryProvider)
            .getAttachmentMessages(
              widget.message.conversationId,
              envelopeId: widget.message.envelopeId,
            );
        final media = all.where(_isSwipeable).toList();
        final i = media.indexWhere((m) => m.id == widget.message.id);
        if (i >= 0) {
          items = media;
          index = i;
        }
      } catch (e) {
        debugPrint(tr('Erro ao montar a lista de mídias: $e'));
      }
    }

    if (!mounted) return;
    setState(() {
      _items = items;
      _index = index;
      _pageController = PageController(initialPage: index);
      _ready = true;
    });
  }

  /// Mesma regra do ChatScreen: se a nota protegida foi re-bloqueada
  /// enquanto estávamos em segundo plano, fecha tudo até a Home.
  @override
  Future<void> didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state != AppLifecycleState.resumed) return;
    final repo = ref.read(conversationRepositoryProvider);
    final conv = await repo.getById(widget.message.conversationId);
    if (!mounted) return;
    if (conv != null && conv.protegidoPorSenha && !repo.isUnlocked(conv.id)) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  Future<void> _openExternal(Message m) async {
    final path = m.arquivoPath;
    if (path == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final shield = ref.read(appLockShieldProvider);

    final file = await ref.read(mediaStorageProvider).resolve(path);
    if (!await file.exists()) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('Arquivo indisponível.'))));
      return;
    }

    final result = await shield.run(() => OpenFilex.open(file.path));
    if (result.type != ResultType.done) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(tr('Nenhum app disponível para abrir este arquivo.')),
          ),
        );
    }
  }

  Future<void> _edit(Message m) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => FileEditorScreen(
          message: m,
          onOpenExternal: () => _openExternal(m),
        ),
      ),
    );
    if (saved == true && mounted) {
      setState(
        () => _pageVersions[m.id] = (_pageVersions[m.id] ?? 0) + 1,
      );
    }
  }

  /// Editar imagem/vídeo: o salvar já invalidou explicitamente as
  /// prévias no repositório (versão por caminho, ver media_cache);
  /// aqui recarrega só a página editada do swipe — no vídeo, isso
  /// recria o player sobre o arquivo novo em vez de o controller
  /// antigo segurar o recorte anterior — e atualiza a anotação da
  /// lista (tamanho novo).
  Future<void> _editMedia(Message m, MediaMenuAction action) async {
    if (_busyAction) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => action == MediaMenuAction.editImage
            ? ImageEditorScreen(message: m)
            : VideoTrimScreen(message: m),
      ),
    );
    if (saved != true || !mounted) return;
    try {
      final fresh = await ref
          .read(conversationRepositoryProvider)
          .getMessagesByIds([m.id]);
      if (!mounted) return;
      if (fresh.isNotEmpty) {
        final i = _items.indexWhere((item) => item.id == m.id);
        if (i >= 0) _items[i] = fresh.first;
      }
    } catch (_) {
      // A página recarrega pela versão mesmo sem a anotação fresca.
    }
    if (mounted) {
      setState(() {
        _pageVersions[m.id] = (_pageVersions[m.id] ?? 0) + 1;
        _zoomed = false;
      });
    }
  }

  /// Mostrar na nota: fecha o visualizador devolvendo o id; quem
  /// abriu publica o pedido e a nota rola/destaca (ver
  /// [showInNoteSignal]).
  void _showInNote(Message m) {
    Navigator.of(context).pop(m.id);
  }

  /// "Extrair na nota" (menu ⋮ do ZIP): extrai a pasta navegada
  /// (raiz = ZIP inteiro) para esta nota, no mesmo nível do ZIP,
  /// como anotações. Confirmação com as contagens antes de extrair
  /// (a pílula morre enquanto espera a resposta e renasce na
  /// confirmação); progresso por bytes na pílula; cancelar é pelo
  /// próprio ⋮, onde a opção vira "Cancelar extração" — o serviço
  /// interrompe e faz rollback do que já entrou. Sucesso volta
  /// para a nota rolando até a primeira anotação extraída (mesmo
  /// mecanismo de "Mostrar na nota"). Sair da tela no meio não
  /// cancela: a extração termina em segundo plano e o conteúdo
  /// aparece na nota (só não há mais onde cancelar nem aviso).
  Future<void> _extractZip(Message m) async {
    if (_extractingZip) {
      _extractZipCancelled = true;
      _showSnack(tr('Cancelando extração...'));
      return;
    }
    final path = m.arquivoPath;
    if (path == null) return;
    final folder = _zipFolder;
    final file = await ref.read(mediaStorageProvider).resolve(path);
    if (!mounted) return;
    if (!await file.exists()) {
      _showSnack(tr('Arquivo indisponível.'));
      return;
    }
    if (!mounted) return;

    setState(() {
      _extractingZip = true;
      _extractZipCancelled = false;
    });
    BackgroundLoadingTask? loadingTask = BackgroundLoading.begin(
      tr('Extraindo na nota...'),
      showImmediately: true,
    );
    try {
      final result = await ref
          .read(backupServiceProvider)
          .extractZipIntoNote(
            file,
            conversationId: m.conversationId,
            envelopeId: m.envelopeId,
            folder: folder,
            isCancelled: () => _extractZipCancelled,
            onProgress: (progress) {
              loadingTask?.update(
                label: tr(progress.message),
                current: progress.current,
                total: progress.total > 0 ? progress.total : null,
                fraction: progress.fraction,
                progressText: progress.bytesTotal > 0
                    ? '${formatBytes(progress.bytesDone)} ${tr('de')} '
                          '${formatBytes(progress.bytesTotal)}'
                    : progress.total > 0
                    ? '${progress.current} ${tr('de')} ${progress.total}'
                    : null,
              );
            },
            confirm: (summary) async {
              // Esperar o usuário não é carregamento.
              loadingTask?.end();
              loadingTask = null;
              if (!mounted) return false;
              final confirmed = await _confirmExtractZip(summary);
              if (confirmed) {
                loadingTask = BackgroundLoading.begin(
                  tr('Extraindo na nota...'),
                  showImmediately: true,
                );
              }
              return confirmed;
            },
          );
      if (result == null || !mounted) return;
      _showSnack(tr('Conteúdo extraído na nota.'));
      Navigator.of(context).pop(result.firstAnnotationId);
    } on BackupCancelled {
      if (mounted) {
        _showSnack(
          tr('Extração cancelada. Nada foi adicionado à nota.'),
        );
      }
    } on FormatException catch (e) {
      // Pasta vazia, senha, método não suportado, corrupção: o
      // serviço/leitor nomeia o problema.
      if (mounted) _showSnack(tr(e.message));
    } catch (e) {
      debugPrint('Erro ao extrair ZIP na nota: $e');
      if (mounted) {
        _showSnack(
          e.toString().contains('Espaço insuficiente')
              ? tr('Espaço insuficiente para extrair na nota.')
              : tr('Não foi possível extrair o ZIP na nota.'),
        );
      }
    } finally {
      loadingTask?.end();
      if (mounted) setState(() => _extractingZip = false);
    }
  }

  Future<bool> _confirmExtractZip(ZipExtractSummary summary) async {
    final folder = summary.folder;
    final scope = folder.isEmpty
        ? tr(
            'Todo o conteúdo deste ZIP será extraído nesta nota '
            'como anotações.',
          )
        : '${tr('O conteúdo da pasta')} '
              '"${folder.endsWith('/') ? folder.substring(0, folder.length - 1) : folder}" '
              '${tr('será extraído nesta nota como anotações.')}';
    final counts =
        '${summary.fileCount} ${tr('arquivos')} · '
        '${summary.envelopeCount} ${tr('envelopes')} · '
        '${formatBytes(summary.totalBytes)}'
        '${summary.skippedCount > 0 ? ' · ${summary.skippedCount} ${tr('ignorados')}' : ''}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.unarchive_outlined,
        title: Text(tr('Extrair na nota?')),
        content: Text(
          '$scope\n\n$counts\n\n'
          '${tr('Pastas viram envelopes e as datas dos arquivos são preservadas.')} '
          '${tr('Dá para cancelar nos três pontinhos enquanto extrai.')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancelar')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Extrair')),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  /// Compartilhar só esta mídia, com o mesmo aviso de nota protegida
  /// e a mesma pílula só na preparação da tela da nota.
  Future<void> _share(Message m) async {
    if (_busyAction) return;
    _busyAction = true;
    try {
      final repo = ref.read(conversationRepositoryProvider);
      final conv = await repo.getById(m.conversationId);
      if (!mounted) return;
      if (conv?.protegidoPorSenha == true) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => StandardDialog(
            icon: Icons.share_outlined,
            title: Text(tr('Compartilhar de nota protegida?')),
            content: Text(
              '${tr('Os textos e nomes dos arquivos serão enviados para outro ')}'
              'aplicativo, fora da criptografia desta nota.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr('Cancelar')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(tr('Compartilhar')),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }

      final shareService = ref.read(shareServiceProvider);
      final shield = ref.read(appLockShieldProvider);
      final prepared = await BackgroundLoading.run(
        tr('Preparando compartilhamento...'),
        (task) => shareService.prepareShare(
          [m],
          onProgress: (done, total) =>
              task.update(current: done, total: total),
          onByteProgress: (bytesDone, bytesTotal) => task.update(
            fraction: bytesTotal > 0 ? bytesDone / bytesTotal : null,
            progressText: bytesTotal > 0
                ? '${formatBytes(bytesDone)} ${tr('de')} '
                      '${formatBytes(bytesTotal)}'
                : null,
          ),
        ),
        total: ShareService.shareFileCount([m]),
      );
      // A pílula morre aqui: a folha do sistema abre sem ela.
      final result = await shield.run(
        () => shareService.sharePrepared(prepared),
      );
      if (!mounted) return;
      if (result.status == ShareResultStatus.unavailable) {
        _showSnack(tr('Nenhum aplicativo disponível para receber o conteúdo.'));
      }
    } catch (e) {
      debugPrint('Erro ao compartilhar mídia: $e');
      final detail = e.toString();
      if (mounted) {
        _showSnack(
          detail.contains('Espaço insuficiente') ||
                  detail.contains('Não foi possível preparar o arquivo')
              ? tr(detail.replaceFirst('Exception: ', ''))
              : tr('Não foi possível compartilhar.'),
        );
      }
    } finally {
      _busyAction = false;
    }
  }

  /// Excluir a anotação e o arquivo, ajustando o swipe: a próxima
  /// mídia ocupa o lugar, excluir a última sai da tela e o foco em
  /// tela cheia (se estiver ligado) se conserva nas demais.
  Future<void> _delete(Message m) async {
    if (_busyAction) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.delete_outline,
        title: Text(tr('Excluir anotação?')),
        content: Text(tr('Essa ação não pode ser desfeita.')),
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
    if (confirmed != true || !mounted) return;

    _busyAction = true;
    try {
      await ref.read(conversationRepositoryProvider).deleteMessage(m.id);
    } catch (e) {
      debugPrint('Erro ao excluir anotação: $e');
      if (mounted) _showSnack(tr('Não foi possível excluir.'));
      return;
    } finally {
      _busyAction = false;
    }
    if (!mounted) return;

    final remaining = _items.where((item) => item.id != m.id).toList();
    final nextIndex = indexAfterDelete(_index, remaining.length);
    if (nextIndex == null) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _items = remaining;
      _index = nextIndex;
      _zoomed = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final controller = _pageController;
      if (controller != null && controller.hasClients) {
        controller.jumpToPage(_index);
      }
    });
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _onMenuAction(MediaMenuAction action, Message current) {
    // Extraindo: excluir/compartilhar o ZIP no meio quebraria a
    // operação; pesquisar/abrir fora continuam livres e a própria
    // opção de extrair vira o cancelar.
    if (_extractingZip &&
        (action == MediaMenuAction.delete ||
            action == MediaMenuAction.share)) {
      _showSnack(
        tr('Aguarde a extração terminar ou cancele nos três pontinhos.'),
      );
      return;
    }
    switch (action) {
      case MediaMenuAction.editImage:
      case MediaMenuAction.editVideo:
        _editMedia(current, action);
      case MediaMenuAction.showInNote:
        _showInNote(current);
      case MediaMenuAction.extractZip:
        _extractZip(current);
      case MediaMenuAction.share:
        _share(current);
      case MediaMenuAction.delete:
        _delete(current);
      case MediaMenuAction.search:
        pdfSearchSignal.value++;
      case MediaMenuAction.readingMode:
        pdfReadingModeSignal.value = !pdfReadingModeSignal.value;
      case MediaMenuAction.openExternal:
        _openExternal(current);
    }
  }

  PopupMenuItem<MediaMenuAction> _menuItem(
    MediaMenuAction action,
    Message current,
  ) {
    final (icon, label) = switch (action) {
      MediaMenuAction.editImage => (
        Icons.image_outlined,
        tr('Editar imagem'),
      ),
      MediaMenuAction.editVideo => (
        Icons.movie_outlined,
        tr('Editar vídeo'),
      ),
      MediaMenuAction.showInNote => (
        Icons.note_alt_outlined,
        tr('Mostrar na nota'),
      ),
      MediaMenuAction.extractZip => _extractingZip
          ? (Icons.cancel_outlined, tr('Cancelar extração'))
          : (Icons.unarchive_outlined, tr('Extrair na nota')),
      MediaMenuAction.share => (Icons.share_outlined, tr('Compartilhar')),
      MediaMenuAction.delete => (Icons.delete_outline, tr('Excluir')),
      MediaMenuAction.search => (
        Icons.search,
        fileKindOf(current) == FileKind.pdf
            ? tr('Pesquisar no PDF')
            : tr('Pesquisar'),
      ),
      MediaMenuAction.readingMode => (
        pdfReadingModeSignal.value
            ? Icons.view_day_outlined
            : Icons.menu_book_outlined,
        pdfReadingModeSignal.value ? tr('Modo rolagem') : tr('Modo leitura'),
      ),
      MediaMenuAction.openExternal => (
        Icons.open_in_new,
        tr('Abrir em outro app'),
      ),
    };
    return PopupMenuItem(
      value: action,
      child: ListTile(
        leading: Icon(icon),
        title: Text(label),
        contentPadding: EdgeInsets.zero,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _ready && _items.isNotEmpty
        ? _items[_index.clamp(0, _items.length - 1)]
        : widget.message;
    final title =
        current.arquivoNomeExibicao ?? current.arquivoNomeOriginal ?? tr('Arquivo');

    return Scaffold(
      backgroundColor: _focused ? Colors.black : null,
      appBar: _focused
          ? null
          : AppBar(
        // Título + contador empilhados: a altura da barra
        // acompanha a fonte (56 fixos cortavam as duas linhas
        // em fonte grande).
        toolbarHeight: () {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          final needed = (_items.length > 1 ? 44.0 : 28.0) * scale;
          return needed < 56 ? 56.0 : needed;
        }(),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (_items.length > 1)
              Text(
                '${_index + 1} ${tr('de')} ${_items.length}',
                style: Theme.of(context).textTheme.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          if (_ready && isEditable(current))
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: tr('Editar'),
              onPressed: () => _edit(current),
            ),
          PopupMenuButton<MediaMenuAction>(
            onOpened: () =>
                FocusManager.instance.primaryFocus?.unfocus(),
            onSelected: (action) => _onMenuAction(action, current),
            itemBuilder: (_) => [
              for (final action in mediaMenuActions(
                kind: fileKindOf(current),
                inNote: current.conversationId.isNotEmpty,
              ))
                _menuItem(action, current),
            ],
          ),
        ],
      ),
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : PageView.builder(
              controller: _pageController,
              // Ampliado: o pan da imagem não pode virar página.
              physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
              itemCount: _items.length,
              // O foco (tela cheia) se conserva ao deslizar para a
              // próxima mídia; só sai tocando de novo.
              onPageChanged: (i) => setState(() {
                _index = i;
                _zoomed = false;
              }),
              itemBuilder: (context, i) {
                final m = _items[i];
                return _ViewerPage(
                  key: ValueKey(
                    '${m.id}-${_pageVersions[m.id] ?? 0}',
                  ),
                  message: m,
                  focused: _focused,
                  active: i == _index,
                  onTapMedia: _toggleFocused,
                  onZipFolderChanged: (folder) => _zipFolder = folder,
                  onOpenExternal: () => _openExternal(m),
                  onZoomChanged: (z) {
                    if (i == _index && z != _zoomed) {
                      setState(() => _zoomed = z);
                    }
                  },
                );
              },
            ),
    );
  }
}

/// Uma página do visualizador: resolve o arquivo e escolhe o viewer.
class _ViewerPage extends ConsumerStatefulWidget {
  final Message message;
  final File? fileOverride; // arquivo externo (Abrir com)
  final VoidCallback onOpenExternal;
  final ValueChanged<bool> onZoomChanged;
  final VoidCallback? onTapMedia;

  /// Pasta navegada no ZIP, para o escopo de "Extrair na nota".
  /// `null` no arquivo externo ("Abrir com"), que não tem nota de
  /// origem e por isso não oferece a opção.
  final ValueChanged<String>? onZipFolderChanged;
  final bool focused;

  /// Página atual do swipe (vizinhas ficam montadas, mas paradas).
  final bool active;
  const _ViewerPage({
    super.key,
    required this.message,
    required this.onOpenExternal,
    required this.onZoomChanged,
    this.fileOverride,
    this.onTapMedia,
    this.onZipFolderChanged,
    this.focused = false,
    this.active = true,
  });

  @override
  ConsumerState<_ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends ConsumerState<_ViewerPage> {
  late final FileKind _kind = fileKindOf(widget.message);
  late final Future<File?> _fileFuture = _resolve();

  Future<File?> _resolve() async {
    final override = widget.fileOverride;
    if (override != null) return await override.exists() ? override : null;

    final path = widget.message.arquivoPath;
    if (path == null) return null;
    final f = await ref.read(mediaStorageProvider).resolve(path);
    return await f.exists() ? f : null;
  }

  Widget _viewer(File f) {
    final ext = widget.onOpenExternal;
    return switch (_kind) {
      FileKind.image => ImageViewer(
        file: f,
        onOpenExternal: ext,
        onZoomChanged: widget.onZoomChanged,
        onTap: widget.onTapMedia,
        fill: widget.focused,
        active: widget.active,
      ),
      FileKind.svg => SvgViewer(
        file: f,
        onOpenExternal: ext,
        onZoomChanged: widget.onZoomChanged,
        onTap: widget.onTapMedia,
        fill: widget.focused,
        active: widget.active,
      ),
      FileKind.video => MediaViewer(
        key: ValueKey('${f.path}#${mediaFileVersion(f.path)}'),
        file: f,
        isAudio: false,
        onOpenExternal: ext,
        onTap: widget.onTapMedia,
        focused: widget.focused,
        active: widget.active,
      ),
      FileKind.audio => MediaViewer(
        key: ValueKey('${f.path}#${mediaFileVersion(f.path)}'),
        file: f,
        isAudio: true,
        onOpenExternal: ext,
      ),
      FileKind.pdf => PdfFileViewer(file: f),
      FileKind.markdown => MarkdownFileViewer(file: f, onOpenExternal: ext),
      FileKind.csv => CsvFileViewer(
        file: f,
        isTsv: isTsv(widget.message),
        onOpenExternal: ext,
      ),
      FileKind.xlsx => XlsxFileViewer(file: f, onOpenExternal: ext),
      FileKind.docx => DocxFileViewer(file: f, onOpenExternal: ext),
      FileKind.epub => EpubFileViewer(file: f, onOpenExternal: ext),
      FileKind.pptx => PptxFileViewer(file: f, onOpenExternal: ext),
      FileKind.zip => ZipFileViewer(
        file: f,
        onOpenExternal: ext,
        onFolderChanged: widget.onZipFolderChanged,
      ),
      FileKind.html => HtmlFileViewer(file: f, onOpenExternal: ext),
      FileKind.text => TextFileViewer(file: f, onOpenExternal: ext),
      FileKind.code => TextFileViewer(
        file: f,
        lineNumbers: true,
        language: codeLanguageOf(widget.message),
        onOpenExternal: ext,
      ),
      FileKind.presentation => UnsupportedView(
        reason: tr('Apresentações (PowerPoint) abrem em um aplicativo externo.'),
        onOpenExternal: ext,
      ),
      // Sprint 23: a folha abre no editor de desenho, não aqui. Este
      // ramo só é alcançado se alguém empurrar uma folha para o
      // visualizador genérico por engano.
      FileKind.folha => UnsupportedView(
        reason: tr('A folha abre no editor de desenho.'),
        onOpenExternal: ext,
      ),
      FileKind.unsupported => UnsupportedView(onOpenExternal: ext),
    };
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _fileFuture,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final file = snap.data;
        if (file == null) {
          return Center(child: Text(tr('Arquivo indisponível.')));
        }
        return _viewer(file);
      },
    );
  }
}

/// "Abrir com": mostra um arquivo vindo de outro app (copiado para
/// `cache/open_with`), sem salvá-lo. Oferece "Salvar em uma nota".
class ExternalViewerScreen extends ConsumerStatefulWidget {
  final File file;
  final String name;
  const ExternalViewerScreen({
    super.key,
    required this.file,
    required this.name,
  });

  @override
  ConsumerState<ExternalViewerScreen> createState() =>
      _ExternalViewerScreenState();
}

class _ExternalViewerScreenState extends ConsumerState<ExternalViewerScreen> {
  bool _saving = false;

  // Anotação sintética, só para os viewers decidirem o tipo pela extensão.
  // Nunca é gravada no banco.
  late final Message _message = Message(
    id: 'external',
    conversationId: '',
    position: 0,
    tipo: AttachmentService.inferType(widget.file.path),
    arquivoPath: widget.file.path,
    arquivoNomeOriginal: widget.name,
    arquivoNomeExibicao: widget.name,
    data: DateTime.now(),
  );

  @override
  void dispose() {
    OpenWithReceiver.deleteCopy(widget.file);
    super.dispose();
  }

  Future<void> _openExternal() async {
    final messenger = ScaffoldMessenger.of(context);
    final shield = ref.read(appLockShieldProvider);
    final result = await shield.run(() => OpenFilex.open(widget.file.path));
    if (result.type != ResultType.done) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(tr('Nenhum app disponível para abrir este arquivo.')),
          ),
        );
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    final destId = await nav.push<String>(
      MaterialPageRoute(
        builder: (_) => DestinationPickerScreen(title: tr('Salvar em')),
      ),
    );
    if (destId == null || !mounted) return;

    setState(() => _saving = true);
    try {
      await ref.read(conversationRepositoryProvider).appendMessages(destId, [
        NewMessage.arquivo(
          tipo: AttachmentService.inferType(widget.file.path),
          arquivo: widget.file,
          // Cópia temporária do app (cache/open_with): move, não copia.
          arquivoTemporario: true,
          nomeOriginal: p.basename(widget.file.path),
        ),
      ]);
    } catch (e) {
      debugPrint('Erro ao salvar arquivo externo: $e');
      if (mounted) setState(() => _saving = false);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(tr('Não foi possível salvar.'))),
        );
      return;
    }
    if (!mounted) return;

    // Vai para a nota de destino (a cópia temporária é apagada no dispose).
    nav.popUntil((r) => r.isFirst);
    nav.push(
      MaterialPageRoute(builder: (_) => ChatScreen(conversationId: destId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: () {
          final needed =
              28.0 * MediaQuery.textScalerOf(context).scale(1);
          return needed < 56 ? 56.0 : needed;
        }(),
        title: Text(
          widget.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.save_alt),
            tooltip: tr('Salvar em uma nota'),
            onPressed: _saving ? null : _save,
          ),
          PopupMenuButton<String>(
            onOpened: () =>
                FocusManager.instance.primaryFocus?.unfocus(),
            onSelected: (value) {
              if (value == 'pdf-search') {
                pdfSearchSignal.value++;
              } else if (value == 'pdf-reading') {
                pdfReadingModeSignal.value = !pdfReadingModeSignal.value;
              } else {
                _openExternal();
              }
            },
            itemBuilder: (_) => [
              // Arquivo aberto pelo "Abrir com" também pesquisa:
              // mesmos tipos de texto da tela da nota.
              if (const {
                FileKind.pdf,
                FileKind.text,
                FileKind.code,
                FileKind.markdown,
                FileKind.csv,
                FileKind.xlsx,
                FileKind.docx,
                FileKind.epub,
                FileKind.pptx,
                FileKind.zip,
                FileKind.html,
              }.contains(fileKindOf(_message)))
                PopupMenuItem(
                  value: 'pdf-search',
                  child: ListTile(
                    leading: Icon(Icons.search),
                    title: Text(
                      fileKindOf(_message) == FileKind.pdf
                          ? tr('Pesquisar no PDF')
                          : tr('Pesquisar'),
                    ),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              if (widget.name.toLowerCase().endsWith('.pdf'))
                PopupMenuItem(
                  value: 'pdf-reading',
                  child: ListTile(
                    leading: Icon(
                      pdfReadingModeSignal.value
                          ? Icons.view_day_outlined
                          : Icons.menu_book_outlined,
                    ),
                    title: Text(
                      pdfReadingModeSignal.value
                          ? tr('Modo rolagem')
                          : tr('Modo leitura'),
                    ),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              PopupMenuItem(
                value: 'external',
                child: ListTile(
                  leading: Icon(Icons.open_in_new),
                  title: Text(tr('Abrir em outro app')),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      body: _saving
          ? const Center(child: CircularProgressIndicator())
          : _ViewerPage(
              message: _message,
              fileOverride: widget.file,
              onOpenExternal: _openExternal,
              onZoomChanged: (_) {},
            ),
    );
  }
}
