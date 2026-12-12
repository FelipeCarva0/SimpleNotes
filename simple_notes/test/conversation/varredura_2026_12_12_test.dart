import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/screens/main_shell.dart';
import 'package:simple_notes/storage/media_storage.dart';

/// Varredura 2026-12-12: índices, chave biométrica velha, rascunho
/// cifrado e abas preguiçosas.
void main() {
  late Directory tempDir;
  late AppDatabase db;
  late ConversationRepository repo;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('varredura_test');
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

  test('índices das consultas quentes existem após abrir o banco', () async {
    // Força a abertura (beforeOpen cria os índices).
    await repo.create(titulo: 'Teste');
    final rows = await db
        .customSelect(
          "SELECT name FROM sqlite_master WHERE type = 'index'",
        )
        .get();
    final names = rows.map((r) => r.read<String>('name')).toSet();
    expect(
      names,
      containsAll([
        'idx_messages_conversation',
        'idx_messages_envelope',
        'idx_messages_tag',
        'idx_tags_conversation',
        'idx_calendar_marks_data',
        'idx_calendar_marks_conversation',
        'idx_calendar_marks_message',
        'idx_mark_reminders_mark',
      ]),
    );
  });

  test('unlockWithKey rejeita chave velha após troca de senha', () async {
    final conversation = await repo.create(titulo: 'Protegida');
    await repo.protectConversation(conversation.id, 'senha-antiga');
    final oldKey = repo.unlockedKeyOrNull(conversation.id)!;

    await repo.changeConversationPassword(
      conversation.id,
      'senha-antiga',
      'senha-nova',
    );
    repo.lockConversation(conversation.id);

    // A chave guardada no cofre biométrico antes da troca não pode
    // desbloquear (era a corrupção silenciosa: mensagens novas cifradas
    // com a chave antiga).
    expect(await repo.unlockWithKey(conversation.id, oldKey), isFalse);
    expect(repo.isUnlocked(conversation.id), isFalse);

    final newKey = await repo.verifyConversationPassword(
      conversation.id,
      'senha-nova',
      cacheKey: false,
    );
    expect(newKey, isNotNull);
    expect(await repo.unlockWithKey(conversation.id, newKey!), isTrue);
    expect(repo.isUnlocked(conversation.id), isTrue);
  });

  test('rascunho de conversa protegida é cifrado no banco', () async {
    final conversation = await repo.create(titulo: 'Protegida');
    await repo.saveDraft(conversation.id, 'texto do rascunho');
    await repo.protectConversation(conversation.id, 'senha123');

    var row = await repo.getConversationRowRaw(conversation.id);
    expect(row!.rascunho, isNot(contains('texto do rascunho')));
    expect(
      (await repo.getById(conversation.id))!.rascunho,
      'texto do rascunho',
    );

    await repo.saveDraft(conversation.id, 'outro rascunho');
    row = await repo.getConversationRowRaw(conversation.id);
    expect(row!.rascunho, isNot(contains('outro rascunho')));
    expect((await repo.getById(conversation.id))!.rascunho, 'outro rascunho');

    // Bloqueada: saveDraft não grava texto puro nem apaga o anterior.
    repo.lockConversation(conversation.id);
    await repo.saveDraft(conversation.id, 'não pode gravar');
    row = await repo.getConversationRowRaw(conversation.id);
    expect(row!.rascunho, isNot(contains('não pode gravar')));

    await repo.unprotectConversation(conversation.id, 'senha123');
    row = await repo.getConversationRowRaw(conversation.id);
    expect(row!.rascunho, 'outro rascunho');
  });

  testWidgets('MainShell só constrói Calendário/Eu na primeira visita', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: const MaterialApp(home: MainShell()),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Abre em Notas; Calendário ainda não foi construído.
    expect(find.text('Nova marcação'), findsNothing);

    await tester.tap(find.text('Calendário'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Nova marcação'), findsOneWidget);
  });
}
