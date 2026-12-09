import 'dart:io';
import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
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
}
