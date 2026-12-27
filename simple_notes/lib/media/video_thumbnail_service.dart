import 'dart:io';

import 'package:video_thumbnail/video_thumbnail.dart';

/// Geração de miniatura de vídeo deduplicada e serializada.
///
/// Balão, modo caderno e visualização de conteúdo pediam a mesma
/// miniatura ao mesmo tempo (três `VideoThumbnail.thumbnailFile`
/// concorrentes sobre o mesmo arquivo de destino, cada um sondando o
/// vídeo inteiro com MediaMetadataRetriever). Num vídeo de vários GB
/// recém-importado isso saturava IO/codec logo após a importação e
/// contribuía para os avisos de "aplicação não está respondendo".
///
/// Aqui: pedidos para o mesmo destino compartilham um único trabalho
/// e as gerações rodam uma por vez, em fila. A primeira largura
/// pedida vence (como já acontecia: quem gerava primeiro definia a
/// miniatura reaproveitada pelos demais).
class VideoThumbnailService {
  VideoThumbnailService._();

  static final Map<String, Future<void>> _inFlight = {};
  static Future<void> _queue = Future<void>.value();

  /// Garante a miniatura de [video] em [thumb]; devolve [thumb] ou
  /// `null` se não foi possível gerar (quem chama mostra placeholder).
  static Future<File?> ensure({
    required File video,
    required File thumb,
    int maxWidth = 440,
  }) async {
    if (await thumb.exists()) return thumb;
    var job = _inFlight[thumb.path];
    if (job == null) {
      job = _queue.then((_) => _generate(video, thumb, maxWidth));
      _inFlight[thumb.path] = job;
      // A fila nunca quebra: _generate captura os próprios erros.
      _queue = job;
    }
    try {
      await job;
    } finally {
      if (identical(_inFlight[thumb.path], job)) {
        _inFlight.remove(thumb.path);
      }
    }
    return await thumb.exists() ? thumb : null;
  }

  static Future<void> _generate(File video, File thumb, int maxWidth) async {
    try {
      if (await thumb.exists()) return;
      await VideoThumbnail.thumbnailFile(
        video: video.path,
        thumbnailPath: thumb.path,
        imageFormat: ImageFormat.JPEG,
        maxWidth: maxWidth,
        quality: 70,
      );
    } catch (_) {
      // Sem thumbnail: quem chama segue com placeholder/linha de ícone.
    }
  }
}
