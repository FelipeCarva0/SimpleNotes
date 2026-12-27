import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/app_database.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/repositories/conversation_repository.dart';
import 'package:simple_notes/repositories/new_message.dart';
import 'package:simple_notes/repositories/tag_repository.dart';
import 'package:simple_notes/screens/chat_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/widgets/inline_text_editor.dart';
import 'package:simple_notes/widgets/message_bubble.dart';
import 'package:simple_notes/widgets/notebook_entry.dart';

/// Bomba um número fixo de quadros em vez de `pumpAndSettle` (lição
/// dos testes da manhã: o relógio fake nem sempre assenta widgets com
/// trabalho async/spinner — bombear quadros com avanço de tempo deixa
/// os futures completarem e a animação de troca terminar).
Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Message _textMessage({String id = 'm1', String text = 'Texto original'}) =>
    Message(
      id: id,
      conversationId: 'c1',
      position: 1000,
      tipo: MessageType.texto,
      conteudoTexto: text,
      data: DateTime(2026, 12, 11, 10, 30),
    );

/// Simula o papel do `ChatScreen` dono do controller de edição: o
/// botão EDITAR liga/desliga a edição (cria/descarta o controller) e
/// o balão só mostra o campo — Cancelar/Salvar moram na barra de
/// edição, não dentro do balão.
class _BubbleHarness extends StatefulWidget {
  final Message message;
  const _BubbleHarness({required this.message});

  @override
  State<_BubbleHarness> createState() => _BubbleHarnessState();
}

class _BubbleHarnessState extends State<_BubbleHarness> {
  TextEditingController? _editController;

  @override
  void dispose() {
    _editController?.dispose();
    super.dispose();
  }

  void _toggleEditing() {
    setState(() {
      if (_editController == null) {
        _editController = TextEditingController(
          text: widget.message.conteudoTexto ?? '',
        );
      } else {
        final controller = _editController;
        _editController = null;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => controller?.dispose(),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TextButton(
          onPressed: _toggleEditing,
          child: const Text('EDITAR'),
        ),
        MessageBubble(
          message: widget.message,
          editController: _editController,
        ),
      ],
    );
  }
}

class _NotebookHarness extends StatefulWidget {
  final Message message;
  const _NotebookHarness({required this.message});

  @override
  State<_NotebookHarness> createState() => _NotebookHarnessState();
}

class _NotebookHarnessState extends State<_NotebookHarness> {
  TextEditingController? _editController;

  @override
  void dispose() {
    _editController?.dispose();
    super.dispose();
  }

  void _toggleEditing() {
    setState(() {
      if (_editController == null) {
        _editController = TextEditingController(
          text: widget.message.conteudoTexto ?? '',
        );
      } else {
        final controller = _editController;
        _editController = null;
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => controller?.dispose(),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TextButton(
          onPressed: _toggleEditing,
          child: const Text('EDITAR'),
        ),
        NotebookEntry(
          message: widget.message,
          editController: _editController,
        ),
      ],
    );
  }
}

void main() {
  group('edição inline no balão (modo Padrão)', () {
    late Directory tempDir;
    late MediaStorage storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inline_edit');
      storage = MediaStorage.withBaseDir(() async => tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> pumpHarness(WidgetTester tester, Widget harness) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(home: Scaffold(body: harness)),
        ),
      );
      await _pumpFrames(tester);
    }

    testWidgets('editando, o balão vira só o campo, sem botões dentro', (
      tester,
    ) async {
      await pumpHarness(tester, _BubbleHarness(message: _textMessage()));
      expect(find.text('Texto original'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);

      await tester.tap(find.text('EDITAR'));
      await _pumpFrames(tester);

      // O balão virou o campo editável no lugar: nenhuma tela nova.
      expect(find.byType(InlineTextEditor), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).autofocus,
        isTrue,
      );
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Texto original',
      );
      // Cancelar/Salvar NÃO ficam mais dentro do balão: eles moram na
      // barra de edição, no lugar do campo de nova anotação.
      expect(
        find.descendant(
          of: find.byType(MessageBubble),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(MessageBubble),
          matching: find.byIcon(Icons.close),
        ),
        findsNothing,
      );
    });

    testWidgets('sem edição, o balão mostra só o texto', (tester) async {
      await pumpHarness(tester, _BubbleHarness(message: _textMessage()));
      expect(find.text('Texto original'), findsOneWidget);
      expect(find.byType(InlineTextEditor), findsNothing);
    });

    testWidgets('anotação de mídia não vira campo editável', (
      tester,
    ) async {
      final media = Message(
        id: 'm2',
        conversationId: 'c1',
        position: 1000,
        tipo: MessageType.imagem,
        arquivoPath: 'media/c1/foto.jpg',
        arquivoNomeExibicao: 'foto.jpg',
        data: DateTime(2026, 12, 11),
      );
      await pumpHarness(
        tester,
        _BubbleHarness(message: media),
      );
      await tester.tap(find.text('EDITAR'));
      await _pumpFrames(tester);

      expect(find.byType(TextField), findsNothing);
      expect(find.byType(InlineTextEditor), findsNothing);
    });
  });

  group('edição inline na linha (modo Caderno)', () {
    late Directory tempDir;
    late MediaStorage storage;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inline_edit_nb');
      storage = MediaStorage.withBaseDir(() async => tempDir);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> pumpHarness(WidgetTester tester, Widget harness) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(home: Scaffold(body: harness)),
        ),
      );
      await _pumpFrames(tester);
    }

    testWidgets('editando, a linha vira só o campo, sem botões dentro', (
      tester,
    ) async {
      await pumpHarness(tester, _NotebookHarness(message: _textMessage()));
      expect(find.text('Texto original'), findsOneWidget);

      await tester.tap(find.text('EDITAR'));
      await _pumpFrames(tester);

      expect(find.byType(InlineTextEditor), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Texto original',
      );
      expect(
        find.descendant(
          of: find.byType(NotebookEntry),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(NotebookEntry),
          matching: find.byIcon(Icons.close),
        ),
        findsNothing,
      );
    });
  });

  group('barra de edição no lugar do composer (ChatScreen)', () {
    late Directory tempDir;
    late AppDatabase db;
    late ConversationRepository repo;
    late String conversationId;
    late String messageId;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inline_edit_bar');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      repo = ConversationRepository(
        db,
        MediaStorage.withBaseDir(() async => tempDir),
      );
      final conversation = await repo.create(titulo: 'Nota');
      conversationId = conversation.id;
      messageId = (await repo.appendMessages(conversationId, [
        const NewMessage.texto('Texto original'),
      ])).single;
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> pumpChat(WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            conversationRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            home: ChatScreen(conversationId: conversationId),
          ),
        ),
      );
      await _pumpFrames(tester);
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    }

    FilledButton saveButton(WidgetTester tester) => tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Salvar'),
    );

    testWidgets(
      'ao editar, o composer sai e a barra entra; salvar persiste e '
      'o composer volta',
      (tester) async {
        await pumpChat(tester);
        // Fora da edição: composer visível, barra ausente.
        expect(find.text('Escreva algo...'), findsOneWidget);
        expect(find.text('Editando anotação'), findsNothing);
        expect(find.text('Texto original'), findsOneWidget);

        await tester.tap(find.text('Texto original'));
        await _pumpFrames(tester);

        // Editando: o campo de nova anotação sumiu e as opções de
        // edição ocupam o lugar dele.
        expect(find.text('Escreva algo...'), findsNothing);
        expect(find.text('Editando anotação'), findsOneWidget);
        expect(
          find.widgetWithText(TextButton, 'Cancelar'),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(FilledButton, 'Salvar'),
          findsOneWidget,
        );
        // Salvar começa desativado: o texto ainda não mudou.
        expect(saveButton(tester).onPressed, isNull);
        // O único campo na tela é o do balão.
        expect(find.byType(TextField), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(MessageBubble),
            matching: find.byIcon(Icons.check),
          ),
          findsNothing,
        );

        await tester.enterText(find.byType(TextField), 'Texto editado');
        await _pumpFrames(tester, 3);
        // Mudou o texto: Salvar habilita.
        expect(saveButton(tester).onPressed, isNotNull);

        await tester.tap(find.widgetWithText(FilledButton, 'Salvar'));
        await _pumpFrames(tester);

        // Salvou: barra sai, composer volta, texto novo no balão e no
        // banco.
        expect(find.text('Editando anotação'), findsNothing);
        expect(find.text('Escreva algo...'), findsOneWidget);
        expect(find.text('Texto editado'), findsOneWidget);
        expect(find.text('Texto original'), findsNothing);
        final saved = (await repo.getMessagesByIds([messageId])).single;
        expect(saved.conteudoTexto, 'Texto editado');
        expect(tester.takeException(), isNull);

        await unmount(tester);
      },
    );

    testWidgets('cancelar volta o composer e mantém o texto original', (
      tester,
    ) async {
      await pumpChat(tester);

      await tester.tap(find.text('Texto original'));
      await _pumpFrames(tester);
      expect(find.text('Editando anotação'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Texto descartado');
      await _pumpFrames(tester, 3);
      await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
      await _pumpFrames(tester);

      expect(find.text('Editando anotação'), findsNothing);
      expect(find.text('Escreva algo...'), findsOneWidget);
      expect(find.text('Texto original'), findsOneWidget);
      expect(find.text('Texto descartado'), findsNothing);
      final kept = (await repo.getMessagesByIds([messageId])).single;
      expect(kept.conteudoTexto, 'Texto original');
      expect(tester.takeException(), isNull);

      await unmount(tester);
    });

    testWidgets(
      'rascunho de nova anotação é preservado ao entrar e sair da '
      'edição',
      (tester) async {
        await pumpChat(tester);

        // Escreve um rascunho no composer, sem enviar.
        await tester.enterText(
          find.byType(TextField),
          'rascunho importante',
        );
        await _pumpFrames(tester, 3);

        // Entra na edição tocando na anotação...
        await tester.tap(find.text('Texto original'));
        await _pumpFrames(tester);
        expect(find.text('Editando anotação'), findsOneWidget);
        expect(find.text('Escreva algo...'), findsNothing);

        // ...e cancela: o composer volta com o rascunho intacto.
        await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
        await _pumpFrames(tester);
        expect(find.text('Escreva algo...'), findsNothing);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'rascunho importante',
        );
        expect(tester.takeException(), isNull);

        await unmount(tester);
      },
    );

    testWidgets(
      'sair no meio da edição e voltar retoma a alteração parcial; '
      'cancelar volta ao original',
      (tester) async {
        await pumpChat(tester);
        await tester.tap(find.text('Texto original'));
        await _pumpFrames(tester);
        await tester.enterText(find.byType(TextField), 'Texto parcial');
        await _pumpFrames(tester, 3);

        // Sai da nota sem salvar nem cancelar.
        await unmount(tester);

        // Ao voltar, a anotação continua em estado de alteração,
        // com a mudança parcial no campo e Salvar habilitado.
        await pumpChat(tester);
        expect(find.text('Editando anotação'), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'Texto parcial',
        );
        expect(saveButton(tester).onPressed, isNotNull);
        // O banco continua com o original: rascunho não é salvamento.
        expect(
          (await repo.getMessagesByIds([messageId])).single.conteudoTexto,
          'Texto original',
        );

        // Cancelar descarta o rascunho e volta ao original...
        await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
        await _pumpFrames(tester);
        expect(find.text('Editando anotação'), findsNothing);
        expect(find.text('Texto original'), findsOneWidget);
        expect(find.text('Edição não salva'), findsNothing);
        expect(tester.takeException(), isNull);

        // ...e reabrir não retoma mais nada.
        await unmount(tester);
        await pumpChat(tester);
        expect(find.text('Editando anotação'), findsNothing);
        expect(find.text('Texto original'), findsOneWidget);
        await unmount(tester);
      },
    );

    testWidgets(
      'lista de tarefas: sair sem salvar mostra "Edição não salva" e '
      'Continuar retoma; Cancelar volta ao original',
      (tester) async {
        await repo.appendMessages(conversationId, [
          const NewMessage.texto('- [ ] Comprar leite\n- [ ] Pagar conta'),
        ]);
        await pumpChat(tester);

        await tester.tap(find.text('Comprar leite'));
        await _pumpFrames(tester);
        expect(find.text('Lista de tarefas'), findsOneWidget);
        await tester.enterText(
          find.byType(TextField).first,
          'Comprar pão',
        );
        await _pumpFrames(tester, 3);

        // Volta (sistema) sem salvar nem cancelar: o rascunho fica.
        await tester.binding.handlePopRoute();
        await _pumpFrames(tester);
        expect(find.text('Lista de tarefas'), findsNothing);
        expect(find.text('Edição não salva'), findsOneWidget);
        expect(find.text('Comprar leite'), findsOneWidget);

        // Continuar retoma a alteração parcial no editor.
        await tester.tap(find.widgetWithText(TextButton, 'Continuar'));
        await _pumpFrames(tester);
        expect(find.text('Lista de tarefas'), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          'Comprar pão',
        );

        // Cancelar descarta o rascunho: indicador some, original fica.
        await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
        await _pumpFrames(tester);
        expect(find.text('Edição não salva'), findsNothing);
        expect(find.text('Comprar leite'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await unmount(tester);
      },
    );
  });

  group('persistência da edição inline', () {
    late Directory tempDir;
    late AppDatabase db;
    late MediaStorage storage;
    late ConversationRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('inline_edit_repo');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      storage = MediaStorage.withBaseDir(() async => tempDir);
      repo = ConversationRepository(db, storage);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'updateMessageContent só muda o texto: data, tag e posição ficam',
      () async {
        final conversation = await repo.create(titulo: 'Teste');
        final tag = await TagRepository(db).createOrGet(
          conversationId: conversation.id,
          nome: 'Urgente',
          cor: '#FF0000',
        );
        final data = DateTime(2026, 12, 1, 10, 30);
        final ids = await repo.appendMessages(conversation.id, [
          NewMessage.texto(
            'Texto original',
            data: data,
            dataEditadaManualmente: true,
            tagId: tag.id,
          ),
        ]);
        final before = (await repo.getMessagesByIds(ids)).single;

        await repo.updateMessageContent(before.id, 'Texto editado');

        final after = (await repo.getMessagesByIds(ids)).single;
        expect(after.conteudoTexto, 'Texto editado');
        expect(after.data, before.data);
        expect(after.dataEditadaManualmente, isTrue);
        expect(after.tagId, tag.id);
        expect(after.position, before.position);
      },
    );
  });
}
