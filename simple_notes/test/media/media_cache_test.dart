import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/media/media_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('versão de mídia por caminho', () {
    test('invalidar sobe a versão só daquele caminho e avisa', () async {
      final file = File('/tmp/media_cache_test/foto.jpg');
      final other = File('/tmp/media_cache_test/outra.jpg');
      final before = mediaFileVersion(file.path);
      final otherBefore = mediaFileVersion(other.path);
      var notified = 0;
      void listener() => notified++;
      mediaFileVersionSignal.addListener(listener);
      addTearDown(() => mediaFileVersionSignal.removeListener(listener));

      await invalidateMediaFile(file);

      expect(mediaFileVersion(file.path), before + 1);
      expect(mediaFileVersion(other.path), otherBefore);
      expect(notified, 1);
    });

    test('provider versionado difere por versão, caminho e resize', () {
      final file = File('/tmp/media_cache_test/foto.jpg');
      final v0 = VersionedFileImage(file, version: 0);
      final v0Again = VersionedFileImage(File(file.path), version: 0);
      final v1 = VersionedFileImage(file, version: 1);

      expect(v0, v0Again);
      expect(v0.hashCode, v0Again.hashCode);
      // Mesmo caminho, versão nova: outra chave de cache, então a
      // prévia não reaproveita os bytes antigos mesmo com a imagem
      // antiga ainda montada.
      expect(v0, isNot(v1));
      expect(
        ResizeImage(v0, width: 440),
        isNot(ResizeImage(v1, width: 440)),
      );
      expect(v0, isNot(FileImage(file)));
    });

    test('chave de cache inclui a versão', () async {
      final file = File('/tmp/media_cache_test/foto.jpg');
      final key0 = await VersionedFileImage(
        file,
        version: 0,
      ).obtainKey(ImageConfiguration.empty);
      final key1 = await VersionedFileImage(
        file,
        version: 1,
      ).obtainKey(ImageConfiguration.empty);
      final key0Again = await VersionedFileImage(
        File(file.path),
        version: 0,
      ).obtainKey(ImageConfiguration.empty);

      expect(key0, key0Again);
      expect(key0.hashCode, key0Again.hashCode);
      expect(key0, isNot(key1));
    });
  });
}
