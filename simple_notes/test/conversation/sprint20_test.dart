import 'dart:io';
import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/storage/media_storage.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late ConversationRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sprint20_test');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = ConversationRepository(
      db,
      MediaStorage.withBaseDir(() async => tempDir),
    );
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('empty automatic title is discarded', () async {
    final conversation = await repo.create(
      titulo: 'Sem título',
      tituloAutomatico: true,
    );

    await repo.discardIfEmptyAutoTitled(conversation.id);

    expect(await repo.getById(conversation.id), isNull);
  });

  test('draft, message or rename prevents automatic-title discard', () async {
    final draft = await repo.create(
      titulo: 'Sem título',
      tituloAutomatico: true,
    );
    await repo.saveDraft(draft.id, 'rascunho');
    await repo.discardIfEmptyAutoTitled(draft.id);
    expect(await repo.getById(draft.id), isNotNull);

    final renamed = await repo.create(
      titulo: 'Sem título',
      tituloAutomatico: true,
    );
    await repo.renameAndRemoveAutomaticTitle(renamed.id, 'Nomeado');
    await repo.discardIfEmptyAutoTitled(renamed.id);
    expect(await repo.getById(renamed.id), isNotNull);
  });

  test(
    'pin and summary data are persisted without changing updatedAt',
    () async {
      final conversation = await repo.create(titulo: 'Fixada');
      final before = await repo.getById(conversation.id);
      final stream = repo.watchSummaries();
      final initial = await stream.first;
      expect(initial.single.conversation.fixadaEm, isNull);
      final pinnedUpdate = Completer<bool>();
      final subscription = stream.listen((summaries) {
        if (summaries.single.conversation.fixadaEm != null &&
            !pinnedUpdate.isCompleted) {
          pinnedUpdate.complete(true);
        }
      });

      await repo.togglePinned(conversation.id, true);

      final after = await repo.getById(conversation.id);
      expect(after?.fixadaEm, isNotNull);
      expect(after?.atualizadoEm, before?.atualizadoEm);
      expect(
        await pinnedUpdate.future.timeout(const Duration(seconds: 5)),
        isTrue,
      );
      await subscription.cancel();

      await repo.togglePinned(conversation.id, false);
      expect((await repo.getById(conversation.id))?.fixadaEm, isNull);

      final summaries = await repo.watchSummaries().first;
      expect(summaries.single.conversation.id, conversation.id);
    },
  );

  test('summary dates are real dates, not January 1970', () async {
    final before = DateTime.now();
    final conversation = await repo.create(titulo: 'Datas');
    final summaries = await repo.watchSummaries().first;
    final summary = summaries.single;
    // O Drift grava DateTime em segundos; ler como milissegundos dava
    // 21/01/1970. A data tem de estar perto de agora, não em 1970.
    expect(summary.conversation.criadoEm.year, greaterThan(2020));
    expect(summary.conversation.atualizadoEm.year, greaterThan(2020));
    expect(
      summary.conversation.criadoEm.difference(before).inMinutes.abs(),
      lessThan(2),
    );
    expect(summary.conversation.id, conversation.id);
  });

  test('sweep discards only empty automatic-title conversations', () async {
    final empty = await repo.create(
      titulo: 'Sem título',
      tituloAutomatico: true,
    );
    final withDraft = await repo.create(
      titulo: 'Sem título',
      tituloAutomatico: true,
    );
    await repo.saveDraft(withDraft.id, 'rascunho');
    final named = await repo.create(titulo: 'Normal');

    expect(await repo.discardAllEmptyAutoTitled(), 1);
    expect(await repo.getById(empty.id), isNull);
    expect(await repo.getById(withDraft.id), isNotNull);
    expect(await repo.getById(named.id), isNotNull);
  });

  test('sweep keeps the note of a pending camera capture', () async {
    // Nota recém-criada, ainda vazia porque a foto/vídeo capturado
    // não entrou: a varredura não pode apagá-la antes da recuperação.
    final pendingCapture = await repo.create(
      titulo: 'Sem título',
      tituloAutomatico: true,
    );
    final otherEmpty = await repo.create(
      titulo: 'Sem título',
      tituloAutomatico: true,
    );

    expect(
      await repo.discardAllEmptyAutoTitled(keepId: pendingCapture.id),
      1,
    );
    expect(await repo.getById(pendingCapture.id), isNotNull);
    expect(await repo.getById(otherEmpty.id), isNull);
  });

  test('renaming to the same title keeps the automatic-title flag', () async {
    final conversation = await repo.create(
      titulo: 'Sem título',
      tituloAutomatico: true,
    );
    await repo.renameAndRemoveAutomaticTitle(conversation.id, 'Sem título');
    expect(
      (await repo.getById(conversation.id))?.tituloAutomatico,
      isTrue,
    );
    await repo.updateTitulo(conversation.id, 'Sem título');
    expect(
      (await repo.getById(conversation.id))?.tituloAutomatico,
      isTrue,
    );

    await repo.renameAndRemoveAutomaticTitle(conversation.id, 'Nomeado');
    expect(
      (await repo.getById(conversation.id))?.tituloAutomatico,
      isFalse,
    );
  });

  test('summary preview describes the last attachment, not empty', () async {
    final conversation = await repo.create(titulo: 'Prévia');
    final file = File('${tempDir.path}/foto.jpg');
    await file.writeAsBytes([0, 1, 2, 3]);
    await repo.appendMessages(conversation.id, [
      NewMessage.arquivo(
        tipo: MessageType.imagem,
        arquivo: file,
        nomeOriginal: 'foto.jpg',
      ),
    ]);

    final summaries = await repo.watchSummaries().first;
    expect(summaries.single.messageCount, 1);
    expect(summaries.single.lastPreview, contains('Foto'));
    expect(summaries.single.lastPreview, contains('foto.jpg'));
  });
}
