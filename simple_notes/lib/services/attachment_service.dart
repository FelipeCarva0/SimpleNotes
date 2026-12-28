import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';
import '../database/tables.dart' show MessageType;
import '../l10n/translations.dart';
import '../storage/media_storage.dart';
import '../utils/file_kind.dart';
import '../utils/format.dart';
import '../widgets/background_loading.dart';

/// Anexo escolhido/capturado, ainda não salvo no storage do app.
class PickedAttachment {
  final File file;
  final String nomeOriginal;
  final MessageType tipo;

  /// true quando o arquivo é temporário criado por nós (ex.: gravação de
  /// áudio) e pode ser apagado depois de copiado para o storage.
  /// Arquivos escolhidos no picker não são nossos temporários: não os apague.
  final bool isTemporary;
  final String? mimeTypeOverride;

  const PickedAttachment({
    required this.file,
    required this.nomeOriginal,
    required this.tipo,
    this.isTemporary = false,
    this.mimeTypeOverride,
  });
}

/// Captura de câmera aguardando entrar na nota. [stashed] é a cópia
/// já guardada no armazenamento do app: com ela, a recuperação não
/// depende mais do `retrieveLostData` (que só entrega uma vez) nem
/// do arquivo temporário da câmera continuar existindo.
class PendingCapture {
  final String conversationId;
  final String? envelopeId;
  final PickedAttachment? stashed;

  const PendingCapture({
    required this.conversationId,
    this.envelopeId,
    this.stashed,
  });
}

/// Permissão negada pelo usuário (câmera ou microfone).
class AttachmentPermissionException implements Exception {
  final String message;
  const AttachmentPermissionException(this.message);
  @override
  String toString() => message;
}

/// RF02.3 — encapsula câmera, galeria, seletor de arquivos e gravador.
/// Um anexo por vez, sem compressão.
class AttachmentService {
  final ImagePicker _imagePicker = ImagePicker();
  final AudioRecorder _recorder = AudioRecorder();
  final _uuid = const Uuid();

  String? _currentRecordingPath;

  Future<PickedAttachment?> takePhoto() async {
    try {
      final x = await _imagePicker.pickImage(source: ImageSource.camera);
      return _fromXFile(x, MessageType.imagem);
    } catch (e) {
      throw _mapPickerError(e, 'câmera');
    }
  }

  Future<PickedAttachment?> recordVideo() async {
    try {
      final x = await _imagePicker.pickVideo(source: ImageSource.camera);
      return _fromXFile(x, MessageType.video);
    } catch (e) {
      throw _mapPickerError(e, 'câmera');
    }
  }

  /// Mantém só os anexos cujo tipo está em [allowed].
  ///
  /// Por que filtrar aqui se o seletor já foi aberto "só galeria" ou
  /// "só áudio"? Porque o seletor do Android pode cair no gerenciador
  /// de arquivos em aparelhos sem o seletor de fotos/mídia (visto no
  /// moto g53): aí dá para escolher qualquer arquivo, e sem este
  /// filtro um PDF escolhido pela "galeria" entraria como documento.
  /// O filtro garante o resultado por tipo, mostre o Android o que
  /// mostrar; o que não é do tipo certo é descartado em silêncio.
  static List<PickedAttachment> onlyTypes(
    List<PickedAttachment> items,
    Set<MessageType> allowed,
  ) => items.where((a) => allowed.contains(a.tipo)).toList();

  /// Abre a aba de galeria do Android (Photo Picker, ligado no
  /// main via `useAndroidPhotoPicker`) com fotos **e** vídeos
  /// juntos, permitindo seleção múltipla — a mesma aba que sobe
  /// ao escolher imagem na folha, mas com vários itens. Sem essa
  /// ligação, o seletor múltiplo caía no gerenciador de arquivos
  /// (ACTION_GET_CONTENT) no moto g53. O `MessageType` de cada
  /// item é inferido por [inferType] (a partir do MIME) e só
  /// imagem/vídeo passam pelo filtro de [onlyTypes].
  ///
  /// Devolve `[]` se o usuário cancelar.
  Future<List<PickedAttachment>> pickMultipleMedia() async {
    // A pílula nasce antes do seletor, imediata: ao selecionar, o
    // seletor fecha e o sistema ainda copia os arquivos (vídeo
    // gigante incluso) para o cache antes de devolver os caminhos
    // — sem ela, a tela volta sem nenhum aviso de carregamento.
    // Cancelar/erro libera o token no finally.
    final loadingTask = BackgroundLoading.begin(
      tr('Carregando dados...'),
      showImmediately: true,
    );
    try {
      final xs = await _imagePicker.pickMultipleMedia();
      final picked = xs
          .map((x) => _fromXFile(x, inferType(x.path)))
          .whereType<PickedAttachment>()
          .toList();
      return onlyTypes(picked, {MessageType.imagem, MessageType.video});
    } catch (e) {
      throw _mapPickerError(e, 'galeria');
    } finally {
      loadingTask.end();
    }
  }

  Future<List<PickedAttachment>> pickMultipleDocuments() =>
      pickMultipleFiles(FileType.any);

  Future<PickedAttachment> createTextDocument({
    required String name,
    required String extension,
    required String content,
  }) async {
    final safeName = name.trim();
    final safeExtension = extension.trim();
    if (safeName.isEmpty ||
        safeName == '.' ||
        safeName == '..' ||
        safeName.endsWith('.') ||
        safeName.endsWith(' ') ||
        RegExp(r'[\\/:*?"<>|\x00-\x1f]').hasMatch(safeName)) {
      throw ArgumentError.value(name, 'name', 'Nome de arquivo inválido.');
    }
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_+-]{0,15}$').hasMatch(safeExtension)) {
      throw ArgumentError.value(
        extension,
        'extension',
        'Extensão de arquivo inválida.',
      );
    }

    final directory = await getTemporaryDirectory();
    final file = File(p.join(directory.path, '${_uuid.v4()}.$safeExtension'));
    try {
      await file.writeAsString(content, flush: true);
    } catch (_) {
      if (await file.exists()) await file.delete();
      rethrow;
    }

    return PickedAttachment(
      file: file,
      nomeOriginal: '$safeName.$safeExtension',
      tipo: MessageType.documento,
      isTemporary: true,
      mimeTypeOverride: createdTextDocumentMimeType,
    );
  }

  /// Abre o file picker nativo com múltipla seleção. Tipo inferido por
  /// MIME. Devolve `[]` se cancelar.
  Future<List<PickedAttachment>> pickMultipleFiles(FileType type) async {
    // Mesmo buraco da galeria: o seletor fecha na seleção e a
    // cópia dos arquivos para o cache acontece com a tela do app
    // já visível e sem aviso. Pílula imediata desde antes do
    // seletor; cancelar/erro libera o token no finally.
    final loadingTask = BackgroundLoading.begin(
      tr('Carregando dados...'),
      showImmediately: true,
    );
    try {
      final result = await FilePicker.platform.pickFiles(
        type: type,
        allowMultiple: true,
      );
      if (result == null || result.files.isEmpty) return const [];
      return result.files.where((f) => f.path != null).map((f) {
        final file = File(f.path!);
        return PickedAttachment(
          file: file,
          nomeOriginal: p.basename(f.path!),
          tipo: inferType(f.path!),
        );
      }).toList();
    } catch (e) {
      throw _mapPickerError(e, 'seletor de arquivos');
    } finally {
      loadingTask.end();
    }
  }

  bool _recording = false;
  bool _paused = false;

  /// Inicia a gravação. Lança [AttachmentPermissionException] se o
  /// microfone for negado.
  Future<void> startRecording() async {
    // O gravador pertence ao serviço; evitar uma segunda sessão protege o
    // caminho atual e mantém o estado alinhado com o plugin.
    if (_recording) return;

    if (!await _recorder.hasPermission()) {
      throw const AttachmentPermissionException(
        'Permissão de microfone negada.',
      );
    }

    final dir = await getTemporaryDirectory();
    final path = p.join(dir.path, 'rec_${_uuid.v4()}.m4a');

    await _recorder.start(
      const RecordConfig(encoder: AudioEncoder.aacLc),
      path: path,
    );
    _currentRecordingPath = path;
    _recording = true;
    _paused = false;
  }

  /// Pausa a gravação em andamento; o trecho pausado não entra no
  /// arquivo e [resumeRecording] continua do mesmo ponto.
  Future<void> pauseRecording() async {
    if (!_recording || _paused) return;
    await _recorder.pause();
    _paused = true;
  }

  /// Retoma a gravação pausada, no mesmo arquivo.
  Future<void> resumeRecording() async {
    if (!_recording || !_paused) return;
    await _recorder.resume();
    _paused = false;
  }

  /// Para a gravação e devolve o anexo (ou null se algo deu errado).
  Future<PickedAttachment?> stopRecording() async {
    if (!_recording) return null;
    final path = await _recorder.stop();
    _recording = false;
    _paused = false;
    final finalPath = path ?? _currentRecordingPath;
    _currentRecordingPath = null;
    if (finalPath == null) return null;

    final file = File(finalPath);
    if (!await file.exists()) return null;

    final stamp = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final name =
        'Áudio ${stamp.year}${two(stamp.month)}${two(stamp.day)}-'
        '${two(stamp.hour)}${two(stamp.minute)}${two(stamp.second)}.m4a';

    return PickedAttachment(
      file: file,
      nomeOriginal: name,
      tipo: MessageType.audio,
      isTemporary: true,
    );
  }

  /// Cancela a gravação em andamento e descarta o arquivo.
  Future<void> cancelRecording() async {
    if (!_recording) return;
    await _recorder.cancel();
    _recording = false;
    _paused = false;
    _currentRecordingPath = null;
  }

  Future<void> dispose() async {
    await _recorder.dispose();
  }

  Future<File> _pendingFile() async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, 'pending_capture.txt'));
  }

  /// Grava em qual Nota a captura foi pedida, ANTES de abrir a câmera.
  /// O Android pode encerrar e recriar o processo durante a captura; esse ID
  /// é o vínculo necessário para salvar o resultado na nota original.
  Future<void> markPendingCapture(
    String conversationId, {
    String? envelopeId,
  }) async {
    await _writePending(
      PendingCapture(conversationId: conversationId, envelopeId: envelopeId),
    );
  }

  Future<void> _writePending(PendingCapture pending) async {
    final stashed = pending.stashed;
    await (await _pendingFile()).writeAsString(
      [
        pending.conversationId,
        pending.envelopeId ?? '',
        stashed?.file.path ?? '',
        stashed?.tipo.index.toString() ?? '',
        stashed?.nomeOriginal ?? '',
      ].join('\n'),
      flush: true,
    );
  }

  /// Copia a foto/vídeo capturado para dentro do app e registra a
  /// cópia como captura pendente. A partir daqui, mesmo que o
  /// processo morra ou o salvamento falhe, a próxima abertura
  /// consegue entregar o arquivo na nota. Só [clearPendingCapture]
  /// (após o salvamento dar certo) apaga a cópia.
  Future<PickedAttachment> stashPendingCapture(
    String conversationId, {
    String? envelopeId,
    required PickedAttachment picked,
  }) {
    // Vídeo capturado pode ter vários GB: a cópia para dentro do
    // app roda sob a pílula (anti-flicker normal — foto pequena
    // não pisca). O salvamento na nota, logo depois, tem o aviso
    // dele via appendMessages.
    return BackgroundLoading.run(tr('Carregando dados...'), (task) async {
      final dir = Directory(
        p.join(
          (await getApplicationSupportDirectory()).path,
          'pending_capture',
        ),
      );
      await dir.create(recursive: true);
      final copy = File(
        p.join(dir.path, '${_uuid.v4()}${p.extension(picked.file.path)}'),
      );
      // Streaming com bytes + conferência: vídeo de vários GB não
      // fica num spinner sem sinal nem vira cópia truncada que a
      // recuperação entregaria como se estivesse íntegra. Sem
      // espaço, recusa antes e sem parcial.
      final size = await picked.file.length();
      final free = await MediaStorage().availableBytes();
      if (free != null && free < size) {
        throw Exception(
          'Espaço insuficiente no aparelho para guardar a captura: '
          'são necessários ${(size / (1024 * 1024)).toStringAsFixed(0)} MB '
          'e há ${(free / (1024 * 1024)).toStringAsFixed(0)} MB livres.',
        );
      }
      try {
        await MediaStorage.copyStreaming(picked.file, copy, size,
            (done, total) {
          task.update(
            fraction: total > 0 ? done / total : null,
            progressText: total > 0
                ? '${formatBytes(done)} ${tr('de')} ${formatBytes(total)}'
                : null,
          );
        });
        if (await copy.length() != size) {
          throw FileSystemException(
            'Cópia incompleta da captura',
            picked.file.path,
          );
        }
      } catch (_) {
        try {
          if (await copy.exists()) await copy.delete();
        } catch (_) {}
        rethrow;
      }
      final stashed = PickedAttachment(
        file: copy,
        nomeOriginal: picked.nomeOriginal,
        tipo: picked.tipo,
        isTemporary: true,
        mimeTypeOverride: picked.mimeTypeOverride,
      );
      await _writePending(
        PendingCapture(
          conversationId: conversationId,
          envelopeId: envelopeId,
          stashed: stashed,
        ),
      );
      return stashed;
    });
  }

  Future<PendingCapture?> readPendingCapture() async {
    final f = await _pendingFile();
    if (!await f.exists()) return null;
    // Arquivo de controle do app (ids e caminho): se estiver
    // gigante, está corrompido — não carregar inteiro na memória.
    if (await f.length() > 64 * 1024) return null;
    final parts = (await f.readAsString()).split('\n');
    final conversationId = parts.first.trim();
    if (conversationId.isEmpty) return null;
    String part(int i) => parts.length > i ? parts[i].trim() : '';
    PickedAttachment? stashed;
    final stashedPath = part(2);
    final tipoIndex = int.tryParse(part(3));
    if (stashedPath.isNotEmpty &&
        tipoIndex != null &&
        tipoIndex >= 0 &&
        tipoIndex < MessageType.values.length &&
        await File(stashedPath).exists()) {
      stashed = PickedAttachment(
        file: File(stashedPath),
        nomeOriginal: part(4).isEmpty
            ? p.basename(stashedPath)
            : part(4),
        tipo: MessageType.values[tipoIndex],
        isTemporary: true,
      );
    }
    return PendingCapture(
      conversationId: conversationId,
      envelopeId: part(1).isEmpty ? null : part(1),
      stashed: stashed,
    );
  }

  Future<void> clearPendingCapture() async {
    final pending = await readPendingCapture();
    final stashed = pending?.stashed;
    if (stashed != null && await stashed.file.exists()) {
      await stashed.file.delete();
    }
    final f = await _pendingFile();
    if (await f.exists()) await f.delete();
  }

  /// Recupera a foto/vídeo cujo resultado se perdeu quando o Android
  /// recriou o app. Só existe no Android; devolve null se não houver nada.
  Future<PickedAttachment?> retrieveLostCapture() async {
    if (!Platform.isAndroid) return null;

    final response = await _imagePicker.retrieveLostData();
    if (response.isEmpty) return null;
    if (response.file == null &&
        (response.files == null || response.files!.isEmpty) &&
        response.exception != null) {
      // Erro da câmera, não cancelamento: quem chama decide, em vez
      // de tratar como "nada capturado" e apagar o registro.
      throw response.exception!;
    }

    final x =
        response.file ??
        (response.files != null && response.files!.isNotEmpty
            ? response.files!.first
            : null);
    if (x == null) return null;

    // Só recuperamos um item: o fluxo de captura abre uma foto ou um vídeo
    // por vez e há um único conversationId pendente.
    return response.type == RetrieveType.video
        ? _fromXFile(x, MessageType.video, prefix: 'Vídeo')
        : _fromXFile(x, MessageType.imagem, prefix: 'Foto');
  }

  /// Infere o [MessageType] pelo MIME; tudo que não for imagem/vídeo/áudio
  /// vira `documento`.
  static MessageType inferType(String path) {
    final mime = lookupMimeType(path) ?? '';
    if (mime.startsWith('image/')) return MessageType.imagem;
    if (mime.startsWith('video/')) return MessageType.video;
    if (mime.startsWith('audio/')) return MessageType.audio;
    return MessageType.documento;
  }

  String _friendlyName(String prefix, String originalPath) {
    final ext = p.extension(originalPath);
    final s = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '$prefix ${s.year}${two(s.month)}${two(s.day)}-'
        '${two(s.hour)}${two(s.minute)}${two(s.second)}$ext';
  }

  PickedAttachment? _fromXFile(XFile? x, MessageType tipo, {String? prefix}) {
    if (x == null) return null; // cancelado
    return PickedAttachment(
      file: File(x.path),
      nomeOriginal: prefix != null
          ? _friendlyName(prefix, x.path)
          : p.basename(x.path),
      tipo: tipo,
    );
  }

  Exception _mapPickerError(Object e, String origem) {
    final msg = e.toString().toLowerCase();
    if (msg.contains('permission') || msg.contains('denied')) {
      return AttachmentPermissionException(
        'Permissão de $origem negada. Ative nas configurações do aparelho.',
      );
    }
    return e is Exception ? e : Exception(e.toString());
  }
}
