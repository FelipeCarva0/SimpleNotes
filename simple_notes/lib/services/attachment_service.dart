import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';
import '../database/tables.dart' show MessageType;
import '../utils/file_kind.dart';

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

  Future<PickedAttachment?> pickImageFromGallery() async {
    try {
      final x = await _imagePicker.pickImage(source: ImageSource.gallery);
      return _fromXFile(x, MessageType.imagem);
    } catch (e) {
      throw _mapPickerError(e, 'galeria');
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

  Future<PickedAttachment?> pickVideoFromGallery() async {
    try {
      final x = await _imagePicker.pickVideo(source: ImageSource.gallery);
      return _fromXFile(x, MessageType.video);
    } catch (e) {
      throw _mapPickerError(e, 'galeria');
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

  /// Abre o picker nativo com fotos **e** vídeos juntos, permitindo
  /// seleção múltipla. O `MessageType` de cada item é inferido por
  /// [inferType] (a partir do MIME) e só imagem/vídeo passam pelo
  /// filtro de [onlyTypes] — ver o comentário lá.
  ///
  /// Devolve `[]` se o usuário cancelar. **Não** distingue
  /// "cancelei" de "não escolhi nada" — quem chama trata ambos como no-op.
  Future<List<PickedAttachment>> pickMultipleMedia() async {
    try {
      final xs = await _imagePicker.pickMultipleMedia();
      final picked = xs
          .map((x) => _fromXFile(x, inferType(x.path)))
          .whereType<PickedAttachment>()
          .toList();
      return onlyTypes(picked, {MessageType.imagem, MessageType.video});
    } catch (e) {
      throw _mapPickerError(e, 'galeria');
    }
  }

  /// Áudios do dispositivo: só itens de tipo áudio passam (ver
  /// [onlyTypes] — o seletor pode cair no gerenciador de arquivos).
  Future<List<PickedAttachment>> pickMultipleAudioFiles() async => onlyTypes(
    await pickMultipleFiles(FileType.audio),
    {MessageType.audio},
  );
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
    }
  }

  Future<PickedAttachment?> pickDocument() async {
    return _pickWithFilePicker(FileType.any);
  }

  /// Um áudio do dispositivo. Se o arquivo escolhido não for áudio
  /// (seletor caiu no gerenciador de arquivos — ver [onlyTypes]),
  /// devolve null, como se nada tivesse sido escolhido.
  Future<PickedAttachment?> pickAudioFile() async {
    final picked = await _pickWithFilePicker(FileType.audio);
    if (picked == null || picked.tipo != MessageType.audio) return null;
    return picked;
  }

  /// Escolhe um arquivo. O tipo da Mensagem é inferido pelo MIME, mas
  /// [forceType] permite impor um tipo (ex.: "áudio" no seletor de áudio).
  Future<PickedAttachment?> _pickWithFilePicker(
    FileType type, {
    MessageType? forceType,
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: type,
      allowMultiple: false,
    );
    final path = result?.files.single.path;
    if (path == null) return null; // cancelado

    final file = File(path);
    final name = p.basename(path);
    return PickedAttachment(
      file: file,
      nomeOriginal: name,
      tipo: forceType ?? inferType(path),
    );
  }

  bool _recording = false;
  bool get isRecording => _recording;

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
  }

  /// Para a gravação e devolve o anexo (ou null se algo deu errado).
  Future<PickedAttachment?> stopRecording() async {
    if (!_recording) return null;
    final path = await _recorder.stop();
    _recording = false;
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
    _currentRecordingPath = null;
  }

  Future<void> dispose() async {
    await _recorder.dispose();
  }

  /// Escolhe um arquivo do MESMO tipo da mensagem (usado em "Substituir").
  Future<PickedAttachment?> pickForReplace(MessageType tipo) async {
    switch (tipo) {
      case MessageType.imagem:
        return pickImageFromGallery();
      case MessageType.video:
        return pickVideoFromGallery();
      case MessageType.audio:
        return _pickWithFilePicker(
          FileType.audio,
          // A categoria da mensagem não deve mudar só porque o MIME/extensão
          // do novo arquivo não foi reconhecido pelo seletor.
          forceType: MessageType.audio,
        );
      case MessageType.documento:
        return _pickWithFilePicker(
          FileType.any,
          forceType: MessageType.documento,
        );
      case MessageType.texto:
      case MessageType.envelope:
        return null;
      case MessageType.folha:
        // Sprint 23: a folha não é substituída por um arquivo do
        // seletor — ela é reeditada no próprio editor de desenho
        // (o balão/detalhes abrem o editor). A Sprint 25 completa a
        // integração; por ora, "Substituir arquivo" não faz nada.
        return null;
    }
  }


  Future<File> _pendingFile() async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, 'pending_capture.txt'));
  }

  /// Grava em qual Conversa a captura foi pedida, ANTES de abrir a câmera.
  /// O Android pode encerrar e recriar o processo durante a captura; esse ID
  /// é o vínculo necessário para salvar o resultado na conversa original.
  Future<void> markPendingCapture(
    String conversationId, {
    String? envelopeId,
  }) async {
    await (await _pendingFile()).writeAsString(
      '$conversationId\n${envelopeId ?? ''}',
      flush: true,
    );
  }

  Future<(String, String?)?> readPendingCapture() async {
    final f = await _pendingFile();
    if (!await f.exists()) return null;
    final value = (await f.readAsString()).trim();
    if (value.isEmpty) return null;
    final parts = value.split('\n');
    final conversationId = parts.first.trim();
    if (conversationId.isEmpty) return null;
    final envelopeId = parts.length > 1 && parts[1].trim().isNotEmpty
        ? parts[1].trim()
        : null;
    return (conversationId, envelopeId);
  }

  Future<void> clearPendingCapture() async {
    final f = await _pendingFile();
    if (await f.exists()) await f.delete();
  }

  /// Recupera a foto/vídeo cujo resultado se perdeu quando o Android
  /// recriou o app. Só existe no Android; devolve null se não houver nada.
  Future<PickedAttachment?> retrieveLostCapture() async {
    if (!Platform.isAndroid) return null;

    final response = await _imagePicker.retrieveLostData();
    if (response.isEmpty) return null;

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
