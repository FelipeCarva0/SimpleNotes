import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../providers/security_providers.dart';
import '../utils/file_kind.dart';
import '../widgets/file_viewers.dart';
import 'package:path/path.dart' as p;
import '../repositories/new_message.dart';
import '../services/attachment_service.dart';
import '../services/open_with_receiver.dart';
import 'chat_screen.dart';
import 'destination_picker_screen.dart';
import 'file_editor_screen.dart';
import '../l10n/translations.dart';

/// Ponto único de entrada para abrir o anexo de uma anotação.
Future<void> openFileViewer(BuildContext context, Message message) {
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => FileViewerScreen(message: message)));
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
  int _version = 0; // sobe após editar, para recarregar a página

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
    if (saved == true && mounted) setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final current = _ready ? _items[_index] : widget.message;
    final title =
        current.arquivoNomeExibicao ?? current.arquivoNomeOriginal ?? tr('Arquivo');

    return Scaffold(
      backgroundColor: _focused ? Colors.black : null,
      appBar: _focused
          ? null
          : AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, overflow: TextOverflow.ellipsis),
            if (_items.length > 1)
              Text(
                '${_index + 1} ${tr('de')} ${_items.length}',
                style: Theme.of(context).textTheme.bodySmall,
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
          PopupMenuButton<String>(
            onOpened: () =>
                FocusManager.instance.primaryFocus?.unfocus(),
            onSelected: (value) {
              if (value == 'pdf-search') {
                pdfSearchSignal.value++;
              } else if (value == 'pdf-reading') {
                pdfReadingModeSignal.value = !pdfReadingModeSignal.value;
              } else {
                _openExternal(current);
              }
            },
            itemBuilder: (_) => [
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
              }.contains(fileKindOf(current)))
                PopupMenuItem(
                  value: 'pdf-search',
                  child: ListTile(
                    leading: Icon(Icons.search),
                    title: Text(
                      fileKindOf(current) == FileKind.pdf
                          ? tr('Pesquisar no PDF')
                          : tr('Pesquisar'),
                    ),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              if (fileKindOf(current) == FileKind.pdf)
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
                  key: ValueKey('${m.id}-$_version'),
                  message: m,
                  focused: _focused,
                  active: i == _index,
                  onTapMedia: _toggleFocused,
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
        key: ValueKey(f.path),
        file: f,
        isAudio: false,
        onOpenExternal: ext,
        onTap: widget.onTapMedia,
        focused: widget.focused,
        active: widget.active,
      ),
      FileKind.audio => MediaViewer(
        key: ValueKey(f.path),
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
      FileKind.zip => ZipFileViewer(file: f, onOpenExternal: ext),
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
        title: Text(widget.name, overflow: TextOverflow.ellipsis),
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
