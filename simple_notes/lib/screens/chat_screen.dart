import 'package:flutter/services.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/message.dart';
import '../providers/conversation_providers.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';
import '../utils/conversation_view.dart';
import '../widgets/chat_message_row.dart';
import '../widgets/background_loading.dart';
import 'file_viewer_screen.dart';
import '../services/attachment_service.dart';
import '../widgets/attachment_picker_sheet.dart';
import '../widgets/structured_text.dart';
import '../widgets/create_document_dialog.dart';
import '../widgets/create_envelope_dialog.dart';
import '../widgets/audio_recorder_dialog.dart';
import '../database/tables.dart' show MessageType;
import '../widgets/tag_picker_sheet.dart';
import '../models/tag.dart';
import '../providers/tag_providers.dart';
import 'tags_screen.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import '../search/message_search.dart';
import '../search/word_search_session.dart';
import '../utils/format.dart';
import '../widgets/search_options_sheet.dart';
import '../widgets/message_details_sheet.dart';
import '../widgets/app_state_view.dart';
import '../utils/tag_colors.dart';
import '../widgets/highlighted_text.dart';
import '../search/message_filter.dart';
import '../models/conversation.dart';
import 'search_results_screen.dart';
import '../providers/security_providers.dart';
import '../utils/envelope_tree.dart';
import '../widgets/tag_picker_many_sheet.dart';
import '../widgets/envelope_picker_sheet.dart';
import '../repositories/new_message.dart';
import 'destination_picker_screen.dart';
import '../repositories/conversation_repository.dart';
import '../widgets/landscape_form_dialog.dart';
import '../services/edit_draft_store.dart';
import '../services/share_service.dart';
import 'package:share_plus/share_plus.dart' show ShareResult, ShareResultStatus;
import 'calendar_screen.dart';
import 'camera_capture_screen.dart';
import 'folha_editor_screen.dart';
import '../utils/text_lists.dart';
import '../widgets/text_input_dialog.dart';
import '../l10n/translations.dart';

/// Tela de chat de uma Nota (RF01, RF02, RF03) — Sprint 1: só anotações
/// de texto. Anexos de arquivo (RF02.3) entram na Sprint 2 e o gesto de
/// arrastar para tag (RF04) na Sprint 3 — os pontos de extensão ficam
/// marcados nos comentários abaixo.
class ChatScreen extends ConsumerStatefulWidget {
  final String conversationId;
  final String? envelopeId;
  final String? initialMessageId;

  /// Sessão da pesquisa simples compartilhada entre as telas da
  /// mesma nota (raiz e envelopes). Quando uma tela abre outra
  /// da mesma nota, ela passa a própria sessão adiante: a barra
  /// de busca (consulta, contagem e setas) acompanha a navegação
  /// para dentro e para fora dos envelopes, sem divergir.
  final WordSearchSession? searchSession;

  const ChatScreen({
    super.key,
    required this.conversationId,
    this.envelopeId,
    this.initialMessageId,
    this.searchSession,
  });

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with WidgetsBindingObserver {
  final _controller = TextEditingController();

  /// Foco neutro (não editável): ao abrir folha/diálogo que não é de
  /// texto (tag, detalhes, anexar), o foco vai pra cá. Sem isso, o
  /// campo de escrita guardava o foco e, ao fechar a folha, o
  /// teclado subia de novo sozinho.
  final _blankFocus = FocusNode();
  final _composerUndo = UndoHistoryController();
  final _itemScrollController = ItemScrollController();
  String? _highlightedId;
  Timer? _highlightTimer;
  Timer? _debounce;
  /// Altura da prévia de arrastar: 48 em fonte normal, crescendo
  /// com a fonte para o rótulo de uma linha não ser cortado.
  double get _previewHeight {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return (20 * scale + 28).clamp(48.0, 96.0);
  }
  final _listAreaKey = GlobalKey();
  final Set<_ItemProbeState> _probes = {};
  bool _moveActive = false;
  String? _moveId;
  Set<String>? _moveSelectedIds;
  final ValueNotifier<_MoveVisual?> _move = ValueNotifier(null);
  final _scrollOffsetController = ScrollOffsetController();
  Timer? _autoScrollTimer;
  Offset? _lastPointer;
  int? _lastDropIndex;
  /// Sessão da pesquisa simples, compartilhada com as outras telas
  /// desta nota (ver [ChatScreen.searchSession]). O estado da
  /// busca mora nela, não nesta tela: entrar num envelope pela seta
  /// da busca mantém consulta, contagem, setas e destaque, e fechar
  /// a busca lá dentro fecha aqui também.
  late final WordSearchSession _searchSession;
  Route<dynamic>? _registeredRoute;

  bool get _searchActive => _searchSession.active;
  bool _selecting = false;
  final Set<String> _selectedIds = {};
  String? _anchorId;

  /// Edição inline (item 1): id da anotação de texto cujo balão/linha
  /// está virado em campo editável no lugar. `null` = ninguém editando.
  String? _editingMessageId;

  // Sem GlobalKey no item em edição: a lista posicionável constrói
  // o mesmo item duas vezes (medição), e a chave duplicada quebrava
  // o layout da nota. A medição usa o registro [_probes].

  /// Controller do campo de edição (no balão/linha), criado ao começar
  /// a editar com o texto atual da anotação e descartado ao
  /// salvar/cancelar. É o mesmo estado que a barra de edição lê para
  /// saber se o texto mudou — campo e barra nunca divergem.
  TextEditingController? _editController;

  /// Texto da anotação quando a edição começou (para o "mudou ou
  /// não" que habilita o Salvar da barra de edição).
  String? _editingInitialText;

  /// Salvamento da edição em andamento: a barra mostra progresso e
  /// desativa os botões; o campo do balão/linha trava.
  bool _savingEdit = false;

  /// Envelope da anotação em edição inline (para o rascunho saber em
  /// que nível ela mora ao reabrir a nota).
  String? _editingEnvelopeId;

  /// Rascunhos de edição não salva das anotações deste nível
  /// (texto/lista/tabela), por id da anotação. A alteração parcial é
  /// guardada a cada mudança (memória já, disco com debounce — em
  /// nota protegida, cifrada com a chave da sessão): sair da tela,
  /// trocar de nota ou fechar o app não perde o que foi mexido. Ao
  /// voltar, o texto reabre em edição e lista/tabela mostram o
  /// indicador "Edição não salva" com Continuar/Descartar.
  final Map<String, AnnotationEditDraft> _pendingDrafts = {};
  final Map<String, Timer> _editDraftDebounces = {};
  bool _annotationDraftsLoaded = false;
  bool _autoResumeDraftDone = false;

  /// Rascunho de texto que já existia ao abrir a tela e deve reabrir
  /// em edição. Rascunho criado nesta tela (estacionar uma edição
  /// para mexer noutra anotação) NÃO entra aqui: ele fica no
  /// indicador, sem reabrir sozinho no meio da leitura.
  String? _autoResumeDraftId;
  bool _draftLoaded = false;
  /// Envios de anexo em andamento (podem ser mais de um: só o
  /// envio de documento é travado contra outro documento, os
  /// demais anexos seguem livres).
  int _attachmentSends = 0;
  bool get _sendingAttachment => _attachmentSends > 0;

  /// Envio de texto em andamento: sem esta trava, tocar rápido no
  /// enviar (com o banco ocupado por importação/carregamento em
  /// segundo plano) disparava o mesmo texto duas vezes, porque o
  /// campo só limpava depois dos `await`.
  bool _sendingText = false;

  /// Envio de documento em andamento, da escolha ao fim do envio
  /// (inclui a cópia do seletor): só outro documento é barrado
  /// com aviso; os demais anexos continuam livres.
  bool _documentBusy = false;

  /// Folha de anexos aberta: o segundo toque rápido não empilha
  /// outra folha por cima.
  bool _attachSheetOpen = false;
  int _batchTotal = 0;
  int _batchSent = 0;
  /// Geração de cancelamento dos lotes: Cancelar avança a
  /// geração e todo lote rodando para; lote que começa depois
  /// captura a geração nova e não nasce cancelado.
  int _batchCancelEpoch = 0;
  static const int _pageSize = 100;
  final List<Message> _ordered = [];
  final Set<String> _ids = {};
  int _limit = _pageSize;
  int _totalCount = 0;
  bool _preloading = false;
  bool _showScrollToLatest = false;
  bool _disposed = false;
  bool _paginationReady = false;
  bool _loadError = false;
  Completer<void>? _pageSignal;
  StreamSubscription<List<Message>>? _pageSub;
  StreamSubscription<int>? _countSub;
  bool _protected = false;
  bool _automaticTitle = false;
  bool _locked = false;
  List<Message> _envelopePath = const [];
  bool _initialNavigationStarted = false;
  List<EnvelopeLocation>? _envelopeUndoLocations;
  final _positionsListener = ItemPositionsListener.create();

  void _enterSelection(Message message) {
    if (_selecting) return;
    // Segurar a anotação sai da escrita para navegar nas opções:
    // encerra o teclado (mesma regra dos 3 pontinhos), senão ele
    // fica sobre a lista e volta a subir durante a seleção.
    _dismissKeyboard();
    _searchSession.close();
    setState(() {
      _selecting = true;
      _selectedIds.add(message.id);
      _anchorId = message.id;
    });
    HapticFeedback.selectionClick();
  }

  void _exitSelection() {
    if (!_selecting) return;
    setState(() {
      _selecting = false;
      _selectedIds.clear();
      _anchorId = null;
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
      if (_selectedIds.isEmpty) {
        _selecting = false;
        _anchorId = null;
      }
    });
  }

  late final ConversationRepository _repo;
  @override
  void initState() {
    super.initState();
    _repo = ref.read(conversationRepositoryProvider);
    _searchSession = widget.searchSession ?? WordSearchSession();
    _searchSession.addListener(_onSearchSessionChanged);
    showInNoteSignal.addListener(_onShowInNote);
    WidgetsBinding.instance.addObserver(this);
    _loadInitialDraft();
    _loadAnnotationDrafts();
    _loadEnvelopePath();
    _initPagination();
  }

  /// A sessão de busca mudou (nesta tela ou em outra da mesma
  /// nota): reconstrói para a barra/contagem/destaque ficarem
  /// sincronizados ao ir e voltar entre envelopes.
  void _onSearchSessionChanged() {
    if (mounted) setState(() {});
  }

  /// "Mostrar na nota" do visualizador de mídia: rola até a anotação
  /// e a destaca, com o mesmo mecanismo da busca (inclusive trocando
  /// de envelope, se a anotação mora em outro nível).
  void _onShowInNote() {
    final request = showInNoteSignal.value;
    if (request == null || request.conversationId != widget.conversationId) {
      return;
    }
    if (request.envelopeId == widget.envelopeId) {
      unawaited(_scrollToMessageById(request.messageId));
      return;
    }
    unawaited(() async {
      final found = await _repo.getMessagesByIds([request.messageId]);
      if (!mounted || _disposed || found.isEmpty) return;
      await _navigateToMessage(found.first);
    }());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Registra esta tela na sessão para a navegação por ocorrências
    // reutilizar a tela já aberta de um envelope (voltar para ela)
    // em vez de empilhar uma duplicada.
    final route = ModalRoute.of(context);
    if (route != null && route != _registeredRoute) {
      if (_registeredRoute != null) {
        _searchSession.unregisterScreen(_registeredRoute!);
      }
      _registeredRoute = route;
      _searchSession.registerScreen(
        WordSearchScreenRegistration(
          envelopeId: widget.envelopeId,
          route: route,
          revealMessage: _scrollToMessageById,
        ),
      );
    }
  }

  Future<void> _loadEnvelopePath() async {
    try {
      final path = await _repo.getEnvelopePath(
        widget.conversationId,
        widget.envelopeId,
      );
      if (!mounted) return;
      setState(() => _envelopePath = path);
    } catch (e) {
      debugPrint('Erro ao carregar caminho do envelope: $e');
      if (mounted) _showSnack(tr('Não foi possível abrir este envelope.'));
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Sair do app no meio de uma edição: grava o rascunho já (em
    // nota protegida, cifrado com a chave da sessão antes de ela
    // sair da memória), para voltar e continuar de onde parou.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _flushAnnotationDrafts();
    }
    if (!_protected) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      final shield = ref.read(appLockShieldProvider);
      if (shield.isProtecting) return;

      _discardDecryptedContent();
    } else if (state == AppLifecycleState.resumed) {
      // Sprint 7 (7.1e): mesmo que `_locked` tenha ficado false (o escudo
      // "protegeu" o `paused`), se o repositório não tem mais a chave
      // (ex.: `onGraceExpired` chamou `lockAll()`), descarta e volta.
      if (_locked ||
          !ref
              .read(conversationRepositoryProvider)
              .isUnlocked(widget.conversationId)) {
        _discardDecryptedContent();
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }

  void _discardDecryptedContent() {
    _pageSub?.cancel();
    _countSub?.cancel();
    if (!mounted) return;
    _envelopeUndoLocations = null;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ref.invalidate(messagesStreamProvider(widget.conversationId));
    // A sessão guarda consulta e ocorrências (conteúdo decifrado):
    // fecha junto, em todas as telas da nota.
    _searchSession.close();
    // O rascunho decifrado sai da memória junto com o resto do
    // conteúdo; o arquivo cifrado fica para depois do desbloqueio.
    EditDraftStore.clearAnnotationMemory(widget.conversationId);
    _pendingDrafts.clear();
    final editController = _editController;
    if (editController != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => editController.dispose(),
      );
    }
    setState(() {
      _locked = true;
      _ordered.clear();
      _ids.clear();
      _selecting = false;
      _selectedIds.clear();
      _anchorId = null;
      _editingMessageId = null;
      _editingInitialText = null;
      _editingEnvelopeId = null;
      _editController = null;
      _savingEdit = false;
    });
  }

  Future<void> _loadInitialDraft() async {
    final conversation = await ref
        .read(conversationRepositoryProvider)
        .getById(widget.conversationId);
    if (!mounted) return;
    setState(() {
      _controller.text = conversation?.rascunho ?? '';
      _protected = conversation?.protegidoPorSenha ?? false;
      _automaticTitle = conversation?.tituloAutomatico ?? false;
      _draftLoaded = true;
    });
    _composerUndo.value = UndoHistoryValue.empty;
  }

  Future<void> _initPagination() async {
    if (!mounted || _disposed) return;
    _countSub?.cancel();
    _countSub = ref
        .read(conversationRepositoryProvider)
        .watchMessageCount(widget.conversationId, envelopeId: widget.envelopeId)
        .listen((n) {
          if (_disposed || !mounted) return;
          _totalCount = n; // sem setState: só alimenta as travas da paginação
        });
    _subscribe();
    _positionsListener.itemPositions.addListener(_onPositionsChanged);
  }

  /// (Re)assina a janela das [_limit] anotações mais recentes. O stream do
  /// drift continua observando o banco, então toda mudança nessa janela
  /// chega em [_onPage].
  void _subscribe() {
    _pageSub?.cancel();
    _pageSub = ref
        .read(conversationRepositoryProvider)
        .watchMessagesPaginated(
          widget.conversationId,
          limit: _limit,
          offset: 0,
          envelopeId: widget.envelopeId,
        )
        .listen(
          _onPage,
          onError: (Object e) {
            debugPrint('Erro no stream de anotações: $e');
            _preloading = false;
            _pageSignal?.complete();
            _pageSignal = null;
            // Sem isto, uma falha na primeira emissão deixava a tela no
            // spinner para sempre, sem anotação nem como tentar de novo.
            if (mounted && !_paginationReady) {
              setState(() => _loadError = true);
            }
          },
        );
  }

  /// Cada emissão é a verdade atual da janela: substitui a lista inteira.
  void _onPage(List<Message> page) {
    if (_disposed || !mounted || _locked) return;

    final sorted = [...page]
      ..sort((a, b) {
        final byPosition = a.position.compareTo(b.position);
        return byPosition != 0 ? byPosition : a.id.compareTo(b.id);
      });

    // Anotação realmente nova no fim (envio/anexo) => rola para o fim.
    final newestId = sorted.isEmpty ? null : sorted.last.id;
    final hasNewAtEnd =
        _paginationReady && newestId != null && !_ids.contains(newestId);

    setState(() {
      _ordered
        ..clear()
        ..addAll(sorted);
      _ids
        ..clear()
        ..addAll(sorted.map((m) => m.id));
      _preloading = false;
      _paginationReady =
          true; // só depois da 1ª emissão (evita o "vazio" falso)
    });

    _pageSignal?.complete();
    _pageSignal = null;

    if (hasNewAtEnd) _scrollToBottomOnNextFrame();
    unawaited(_maybeAutoResumeDraft());
    if (widget.initialMessageId != null && !_initialNavigationStarted) {
      _initialNavigationStarted = true;
      unawaited(_openInitialMessage(widget.initialMessageId!));
    }
  }

  /// Amplia a janela em mais uma página.
  void _loadMore() {
    if (_preloading || _limit >= _totalCount) return;
    _preloading = true;
    _limit += _pageSize;
    _subscribe();
  }

  int get _loadedCount => _ordered.length;

  void _onPositionsChanged() {
    final positions = _positionsListener.itemPositions.value;
    if (positions.isEmpty) return;

    final latestVisible = positions.any(
      (position) =>
          position.index == 0 &&
          position.itemTrailingEdge > 0 &&
          position.itemLeadingEdge < 1,
    );
    final shouldShowScrollToLatest = !latestVisible;
    if (shouldShowScrollToLatest != _showScrollToLatest && mounted) {
      setState(() => _showScrollToLatest = shouldShowScrollToLatest);
    }

    // Lista invertida: índice 0 = mais nova; o MAIOR índice visível é a
    // anotação mais antiga na tela. Quando ela chega perto do fim da janela
    // carregada, amplia a janela em mais uma página.
    final maxVisible = positions
        .map((p) => p.index)
        .reduce((a, b) => a > b ? a : b);

    if (maxVisible >= _loadedCount - 20) {
      _loadMore();
    }
  }

  /// RF02.1 — autosave com debounce a cada pausa de digitação.
  void _onDraftChanged(String value) {
    if (_protected) return;
    // Durante o envio, o rascunho no banco é o texto sendo
    // enviado: salvar o que foi digitado por cima faria o
    // sendDraft mandar o texto novo no lugar do capturado.
    // O rascunho novo é salvo ao fim do envio (ver _send).
    if (_sendingText) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      ref
          .read(conversationRepositoryProvider)
          .saveDraft(widget.conversationId, value);
    });
  }

  /// RF02.2 — confirmação de envio (botão de enviar).
  Future<void> _send() async {
    // Trava de reentrância + campo limpo já no toque: com outro
    // processo em segundo plano (importando documento, carregando
    // mídia) o banco demora, e o segundo toque rápido reenviava o
    // mesmo texto, duplicando a anotação.
    if (_sendingText || _controller.text.trim().isEmpty) return;
    _sendingText = true;
    final text = _controller.text;
    _debounce?.cancel();
    _controller.clear();
    _composerUndo.value = UndoHistoryValue.empty;
    try {
      final repo = ref.read(conversationRepositoryProvider);
      await repo.saveDraft(widget.conversationId, text);
      await repo.sendDraft(
        widget.conversationId,
        envelopeId: widget.envelopeId,
      );
    } catch (e) {
      // Devolve o texto ao campo, se nada novo foi digitado:
      // limpar no toque não pode custar o texto se o envio falhar.
      if (_controller.text.isEmpty) _controller.text = text;
      if (e is StateError) {
        _showSnack(e.message);
        return;
      }
      rethrow;
    } finally {
      _sendingText = false;
    }
    // Texto digitado durante o envio vira rascunho agora.
    if (_controller.text.isNotEmpty) _onDraftChanged(_controller.text);
    _scrollToBottomOnNextFrame();
  }

  Future<void> _onAttachPressed() async {
    if (_attachSheetOpen) return;
    _dismissKeyboard();
    _attachSheetOpen = true;
    final AttachmentAction? action;
    try {
      action = await showAttachmentPickerSheet(context);
    } finally {
      _attachSheetOpen = false;
    }
    if (action == null || !mounted) return;

    // Só documento trava contra documento: com um documento
    // carregando, os demais anexos (câmera, galeria, áudio,
    // folha...) continuam podendo ser enviados.
    if (action == AttachmentAction.document) {
      if (_documentBusy) {
        _showSnack(
          tr('Já há um envio de documento em andamento. Aguarde terminar.'),
        );
        return;
      }
      _documentBusy = true;
      try {
        await _attachFlow(action);
      } finally {
        _documentBusy = false;
      }
      return;
    }
    await _attachFlow(action);
  }

  Future<void> _attachFlow(AttachmentAction action) async {

    final service = ref.read(attachmentServiceProvider);
    final shield = ref.read(appLockShieldProvider);

    final isCapture =
        action == AttachmentAction.camera || action == AttachmentAction.video;

    if (isCapture) {
      await service.markPendingCapture(
        widget.conversationId,
        envelopeId: widget.envelopeId,
      );
    }

    // Captura só é "encerrada" quando cancelada ou salva. Se o
    // salvamento falhar, o registro pendente (com cópia do arquivo
    // dentro do app) fica para a recuperação na próxima abertura,
    // em vez de a foto/vídeo sumir.
    var captureSettled = !isCapture;
    try {
      // Sprint 7 (7.3): todos os pickers rodam dentro do escudo (Z1 não
      // re-bloqueia durante a escolha).
      if (action == AttachmentAction.camera ||
          action == AttachmentAction.video) {
        // Câmera interna primeiro: o processo não sai de cena, então
        // não há "reinício" ao voltar. A câmera do sistema fica só
        // como fallback se a interna não abrir neste aparelho — e aí
        // o registro pendente + recuperação continuam valendo.
        var picked = await shield.run(() async {
          if (!mounted) return null;
          final result = await Navigator.push<CameraCaptureResult>(
            context,
            MaterialPageRoute(
              builder: (_) => CameraCaptureScreen(
                startInVideoMode: action == AttachmentAction.video,
              ),
            ),
          );
          if (result == null) return null; // fechou sem capturar
          if (result.useSystemCamera) {
            return action == AttachmentAction.camera
                ? service.takePhoto()
                : service.recordVideo();
          }
          return result.picked;
        });
        if (picked == null) {
          captureSettled = true; // cancelou a câmera
          return;
        }
        // Guarda a cópia dentro do app antes de salvar e salva mesmo
        // se a tela já tiver saído de cena enquanto a câmera estava
        // aberta — antes, `!mounted` descartava a captura.
        final stashed = await service.stashPendingCapture(
          widget.conversationId,
          envelopeId: widget.envelopeId,
          picked: picked,
        );
        await _sendPicked(stashed);
        captureSettled = true;
      } else if (action == AttachmentAction.gallery) {
        // Aba de galeria (Photo Picker) com seleção múltipla de
        // fotos e vídeos, como ao escolher imagem na folha.
        final picked = await shield.run(service.pickMultipleMedia);
        if (picked.isEmpty || !mounted) return;
        await _sendPickedMany(picked);
      } else if (action == AttachmentAction.audioRecord) {
        final picked = await _recordAudio(service);
        if (picked == null || !mounted) return;
        await _sendPicked(picked);
      } else if (action == AttachmentAction.document) {
        final picked = await shield.run(service.pickMultipleDocuments);
        if (picked.isEmpty || !mounted) return;
        await _sendPickedMany(picked);
      } else if (action == AttachmentAction.createFolha) {
        // Sprint 23 (RF27): abre o editor de folha; a anotação é
        // criada pelo próprio editor ao salvar.
        if (!mounted) return;
        await Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => FolhaEditorScreen(
              conversationId: widget.conversationId,
              envelopeId: widget.envelopeId,
            ),
          ),
        );
      } else if (action == AttachmentAction.createChecklist ||
          action == AttachmentAction.createTable) {
        if (!mounted) return;
        final String? content;
        if (action == AttachmentAction.createChecklist) {
          final items = await showChecklistEditorDialog(context);
          content = items == null ? null : replaceChecklist('', items);
        } else {
          final rows = await showTableEditorDialog(context);
          content = rows == null ? null : tableToMarkdown(rows);
        }
        if (content == null || content.isEmpty || !mounted) return;
        await _repo.appendMessages(widget.conversationId, [
          NewMessage.texto(content, envelopeId: widget.envelopeId),
        ], envelopeId: widget.envelopeId);
        _scrollToBottomOnNextFrame();
      } else if (action == AttachmentAction.createDocument) {
        if (!mounted) return;
        final request = await showCreateDocumentDialog(context);
        if (request == null || !mounted) return;
        final picked = await service.createTextDocument(
          name: request.name,
          extension: request.extension,
          content: request.content,
        );
        if (!mounted) {
          if (await picked.file.exists()) await picked.file.delete();
          return;
        }
        await _sendPicked(picked);
      }
    } on AttachmentPermissionException catch (e) {
      _showSnack(e.message);
    } catch (e) {
      _showSnack(tr('Não foi possível anexar.'));
      debugPrint('Erro ao anexar: $e');
    } finally {
      if (isCapture && captureSettled) {
        await service.clearPendingCapture();
      }
    }
  }

  Future<PickedAttachment?> _recordAudio(AttachmentService service) async {
    await service.startRecording(); // pode lançar permissão negada
    if (!mounted) {
      await service.cancelRecording();
      return null;
    }
    final send = await showAudioRecorderDialog(
      context,
      onPause: service.pauseRecording,
      onResume: service.resumeRecording,
    );
    if (send == true) {
      return service.stopRecording();
    }
    await service.cancelRecording();
    return null;
  }

  /// RF02.4: renomeia só o nome de exibição; data intocada.
  Future<void> _renameAttachment(Message message) async {
    final controller = TextEditingController(
      text: message.arquivoNomeExibicao ?? '',
    );
    final newName = await showDialog<String>(
      context: context,
      builder: (context) => LandscapeFormDialog(
        icon: Icons.drive_file_rename_outline,
        title: Text(tr('Renomear arquivo')),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancelar')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: Text(tr('Salvar')),
          ),
        ],
      ),
    );
    if (newName == null || newName.isEmpty || !mounted) return;
    await ref
        .read(conversationRepositoryProvider)
        .renameAttachment(message.id, newName);
  }

  Future<void> _sendPicked(PickedAttachment picked) async {
    if (mounted) setState(() => _attachmentSends++);
    var sent = false;
    try {
      await ref
          .read(conversationRepositoryProvider)
          .sendAttachment(
            conversationId: widget.conversationId,
            tipo: picked.tipo,
            file: picked.file,
            nomeOriginal: picked.nomeOriginal,
            envelopeId: widget.envelopeId,
            mimeTypeOverride: picked.mimeTypeOverride,
          );
      if (mounted) {
        _totalCount = await ref
            .read(conversationRepositoryProvider)
            .countMessages(
              widget.conversationId,
              envelopeId: widget.envelopeId,
            );
        _scrollToBottomOnNextFrame();
      }
      sent = true;
    } finally {
      // Apaga o temporário (gravação/cópia da captura) só depois de
      // salvo. Se o salvamento falhar, o arquivo fica: é ele que a
      // recuperação usa na próxima abertura.
      if (sent && picked.isTemporary && await picked.file.exists()) {
        await picked.file.delete();
      }
      if (mounted) setState(() => _attachmentSends--);
    }
  }

  /// Envia N anexos escolhidos de uma vez, em **lotes de 10** via
  /// [ConversationRepository.appendMessages] (7.1a). Cada lote é atômico;
  /// falha em um lote não desfaz os anteriores.
  ///
  /// Comportamento:
  /// - Progresso "N de M" no [LinearProgressIndicator] com botão
  ///   **Cancelar**.
  /// - `isCancelled` consultado entre lotes; se o usuário cancelar,
  ///   os lotes já enviados **permanecem** e o resto é descartado.
  /// - Se o envio de um lote lançar, os anteriores **permanecem**, o
  ///   lote que falhou **não** entra (atomicidade interna do
  ///   `appendMessages`), e o resto **não** é tentado.
  /// - Temporários (`isTemporary`) apagados no `finally`.
  ///
  /// Ordem final = ordem de seleção; todas com a data de hoje (regra
  /// do plano: "todas com a data do momento da inclusão, na ordem de
  /// seleção").
  Future<void> _sendPickedMany(List<PickedAttachment> picked) async {
    if (picked.isEmpty) return;
    // Sem trava geral: documento contra documento é barrado na
    // escolha do anexo; lotes de tipos diferentes podem rodar
    // juntos, com a barra somando os dois.
    final cancelEpoch = _batchCancelEpoch;
    bool cancelled() => cancelEpoch != _batchCancelEpoch;

    final repo = ref.read(conversationRepositoryProvider);
    const batchSize = 10;

    final total = picked.length;
    var sent = 0;
    var failed = false;

    setState(() {
      _attachmentSends++;
      _batchTotal += total;
    });

    final loadingTask = BackgroundLoading.begin(
      tr('Enviando arquivos...'),
      total: total,
    );
    try {
      for (var start = 0; start < total; start += batchSize) {
        if (cancelled()) break;
        final end = (start + batchSize) > total ? total : start + batchSize;
        final chunk = picked.sublist(start, end);

        try {
          final items = chunk
              .map(
                (p) => NewMessage.arquivo(
                  tipo: p.tipo,
                  arquivo: p.file,
                  nomeOriginal: p.nomeOriginal,
                ),
              )
              .toList();

          final base = sent;
          final created = await repo.appendMessages(
            widget.conversationId,
            items,
            isCancelled: cancelled,
            envelopeId: widget.envelopeId,
            nestedLoading: true,
            onProgress: (done) =>
                loadingTask.update(current: base + done, total: total),
            // Arquivo gigante no lote: bytes na pílula externa,
            // não só a contagem parada.
            onFractionProgress: (fraction, text) => loadingTask.update(
              fraction: total == 0
                  ? null
                  : (base + fraction * chunk.length) / total,
              progressText: total == 1 ? text : null,
            ),
          );
          // Lote cancelado no meio devolve [] (nada entrou): contar
          // chunk.length marcava como enviados arquivos descartados
          // e o aviso final dizia "Cancelado. N de N enviados".
          sent += created.length;
          loadingTask.update(current: sent, total: total);
          if (mounted) {
            setState(() => _batchSent += created.length);
          }
        } catch (e) {
          debugPrint('Erro ao enviar lote: $e');
          failed = true;
          break;
        }
      }
    } finally {
      loadingTask.end();
      for (final p in picked) {
        if (p.isTemporary && await p.file.exists()) {
          try {
            await p.file.delete();
          } catch (_) {
            /* ignora */
          }
        }
      }
      if (mounted) {
        setState(() {
          _attachmentSends--;
          _batchTotal -= total;
          _batchSent -= sent;
        });
      }
    }

    if (!mounted) return;

    if (sent == total) {
      _scrollToBottomOnNextFrame();
    } else if (cancelled()) {
      _showSnack('${tr('Cancelado.')} $sent ${tr('de')} $total ${tr('enviados.')}');
    } else if (failed) {
      _showSnack('${tr('Falha no envio.')} $sent ${tr('de')} $total ${tr('enviados.')}');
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

  /// Todas as anotações da nota, esperando o carregamento terminar.
  /// Usado só pelas buscas (que precisam da nota inteira, fora da janela
  /// paginada). Nunca devolve "vazio por ainda estar carregando".
  Future<List<Message>> _loadAllMessages() {
    return ref.read(messagesStreamProvider(widget.conversationId).future);
  }

  void _scrollToBottomOnNextFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToLatest());
  }

  void _scrollToLatest() {
    if (!_itemScrollController.isAttached) return;
    // Lista invertida: o índice 0 é a anotação mais recente.
    _itemScrollController.scrollTo(
      index: 0,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
    );
  }

  /// Destaque temporário da anotação, sem rolar a lista.
  void _flashHighlight(String messageId) {
    _highlightTimer?.cancel();
    setState(() => _highlightedId = messageId);
    _highlightTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _highlightedId = null);
    });
  }

  Future<void> _openInitialMessage(String messageId) async {
    final found = await _repo.getMessagesByIds([messageId]);
    if (!mounted || _disposed || found.isEmpty) return;
    if (found.first.envelopeId != widget.envelopeId) {
      // A tela nasceu na raiz, mas a anotação mora num envelope
      // (ex.: "Ir para a anotação" do calendário): navega até lá.
      await _navigateToMessage(found.first);
      return;
    }
    await _scrollToMessageById(messageId);
  }

  /// Sprint 6: vai até a anotação, esteja ela neste nível, dentro de
  /// um envelope ou fora dele. A sessão de busca acompanha a tela
  /// nova, então as setas e a contagem não somem ao entrar no
  /// envelope — e voltar para um nível já aberto reutiliza a tela
  /// que está na pilha, sem empilhar duplicada.
  Future<void> _goToMessage({
    required int index,
    required int total,
    required String messageId,
  }) async {
    if (_disposed || !mounted) return;
    final found = await _repo.getMessagesByIds([messageId]);
    if (!mounted || _disposed || found.isEmpty) return;
    await _navigateToMessage(found.first);
  }

  /// Navega até [target], trocando de tela só quando o envelope dela
  /// é outro:
  /// - mesmo nível: só rola até a anotação;
  /// - nível já aberto na pilha: volta para aquela tela (popUntil) e
  ///   rola nela — nada de duplicada por cima;
  /// - envelope descendente do atual: empilha a tela dele;
  /// - qualquer outro nível (pai, irmão, outra ramificação) sem
  ///   tela aberta: substitui a tela atual, sem fazer a pilha
  ///   crescer a cada seta da busca.
  Future<void> _navigateToMessage(Message target) async {
    if (_disposed || !mounted) return;
    if (target.envelopeId == widget.envelopeId) {
      await _scrollToMessageById(target.id);
      return;
    }

    final existing = _searchSession.screenForEnvelope(target.envelopeId);
    if (existing != null && existing.route != ModalRoute.of(context)) {
      Navigator.popUntil(context, (route) => route == existing.route);
      unawaited(existing.revealMessage(target.id));
      return;
    }

    var isDescendant = false;
    if (target.envelopeId != null) {
      if (widget.envelopeId == null) {
        isDescendant = true;
      } else {
        try {
          final path = await _repo.getEnvelopePath(
            widget.conversationId,
            target.envelopeId,
          );
          isDescendant = path.any(
            (envelope) => envelope.id == widget.envelopeId,
          );
        } catch (error) {
          debugPrint('Erro ao abrir envelope da busca: $error');
          if (mounted) _showSnack(tr('Não foi possível abrir este envelope.'));
          return;
        }
      }
    }
    if (!mounted || _disposed) return;

    final route = MaterialPageRoute<void>(
      builder: (_) => ChatScreen(
        conversationId: widget.conversationId,
        envelopeId: target.envelopeId,
        initialMessageId: target.id,
        searchSession: _searchSession,
      ),
    );
    if (isDescendant) {
      await Navigator.push<void>(context, route);
    } else {
      await Navigator.pushReplacement<void, void>(context, route);
    }
  }

  /// Rola até a anotação neste nível, paginando a janela até
  /// incluí-la se ela ainda não estiver carregada, e a destaca.
  Future<void> _scrollToMessageById(String messageId) async {
    if (_disposed || !mounted) return;

    if (!_ids.contains(messageId)) {
      final total = await _repo.countMessages(
        widget.conversationId,
        envelopeId: widget.envelopeId,
      );
      if (!mounted || _disposed) return;
      _totalCount = total;

      while (!_ids.contains(messageId) && _limit < total) {
        final signal = Completer<void>();
        _pageSignal = signal;
        _preloading = true;
        _limit = (_limit + _pageSize).clamp(0, total).toInt();
        _subscribe();
        await signal.future.timeout(
          const Duration(seconds: 10),
          onTimeout: () {},
        );
        if (!mounted || _disposed) return;
      }
    }

    final idx = _ordered.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;
    await WidgetsBinding.instance.endOfFrame;
    if (_disposed || !mounted) return;
    if (!_itemScrollController.isAttached) return;

    _itemScrollController.scrollTo(
      index: _ordered.length - 1 - idx,
      alignment: 0.4,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
    );
    _flashHighlight(messageId);
  }

  /// Posições na tela (globais) das linhas atualmente montadas, por índice
  /// cronológico.
  Map<int, Rect> _itemRects() {
    final result = <int, Rect>{};
    for (final p in _probes) {
      final r = p.globalRect();
      if (r != null) result[p.index] = r;
    }
    return result;
  }

  /// Onde a anotação em movimento cairia com o dedo em [globalY]:
  /// índice final e Y (global) da linha de inserção.
  _Drop? _computeDrop(Offset global, List<Message> messages) {
    // Sem GlobalKey nos envelopes: a lista posicionável constrói o
    // mesmo item duas vezes (medição) e a chave duplicada quebrava
    // o layout. A posição vem do registro de itens [_probes].
    final envelopeRects = _itemRects();
    for (var i = 0; i < messages.length; i++) {
      final envelope = messages[i];
      if (envelope.tipo != MessageType.envelope) continue;
      final rect = envelopeRects[i];
      if (rect == null) continue;
      final center = Rect.fromCenter(
        center: rect.center,
        width: rect.width * 0.8,
        height: rect.height * 0.8,
      );
      if (center.contains(global)) {
        return _Drop(envelopeTargetId: envelope.id);
      }
    }

    final movedIdx = messages.indexWhere((m) => m.id == _moveId);
    if (movedIdx < 0) return null;

    // A linha da própria anotação movida fica de fora: ela pode estar mantida
    // viva fora da tela, com uma posição sem significado.
    final rects = _itemRects()..remove(movedIdx);
    if (rects.isEmpty) return null;

    final minRendered = rects.keys.reduce((a, b) => a < b ? a : b);

    // Anotações mais antigas que as montadas estão acima da tela.
    var s = minRendered - (movedIdx < minRendered ? 1 : 0);
    for (final e in rects.entries) {
      if (e.value.center.dy < global.dy) s++;
    }

    // Posição "t" na lista SEM a anotação movida -> índice cronológico.
    int toChron(int t) => t < movedIdx ? t : t + 1;

    final others = messages.length - 1;
    double? lineY;
    final above = s - 1;
    if (above >= 0 && rects[toChron(above)] != null) {
      lineY = rects[toChron(above)]!.bottom;
    } else if (s <= others - 1 && rects[toChron(s)] != null) {
      lineY = rects[toChron(s)]!.top;
    }

    return _Drop(index: s, lineY: lineY);
  }

  /// Atualiza o cartão que segue o dedo e a linha de inserção.
  void _updateMove(Offset global, List<Message> messages) {
    final area = _listAreaKey.currentContext?.findRenderObject();
    if (area is! RenderBox || !area.hasSize) return;

    final drop = _computeDrop(global, messages);
    if (drop == null) return;

    final previousTarget = _move.value?.envelopeTargetId;
    if (previousTarget != drop.envelopeTargetId && mounted) {
      setState(() {});
    }
    if (drop.envelopeTargetId != null &&
        previousTarget != drop.envelopeTargetId) {
      HapticFeedback.mediumImpact();
    } else if (drop.envelopeTargetId == null &&
        _lastDropIndex != null &&
        _lastDropIndex != drop.index) {
      HapticFeedback.selectionClick();
    }
    _lastDropIndex = drop.index;

    final local = area.globalToLocal(global);
    final maxTop = area.size.height - _previewHeight;
    final top = (local.dy - _previewHeight / 2)
        .clamp(0.0, maxTop < 0 ? 0.0 : maxTop)
        .toDouble();

    double? lineY;
    if (drop.lineY != null) {
      final ly = area.globalToLocal(Offset(0, drop.lineY!)).dy;
      if (ly >= 0 && ly <= area.size.height) lineY = ly;
    }

    _move.value = _MoveVisual(
      dropIndex: drop.index,
      previewTop: top,
      lineY: lineY,
      envelopeTargetId: drop.envelopeTargetId,
    );
  }

  void _onMoveUpdate(Message message, LongPressMoveUpdateDetails d) {
    _lastPointer = d.globalPosition;

    if (!_moveActive) {
      if (d.offsetFromOrigin.distance < 12) return; // ainda é só uma segurada
      _dismissKeyboard();
      setState(() {
        _moveActive = true;
        _moveId = message.id;
        _moveSelectedIds = _selecting && _selectedIds.contains(message.id)
            ? Set<String>.of(_selectedIds)
            : {message.id};
      });
      _lastDropIndex = null;
      HapticFeedback.selectionClick();
      _startAutoScroll();
    }
    if (_ordered.isEmpty) return;
    _updateMove(d.globalPosition, _ordered);
  }

  /// Soltou o dedo: se estava movendo, grava; senão, abre o menu de ações.
  void _onPressEnd(Message message) {
    if (_moveActive) {
      _finishMove();
    } else if (!_selecting) {
      _enterSelection(message);
    }
  }

  void _onPressCancel() {
    if (_moveActive) _resetMove();
  }

  Future<void> _finishMove() async {
    final id = _moveId;
    final visual = _move.value;
    try {
      if (id != null && visual?.envelopeTargetId != null) {
        final locations = await _repo.moveToEnvelope(
          _moveSelectedIds ?? {id},
          visual!.envelopeTargetId,
        );
        if (mounted && locations.isNotEmpty) {
          _showEnvelopeUndoSnack(tr('Itens movidos para o envelope.'), locations);
          if (_selecting) _exitSelection();
        }
      } else if (id != null && visual?.dropIndex != null) {
        // Índice da janela -> índice global da nota.
        final total = _totalCount < _ordered.length
            ? _ordered.length
            : _totalCount;
        final hiddenOlder = total - _ordered.length;
        final target = visual!.dropIndex! + hiddenOlder;

        final from = await ref
            .read(conversationRepositoryProvider)
            .reorderMessage(id, target);
        if (from != null && mounted) {
          _flashHighlight(id);
          _showUndoSnack(id, from);
        }
      }
    } catch (e) {
      debugPrint(tr('Erro ao mover anotação: $e'));
      _showSnack(tr('Não foi possível mover a anotação.'));
    } finally {
      _resetMove();
    }
  }

  void _resetMove() {
    _stopAutoScroll();
    _lastPointer = null;
    _lastDropIndex = null;
    _move.value = null;
    if (!mounted) return;
    setState(() {
      _moveActive = false;
      _moveId = null;
      _moveSelectedIds = null;
    });
  }

  void _startAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = Timer.periodic(
      const Duration(milliseconds: 40),
      (_) => _autoScrollTick(),
    );
  }

  void _stopAutoScroll() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
  }

  /// Roda a cada 40 ms durante o modo mover. Mesmo com o dedo parado a lista
  /// pode ter rolado sob ele, então recalcula a linha de inserção; depois,
  /// se o dedo está perto de uma borda, rola mais um passo.
  void _autoScrollTick() {
    if (!_moveActive) return;
    final pointer = _lastPointer;
    final area = _listAreaKey.currentContext?.findRenderObject();
    if (pointer == null || area is! RenderBox || !area.hasSize) return;

    if (_ordered.isEmpty) return;

    _updateMove(pointer, _ordered);

    const zone = 72.0;
    const maxStep = 22.0;
    final y = area.globalToLocal(pointer).dy;

    double step = 0;
    if (y < zone) {
      // Perto do topo: a lista é invertida, então avançar o offset mostra
      // anotações mais ANTIGAS.
      step = maxStep * ((zone - y) / zone).clamp(0.0, 1.0).toDouble();
    } else if (y > area.size.height - zone) {
      final depth = (y - (area.size.height - zone)) / zone;
      step = -maxStep * depth.clamp(0.0, 1.0).toDouble();
    }
    if (step == 0) return;

    try {
      unawaited(
        _scrollOffsetController.animateScroll(
          offset: step,
          duration: const Duration(milliseconds: 40),
          curve: Curves.linear,
        ),
      );
    } catch (e) {
      debugPrint(tr('Falha na rolagem automática: $e'));
    }
  }

  /// Aviso "Anotação movida" com a opção de voltar à posição original.
  void _showUndoSnack(String messageId, int originalIndex) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('Anotação movida')),
          duration: const Duration(seconds: 5),
          dismissDirection: DismissDirection.horizontal,
          action: SnackBarAction(
            label: tr('Desfazer'),
            onPressed: () async {
              try {
                await ref
                    .read(conversationRepositoryProvider)
                    .reorderMessage(messageId, originalIndex);
                if (mounted) _flashHighlight(messageId);
              } catch (e) {
                debugPrint('Erro ao desfazer: $e');
                _showSnack(tr('Não foi possível desfazer.'));
              }
            },
          ),
        ),
      );
  }

  /// Cartão que segue o dedo + linha de inserção, sobre a lista.
  Widget _buildMoveOverlay(List<Message> messages, Map<String, Tag> tagsById) {
    return Positioned.fill(
      child: IgnorePointer(
        child: ValueListenableBuilder<_MoveVisual?>(
          valueListenable: _move,
          builder: (context, visual, _) {
            final id = _moveId;
            if (!_moveActive || visual == null || id == null) {
              return const SizedBox.shrink();
            }
            final moved = messages.where((m) => m.id == id).firstOrNull;
            if (moved == null) return const SizedBox.shrink();

            return Stack(
              children: [
                if (visual.lineY != null)
                  Positioned(
                    left: 8,
                    right: 8,
                    top: visual.lineY! - 1.5,
                    height: 3,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.primary,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                Positioned(
                  left: 16,
                  right: 16,
                  top: visual.previewTop,
                  height: _previewHeight,
                  child: _MovePreview(
                    message: moved,
                    tag: tagsById[moved.tagId],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _renameConversation() async {
  final conversation = await _repo.getById(widget.conversationId);
  if (!mounted || conversation == null) return;
  final title = await showTextInputDialog(
    context,
    title: tr('Renomear nota'),
    initialText: conversation.tituloExibido,
    hint: tr('Nome da nota'),
  );
  // Bug 5: confirmar sem mudar o título não pode limpar a flag de
  // título automático — a nota vazia continuaria sem ser descartada.
  if (title == null || title.isEmpty || title == conversation.tituloExibido) return;
  if (!mounted) return;
  await _repo.renameAndRemoveAutomaticTitle(widget.conversationId, title);
  if (!mounted) return;
  // O título da AppBar vem de um FutureProvider: sem invalidar, ele
  // continuaria mostrando o título antigo até reabrir a nota.
  ref.invalidate(conversationByIdProvider(widget.conversationId));
  setState(() => _automaticTitle = false);
}

  void _onMenuSelected(String value) {
    switch (value) {
      case 'search':
        _openSearchMenu();
      case 'tags':
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TagsScreen(conversationId: widget.conversationId),
          ),
        );
      case 'new_envelope':
        _createEnvelope();
      case 'rename_conversation':
        _renameConversation();
      case 'view_mode':
        _chooseViewMode();
      case 'hide_media_names':
        _chooseHideMediaNames();
    }
  }

  /// Sprint 21 (RF25) — modo de visualização desta nota:
  /// Seguir global · Padrão · Caderno. Resolução: nota > global >
  /// Padrão (ver `lib/utils/conversation_view.dart`).
  Future<void> _chooseViewMode() async {
    final conversation = await _repo.getById(widget.conversationId);
    if (!mounted || conversation == null) return;
    var selected = conversation.modoVisualizacao;
    final result = await showDialog<({bool confirmed, int? value})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => StandardDialog(
          icon: Icons.view_agenda_outlined,
          title: Text(tr('Modo de visualização')),
          content: RadioGroup<int?>(
            groupValue: selected,
            onChanged: (value) =>
                setDialogState(() => selected = value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ITEM 5 — ícone à esquerda do título, sem mexer no
                // rádio (o controle continua à esquerda, como antes).
                RadioListTile<int?>(
                  value: null,
                  title: Row(
                    children: [
                      Icon(Icons.public),
                      SizedBox(width: 12),
                      Expanded(child: Text(tr('Seguir global'))),
                    ],
                  ),
                ),
                RadioListTile<int?>(
                  value: conversationViewStandardValue,
                  title: Row(
                    children: [
                      Icon(Icons.chat_bubble_outline),
                      SizedBox(width: 12),
                      Expanded(child: Text(tr('Padrão'))),
                    ],
                  ),
                ),
                RadioListTile<int?>(
                  value: conversationViewNotebookValue,
                  title: Row(
                    children: [
                      Icon(Icons.book_outlined),
                      SizedBox(width: 12),
                      Expanded(child: Text(tr('Caderno'))),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(
                context,
                (confirmed: false, value: null),
              ),
              child: Text(tr('Cancelar')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                (confirmed: true, value: selected),
              ),
              child: Text(tr('Salvar')),
            ),
          ],
        ),
      ),
    );
    if (result == null || !result.confirmed || !mounted) return;
    await _repo.setModoVisualizacao(widget.conversationId, result.value);
    ref.invalidate(conversationByIdProvider(widget.conversationId));
  }

  /// Sprint 21 (RF25) — ocultar nome de foto, vídeo, folha e áudio nesta nota:
  /// Seguir global · Mostrar · Ocultar.
  Future<void> _chooseHideMediaNames() async {
    final conversation = await _repo.getById(widget.conversationId);
    if (!mounted || conversation == null) return;
    var selected = conversation.ocultarNomesMidia;
    // Título pelo estado efetivo, igual ao item do menu: nomes
    // ocultos, "Mostrar nome da mídia"; visíveis, "Ocultar nome da
    // mídia". As opções (Seguir global · Mostrar · Ocultar) e o
    // comportamento são os mesmos de antes.
    final hideMediaName = resolveHideMediaNames(
      conversationValue: conversation.ocultarNomesMidia,
      globalValue: ref.read(settingsProvider).hideMediaNames,
    );
    final result = await showDialog<({bool confirmed, int? value})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => StandardDialog(
          icon: hideMediaName
              ? Icons.visibility_off_outlined
              : Icons.visibility_outlined,
          title: Text(
            hideMediaName
                ? tr('Mostrar nome da mídia')
                : tr('Ocultar nome da mídia'),
          ),
          content: RadioGroup<int?>(
            groupValue: selected,
            onChanged: (value) =>
                setDialogState(() => selected = value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ITEM 5 — ícone à esquerda do título, sem mexer no
                // rádio (o controle continua à esquerda, como antes).
                RadioListTile<int?>(
                  value: null,
                  title: Row(
                    children: [
                      Icon(Icons.public),
                      SizedBox(width: 12),
                      Expanded(child: Text(tr('Seguir global'))),
                    ],
                  ),
                ),
                RadioListTile<int?>(
                  value: hideMediaNamesShowValue,
                  title: Row(
                    children: [
                      Icon(Icons.visibility_outlined),
                      SizedBox(width: 12),
                      Expanded(child: Text(tr('Mostrar'))),
                    ],
                  ),
                ),
                RadioListTile<int?>(
                  value: hideMediaNamesHideValue,
                  title: Row(
                    children: [
                      Icon(Icons.visibility_off_outlined),
                      SizedBox(width: 12),
                      Expanded(child: Text(tr('Ocultar'))),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(
                context,
                (confirmed: false, value: null),
              ),
              child: Text(tr('Cancelar')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(
                context,
                (confirmed: true, value: selected),
              ),
              child: Text(tr('Salvar')),
            ),
          ],
        ),
      ),
    );
    if (result == null || !result.confirmed || !mounted) return;
    await _repo.setOcultarNomesMidia(widget.conversationId, result.value);
    ref.invalidate(conversationByIdProvider(widget.conversationId));
  }

  Future<void> _createEnvelope() async {
    final name = await showCreateEnvelopeDialog(context);
    if (name == null || name.trim().isEmpty || !mounted) return;
    try {
      await _repo.appendMessages(widget.conversationId, [
        NewMessage.envelope(name.trim(), envelopeId: widget.envelopeId),
      ], envelopeId: widget.envelopeId);
      _scrollToBottomOnNextFrame();
    } catch (e) {
      debugPrint('Erro ao criar envelope: $e');
      _showSnack(tr('Não foi possível criar o envelope.'));
    }
  }

  Set<String> _envelopeSubtrees(
    List<Message> messages,
    Iterable<String> envelopeIds,
  ) {
    final parentById = {
      for (final message in messages) message.id: message.envelopeId,
    };
    final excluded = <String>{};
    for (final id in envelopeIds) {
      excluded.addAll(collectEnvelopeSubtree(id, parentById));
    }
    return excluded;
  }

  Future<String?> _pickEnvelope({
    Iterable<String> excludedEnvelopeIds = const [],
  }) async {
    final messages = await _loadAllMessages();
    if (!mounted) return null;
    final envelopes = messages
        .where((message) => message.tipo == MessageType.envelope)
        .toList();
    return showEnvelopePickerSheet(
      context,
      conversationId: widget.conversationId,
      envelopes: envelopes,
      excludedEnvelopeIds: _envelopeSubtrees(messages, excludedEnvelopeIds),
    );
  }

  /// "Enviar para envelope…": abre a folha de seleção de envelope
  /// com a pergunta Mover/Copiar dentro dela (padrão: Mover) e
  /// executa a ação escolhida no envelope tocado. Fechar a folha
  /// sem escolher não faz nada.
  Future<void> _sendSelectionToEnvelope() async {
    if (_selectedIds.isEmpty) return;
    final ids = _selectedIds.toList();
    final List<Message> selected;
    final List<Message> messages;
    try {
      selected = await _repo.getMessagesByIds(ids);
      messages = await _loadAllMessages();
    } catch (error) {
      debugPrint('Erro ao preparar envio para envelope: $error');
      if (mounted) _showSnack(tr('Não foi possível enviar os itens.'));
      return;
    }
    if (!mounted) return;
    final envelopes = messages
        .where((message) => message.tipo == MessageType.envelope)
        .toList();
    final result = await showEnvelopeSendSheet(
      context,
      conversationId: widget.conversationId,
      envelopes: envelopes,
      // Mover: fora da lista o envelope atual e os envelopes
      // selecionados (com as subárvores). Copiar: qualquer
      // envelope, inclusive o atual — a folha troca a lista
      // conforme a ação escolhida.
      moveExcludedEnvelopeIds: _envelopeSubtrees(messages, [
        if (widget.envelopeId != null) widget.envelopeId!,
        ...selected
            .where((message) => message.tipo == MessageType.envelope)
            .map((message) => message.id),
      ]),
    );
    if (result == null || !mounted) return;
    if (result.copy) {
      await _copySelectionToEnvelope(selected, result.envelopeId);
    } else {
      await _moveSelectionToEnvelope(ids, result.envelopeId);
    }
  }

  Future<void> _moveSelectionToEnvelope(
    List<String> ids,
    String targetId,
  ) async {
    try {
      final locations = await _repo.moveToEnvelope(ids, targetId);
      if (!mounted || locations.isEmpty) return;
      _showEnvelopeUndoSnack(tr('Itens movidos para o envelope.'), locations);
    } catch (error) {
      debugPrint('Erro ao mover itens para envelope: $error');
      if (mounted) _showSnack(tr('Não foi possível mover os itens.'));
    }
  }

  Future<void> _removeSelectionFromEnvelope() async {
    if (_selectedIds.isEmpty || widget.envelopeId == null) return;
    final moveToParent = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.folder_off_outlined,
        title: Text(tr('Retirar do envelope')),
        content: Text(tr('Escolha onde colocar os itens retirados.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('Cancelar')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Voltar à origem')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Como próxima anotação')),
          ),
        ],
      ),
    );
    if (moveToParent == null || !mounted) return;

    final destination = _envelopePath.length > 1
        ? _envelopePath[_envelopePath.length - 2].id
        : null;
    try {
      final locations = moveToParent
          ? await _repo.moveToEnvelopeEnd(_selectedIds, destination)
          : await _repo.moveToEnvelope(_selectedIds, null);
      if (!mounted || locations.isEmpty) return;
      _showEnvelopeUndoSnack(tr('Itens retirados do envelope.'), locations);
    } catch (error) {
      debugPrint('Erro ao retirar itens do envelope: $error');
      if (mounted) _showSnack(tr('Não foi possível retirar os itens.'));
    }
  }

  Future<void> _transferEnvelopeContents(Message envelope) async {
    try {
      final childIds = await _repo.getMessageIds(
        widget.conversationId,
        envelopeId: envelope.id,
      );
      if (!mounted) return;
      if (childIds.isEmpty) {
        _showSnack(tr('Este envelope não contém itens para transferir.'));
        return;
      }

      final targetId = await _pickEnvelope(excludedEnvelopeIds: [envelope.id]);
      if (targetId == null || !mounted) return;
      final locations = await _repo.moveToEnvelope(childIds, targetId);
      if (!mounted || locations.isEmpty) return;
      _showEnvelopeUndoSnack(tr('Conteúdo transferido.'), locations);
    } catch (error) {
      debugPrint(tr('Erro ao transferir conteúdo do envelope: $error'));
      if (mounted) _showSnack(tr('Não foi possível transferir o conteúdo.'));
    }
  }

  Future<void> _emptyEnvelope(Message envelope) async {
    try {
      final childIds = await _repo.getMessageIds(
        widget.conversationId,
        envelopeId: envelope.id,
      );
      if (!mounted) return;
      if (childIds.isEmpty) {
        _showSnack(tr('Este envelope já está vazio.'));
        return;
      }

      final moveToParent = await showDialog<bool>(
        context: context,
        builder: (context) => StandardDialog(
          icon: Icons.delete_sweep_outlined,
          title: Text(tr('Esvaziar envelope?')),
          content: Text(
            '${childIds.length} '
            '${childIds.length == 1 ? tr('item será retirado') : tr('itens serão retirados')}. '
            '${tr('Escolha onde colocá-los.')}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('Cancelar')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('Voltar à origem')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('Como próximas anotações')),
            ),
          ],
        ),
      );
      if (moveToParent == null || !mounted) return;

      final locations = moveToParent
          ? await _repo.moveToEnvelopeEnd(childIds, envelope.envelopeId)
          : await _repo.moveToEnvelope(childIds, null);
      if (!mounted || locations.isEmpty) return;
      _showEnvelopeUndoSnack(tr('Envelope esvaziado.'), locations);
    } catch (error) {
      debugPrint('Erro ao esvaziar o envelope: $error');
      if (mounted) _showSnack(tr('Não foi possível esvaziar o envelope.'));
    }
  }

  /// Copiar da folha "Enviar para envelope": envelopes da seleção
  /// são ignorados (com aviso na contagem), a cópia mantém a data
  /// original e a tag.
  Future<void> _copySelectionToEnvelope(
    List<Message> selected,
    String targetId,
  ) async {
    try {
      final copyableIds = selected
          .where((message) => message.tipo != MessageType.envelope)
          .map((message) => message.id)
          .toList();
      if (copyableIds.isEmpty) {
        _showSnack(tr('Envelopes ainda não podem ser copiados.'));
        return;
      }
      final skippedEnvelopes = selected.length - copyableIds.length;

      final result = await _repo.forwardMessages(
        destinationConversationId: widget.conversationId,
        messageIds: copyableIds,
        keepOriginalDate: true,
        carryTag: true,
        destinationEnvelopeId: targetId,
      );
      if (!mounted) return;
      final skippedMessage = skippedEnvelopes == 0
          ? ''
          : ' $skippedEnvelopes envelopes ignorados.';
      _showSnack(
        result.skippedCount == 0
            ? '${tr('${result.forwardedCount} cópias adicionadas ao envelope.')}$skippedMessage'
            : '${tr('${result.forwardedCount} cópias adicionadas; ')}'
                  '${tr('${result.skippedCount} arquivos indisponíveis.')}$skippedMessage',
      );
    } catch (error) {
      debugPrint(tr('Erro ao adicionar cópias ao envelope: $error'));
      if (mounted) _showSnack(tr('Não foi possível copiar os itens.'));
    }
  }

  Future<void> _duplicateSelection() async {
    if (_selectedIds.isEmpty) return;
    try {
      final selected = await _repo.getMessagesByIds(_selectedIds);
      final duplicateIds = selected
          .where((message) => message.tipo != MessageType.envelope)
          .map((message) => message.id)
          .toList();
      if (!mounted) return;
      if (duplicateIds.isEmpty) {
        _showSnack(tr('Envelopes ainda não podem ser duplicados.'));
        return;
      }
      final skippedEnvelopes = selected.length - duplicateIds.length;

      final result = await _repo.forwardMessages(
        destinationConversationId: widget.conversationId,
        messageIds: duplicateIds,
        keepOriginalDate: true,
        carryTag: true,
        destinationEnvelopeId: widget.envelopeId,
      );
      if (!mounted) return;
      final skippedMessage = skippedEnvelopes == 0
          ? ''
          : ' $skippedEnvelopes envelopes ignorados.';
      _showSnack(
        result.skippedCount == 0
            ? '${result.forwardedCount} itens duplicados.$skippedMessage'
            : '${result.forwardedCount} itens duplicados; '
                  '${tr('${result.skippedCount} arquivos indisponíveis.')}$skippedMessage',
      );
    } catch (error) {
      debugPrint('Erro ao duplicar itens: $error');
      if (mounted) _showSnack(tr('Não foi possível duplicar os itens.'));
    }
  }

  void _showEnvelopeUndoSnack(
    String message,
    List<EnvelopeLocation> locations,
  ) {
    _envelopeUndoLocations = locations;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 5),
          dismissDirection: DismissDirection.horizontal,
          action: SnackBarAction(
            label: tr('Desfazer'),
            onPressed: () async {
              final undo = _envelopeUndoLocations;
              _envelopeUndoLocations = null;
              if (!mounted || undo == null) return;
              try {
                await _repo.restoreEnvelopeLocations(undo);
                if (mounted) _showSnack(tr('Operação desfeita.'));
              } catch (error) {
                debugPrint(tr('Erro ao desfazer operação de envelope: $error'));
                if (mounted) _showSnack(tr('Não foi possível desfazer.'));
              }
            },
          ),
        ),
      );
  }

  /// Sprint 7 (7.2a-fix) — itens do `⋮` durante a seleção.
  /// Regras:
  /// - Ações em lote (Copiar/Compartilhar/Enviar para
  ///   envelope/Excluir/Data/Calendário) só fazem sentido com pelo
  ///   menos 1 anotação selecionada. Mover ou copiar para o envelope
  ///   é perguntado dentro da folha de seleção de envelope.
  /// - Ações individuais (Editar texto/Renomear) só com exatamente 1
  ///   selecionada, e conforme o tipo dela.
  /// - Sprint 21 (RF25): no modo Caderno o swipe de tag/detalhes não
  ///   existe, então "Definir tag" e "Detalhes" entram neste menu.
  List<PopupMenuEntry<String>> _buildSelectionMenuItems({
    required bool notebook,
  }) {
    final n = _selectedIds.length;
    final onlyOne = n == 1 ? _selectedSingleMessage() : null;

    return [
      // Sprint 7 (7.2b) — seleção ampla. Ambos habilitados só quando há
      // âncora (para "até aqui") ou anotações na nota (para "tudo").
      PopupMenuItem(
        value: 'select_to_anchor',
        enabled: _anchorId != null,
        child: ListTile(
          leading: Icon(Icons.unfold_more),
          title: Text(tr('Selecionar até aqui')),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      PopupMenuItem(
        value: 'select_all',
        enabled: _ordered.isNotEmpty || _totalCount > 0,
        child: ListTile(
          leading: Icon(Icons.select_all),
          title: Text(tr('Selecionar tudo')),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: 'copy',
        enabled: n > 0,
        child: ListTile(
          leading: Icon(Icons.copy_outlined),
          title: Text(tr('Copiar')),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      PopupMenuItem(
        value: 'share',
        enabled: n > 0,
        child: ListTile(
          leading: Icon(Icons.share_outlined),
          title: Text(tr('Compartilhar')),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      // Sprint 25 (RF27): "Encaminhar" e "Duplicar" tinham o tratamento
      // em `_onSelectionMenuSelected` (e `forwardMessages` no
      // repositório), mas não havia item de menu que os alcançasse —
      // sem eles, encaminhar/duplicar não funcionava para nenhum tipo,
      // incluindo a folha. Os itens foram recolocados aqui.
      PopupMenuItem(
        value: 'forward',
        enabled: n > 0,
        child: ListTile(
          leading: Icon(Icons.forward_outlined),
          title: Text(tr('Encaminhar…')),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      PopupMenuItem(
        value: 'duplicate',
        enabled: n > 0,
        child: ListTile(
          leading: Icon(Icons.copy_all_outlined),
          title: Text(tr('Duplicar')),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      // Uma entrada só para envelope: mover ou copiar é perguntado
      // dentro da folha de seleção de envelope.
      PopupMenuItem(
        value: 'send_to_envelope',
        enabled: n > 0,
        child: ListTile(
          leading: Icon(Icons.outbox_outlined),
          title: Text(tr('Enviar para envelope…')),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      if (widget.envelopeId != null)
        PopupMenuItem(
          value: 'remove_from_envelope',
          enabled: n > 0,
          child: ListTile(
            leading: Icon(Icons.drive_file_move_outlined),
            title: Text(tr('Retirar do envelope…')),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      PopupMenuItem(
        value: 'date',
        enabled: n > 0,
        child: ListTile(
          leading: Icon(Icons.event_outlined),
          title: Text(tr('Editar data')),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      PopupMenuItem(
        value: 'calendar_mark',
        enabled: n > 0,
        child: ListTile(
          leading: Icon(Icons.event_available_outlined),
          title: Text(tr('Marcar no calendário')),
          contentPadding: EdgeInsets.zero,
        ),
      ),
      // Sprint 21 (RF25) — no Caderno não há swipe: tag e detalhes
      // chegam por este menu.
      if (notebook) ...[
        PopupMenuItem(
          value: 'tag',
          enabled: n > 0,
          child: ListTile(
            leading: Icon(Icons.label_outline),
            title: Text(tr('Definir tag')),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        if (onlyOne != null)
          PopupMenuItem(
            value: 'details',
            child: ListTile(
              leading: Icon(Icons.info_outline),
              title: Text(tr('Detalhes')),
              contentPadding: EdgeInsets.zero,
            ),
          ),
      ],
      // Ações individuais: só com 1 selecionada.
      if (onlyOne?.tipo == MessageType.texto)
        PopupMenuItem(
          value: 'edit_text',
          child: ListTile(
            leading: Icon(Icons.edit_outlined),
            title: Text(tr('Editar texto')),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      if (onlyOne?.tipo == MessageType.envelope)
        PopupMenuItem(
          value: 'rename_envelope',
          child: ListTile(
            leading: Icon(Icons.drive_file_rename_outline),
            title: Text(tr('Editar informações')),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      if (onlyOne?.tipo == MessageType.envelope) ...[
        PopupMenuItem(
          value: 'transfer_envelope',
          child: ListTile(
            leading: Icon(Icons.drive_file_move_outline),
            title: Text(tr('Transferir conteúdo…')),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        PopupMenuItem(
          value: 'empty_envelope',
          child: ListTile(
            leading: Icon(Icons.inbox_outlined),
            title: Text(tr('Esvaziar envelope…')),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ],
      if (onlyOne != null &&
          onlyOne.tipo != MessageType.texto &&
          onlyOne.tipo != MessageType.envelope)
        PopupMenuItem(
          value: 'rename_file',
          child: ListTile(
            leading: Icon(Icons.drive_file_rename_outline),
            title: Text(tr('Renomear arquivo')),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      const PopupMenuDivider(),
      PopupMenuItem(
        value: 'delete',
        enabled: n > 0,
        child: ListTile(
          leading: Icon(Icons.delete_outline),
          title: Text(tr('Excluir')),
          contentPadding: EdgeInsets.zero,
        ),
      ),
    ];
  }

  /// Anotação única da seleção (se houver exatamente 1).
  Message? _selectedSingleMessage() {
    if (_selectedIds.length != 1) return null;
    final id = _selectedIds.first;
    for (final m in _ordered) {
      if (m.id == id) return m;
    }
    return null;
  }

  Future<void> _onSelectionMenuSelected(String value) async {
    switch (value) {
      // Sprint 7 (7.2b) — seleção ampla. NÃO saem da seleção: o usuário
      // acabou de ampliá-la; faz sentido continuar no modo.
      case 'select_to_anchor':
        _selectRangeToAnchor();
        return;
      case 'select_all':
        await _selectAll();
        return;

      case 'send_to_envelope':
        await _sendSelectionToEnvelope();
      case 'remove_from_envelope':
        await _removeSelectionFromEnvelope();
      case 'duplicate':
        await _duplicateSelection();
      case 'edit_text':
        final m = _selectedSingleMessage();
        if (m != null) await _editMessage(m);
      case 'rename_envelope':
        final m = _selectedSingleMessage();
        if (m != null) await _editMessage(m);
      case 'transfer_envelope':
        final m = _selectedSingleMessage();
        if (m != null) await _transferEnvelopeContents(m);
      case 'empty_envelope':
        final m = _selectedSingleMessage();
        if (m != null) await _emptyEnvelope(m);
      case 'rename_file':
        final m = _selectedSingleMessage();
        if (m != null) await _renameAttachment(m);
      case 'date':
        await _editDateMany();
      case 'tag':
        await _tagMany();
      case 'details':
        // Sprint 21 (RF25) — ver detalhes no modo Caderno (sem swipe).
        // Não é ação de conteúdo: mantém a seleção.
        final m = _selectedSingleMessage();
        if (m != null) {
          final tags =
              ref.read(tagsStreamProvider(widget.conversationId)).valueOrNull ??
              const <Tag>[];
          final tag = tags.where((t) => t.id == m.tagId).firstOrNull;
          final index = _ordered.indexWhere((x) => x.id == m.id);
          if (index >= 0) _openDetails(m, index, tag);
        }
        return;
      case 'calendar_mark':
        await _markSelectedForCalendar();
      case 'delete':
        await _deleteMany();
      case 'copy':
        await _copySelected();
      case 'forward':
        await _forwardSelected();
      case 'share':
        await _shareSelected();
    }
    // Após qualquer ação **destrutiva/de conteúdo** via `⋮` em seleção,
    // sair da seleção (comportamento consolidado). As ações de "seleção
    // ampla" acima já deram `return` antes, mantendo o modo.
    if (mounted) _exitSelection();
  }

  /// Copia o **texto** das anotações de texto selecionadas, em ordem de
  /// `position`, separadas por linha em branco. Mídia é ignorada com
  /// aviso (S7-6: copiar binário não é confiável no Flutter).
  ///
  /// Usa `getMessagesByIds` (7.1b) — sobrevive a seleções fora da janela
  /// paginada, porque busca por id no banco.
  Future<void> _copySelected() async {
    if (_selectedIds.isEmpty) return;
    final repo = ref.read(conversationRepositoryProvider);

    List<Message> messages;
    try {
      messages = await repo.getMessagesByIds(_selectedIds);
    } catch (e) {
      debugPrint(tr('Erro ao buscar anotações para copiar: $e'));
      _showSnack(tr('Não foi possível copiar.'));
      return;
    }
    if (!mounted) return;

    final texts = <String>[];
    var mediaCount = 0;
    var envelopeCount = 0;
    for (final m in messages) {
      if (m.tipo == MessageType.texto) {
        final t = m.conteudoTexto;
        if (t != null && t.trim().isNotEmpty) texts.add(t);
      } else if (m.tipo == MessageType.envelope) {
        envelopeCount++;
      } else {
        mediaCount++;
      }
    }

    if (texts.isEmpty) {
      _showSnack(
        mediaCount > 0 || envelopeCount > 0
            ? tr('Nenhum texto para copiar (mídia e envelopes não são copiados).')
            : tr('Nada para copiar.'),
      );
      return;
    }

    await Clipboard.setData(ClipboardData(text: texts.join('\n\n')));
    if (!mounted) return;

    final n = texts.length;
    final base =
        '$n ${n == 1 ? tr('anotação de texto copiada') : tr('anotações de texto copiadas')}';
    final skipped = <String>[
      if (mediaCount > 0)
        '$mediaCount ${mediaCount == 1 ? tr('arquivo não copiado') : tr('arquivos não copiados')}',
      if (envelopeCount > 0)
        '$envelopeCount ${envelopeCount == 1 ? tr('envelope não copiado') : tr('envelopes não copiados')}',
    ];
    _showSnack(skipped.isEmpty ? '$base.' : '$base. ${skipped.join('. ')}.');
  }

  /// Marca, na janela carregada, todas as anotações entre `_anchorId` e a
  /// **última selecionada** (inclusive). Se `_anchorId` não estiver na
  /// janela (anotação muito antiga, ainda não paginada), avisa.
  ///
  /// Não busca no banco: opera só sobre `_ordered` (a janela). Para
  /// alcançar fora da janela, use "Selecionar tudo".
  void _selectRangeToAnchor() {
    final anchor = _anchorId;
    if (anchor == null) {
      _showSnack(tr('Sem âncora: selecione uma anotação primeiro.'));
      return;
    }

    final anchorIdx = _ordered.indexWhere((m) => m.id == anchor);
    if (anchorIdx < 0) {
      _showSnack(
        '${tr('A âncora não está na janela atual. Role a lista ou use ')}'
        '"Selecionar tudo".',
      );
      return;
    }

    // Fim do intervalo: a última selecionada por ordem de `position`
    // (garante que "até aqui" se estenda até o ponto mais recente que o
    // usuário tocou, não importa a ordem de cliques).
    int? endIdx;
    if (_selectedIds.isNotEmpty) {
      final selectedInWindow = _ordered
          .asMap()
          .entries
          .where((e) => _selectedIds.contains(e.value.id))
          .map((e) => e.key)
          .toList();
      if (selectedInWindow.isNotEmpty) {
        endIdx = selectedInWindow.reduce((a, b) => a > b ? a : b);
      }
    }
    endIdx ??= anchorIdx;

    final lo = anchorIdx < endIdx ? anchorIdx : endIdx;
    final hi = anchorIdx < endIdx ? endIdx : anchorIdx;

    setState(() {
      for (var i = lo; i <= hi; i++) {
        _selectedIds.add(_ordered[i].id);
      }
    });
    HapticFeedback.selectionClick();
  }

  void _cancelBatch() {
    // Avança a geração: todo lote em andamento para no próximo
    // lote; quem começar depois não nasce cancelado.
    _batchCancelEpoch++;
  }

  /// Sprint 7 (7.5) — compartilha as anotações selecionadas via share
  /// sheet do sistema. Aviso S7-8 quando a origem é protegida (os
  /// metadados vão para fora em claro). Roda dentro do `AppLockShield`
  /// para o Z1 não fechar a nota no meio do share.
  Future<void> _shareSelected() async {
    if (_selectedIds.isEmpty) return;

    final repo = ref.read(conversationRepositoryProvider);

    // Busca as anotações (decifradas, em ordem de position).
    List<Message> messages;
    try {
      messages = await repo.getMessagesByIds(_selectedIds);
    } catch (e) {
      debugPrint(tr('Erro ao buscar anotações para compartilhar: $e'));
      _showSnack(tr('Não foi possível compartilhar.'));
      return;
    }
    if (messages.isEmpty || !mounted) return;
    final envelopeCount = messages
        .where((message) => message.tipo == MessageType.envelope)
        .length;
    messages = messages
        .where((message) => message.tipo != MessageType.envelope)
        .toList();
    if (envelopeCount > 0) {
      _showSnack(
        tr('Envelopes ainda não podem ser encaminhados nem compartilhados.'),
      );
    }
    if (messages.isEmpty) return;

    // Aviso S7-8 se a origem é protegida.
    final sourceConv = await repo.getById(widget.conversationId);
    if (!mounted) return;
    if (sourceConv?.protegidoPorSenha == true) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => StandardDialog(
          icon: Icons.share_outlined,
          title: Text(tr('Compartilhar de nota protegida?')),
          content: Text(
            tr('Os textos e nomes dos arquivos serão enviados para outro aplicativo, fora da criptografia desta nota.'),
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

    // Executa dentro do escudo (picker/share põe o app em paused).
    final shareService = ref.read(shareServiceProvider);
    final shield = ref.read(appLockShieldProvider);

    ShareResult? result;
    try {
      // A pílula cobre SÓ a preparação (copiar arquivos/exportar
      // Folha), com progresso arquivo a arquivo. A folha do sistema
      // abre depois, já sem pílula: esperar o usuário escolher ou
      // cancelar não é carregamento — cobrir essa espera deixava a
      // pílula travada em "Preparando compartilhamento...".
      final prepared = await BackgroundLoading.run(
        tr('Preparando compartilhamento...'),
        (task) => shareService.prepareShare(
          messages,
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
        total: ShareService.shareFileCount(messages),
      );
      result = await shield.run(() => shareService.sharePrepared(prepared));
    } catch (e) {
      debugPrint('Erro ao compartilhar: $e');
      // Falha de espaço/cópia nomeia o problema; o resto fica no
      // aviso genérico de sempre.
      final detail = e.toString();
      if (mounted) {
        _showSnack(
          detail.contains('Espaço insuficiente') ||
                  detail.contains('Não foi possível preparar o arquivo')
              ? tr(detail.replaceFirst('Exception: ', ''))
              : tr('Não foi possível compartilhar.'),
        );
      }
      return;
    }
    if (!mounted) return;

    _exitSelection();

    // Feedback opcional: só informa em caso de erro do plugin.
    if (result != null && result.status == ShareResultStatus.unavailable) {
      _showSnack(tr('Nenhum aplicativo disponível para receber o conteúdo.'));
    }
  }

  /// Sprint 7 (7.4) — encaminha as anotações selecionadas para outra
  /// nota. Passos:
  /// 1. `DestinationPickerScreen` (com a origem desabilitada).
  /// 2. `showForwardOptionsDialog` (data/tag + aviso S7-8).
  /// 3. `forwardMessages` no destino (repositório).
  /// 4. Snack com resumo + "Abrir nota".
  Future<void> _forwardSelected() async {
    if (_selectedIds.isEmpty) return;
    final repo = ref.read(conversationRepositoryProvider);
    List<Message> selectedMessages;
    try {
      selectedMessages = await repo.getMessagesByIds(_selectedIds);
    } catch (e) {
      debugPrint(tr('Erro ao buscar anotações para encaminhar: $e'));
      _showSnack(tr('Não foi possível encaminhar.'));
      return;
    }
    if (!mounted) return;
    final envelopeCount = selectedMessages
        .where((message) => message.tipo == MessageType.envelope)
        .length;
    final messageIds = selectedMessages
        .where((message) => message.tipo != MessageType.envelope)
        .map((message) => message.id)
        .toList();
    if (envelopeCount > 0) {
      _showSnack(tr('Envelopes ainda não podem ser encaminhados.'));
    }
    if (messageIds.isEmpty) return;

    // 1) Escolher destino.
    final destinationId = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => DestinationPickerScreen(
          disabledConversationId: widget.conversationId,
          subtitle:
              tr('${messageIds.length} ${messageIds.length == 1 ? "anotação selecionada" : "anotações selecionadas"}'),
        ),
      ),
    );
    if (destinationId == null || !mounted) return;

    // 2) Opções + aviso de segurança.
    final destConv = await ref
        .read(conversationRepositoryProvider)
        .getById(destinationId);
    if (destConv == null || !mounted) {
      _showSnack(tr('Nota de destino indisponível.'));
      return;
    }
    final sourceConv = await ref
        .read(conversationRepositoryProvider)
        .getById(widget.conversationId);
    if (sourceConv == null || !mounted) return;

    final options = await showForwardOptionsDialog(
      context,
      messageCount: messageIds.length,
      sourceProtected: sourceConv.protegidoPorSenha,
      destinationProtected: destConv.protegidoPorSenha,
    );
    if (options == null || !mounted) return;

    // 3) Executa.
    ForwardResult result;
    try {
      result = await repo.forwardMessages(
        destinationConversationId: destinationId,
        messageIds: messageIds,
        keepOriginalDate: options.keepOriginalDate,
        carryTag: options.carryTag,
      );
    } catch (e) {
      debugPrint('Erro ao encaminhar: $e');
      _showSnack(tr('Não foi possível encaminhar.'));
      return;
    }
    if (!mounted) return;

    // 4) Feedback.
    _exitSelection();

    final forwarded = result.forwardedCount;
    final skipped = result.skippedCount;
    final base =
        tr('$forwarded ${forwarded == 1 ? "anotação encaminhada" : "anotações encaminhadas"}');
    final skipMsg = skipped > 0
        ? tr(' ($skipped ${skipped == 1 ? "ignorada" : "ignoradas"}: arquivo indisponível)')
        : '';

    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('$base$skipMsg em "${destConv.tituloExibido}".'),
          action: SnackBarAction(
            label: tr('Abrir'),
            onPressed: () {
              if (!mounted) return;
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ChatScreen(conversationId: destinationId),
                ),
              );
            },
          ),
          duration: const Duration(seconds: 5),
          dismissDirection: DismissDirection.horizontal,
        ),
      );
  }

  /// Marca todas as anotações reais da nota, inclusive as fora da
  /// janela. Usa `getMessageIds` (7.1b) — só ids, sem conteúdo.
  ///
  /// Em nota protegida, também funciona: `getMessageIds` não decifra
  /// nada, só lê `id`s ordenados por `position`.
  Future<void> _selectAll() async {
    final repo = ref.read(conversationRepositoryProvider);
    try {
      final ids = await repo.getMessageIds(
        widget.conversationId,
        envelopeId: widget.envelopeId,
      );
      if (!mounted) return;
      if (ids.isEmpty) {
        _showSnack(tr('Nenhuma anotação nesta nota.'));
        return;
      }
      setState(() {
        _selectedIds
          ..clear()
          ..addAll(ids);
        // Em "selecionar tudo" a âncora perde sentido: qualquer "até
        // aqui" posterior seria a anotação inteira de novo.
        _anchorId = null;
      });
      _showSnack(
        '${ids.length} ${ids.length == 1 ? tr('anotação selecionada') : tr('anotações selecionadas')}.',
      );
    } catch (e) {
      debugPrint('Erro ao selecionar tudo: $e');
      _showSnack(tr('Não foi possível selecionar tudo.'));
    }
  }

  Future<void> _tagMany() async {
    if (_selectedIds.isEmpty) return;
    _dismissKeyboard();
    final choice = await showTagPickerManySheet(
      context,
      conversationId: widget.conversationId,
      count: _selectedIds.length,
    );
    if (choice == null || !mounted) return;
    if (choice.tagId == null && !choice.clear) return; // cancelado

    try {
      await ref
          .read(conversationRepositoryProvider)
          .setMessageTagMany(_selectedIds, choice.clear ? null : choice.tagId);
      if (!mounted) return;
      _showSnack(
        choice.clear
            ? tr('Tag removida de ${_selectedIds.length} anotações.')
            : tr('Tag aplicada a ${_selectedIds.length} anotações.'),
      );
    } catch (e) {
      debugPrint('Erro ao aplicar tag em lote: $e');
      _showSnack(tr('Não foi possível aplicar a tag.'));
    }
  }

  /// Edita a data de várias anotações de uma vez (`setMessageDateMany`).
  Future<void> _editDateMany() async {
    if (_selectedIds.isEmpty) return;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      helpText: tr('Nova data para as anotações'),
    );
    if (picked == null || !mounted) return;

    try {
      await ref
          .read(conversationRepositoryProvider)
          .setMessageDateMany(_selectedIds, picked);
      if (!mounted) return;
      _showSnack(tr('Data alterada em ${_selectedIds.length} anotações.'));
    } catch (e) {
      debugPrint('Erro ao alterar data em lote: $e');
      _showSnack(tr('Não foi possível alterar a data.'));
    }
  }

  /// Exclui várias anotações (`deleteMessagesMany`, com blocagem de 500
  /// ids internamente — 7.1c). Confirmação conta anotações.
  Future<void> _deleteMany() async {
    if (_selectedIds.isEmpty) return;
    final repo = ref.read(conversationRepositoryProvider);
    final selectedMessages = await repo.getMessagesByIds(_selectedIds);
    if (!mounted) return;
    final count = await repo.countMessagesToDelete(_selectedIds);
    final containsEnvelope = selectedMessages.any(
      (message) => message.tipo == MessageType.envelope,
    );
    if (!mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.delete_outline,
        title: Text('${tr('Excluir')} $count ${count == 1 ? tr('anotação') : tr('anotações')}?'),
        content: Text(
          containsEnvelope
              ? tr('Os itens dentro dos envelopes selecionados também serão ') +
                    tr('excluídos. Essa ação não pode ser desfeita.')
              : tr('Essa ação não pode ser desfeita.'),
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

    try {
      await repo.deleteMessagesMany(_selectedIds);
      // O repositório já apaga os rascunhos das excluídas; o mapa
      // desta tela também, para um flush posterior não ressuscitar
      // rascunho de anotação que não existe mais.
      for (final id in _selectedIds) {
        _pendingDrafts.remove(id);
        _editDraftDebounces.remove(id)?.cancel();
      }
      if (!mounted) return;
      // Seleção zerada e volta ao modo normal.
      _exitSelection();
      _showSnack(
        '$count ${count == 1 ? tr('anotação excluída') : tr('anotações excluídas')}.',
      );
    } catch (e) {
      debugPrint('Erro ao excluir em lote: $e');
      _showSnack(tr('Não foi possível excluir.'));
    }
  }

  /// RF05 — abre o sheet "Pesquisar" e executa o modo escolhido.
  /// RF05 — abre o sheet "Pesquisar" e executa o modo escolhido.
  Future<void> _openSearchMenu() async {
    _dismissKeyboard();
    final request = await showSearchOptionsSheet(context);
    if (request == null || !mounted) return;

    switch (request.mode) {
      case SearchMode.goToDate:
        await _searchByDate();
      case SearchMode.wordInConversation:
        await _startWordSearch(request.query ?? '');
      case SearchMode.resultsList:
        final tags =
            ref.read(tagsStreamProvider(widget.conversationId)).valueOrNull ??
            const <Tag>[];
        final filter = await showSearchFilterSheet(
          context,
          filter: MessageFilter.empty,
          availableTags: tags,
        );
        if (filter != null && mounted) await _openResultsList(filter);
    }
  }

  /// RF05 — data simples: vai para a primeira anotação do dia escolhido.
  Future<void> _searchByDate() async {
    final messages = await _loadAllMessages();
    if (!mounted) return;
    if (messages.isEmpty) {
      _showSnack(tr('Esta nota ainda não tem anotações.'));
      return;
    }

    DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

    // Período coberto pela nota (as datas podem ter sido editadas
    // manualmente, então não dá para assumir que a lista está em ordem).
    var first = dateOnly(messages.first.data);
    var last = first;
    for (final m in messages) {
      final d = dateOnly(m.data);
      if (d.isBefore(first)) first = d;
      if (d.isAfter(last)) last = d;
    }

    final picked = await showDatePicker(
      context: context,
      initialDate: last,
      firstDate: first,
      lastDate: last,
      helpText: tr('Ir para o dia'),
    );
    if (picked == null || !mounted) return;

    // Relê a lista: pode ter mudado enquanto o calendário estava aberto.
    final current =
        ref.read(messagesStreamProvider(widget.conversationId)).valueOrNull ??
        messages;
    final index = firstIndexOnDate(current, picked);
    if (index == null) {
      _showSnack(tr('Nenhuma anotação em ${formatDate(picked)}.'));
      return;
    }

    _goToMessage(
      index: index,
      total: current.length,
      messageId: current[index].id,
    );
  }

  Future<void> _startWordSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    final messages = await _loadAllMessages();
    if (!mounted) return;
    if (messages.isEmpty) {
      _showSnack(tr('Esta nota ainda não tem anotações.'));
      return;
    }

    final filter = MessageFilter(text: trimmed);
    final hits = searchMessages(messages, filter);
    if (hits.isEmpty) {
      _showSnack(tr('Nenhuma anotação com "$trimmed".'));
      return;
    }

    _searchSession.start(trimmed, hits);

    _goToCurrentOccurrence();
  }

  void _closeWordSearch() {
    _searchSession.close();
  }

  void _goToCurrentOccurrence() {
    final hit = _searchSession.currentHit;
    if (hit == null) return;
    final total =
        ref
            .read(messagesStreamProvider(widget.conversationId))
            .valueOrNull
            ?.length ??
        _searchSession.hits.length;
    _goToMessage(index: hit.index, total: total, messageId: hit.message.id);
  }

  void _nextOccurrence() {
    if (_searchSession.hits.isEmpty) return;
    _searchSession.next();
    _goToCurrentOccurrence();
  }

  void _previousOccurrence() {
    if (_searchSession.hits.isEmpty) return;
    _searchSession.previous();
    _goToCurrentOccurrence();
  }

  /// Destaque de busca para uma anotação (da sessão compartilhada).
  SearchHighlight? _highlightFor(Message message) =>
      _searchSession.highlightFor(message);

  Future<void> _openResultsList(MessageFilter filter) async {
    final messages = await _loadAllMessages();
    if (!mounted) return;
    if (messages.isEmpty) {
      _showSnack(tr('Esta nota ainda não tem anotações.'));
      return;
    }

    // Feedback rápido quando o texto não casa com nada (evita abrir uma
    // tela vazia sem explicação).
    if (filter.hasText) {
      final preview = searchMessages(messages, filter);
      if (preview.isEmpty) {
        _showSnack(tr('Nenhuma anotação com "${filter.text}".'));
        return;
      }
    }

    final hit = await Navigator.push<SearchHit>(
      context,
      MaterialPageRoute(
        builder: (_) => SearchResultsScreen(
          conversationId: widget.conversationId,
          initialFilter: filter,
        ),
      ),
    );
    if (hit == null || !mounted) return;

    // `hit.index` é cronológico; `_goToMessage` converte para o índice
    // invertido da lista. Usamos a contagem atual do stream.
    final current =
        ref.read(messagesStreamProvider(widget.conversationId)).valueOrNull ??
        messages;
    _goToMessage(
      index: hit.index,
      total: current.length,
      messageId: hit.message.id,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _searchSession.removeListener(_onSearchSessionChanged);
    showInNoteSignal.removeListener(_onShowInNote);
    if (_registeredRoute != null) {
      _searchSession.unregisterScreen(_registeredRoute!);
    }
    _envelopeUndoLocations = null;
    _debounce?.cancel();
    _highlightTimer?.cancel();
    _autoScrollTimer?.cancel();
    _countSub?.cancel();
    _pageSub?.cancel();
    _positionsListener.itemPositions.removeListener(_onPositionsChanged);
    WidgetsBinding.instance.removeObserver(this);

    // RF02.1 — não perde o rascunho ao sair (sem usar `ref` aqui).
    if (_draftLoaded && !_protected) {
      unawaited(_repo.saveDraft(widget.conversationId, _controller.text));
    }

    // Idem a alteração parcial de uma anotação em edição: o
    // rascunho já está em memória e a gravação em disco sai agora.
    _flushAnnotationDrafts();

    _controller.dispose();
    _blankFocus.dispose();
    _composerUndo.dispose();
    _editController?.dispose();
    _move.dispose();
    super.dispose();
  }

  /// RF02.4 / RF03 — reescreve o conteúdo sem alterar a data original.
  ///
  /// Envelope: diálogo de renomear (como antes). Texto: edição inline
  /// no próprio balão/linha — só marca a anotação como em edição; o
  /// balão vira o campo editável e o salvar persiste via
  /// [_saveInlineEdit]. Não abre mais outra tela nem pop-up.
  Future<void> _editMessage(Message message) async {
    // Envelope/lista/tabela abrem formulário próprio: o foco sai do
    // campo de escrita antes, para o teclado não voltar sozinho
    // quando o formulário fechar. Texto comum segue para a edição
    // inline, que precisa do teclado.
    if (message.tipo == MessageType.envelope ||
        (message.tipo == MessageType.texto &&
            (isTableText(message.conteudoTexto ?? '') ||
                isChecklistText(message.conteudoTexto ?? '')))) {
      _dismissKeyboard();
    }
    final isEnvelope = message.tipo == MessageType.envelope;
    if (isEnvelope) {
      final controller = TextEditingController(
        text: message.conteudoTexto ?? '',
      );
      final newContent = await showDialog<String>(
        context: context,
        builder: (context) => LandscapeFormDialog(
          icon: Icons.drive_file_rename_outline,
          title: Text(tr('Renomear envelope')),
          content: TextField(controller: controller, autofocus: true),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('Cancelar')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: Text(tr('Salvar')),
            ),
          ],
        ),
      );
      if (newContent == null || newContent.isEmpty || !mounted) return;
      await ref
          .read(conversationRepositoryProvider)
          .updateMessageContent(message.id, newContent);
      return;
    }
    if (message.tipo != MessageType.texto) return;
    if (!mounted) return;
    final text = message.conteudoTexto ?? '';
    if (isTableText(text)) {
      await _editTableAnnotation(message);
      return;
    }
    if (isChecklistText(text)) {
      await _editChecklistAnnotation(message);
      return;
    }
    // Com rascunho pendente, a edição continua da alteração parcial,
    // não do texto salvo.
    final draft = _pendingDrafts[message.id];
    _startInlineEdit(
      message,
      draftText: draft != null && draft.kind == AnnotationEditKind.text
          ? draft.draftText
          : null,
    );
  }

  // -------------------------------------------------------------------
  // Rascunho de edição de anotação (texto / lista / tabela)
  // -------------------------------------------------------------------

  /// Guarda a alteração parcial: memória já (trocar de tela/anotação
  /// na mesma sessão nunca perde) e disco com debounce de 400 ms —
  /// ou já, com [persistNow] (sair da tela/app). Voltar ao texto
  /// original apaga o rascunho: não há mais alteração pendente.
  void _rememberAnnotationDraft({
    required String messageId,
    required String? envelopeId,
    required AnnotationEditKind kind,
    required String baseText,
    required String draftText,
    bool persistNow = false,
  }) {
    if (draftText == baseText) {
      _forgetAnnotationDraft(messageId);
      return;
    }
    final draft = AnnotationEditDraft(
      messageId: messageId,
      conversationId: widget.conversationId,
      envelopeId: envelopeId,
      kind: kind,
      baseText: baseText,
      draftText: draftText,
      updatedAt: DateTime.now(),
    );
    EditDraftStore.rememberAnnotation(draft);
    _pendingDrafts[messageId] = draft;
    _editDraftDebounces.remove(messageId)?.cancel();
    if (persistNow) {
      unawaited(_persistAnnotationDraft(draft));
    } else {
      _editDraftDebounces[messageId] = Timer(
        const Duration(milliseconds: 400),
        () => unawaited(_persistAnnotationDraft(draft)),
      );
    }
  }

  Future<void> _persistAnnotationDraft(AnnotationEditDraft draft) async {
    // Um rascunho mais novo (ou o descarte) já tomou o lugar deste:
    // gravar agora ressuscitaria a alteração antiga.
    if (!identical(
      EditDraftStore.annotationInMemory(draft.messageId),
      draft,
    )) {
      return;
    }
    final encoded = await _repo.encodeEditDraftPayload(
      widget.conversationId,
      draft.encode(),
    );
    // Cancelou/salvou enquanto cifrava: não ressuscita o rascunho.
    if (!identical(
      EditDraftStore.annotationInMemory(draft.messageId),
      draft,
    )) {
      return;
    }
    await EditDraftStore.persistAnnotation(draft, encoded);
  }

  /// Descarta o rascunho (salvou ou cancelou): o original volta a
  /// ser o que aparece, sem indicador.
  void _forgetAnnotationDraft(String messageId) {
    _editDraftDebounces.remove(messageId)?.cancel();
    _pendingDrafts.remove(messageId);
    unawaited(EditDraftStore.forgetAnnotation(messageId));
  }

  /// Grava já todos os rascunhos pendentes (sair da tela, trocar de
  /// nota/envelope, app em segundo plano, fechar). A edição inline
  /// aberta entra com o texto como está no campo.
  void _flushAnnotationDrafts() {
    final editingId = _editingMessageId;
    final controller = _editController;
    final initialText = _editingInitialText;
    if (editingId != null && controller != null && initialText != null) {
      _rememberAnnotationDraft(
        messageId: editingId,
        envelopeId: _editingEnvelopeId,
        kind: AnnotationEditKind.text,
        baseText: initialText,
        draftText: controller.text,
        persistNow: true,
      );
    }
    for (final draft in _pendingDrafts.values.toList()) {
      _editDraftDebounces.remove(draft.messageId)?.cancel();
      unawaited(_persistAnnotationDraft(draft));
    }
  }

  /// Carrega os rascunhos pendentes deste nível ao abrir a nota e
  /// retoma a edição de texto mais recente. Rascunho de anotação
  /// excluída ou já salva por outro caminho é descartado; o de outro
  /// envelope fica para a tela daquele nível.
  Future<void> _loadAnnotationDrafts() async {
    final drafts = await EditDraftStore.loadAnnotationDrafts(
      widget.conversationId,
      decode: (stored) =>
          _repo.decodeEditDraftPayload(widget.conversationId, stored),
    );
    if (!mounted || _disposed) return;
    // Sem filtrar pelo envelope gravado no rascunho: a anotação pode
    // ter mudado de nível depois, e quem decide é o envelope atual
    // dela — assim o rascunho acompanha a anotação dentro da nota.
    if (drafts.isNotEmpty) {
      final messages = await _repo.getMessagesByIds(
        drafts.map((draft) => draft.messageId),
      );
      if (!mounted || _disposed) return;
      final byId = {for (final message in messages) message.id: message};
      for (final draft in drafts) {
        final message = byId[draft.messageId];
        if (message == null || message.tipo != MessageType.texto) {
          unawaited(EditDraftStore.forgetAnnotation(draft.messageId));
          continue;
        }
        // Mudou de nível depois do rascunho: ele espera na tela de lá.
        if (message.envelopeId != widget.envelopeId) continue;
        // O conteúdo salvo já é o do rascunho (salvou por outro
        // caminho): nada pendente.
        if ((message.conteudoTexto ?? '') == draft.draftText) {
          unawaited(EditDraftStore.forgetAnnotation(draft.messageId));
          continue;
        }
        _pendingDrafts[draft.messageId] = draft;
      }
    }
    _annotationDraftsLoaded = true;
    final textDrafts =
        _pendingDrafts.values
            .where((draft) => draft.kind == AnnotationEditKind.text)
            .toList()
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    _autoResumeDraftId = textDrafts.firstOrNull?.messageId;
    if (mounted) setState(() {});
    unawaited(_maybeAutoResumeDraft());
  }

  /// Ao voltar para a nota, a edição de texto pendente mais recente
  /// reabre em estado de alteração, com a mudança parcial no campo
  /// (rolando até a anotação se ela estiver fora da janela). Lista e
  /// tabela não reabrem o editor sozinhas: mostram o indicador
  /// "Edição não salva" com Continuar/Descartar. Uma vez por tela —
  /// cancelar/salvar resolve, e os demais rascunhos ficam no
  /// indicador.
  Future<void> _maybeAutoResumeDraft() async {
    if (_autoResumeDraftDone ||
        !_annotationDraftsLoaded ||
        !_paginationReady) {
      return;
    }
    if (widget.initialMessageId != null ||
        _locked ||
        _selecting ||
        _searchActive ||
        _editingMessageId != null) {
      _autoResumeDraftDone = true;
      return;
    }
    final draftId = _autoResumeDraftId;
    if (draftId == null) return;
    final draft = _pendingDrafts[draftId];
    _autoResumeDraftDone = true;
    if (draft == null) return;
    if (!_ids.contains(draft.messageId)) {
      await _scrollToMessageById(draft.messageId);
    }
    if (!mounted || _disposed || _editingMessageId != null) return;
    final message = _ordered
        .where((m) => m.id == draft.messageId)
        .firstOrNull;
    if (message == null) return;
    _startInlineEdit(message, draftText: draft.draftText);
  }

  /// Indicador "Edição não salva": continuar de onde parou (o mesmo
  /// caminho do toque na anotação) ou descartar e voltar ao
  /// original.
  void _resumePendingDraft(Message message) => _editMessage(message);

  void _discardPendingDraft(Message message) {
    _forgetAnnotationDraft(message.id);
    if (mounted) setState(() {});
  }

  /// Estaciona a edição inline aberta antes de abrir outro editor:
  /// a alteração parcial vira rascunho pendente (indicador), em vez
  /// de ser descartada como antes.
  void _parkInlineEdit() {
    if (_editingMessageId == null) return;
    _flushAnnotationDrafts();
    _endInlineEdit();
  }

  /// Edição da lista de tarefas com rascunho: cada alteração parcial
  /// é guardada; sair sem salvar mantém o rascunho (indicador),
  /// Cancelar descarta e volta ao original, Salvar grava pelo
  /// caminho de sempre e limpa o rascunho.
  Future<void> _editChecklistAnnotation(Message message) async {
    _parkInlineEdit();
    final base = message.conteudoTexto ?? '';
    final draft = _pendingDrafts[message.id];
    final initial =
        draft != null && draft.kind == AnnotationEditKind.checklist
        ? checklistItems(draft.draftText)
        : checklistItems(base);
    var discarded = false;
    final items = await showChecklistEditorDialog(
      context,
      initial: initial,
      onChanged: (items) => _rememberAnnotationDraft(
        messageId: message.id,
        envelopeId: message.envelopeId,
        kind: AnnotationEditKind.checklist,
        baseText: base,
        draftText: replaceChecklist(base, items),
      ),
      onDiscardDraft: () {
        discarded = true;
        _forgetAnnotationDraft(message.id);
      },
    );
    if (!mounted) return;
    if (items == null) {
      if (!discarded) _flushAnnotationDrafts();
      setState(() {});
      return;
    }
    try {
      await _repo.updateMessageContent(
        message.id,
        replaceChecklist(base, items),
      );
    } catch (e) {
      debugPrint('Erro ao salvar anotação: $e');
      if (!mounted) return;
      _showSnack(tr('Não foi possível salvar a anotação.'));
      _flushAnnotationDrafts();
      setState(() {});
      return;
    }
    _forgetAnnotationDraft(message.id);
    if (mounted) setState(() {});
  }

  /// Idem [_editChecklistAnnotation], para a tabela.
  Future<void> _editTableAnnotation(Message message) async {
    _parkInlineEdit();
    final base = message.conteudoTexto ?? '';
    final draft = _pendingDrafts[message.id];
    final initial =
        (draft != null && draft.kind == AnnotationEditKind.table
            ? tableRows(draft.draftText)
            : null) ??
        tableRows(base);
    var discarded = false;
    final rows = await showTableEditorDialog(
      context,
      initial: initial,
      onChanged: (rows) => _rememberAnnotationDraft(
        messageId: message.id,
        envelopeId: message.envelopeId,
        kind: AnnotationEditKind.table,
        baseText: base,
        draftText: replaceTable(base, rows),
      ),
      onDiscardDraft: () {
        discarded = true;
        _forgetAnnotationDraft(message.id);
      },
    );
    if (!mounted) return;
    if (rows == null) {
      if (!discarded) _flushAnnotationDrafts();
      setState(() {});
      return;
    }
    try {
      await _repo.updateMessageContent(message.id, replaceTable(base, rows));
    } catch (e) {
      debugPrint('Erro ao salvar anotação: $e');
      if (!mounted) return;
      _showSnack(tr('Não foi possível salvar a anotação.'));
      _flushAnnotationDrafts();
      setState(() {});
      return;
    }
    _forgetAnnotationDraft(message.id);
    if (mounted) setState(() {});
  }

  /// Começa a edição inline: o balão/linha vira o campo editável e,
  /// no lugar do campo de nova anotação (composer), entra a barra de
  /// edição com Cancelar/Salvar — os dois campos na tela ao mesmo
  /// tempo confundiam o usuário. O rascunho de nova anotação
  /// ([_controller]) não é tocado: ao sair da edição ele volta como
  /// estava. Tocar noutra anotação enquanto edita troca a edição
  /// para ela; a alteração parcial da anterior vira rascunho
  /// pendente (indicador "Edição não salva"), não é descartada.
  /// Com [draftText], o campo abre com a alteração parcial guardada
  /// e o Salvar já nasce habilitado contra o texto salvo.
  void _startInlineEdit(Message message, {String? draftText}) {
    if (_editingMessageId != null && _editingMessageId != message.id) {
      _flushAnnotationDrafts();
    }
    final previous = _editController;
    final initialText = message.conteudoTexto ?? '';
    final controller = TextEditingController(text: draftText ?? initialText);
    if (draftText != null) {
      controller.selection = TextSelection.collapsed(
        offset: controller.text.length,
      );
    }
    // Cada tecla alimenta o rascunho da alteração parcial.
    controller.addListener(() {
      if (_editingMessageId != message.id ||
          !identical(_editController, controller)) {
        return;
      }
      _rememberAnnotationDraft(
        messageId: message.id,
        envelopeId: message.envelopeId,
        kind: AnnotationEditKind.text,
        baseText: initialText,
        draftText: controller.text,
      );
    });
    setState(() {
      _editingMessageId = message.id;
      _editingInitialText = initialText;
      _editingEnvelopeId = message.envelopeId;
      _editController = controller;
      _savingEdit = false;
    });
    // O campo da edição anterior desmonta neste rebuild; descartar o
    // controller só depois do frame evita "usado após dispose".
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => previous.dispose(),
      );
    }
    // Abaixa a anotação em edição até a borda inferior dela
    // encostar na borda superior do teclado: mede a distância
    // entre a parte de baixo do item e a parte de baixo da área
    // da lista (que termina onde o teclado começa) e rola
    // exatamente essa distância. Repete durante a animação do
    // teclado, que muda a altura no meio do caminho.
    for (final delay in const [300, 650, 1050]) {
      Future.delayed(Duration(milliseconds: delay), () {
        if (!mounted || _editingMessageId != message.id) return;
        _alignEditingToKeyboard();
      });
    }
  }

  void _alignEditingToKeyboard() {
    final editingIndex = _ordered.indexWhere(
      (m) => m.id == _editingMessageId,
    );
    if (editingIndex < 0) return;
    _ItemProbeState? probe;
    for (final candidate in _probes) {
      if (candidate.index == editingIndex && candidate.mounted) {
        probe = candidate;
        break;
      }
    }
    final item = probe?.context.findRenderObject();
    final area = _listAreaKey.currentContext?.findRenderObject();
    if (item is! RenderBox || !item.hasSize) return;
    if (area is! RenderBox || !area.hasSize) return;
    final itemBottom = item.localToGlobal(Offset(0, item.size.height)).dy;
    final areaBottom = area.localToGlobal(Offset(0, area.size.height)).dy;
    final delta = areaBottom - itemBottom;
    if (delta.abs() < 2) return;
    // Lista invertida: offset positivo mostra anotações mais
    // antigas, ou seja, desce o conteúdo na tela.
    unawaited(
      _scrollOffsetController.animateScroll(
        offset: delta,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      ),
    );
  }

  /// Encerra a edição inline (salvou ou cancelou): a barra de edição
  /// sai, o composer volta com o rascunho preservado e o balão/linha
  /// é reconstruído com o conteúdo do banco.
  void _endInlineEdit() {
    final controller = _editController;
    setState(() {
      _editingMessageId = null;
      _editingInitialText = null;
      _editingEnvelopeId = null;
      _editController = null;
      _savingEdit = false;
    });
    // Idem [_startInlineEdit]: o campo do balão/linha ainda desmonta
    // neste rebuild, então o dispose espera o fim do frame.
    if (controller != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => controller.dispose(),
      );
    }
  }

  /// Salva a edição inline: o mesmo caminho de persistência do antigo
  /// editor em tela cheia — só o `conteudoTexto` muda; data, tag e
  /// posição ficam intactas (ver `updateMessageContent`). Em caso de
  /// erro, avisa e continua editando para tentar de novo.
  Future<void> _saveInlineEdit() async {
    final messageId = _editingMessageId;
    final controller = _editController;
    if (messageId == null || controller == null || _savingEdit) return;
    if (controller.text == _editingInitialText) return;
    setState(() => _savingEdit = true);
    try {
      await ref
          .read(conversationRepositoryProvider)
          .updateMessageContent(messageId, controller.text.trim());
    } catch (e) {
      debugPrint('Erro ao salvar anotação: $e');
      // Não salvou: o rascunho continua guardado para tentar de novo.
      _flushAnnotationDrafts();
      if (!mounted) return;
      _showSnack(tr('Não foi possível salvar a anotação.'));
      setState(() => _savingEdit = false);
      return;
    }
    _forgetAnnotationDraft(messageId);
    if (!mounted) return;
    _endInlineEdit();
  }

  /// Cancela a edição inline: descarta o rascunho da alteração
  /// parcial e o texto original volta (o balão é reconstruído com o
  /// conteúdo do banco). Sair da tela sem cancelar, ao contrário,
  /// mantém o rascunho para continuar depois.
  void _cancelInlineEdit() {
    if (_savingEdit) return;
    final messageId = _editingMessageId;
    if (messageId != null) _forgetAnnotationDraft(messageId);
    _endInlineEdit();
  }

  /// RF02.6 / RF03 — sobrescrita manual da data, independente do fluxo
  /// automático.

  /// RF04 — abre o sheet de tag da anotação.
  void _dismissKeyboard() {
    FocusScope.of(context).requestFocus(_blankFocus);
  }

  void _openTagPicker(Message message) {
    if (!mounted) return;
    _dismissKeyboard();
    showTagPickerSheet(
      context,
      message: message,
      onManageTags: () {
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TagsScreen(conversationId: widget.conversationId),
          ),
        );
      },
    );
  }

  /// Sprint 21 (RF25) — toque no conteúdo fora da seleção. No Padrão,
  /// igual a antes: texto abre o editor, envelope navega, mídia abre
  /// pelo próprio balão. No Caderno, a mídia também abre aqui (a linha
  /// não tem balão para tratar o toque).
  VoidCallback? _contentTapFor(Message message, bool notebook) {
    if (message.tipo == MessageType.texto) {
      // Em edição, o toque no balão não faz nada: o campo já está
      // aberto e o toque precisa chegar ao TextField.
      if (message.id == _editingMessageId) return null;
      return () => _editMessage(message);
    }
    if (message.tipo == MessageType.envelope) {
      return () {
        _flushAnnotationDrafts();
        _dismissKeyboard();
        Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => ChatScreen(
              conversationId: widget.conversationId,
              envelopeId: message.id,
              searchSession: _searchSession,
            ),
          ),
        );
      };
    }
    // Sprint 23: a folha abre o editor de desenho. No modo Padrão o
    // toque é tratado pelo próprio balão (`MessageBubble`); no Caderno
    // a linha não tem balão, então o toque vem daqui.
    if (message.tipo == MessageType.folha) {
      if (notebook) {
        return () => openFolhaEditor(context, message: message);
      }
      return null;
    }
    if (notebook) {
      return () => openFileViewer(context, message);
    }
    return null;
  }

  void _openDetails(Message message, int windowIndex, Tag? tag) {
    _dismissKeyboard();
    if (!mounted) return;

    // Total real; nunca menor que o que já está carregado (o contador
    // pode chegar um instante depois da página).
    final total = _totalCount < _ordered.length ? _ordered.length : _totalCount;
    final hiddenOlder = total - _ordered.length; // anotações fora da janela
    final position = hiddenOlder + windowIndex + 1;

    showMessageDetailsSheet(
      context,
      message: message,
      tag: tag,
      position: position,
      total: total,
      containerLabel: _envelopePath.isEmpty
          ? tr('Nota')
          : _envelopePath.last.conteudoTexto ?? 'Envelope',
      onMarkInCalendar: () =>
          createCalendarMarksForMessages(context, ref, [message]),
    );
  }

  Future<void> _markSelectedForCalendar() async {
    try {
      final messages = await _repo.getMessagesByIds(_selectedIds);
      if (!mounted || messages.isEmpty) return;
      await createCalendarMarksForMessages(context, ref, messages);
    } catch (error) {
      debugPrint(tr('Erro ao carregar anotações para o calendário: $error'));
      if (mounted) _showSnack(tr('Não foi possível marcar as anotações.'));
    }
  }

  /// [hideMediaName] é o estado efetivo (nota > global): o item de
  /// nome da mídia diz "Mostrar nome da mídia" com os nomes ocultos
  /// e "Ocultar nome da mídia" com eles visíveis, com o ícone do
  /// estado.
  /// Altura da barra do topo acompanhando a fonte: a de sempre
  /// (48 na horizontal, 56 na vertical) em fonte normal, maior
  /// quando a linha do título (titleLarge) passa dela.
  double _toolbarHeight(double base) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final needed = 28 * scale + 10;
    return needed > base ? needed : base;
  }

  PreferredSizeWidget _buildNormalAppBar(
    AsyncValue<Conversation?> conversationAsync, {
    required bool notebook,
    required bool hideMediaName,
  }) {
    final title = conversationAsync.maybeWhen(
      data: (conversation) => conversation?.tituloExibido ?? '',
      orElse: () => '',
    );
    final crumbs = <(String, String?)>[
      (title, null),
      for (final envelope in _envelopePath)
        (envelope.conteudoTexto ?? 'Envelope', envelope.id),
    ];

    final size = MediaQuery.sizeOf(context);
    return AppBar(
      toolbarHeight: _toolbarHeight(
        size.width > size.height && size.width >= 560 ? 48 : 56,
      ),
      title: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < crumbs.length; index++) ...[
              if (index > 0) const Icon(Icons.chevron_right, size: 18),
              if (index == crumbs.length - 1)
                InkWell(
                  onTap: index == 0 ? _renameConversation : null,
                  child: Text(
                    crumbs[index].$1,
                    overflow: TextOverflow.ellipsis,
                  ),
                )
              else
                TextButton(
                  onPressed: () async =>
                      _openContainer(crumbs[index].$2),
                  child: Text(
                    crumbs[index].$1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        // Sprint 7 (7.2a-fix) — `⋮` com sobrecarga: em seleção, mostra
        // ações em lote; fora, mostra o menu normal.
        _AnimatedMoreMenu(
          selecting: _selecting,
          selectedCount: _selectedIds.length,
          // Menu normal
          normalItems: [
            PopupMenuItem(
              value: 'search',
              child: ListTile(
                leading: Icon(Icons.search),
                title: Text(tr('Pesquisar')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: 'tags',
              child: ListTile(
                leading: Icon(Icons.label_outline),
                title: Text(tr('Gerenciar tags')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: 'new_envelope',
              child: ListTile(
                leading: Icon(Icons.mail_outline),
                title: Text(tr('Novo envelope')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: 'rename_conversation',
              child: ListTile(
                leading: Icon(Icons.edit_outlined),
                title: Text(tr('Renomear nota')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            // Sprint 21 (RF25) — modo de visualização e nome de mídia
            // desta nota (Seguir global · Padrão/Caderno e
            // Seguir global · Mostrar/Ocultar).
            PopupMenuItem(
              value: 'view_mode',
              child: ListTile(
                leading: Icon(Icons.visibility_outlined),
                title: Text(tr('Modo de visualização…')),
                contentPadding: EdgeInsets.zero,
              ),
            ),
            PopupMenuItem(
              value: 'hide_media_names',
              child: ListTile(
                leading: Icon(
                  hideMediaName
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                ),
                title: Text(
                  hideMediaName
                      ? tr('Mostrar nome da mídia')
                      : tr('Ocultar nome da mídia'),
                ),
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ],
          onNormalSelected: _onMenuSelected,
          // Menu de seleção
          selectionItems: _buildSelectionMenuItems(notebook: notebook),
          onSelectionSelected: _onSelectionMenuSelected,
          onOpened: _dismissKeyboard,
        ),
      ],
    );
  }

  /// Na horizontal, "Editando anotação" e Cancelar/Salvar moram no
  /// cabeçalho: a barra embaixo comia a pouca altura que sobra com
  /// o teclado aberto. Na vertical a barra continua embaixo.
  PreferredSizeWidget _buildEditingAppBar() {
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    // Em fonte grande (vertical) ou enorme (horizontal), título e
    // Cancelar/Salvar não cabem numa linha: as ações descem para
    // uma segunda faixa da barra, com os rótulos inteiros. Em
    // fonte normal nada muda.
    final stacked = (scale > 1.2 && size.width < 560) || scale > 1.9;
    final showIcons = scale <= 1.15;
    final cancelButton = showIcons
        ? TextButton.icon(
            onPressed: _savingEdit ? null : _cancelInlineEdit,
            icon: const Icon(Icons.close),
            label: Text(tr('Cancelar')),
          )
        : TextButton(
            onPressed: _savingEdit ? null : _cancelInlineEdit,
            child: WrappingButtonLabel(tr('Cancelar')),
          );
    final saveButton = ValueListenableBuilder<TextEditingValue>(
      valueListenable: _editController!,
      builder: (context, value, _) {
        final dirty = value.text != (_editingInitialText ?? '');
        if (showIcons) {
          return FilledButton.icon(
            onPressed: (dirty && !_savingEdit) ? _saveInlineEdit : null,
            icon: _savingEdit
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.check),
            label: Text(tr('Salvar')),
          );
        }
        return FilledButton(
          onPressed: (dirty && !_savingEdit) ? _saveInlineEdit : null,
          child: _savingEdit
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : WrappingButtonLabel(tr('Salvar')),
        );
      },
    );
    return AppBar(
      toolbarHeight: _toolbarHeight(48),
      leading: Icon(Icons.edit_outlined, color: scheme.primary),
      title: Text(
        tr('Editando anotação'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: stacked
          ? const []
          : [
              cancelButton,
              const SizedBox(width: 8),
              saveButton,
              const SizedBox(width: 12),
            ],
      bottom: stacked
          ? PreferredSize(
              preferredSize: Size.fromHeight(
                (21 * scale + 26).clamp(48.0, 96.0),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Flexible(child: cancelButton),
                    const SizedBox(width: 8),
                    Flexible(child: saveButton),
                  ],
                ),
              ),
            )
          : null,
    );
  }

  PreferredSizeWidget _buildSelectionAppBar({required bool notebook}) {
    final count = _selectedIds.length;
    final size = MediaQuery.sizeOf(context);
    return AppBar(
      toolbarHeight: _toolbarHeight(
        size.width > size.height && size.width >= 560 ? 48 : 56,
      ),
      leading: IconButton(
        icon: const Icon(Icons.close),
        tooltip: tr('Cancelar seleção'),
        onPressed: _exitSelection,
      ),
      title: Text(
        tr('$count selecionada${count == 1 ? '' : 's'}'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        PopupMenuButton<String>(
          onOpened: _dismissKeyboard,
          icon: const Icon(Icons.checklist),
          tooltip: tr('Ações ($count)'),
          itemBuilder: (_) => _buildSelectionMenuItems(notebook: notebook),
          onSelected: _onSelectionMenuSelected,
        ),
      ],
    );
  }

  Future<void> _openContainer(String? envelopeId) async {
    // Bug 6: o pushReplacement não passa pelo PopScope, então o rascunho
    // precisa ser gravado (e aguardado) aqui — senão a nova tela pode
    // carregar o rascunho antigo antes do save do dispose terminar.
    _debounce?.cancel();
    _flushAnnotationDrafts();
    if (_draftLoaded && !_protected) {
      await _repo.saveDraft(widget.conversationId, _controller.text);
    }
    if (!mounted) return;
    Navigator.pushReplacement<void, void>(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          conversationId: widget.conversationId,
          envelopeId: envelopeId,
          searchSession: _searchSession,
        ),
      ),
    );
  }

  PreferredSizeWidget _buildSearchAppBar() {
    final total = _searchSession.totalOccurrences;
    final current = _searchSession.currentOccurrenceFlat;
    final size = MediaQuery.sizeOf(context);
    return AppBar(
      toolbarHeight: _toolbarHeight(
        size.width > size.height && size.width >= 560 ? 48 : 56,
      ),
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        tooltip: tr('Fechar busca'),
        onPressed: _closeWordSearch,
      ),
      title: Text(
        '"${_searchSession.query}"',
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              total == 0 ? '0' : '$current ${tr('de')} $total',
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.keyboard_arrow_up),
          tooltip: tr('Ocorrência anterior'),
          onPressed: total == 0 ? null : _previousOccurrence,
        ),
        IconButton(
          icon: const Icon(Icons.keyboard_arrow_down),
          tooltip: tr('Próxima ocorrência'),
          onPressed: total == 0 ? null : _nextOccurrence,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final conversationAsync = ref.watch(
      conversationByIdProvider(widget.conversationId),
    );
    // Sprint 21 (RF25) — resolução do modo de visualização e de ocultar
    // nome de mídia: nota > global > Padrão/mostrar.
    final (conversationView, hideMediaNames, mediaThumbnail) = ref.watch(
      settingsProvider.select(
        (s) => (s.conversationView, s.hideMediaNames, s.mediaThumbnail),
      ),
    );
    final conversationMode = conversationAsync.maybeWhen(
      data: (conversation) => conversation?.modoVisualizacao,
      orElse: () => null,
    );
    final notebook =
        resolveConversationView(
          conversationMode: conversationMode,
          globalMode: conversationView,
        ) ==
        ConversationViewMode.notebook;
    final hideMediaName = resolveHideMediaNames(
      conversationValue: conversationAsync.maybeWhen(
        data: (conversation) => conversation?.ocultarNomesMidia,
        orElse: () => null,
      ),
      globalValue: hideMediaNames,
    );
    final calendarMarkedMessageIds = ref
        .watch(calendarMarksForConversationProvider(widget.conversationId))
        .maybeWhen(
          data: (marks) =>
              marks.map((mark) => mark.messageId).whereType<String>().toSet(),
          orElse: () => const <String>{},
        );

    final screenSize = MediaQuery.sizeOf(context);
    final isLandscape =
        screenSize.width > screenSize.height && screenSize.width >= 560;
    // Na horizontal as anotações vivem numa coluna centrada de no
    // máximo 820px: balão/linha e campo de escrita alinhados, sem
    // linhas de texto atravessando a tela inteira.
    final sidePadding = isLandscape
        ? ((screenSize.width - 820) / 2).clamp(8.0, double.infinity)
        : 8.0;
    final tagsById = <String, Tag>{
      for (final tag
          in ref
              .watch(tagsStreamProvider(widget.conversationId))
              .maybeWhen(data: (tags) => tags, orElse: () => const <Tag>[]))
        tag.id: tag,
    };

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_selecting) {
          _exitSelection();
        } else if (_searchActive) {
          _closeWordSearch();
        } else {
          _debounce?.cancel();
          _flushAnnotationDrafts();
          final navigator = Navigator.of(context);
          if (_draftLoaded && !_protected) {
            await _repo.saveDraft(widget.conversationId, _controller.text);
          }
          if (mounted) navigator.pop();
        }
      },
      child: Scaffold(
        appBar: _searchActive
            ? _buildSearchAppBar()
            : _selecting
            ? _buildSelectionAppBar(notebook: notebook)
            : _editingMessageId != null && _editController != null
            ? _buildEditingAppBar()
            : _buildNormalAppBar(
              conversationAsync,
              notebook: notebook,
              hideMediaName: hideMediaName,
            ),
        body: Focus(
          focusNode: _blankFocus,
          child: Column(
          children: [
            if (_automaticTitle)
              MaterialBanner(
                content: Text(
                  tr('Esta nota está sem título. Toque no título para nomear.'),
                ),
                actions: [
                  TextButton(
                    onPressed: _renameConversation,
                    child: Text(tr('Nomear')),
                  ),
                ],
              ),
            Expanded(
              child: _loadError && !_paginationReady
                  ? AppStateView(
                      icon: Icons.cloud_off_outlined,
                      title: tr('Não foi possível carregar as anotações'),
                      message: tr('Tente novamente.'),
                      isError: true,
                      action: FilledButton.tonal(
                        onPressed: () {
                          setState(() => _loadError = false);
                          _subscribe();
                        },
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.refresh),
                            const SizedBox(width: 8),
                            WrappingButtonLabel(
                              tr('Tentar novamente'),
                              reserve: 160,
                            ),
                          ],
                        ),
                      ),
                    )
                  : !_paginationReady
                  ? const Center(child: CircularProgressIndicator())
                  : _ordered.isEmpty
                  ? AppStateView(
                      icon: Icons.chat_bubble_outline,
                      title: tr('Ainda não há anotações'),
                      message: tr('Escreva abaixo para iniciar a nota.'),
                    )
                  : Stack(
                      key: _listAreaKey,
                      children: [
                        ScrollablePositionedList.builder(
                          itemScrollController: _itemScrollController,
                          scrollOffsetController: _scrollOffsetController,
                          itemPositionsListener: _positionsListener,
                          reverse: true,
                          padding: EdgeInsets.symmetric(
                            horizontal: sidePadding,
                            vertical: isLandscape ? 8 : 12,
                          ),
                          itemCount:
                              _ordered.length +
                              (_editingMessageId != null ? 1 : 0),
                          itemBuilder: (context, displayIndex) {
                            if (displayIndex >= _ordered.length) {
                              return SizedBox(
                                height: MediaQuery.sizeOf(context).height,
                              );
                            }
                            final index = _ordered.length - 1 - displayIndex;
                            final message = _ordered[index];
                            final dimmed = _moveActive && message.id == _moveId;
                            final isSelected = _selectedIds.contains(
                              message.id,
                            );
                            // Em edição inline, o arrastar (mover) fica
                            // desligado: o gesto não pode disputar com
                            // o campo de texto.
                            final isEditing =
                                message.id == _editingMessageId;
                            final canDrag =
                                (!_selecting || isSelected) && !isEditing;
                            return _ItemProbe(
                              index: index,
                              registry: _probes,
                              keepAlive: _moveActive && message.id == _moveId,
                              // Sprint 21 (RF25) — item extraído para
                              // `ChatMessageRow`: mesmos gestos, com a
                              // renderização escolhida pelo modo.
                              child: ChatMessageRow(
                                message: message,
                                tag: tagsById[message.tagId],
                                highlight: _highlightFor(message),
                                selecting: _selecting,
                                selected: isSelected,
                                highlighted: message.id == _highlightedId,
                                dimmed: dimmed,
                                canDrag: canDrag,
                                notebook: notebook,
                                hideMediaName: hideMediaName,
                                mediaThumbnail: mediaThumbnail,
                                moveTarget:
                                    _move.value?.envelopeTargetId == message.id,
                                calendarMarked: calendarMarkedMessageIds
                                    .contains(message.id),
                                onTap: _selecting
                                    ? () => _toggleSelected(message.id)
                                    : null,
                                onContentTap: _selecting
                                    ? null
                                    : _contentTapFor(message, notebook),
                                editController: isEditing
                                    ? _editController
                                    : null,
                                editSaving: _savingEdit,
                                onStructuredEdit: _selecting
                                    ? null
                                    : _editMessage,
                                pendingEditDraft:
                                    !_selecting &&
                                    _pendingDrafts.containsKey(message.id),
                                onResumeEditDraft: () =>
                                    _resumePendingDraft(message),
                                onDiscardEditDraft: () =>
                                    _discardPendingDraft(message),
                                onLongPressStart: canDrag
                                    ? (_) => HapticFeedback.mediumImpact()
                                    : null,
                                onLongPressMoveUpdate: canDrag
                                    ? (d) => _onMoveUpdate(message, d)
                                    : null,
                                onLongPressEnd: canDrag
                                    ? () => _onPressEnd(message)
                                    : null,
                                onLongPressCancel: canDrag
                                    ? _onPressCancel
                                    : null,
                                onTagSwipe: () => _openTagPicker(message),
                                onDetailsSwipe: () => _openDetails(
                                  message,
                                  index,
                                  tagsById[message.tagId],
                                ),
                              ),
                            );
                          },
                        ),
                        _buildMoveOverlay(_ordered, tagsById),
                        if (_showScrollToLatest)
                          Positioned(
                            right: 16,
                            bottom: 16,
                            child: FloatingActionButton.small(
                              heroTag: 'scroll_to_latest',
                              tooltip: tr('Ir para a última anotação'),
                              onPressed: _scrollToLatest,
                              child: const Icon(Icons.arrow_downward),
                            ),
                          ),
                      ],
                    ),
            ),
            if (_sendingAttachment)
              _BatchProgressBar(
                sent: _batchSent,
                total: _batchTotal,
                onCancel: _batchTotal > 0 ? _cancelBatch : null,
              ),
            // Editando uma anotação, o campo de nova anotação sai de
            // cena e as opções de edição ocupam o lugar dele (os dois
            // campos na tela ao mesmo tempo confundiam o usuário).
            // Troca com animação simples e rápida: fade + altura,
            // ancorada embaixo. O rascunho de nova anotação vive em
            // [_controller] e volta intacto ao sair da edição.
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: isLandscape ? 820 : double.infinity,
                ),
                child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SizeTransition(
                  sizeFactor: animation,
                  axisAlignment: 1,
                  child: child,
                ),
              ),
              child: _editingMessageId != null && _editController != null
                  ? const SizedBox.shrink(key: ValueKey('edit-header'))
                  : _Composer(
                      key: const ValueKey('composer'),
                      controller: _controller,
                      undoController: _composerUndo,
                      enabled: _draftLoaded,
                      onChanged: _onDraftChanged,
                      onSend: _send,
                      onAttach: _onAttachPressed,
                    ),
                ),
              ),
            ),
          ],
          ),
        ),
      ),
    );
  }
}

/// Sprint 7 (7.3) — barra de progresso determinada "N de M" com Cancelar.
class _BatchProgressBar extends StatelessWidget {
  final int sent;
  final int total;
  final VoidCallback? onCancel;

  const _BatchProgressBar({
    required this.sent,
    required this.total,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    // Determinado quando há total > 0; senão, indeterminado (envio único
    // legado via _sendPicked, que não passa por aqui — defensivo).
    final hasProgress = total > 0;
    final value = hasProgress ? (sent / total).clamp(0.0, 1.0) : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LinearProgressIndicator(value: value),
        if (hasProgress)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '$sent ${tr('de')} $total',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                if (onCancel != null)
                  TextButton(
                    onPressed: onCancel,
                    child: Text(tr('Cancelar')),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Composer extends StatefulWidget {
  final TextEditingController controller;
  final UndoHistoryController undoController;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final VoidCallback onSend;
  final VoidCallback? onAttach;

  const _Composer({
    super.key,
    required this.controller,
    required this.undoController,
    required this.enabled,
    required this.onChanged,
    required this.onSend,
    required this.onAttach,
  });

  @override
  State<_Composer> createState() => _ComposerState();
}

class _ComposerState extends State<_Composer> {
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height && size.width >= 560;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, isLandscape ? 4 : 8, 8, isLandscape ? 4 : 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              onPressed: widget.enabled ? widget.onAttach : null,
              icon: const Icon(Icons.attach_file),
              tooltip: tr('Anexar'),
            ),
            Expanded(
              child: ConstrainedBox(
                // Teto de altura do campo: em fonte grande 6 linhas
                // (3 na horizontal) com o teclado aberto passavam da
                // tela e a coluna estourava; com o teto o campo rola
                // por dentro. Em fonte normal o teto não encosta.
                constraints: BoxConstraints(
                  maxHeight: ((size.height -
                              MediaQuery.viewInsetsOf(context).bottom) *
                          0.5)
                      .clamp(56.0, 420.0),
                ),
                child: TextField(
                  controller: widget.controller,
                  undoController: widget.undoController,
                  enabled: widget.enabled,
                  minLines: 1,
                  // Na horizontal o campo cresce menos: com o teclado
                  // aberto, 6 linhas comiam a tela das anotações.
                  maxLines: isLandscape ? 3 : 6,
                  scrollPadding: const EdgeInsets.only(bottom: 24),
                  textInputAction: TextInputAction.newline,
                  inputFormatters: [ListContinuationFormatter()],
                  decoration: InputDecoration(
                    hintText: tr('Escreva algo...'),
                    hintMaxLines: 2,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.all(Radius.circular(20)),
                    ),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                  ),
                  onChanged: widget.onChanged,
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: widget.enabled ? widget.onSend : null,
              icon: const Icon(Icons.send),
            ),
          ],
        ),
      ),
    );
  }
}

/// Barra de edição inline: ocupa o lugar do campo de nova anotação
/// ([_Composer]) enquanto uma anotação está sendo editada no
/// balão/linha, para os dois campos não ficarem na tela ao mesmo
/// tempo confundindo o usuário.
///
/// - Indicador "Editando anotação" (ícone + texto) à esquerda;
/// - Cancelar e Salvar (ícone + texto) à direita;
/// - Salvar só fica ativo quando o texto mudou ([initialText]) —
///   escuta o [controller] para reagir a cada tecla sem reconstruir
///   a tela inteira;
/// - Durante o salvamento ([saving]), mostra progresso no Salvar e
class _Drop {
  final int? index;
  final double? lineY; // Y global da linha de inserção
  final String? envelopeTargetId;

  const _Drop({this.index, this.lineY, this.envelopeTargetId});
}

/// O que o overlay desenha (já em coordenadas locais da lista).
class _MoveVisual {
  final int? dropIndex;
  final String? envelopeTargetId;
  final double previewTop;
  final double? lineY;

  const _MoveVisual({
    required this.dropIndex,
    required this.previewTop,
    this.lineY,
    this.envelopeTargetId,
  });
}

/// Registra a posição na tela de cada linha montada da lista, para o modo
/// mover descobrir onde a anotação cairia. Com [keepAlive], a linha não é
/// descartada ao sair da tela (a linha segurada precisa sobreviver à
/// rolagem automática, senão o gesto é cancelado).
class _ItemProbe extends StatefulWidget {
  final int index; // índice cronológico
  final Set<_ItemProbeState> registry;
  final bool keepAlive;
  final Widget child;

  const _ItemProbe({
    required this.index,
    required this.registry,
    required this.keepAlive,
    required this.child,
  });

  @override
  State<_ItemProbe> createState() => _ItemProbeState();
}

class _ItemProbeState extends State<_ItemProbe>
    with AutomaticKeepAliveClientMixin {
  int get index => widget.index;

  @override
  bool get wantKeepAlive => widget.keepAlive;

  @override
  void initState() {
    super.initState();
    widget.registry.add(this);
  }

  @override
  void didUpdateWidget(covariant _ItemProbe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keepAlive != widget.keepAlive) updateKeepAlive();
  }

  @override
  void dispose() {
    widget.registry.remove(this);
    super.dispose();
  }

  Rect? globalRect() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // exigido pelo AutomaticKeepAliveClientMixin
    return widget.child;
  }
}

/// Cartão compacto que segue o dedo durante o modo mover.
class _MovePreview extends StatelessWidget {
  final Message message;
  final Tag? tag;
  const _MovePreview({required this.message, required this.tag});

  IconData get _icon {
    switch (message.tipo) {
      case MessageType.texto:
        return Icons.chat_bubble_outline;
      case MessageType.imagem:
        return Icons.image_outlined;
      case MessageType.video:
        return Icons.videocam_outlined;
      case MessageType.audio:
        return Icons.audiotrack_outlined;
      case MessageType.documento:
        return Icons.insert_drive_file_outlined;
      case MessageType.envelope:
        return Icons.folder_outlined;
      case MessageType.folha:
        return Icons.draw_outlined;
    }
  }

  String get _label {
    if (message.tipo == MessageType.texto) {
      final firstLine = (message.conteudoTexto ?? '').trim().split('\n').first;
      return firstLine.isEmpty ? tr('Anotação') : firstLine;
    }
    if (message.tipo == MessageType.envelope) {
      return message.conteudoTexto ?? 'Envelope';
    }
    return message.arquivoNomeExibicao ?? tr('Arquivo');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 8,
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: 6,
            color: tag != null ? tagColorFromHex(tag!.cor) : scheme.primary,
          ),
          const SizedBox(width: 10),
          Icon(_icon, size: 20, color: scheme.onSurface),
          const SizedBox(width: 8),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(_label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
    );
  }
}

/// Sprint 7 (7.2a-fix) — `⋮` do AppBar com **sobrecarga** durante a seleção.
///
/// Fora da seleção: menu normal (Pesquisar / Gerenciar tags).
/// Em seleção: menu em lote, e o ícone pulsa/realça para sinalizar a
/// sobrecarga de função.
class _AnimatedMoreMenu extends StatefulWidget {
  final bool selecting;
  final int selectedCount;
  final List<PopupMenuEntry<String>> normalItems;
  final void Function(String) onNormalSelected;
  final List<PopupMenuEntry<String>> selectionItems;
  final void Function(String) onSelectionSelected;

  /// Chamado ao abrir o menu: encerra o teclado de vez (foco
  /// neutro), senão ele descia ao abrir e voltava a subir durante
  /// a navegação pelas opções.
  final VoidCallback? onOpened;

  const _AnimatedMoreMenu({
    required this.selecting,
    required this.selectedCount,
    required this.normalItems,
    required this.onNormalSelected,
    required this.selectionItems,
    required this.onSelectionSelected,
    this.onOpened,
  });

  @override
  State<_AnimatedMoreMenu> createState() => _AnimatedMoreMenuState();
}

class _AnimatedMoreMenuState extends State<_AnimatedMoreMenu>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );

  @override
  void didUpdateWidget(covariant _AnimatedMoreMenu old) {
    super.didUpdateWidget(old);
    // Pulsa só na transição "não selecionando" → "selecionando".
    if (!old.selecting && widget.selecting) {
      _pulse.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isSelection = widget.selecting;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) {
        // Curva: 0 → 1 → 0 (pulso único).
        final t = _pulse.value;
        final pulse = t <= 0.5 ? t * 2 : (1 - t) * 2;
        final scale = 1.0 + 0.25 * pulse;
        return Transform.scale(scale: scale, child: child);
      },
      child: PopupMenuButton<String>(
        icon: Icon(
          isSelection ? Icons.checklist : Icons.more_vert,
          color: isSelection ? scheme.primary : null,
        ),
        tooltip: isSelection ? tr('Ações (${widget.selectedCount})') : tr('Mais'),
        onOpened: widget.onOpened,
        onSelected: isSelection
            ? widget.onSelectionSelected
            : widget.onNormalSelected,
        itemBuilder: (_) =>
            isSelection ? widget.selectionItems : widget.normalItems,
      ),
    );
  }
}
