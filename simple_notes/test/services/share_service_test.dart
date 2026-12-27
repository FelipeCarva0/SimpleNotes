import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/services/share_service.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/widgets/background_loading.dart';

Message _msg({
  required String id,
  required int position,
  MessageType tipo = MessageType.documento,
  String? texto,
  String? arquivoPath,
  String? nome,
}) => Message(
  id: id,
  conversationId: 'c1',
  position: position,
  tipo: tipo,
  conteudoTexto: texto,
  arquivoPath: arquivoPath,
  arquivoNomeOriginal: nome,
  arquivoNomeExibicao: nome,
  data: DateTime(2026, 12, 20),
);

void main() {
  late Directory base;
  late List<ShareParams> shareCalls;
  late ShareService service;

  setUp(() async {
    BackgroundLoading.resetForTest();
    base = await Directory.systemTemp.createTemp('share_service_test_');
    shareCalls = [];
    service = ShareService(
      MediaStorage.withBaseDir(() async => base),
      baseDirProvider: () async => base,
      shareFn: (params) async {
        shareCalls.add(params);
        return const ShareResult('', ShareResultStatus.dismissed);
      },
    );
    // Mídia de origem como fica no disco: media/<nota>/<uuid>.<ext>.
    final mediaDir = Directory(p.join(base.path, 'media', 'c1'));
    await mediaDir.create(recursive: true);
    for (final name in ['a.txt', 'b.txt', 'c.txt']) {
      await File(p.join(mediaDir.path, name)).writeAsString('conteúdo $name');
    }
  });

  tearDown(() async {
    BackgroundLoading.resetForTest();
    if (await base.exists()) await base.delete(recursive: true);
  });

  List<Message> selection() => [
    _msg(id: 't1', position: 0, tipo: MessageType.texto, texto: 'olá'),
    _msg(
      id: 'f1',
      position: 1,
      arquivoPath: p.join('media', 'c1', 'a.txt'),
      nome: 'a.txt',
    ),
    _msg(
      id: 'f2',
      position: 2,
      arquivoPath: p.join('media', 'c1', 'b.txt'),
      nome: 'b.txt',
    ),
    // Arquivo sumido do disco: conta no progresso, não entra no share.
    _msg(
      id: 'f3',
      position: 3,
      arquivoPath: p.join('media', 'c1', 'sumiu.txt'),
      nome: 'sumiu.txt',
    ),
  ];

  test('preparação avança o progresso arquivo a arquivo até o total',
      () async {
    final progress = <(int, int)>[];
    final prepared = await service.prepareShare(
      selection(),
      onProgress: (done, total) => progress.add((done, total)),
    );

    expect(ShareService.shareFileCount(selection()), 3);
    expect(progress, [(1, 3), (2, 3), (3, 3)]);
    expect(prepared.text, 'olá');
    expect(prepared.files, hasLength(2));
    for (final f in prepared.files) {
      expect(await f.exists(), isTrue);
    }
    // Preparar não abre a folha.
    expect(shareCalls, isEmpty);

    await prepared.dispose();
    for (final f in prepared.files) {
      expect(await f.exists(), isFalse);
    }
  });

  test('pílula morre ao fim da preparação, antes da folha do sistema',
      () async {
    // Mesmo fluxo do chat_screen: run cobre só prepareShare.
    final prepared = await BackgroundLoading.run(
      'Preparando compartilhamento...',
      (task) => service.prepareShare(
        selection(),
        onProgress: (done, total) =>
            task.update(current: done, total: total),
      ),
      total: ShareService.shareFileCount(selection()),
    );
    expect(BackgroundLoading.tasks.value, isEmpty);

    // Na folha (usuário escolhendo/cancelando) não há tarefa ativa,
    // e os temporários ainda existem para o app destino ler.
    var tasksDuringSheet = -1;
    var filesDuringSheet = false;
    final service2 = ShareService(
      MediaStorage.withBaseDir(() async => base),
      baseDirProvider: () async => base,
      shareFn: (params) async {
        tasksDuringSheet = BackgroundLoading.tasks.value.length;
        filesDuringSheet = prepared.files.every((f) => f.existsSync());
        return const ShareResult('', ShareResultStatus.dismissed);
      },
    );
    final result = await service2.sharePrepared(prepared);

    expect(result.status, ShareResultStatus.dismissed);
    expect(tasksDuringSheet, 0);
    expect(filesDuringSheet, isTrue);
    // Depois que a folha fecha, a pasta temporária é apagada.
    for (final f in prepared.files) {
      expect(await f.exists(), isFalse);
    }
  });

  test('texto puro: preparação instantânea, sem arquivo nem progresso',
      () async {
    final progress = <(int, int)>[];
    final prepared = await service.prepareShare(
      [_msg(id: 't1', position: 0, tipo: MessageType.texto, texto: 'só texto')],
      onProgress: (done, total) => progress.add((done, total)),
    );
    expect(progress, isEmpty);
    expect(prepared.files, isEmpty);
    expect(prepared.text, 'só texto');

    await service.sharePrepared(prepared);
    expect(shareCalls, hasLength(1));
  });

  test('preparação reporta progresso por bytes até o total', () async {
    final big = File(p.join(base.path, 'media', 'c1', 'grande.bin'));
    await big.writeAsBytes(List.filled(3 * 1024 * 1024, 9), flush: true);
    final events = <(int, int)>[];
    final prepared = await service.prepareShare(
      [
        _msg(
          id: 'g1',
          position: 0,
          arquivoPath: p.join('media', 'c1', 'grande.bin'),
          nome: 'grande.bin',
        ),
      ],
      onByteProgress: (done, total) => events.add((done, total)),
    );
    expect(prepared.files, hasLength(1));
    expect(await prepared.files.single.length(), 3 * 1024 * 1024);
    expect(events, isNotEmpty);
    expect(events.last, (3 * 1024 * 1024, 3 * 1024 * 1024));
    await prepared.dispose();
  });

  test('sem espaço para a cópia, recusa antes com mensagem clara',
      () async {
    final noSpace = ShareService(
      MediaStorage.withBaseDir(() async => base),
      baseDirProvider: () async => base,
      availableBytesProvider: () async => 10,
      shareFn: (params) async =>
          const ShareResult('', ShareResultStatus.dismissed),
    );
    await expectLater(
      noSpace.prepareShare(selection()),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'mensagem',
          contains('Espaço insuficiente para compartilhar'),
        ),
      ),
    );
    // Nada foi materializado nem compartilhado.
    expect(shareCalls, isEmpty);
  });

  test('seleção vazia não abre a folha', () async {
    final prepared = await service.prepareShare(const []);
    expect(prepared.isEmpty, isTrue);
    final result = await service.sharePrepared(prepared);
    expect(result.status, ShareResultStatus.dismissed);
    expect(shareCalls, isEmpty);
  });
}
