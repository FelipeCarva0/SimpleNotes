import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/widgets/attachment_picker_sheet.dart';
import 'package:simple_notes/widgets/background_loading.dart';
import 'package:simple_notes/widgets/landscape_form_dialog.dart';
import 'package:simple_notes/widgets/message_bubble.dart';
import 'package:simple_notes/widgets/notebook_entry.dart';
import 'package:simple_notes/widgets/text_input_dialog.dart';
import 'package:simple_notes/widgets/top_notices.dart';

/// Fonte máxima (área chat/balões/diálogos): escala 2,5 como margem
/// acima do teto do app (1,5). Nada pode estourar (overflow) nem
/// sair da tela; em fonte normal a geometria de sempre se mantém.
Widget _scaled(double scale, Widget home) {
  return MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child ?? const SizedBox.shrink(),
    ),
    home: home,
  );
}

void _setView(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetViewInsets);
}

void main() {
  testWidgets('cabeçalho padrão: 53 px em fonte normal', (tester) async {
    _setView(tester, const Size(360, 800));
    await tester.pumpWidget(
      _scaled(
        1,
        Scaffold(
          body: StandardFormHeader(
            icon: Icons.edit_outlined,
            title: const Text('Renomear nota'),
            actions: [
              TextButton(onPressed: () {}, child: const Text('Cancelar')),
              FilledButton(onPressed: () {}, child: const Text('Salvar')),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(StandardFormHeader)).height, 53);
  });

  testWidgets('cabeçalho padrão em fonte 2,5: ações descem, sem estouro',
      (tester) async {
    _setView(tester, const Size(360, 800));
    await tester.pumpWidget(
      _scaled(
        2.5,
        Scaffold(
          body: StandardFormHeader(
            icon: Icons.edit_outlined,
            title: const Text('Configurar biometria nesta nota'),
            actions: [
              TextButton(onPressed: () {}, child: const Text('Cancelar')),
              FilledButton(
                onPressed: () {},
                child: const WrappingButtonLabel('Ativar biometria'),
              ),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Cancelar'), findsOneWidget);
    expect(find.text('Ativar biometria'), findsOneWidget);
    // Cresceu além dos 53 px e as ações ficaram abaixo do título.
    expect(
      tester.getSize(find.byType(StandardFormHeader)).height,
      greaterThan(53),
    );
    expect(
      tester.getRect(find.text('Cancelar')).top,
      greaterThan(
        tester.getRect(find.text('Configurar biometria nesta nota')).bottom -
            1,
      ),
    );
  });

  testWidgets('cabeçalho como barra de tela em fonte 2,5 (horizontal)',
      (tester) async {
    _setView(tester, const Size(800, 360));
    await tester.pumpWidget(
      _scaled(
        2.5,
        Builder(
          builder: (context) => Scaffold(
            appBar: standardFormAppBar(
              context,
              icon: Icons.table_chart_outlined,
              title: const Text('Tabela'),
              actions: [
                TextButton.icon(
                  onPressed: () {},
                  icon: const Icon(Icons.close, size: 18),
                  label: const Text('Cancelar'),
                ),
                IconButton(
                  onPressed: () {},
                  icon: const Icon(Icons.undo),
                ),
                IconButton(
                  onPressed: () {},
                  icon: const Icon(Icons.redo),
                ),
                FilledButton(onPressed: () {}, child: const Text('Salvar')),
              ],
            ),
            body: const Text('corpo'),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Salvar'), findsOneWidget);
    expect(find.text('corpo'), findsOneWidget);
  });

  testWidgets('diálogo de texto em fonte 2,5 com teclado aberto',
      (tester) async {
    _setView(tester, const Size(360, 800));
    await tester.pumpWidget(
      _scaled(
        2.5,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showTextInputDialog(
                context,
                title: 'Renomear nota',
                initialText: 'Sem título',
              ),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Cancelar'), findsOneWidget);
    expect(find.text('Salvar'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('folha de anexos em fonte 2,5 rola até o último item',
      (tester) async {
    _setView(tester, const Size(360, 800));
    await tester.pumpWidget(
      _scaled(
        2.5,
        Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAttachmentPickerSheet(context),
              child: const Text('Anexos'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Anexos'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Tabela'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Tabela'), findsOneWidget);
  });

  testWidgets('balão com checklist e tabela em fonte 2,5', (tester) async {
    _setView(tester, const Size(360, 800));
    final message = Message(
      id: 'm1',
      conversationId: 'c1',
      position: 1000,
      tipo: MessageType.texto,
      conteudoTexto: '- [ ] Comprar os ingredientes da receita de domingo\n'
          '- [x] Ligar para a loja\n\n'
          '| Produto | Quantidade bem detalhada |\n'
          '| --- | --- |\n'
          '| Farinha de trigo especial | 2 pacotes grandes |',
      data: DateTime(2026, 12, 27),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: _scaled(
          2.5,
          Scaffold(
            body: SingleChildScrollView(
              child: MessageBubble(message: message),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Comprar os ingredientes'), findsOneWidget);
  });

  testWidgets('caderno: linha de mídia com nome longo em fonte 2,5',
      (tester) async {
    _setView(tester, const Size(360, 800));
    final message = Message(
      id: 'm2',
      conversationId: 'c1',
      position: 1000,
      tipo: MessageType.documento,
      arquivoNomeExibicao: 'relatorio-final-da-reuniao-de-planejamento.pdf',
      arquivoTamanhoBytes: 1234567,
      data: DateTime(2026, 12, 27),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: _scaled(
          2.5,
          Scaffold(body: NotebookEntry(message: message)),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.textContaining('relatorio-final'), findsOneWidget);
  });

  testWidgets('aviso horizontal em fonte 2,5 fica dentro da tela',
      (tester) async {
    _setView(tester, const Size(800, 360));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2.5)),
          child: TopScaffoldMessenger(
            child: child ?? const SizedBox.shrink(),
          ),
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Text(
                    'Não foi possível concluir a operação solicitada agora.',
                  ),
                  action: SnackBarAction(label: 'Desfazer', onPressed: () {}),
                ),
              ),
              child: const Text('mostrar'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('Desfazer'), findsOneWidget);
    final card = tester.getRect(find.textContaining('Não foi possível'));
    expect(card.top, greaterThanOrEqualTo(0));
    expect(card.bottom, lessThanOrEqualTo(360));
    // 27,5% da largura segura (800) = 220, centrado na metade direita.
    expect(card.left, greaterThan(400));
  });

  testWidgets('pílula de carregamento em fonte 2,5 com teclado',
      (tester) async {
    _setView(tester, const Size(800, 360));
    addTearDown(BackgroundLoading.resetForTest);
    await tester.pumpWidget(
      _scaled(
        2.5,
        const BackgroundLoadingOverlay(
          child: Scaffold(body: Text('corpo')),
        ),
      ),
    );
    final task = BackgroundLoading.begin(
      'Importando arquivos para a nota...',
      total: 600,
      showImmediately: true,
    );
    task.update(current: 123);
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pump();
    expect(tester.takeException(), isNull);
    final label = find.textContaining('Importando arquivos');
    expect(label, findsOneWidget);
    final rect = tester.getRect(label);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(360));
    task.end();
    await tester.pump();
  });
}
