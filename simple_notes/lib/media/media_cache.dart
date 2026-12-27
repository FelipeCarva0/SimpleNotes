import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Invalidação explícita das prévias de mídia após editar e salvar.
///
/// O arquivo editado volta para o MESMO caminho (troca atômica), e o
/// cache de imagens do Flutter é por caminho: `FileImage(file).evict()`
/// sozinho não bastava por três motivos, todos vistos no aparelho:
///
/// 1. a imagem antiga ainda estava montada (página do visualizador
///    embaixo do editor, balão embaixo do visualizador): imagem
///    "viva" não sai do cache com `evict()`, e o widget novo com o
///    mesmo provider recebe o mesmo completer com os bytes antigos;
/// 2. as miniaturas usam `cacheWidth`, ou seja, `ResizeImage` por
///    cima do `FileImage` — outra chave de cache, que o `evict()` do
///    `FileImage` puro não alcança;
/// 3. a miniatura de vídeo em disco (`media_thumbs/*.jpg`) é apagada
///    na troca, mas os widgets já tinham o future resolvido com o
///    arquivo antigo e nada mandava gerar de novo.
///
/// A correção é uma versão por caminho, incrementada no salvar
/// (`ConversationRepository.updateAttachmentContent`/
/// `updateAttachmentFile`, o ponto único da troca): o provider passa
/// a ser [VersionedFileImage] com a versão na chave, então nenhuma
/// prévia nova reaproveita os bytes antigos — sem depender de mtime
/// (a troca atômica preserva o mtime do temporário, mas versão
/// explícita não depende de relógio nem de tamanho coincidir).
/// Quem exibe escuta [mediaFileVersionSignal] (via [MediaFileImage]
/// ou listener próprio, quando precisa recarregar/regenerar) e
/// reconstrói; só o caminho editado muda de versão, as demais
/// prévias mantêm o provider e não recarregam.
final mediaFileVersionSignal = ValueNotifier<int>(0);

final _versions = <String, int>{};

/// Versão atual do conteúdo em [path] (0 = nunca editado nesta sessão).
int mediaFileVersion(String path) => _versions[path] ?? 0;

/// Marca o conteúdo de [file] como novo: sobe a versão do caminho,
/// avisa quem exibe e despeja do cache as entradas sem versão e da
/// versão anterior (as variantes `ResizeImage` antigas ficam
/// inalcançáveis pela chave nova e saem pelo LRU do cache).
Future<void> invalidateMediaFile(File file) async {
  final previous = mediaFileVersion(file.path);
  _versions[file.path] = previous + 1;
  mediaFileVersionSignal.value++;
  try {
    await Future.wait([
      FileImage(file).evict(),
      VersionedFileImage(file, version: previous).evict(),
    ]);
  } catch (_) {
    // Best-effort (ex.: sem binding em teste): a chave versionada já
    // garante que a prévia nova não lê os bytes antigos.
  }
}

/// [FileImage] cuja chave de cache inclui [version]: mesmo caminho,
/// versão nova = decodifica o arquivo de novo, mesmo com a imagem
/// antiga ainda montada em outra tela.
class VersionedFileImage extends FileImage {
  final int version;

  const VersionedFileImage(
    super.file, {
    required this.version,
    super.scale,
  });

  // `FileImage` é `ImageProvider<FileImage>`: a chave de cache é o
  // próprio provider (não existe um tipo `FileImageKey` no Flutter).
  // Como `==`/`hashCode` abaixo incluem [version], devolver `this`
  // já faz versão nova ser outra chave de cache.
  @override
  Future<FileImage> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<FileImage>(this);
  }

  @override
  bool operator ==(Object other) {
    return other is VersionedFileImage &&
        other.file.path == file.path &&
        other.scale == scale &&
        other.version == version;
  }

  @override
  int get hashCode => Object.hash(file.path, scale, version);

  @override
  String toString() =>
      '${objectRuntimeType(this, 'VersionedFileImage')}("${file.path}", '
      'scale: $scale, version: $version)';
}

/// `Image.file` que acompanha a versão do arquivo: quando o conteúdo
/// é substituído no mesmo caminho (editar imagem, recortar vídeo),
/// reconstrói com a chave nova e mostra o conteúdo recém-salvo sem
/// precisar sair e voltar da tela.
class MediaFileImage extends StatelessWidget {
  final File file;
  final double? width;
  final double? height;
  final BoxFit? fit;

  /// Largura de decodificação (o `cacheWidth` do `Image.file`).
  final int? cacheWidth;
  final ImageErrorWidgetBuilder? errorBuilder;

  const MediaFileImage(
    this.file, {
    super.key,
    this.width,
    this.height,
    this.fit,
    this.cacheWidth,
    this.errorBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: mediaFileVersionSignal,
      builder: (context, _, _) {
        final provider = VersionedFileImage(
          file,
          version: mediaFileVersion(file.path),
        );
        return Image(
          image: cacheWidth == null
              ? provider
              : ResizeImage(provider, width: cacheWidth),
          width: width,
          height: height,
          fit: fit,
          errorBuilder: errorBuilder,
        );
      },
    );
  }
}
