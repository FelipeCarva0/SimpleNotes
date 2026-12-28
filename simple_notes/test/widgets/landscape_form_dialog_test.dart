import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/create_document_dialog.dart';
import 'package:simple_notes/widgets/landscape_form_dialog.dart';
import 'package:simple_notes/widgets/text_input_dialog.dart';

void main() {
  testWidgets('diálogos recortam o conteúdo rolado no balão', (tester) async {
    // Campo rolado até a borda de baixo vazava para fora do
    // diálogo (foto do "New mark" com o campo Repeat escapando).
    await tester.pumpWidget(
      const MaterialApp(
        home: LandscapeFormDialog(
          title: Text('Nova marcação'),
          icon: Icons.event_note_outlined,
          content: Text('campo'),
          actions: [],
        ),
      ),
    );
    final form = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(form.clipBehavior, Clip.antiAlias);
    // Pontas quadradas em cima, arredondado embaixo.
    expect(
      (form.shape! as RoundedRectangleBorder).borderRadius,
      const BorderRadius.vertical(bottom: Radius.circular(24)),
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: StandardDialog(
          title: Text('Confirmar'),
          icon: Icons.help_outline,
          content: Text('campo'),
        ),
      ),
    );
    final standard = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(standard.clipBehavior, Clip.antiAlias);
    expect(
      (standard.shape! as RoundedRectangleBorder).borderRadius,
      const BorderRadius.vertical(bottom: Radius.circular(24)),
    );
  });

  testWidgets('cabeçalho fica estático ao rolar o formulário', (tester) async {
    tester.view.physicalSize = const Size(400, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LandscapeFormDialog(
            title: const Text('Nova marcação'),
            icon: Icons.event_note_outlined,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < 20; i++)
                  TextField(decoration: InputDecoration(labelText: 'Campo $i')),
              ],
            ),
            actions: [
              TextButton(onPressed: () {}, child: const Text('Cancelar')),
              FilledButton(onPressed: () {}, child: const Text('Salvar')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final headerTop = tester.getTopLeft(find.text('Nova marcação')).dy;
    // Rola o conteúdo até o fim: título, Cancelar e Salvar
    // continuam no mesmo lugar, visíveis.
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -800));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(find.text('Nova marcação')).dy, headerTop);
    expect(find.text('Cancelar'), findsOneWidget);
    expect(find.text('Salvar'), findsOneWidget);
    expect(tester.getRect(find.text('Salvar')).bottom, lessThan(640));
  });

  testWidgets('horizontal com teclado: campo visível e sem estouro',
      (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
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

    // Teclado aberto ocupando a metade de baixo.
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Renomear nota'), findsOneWidget);
    expect(find.text('Salvar'), findsOneWidget);
    final field = tester.getRect(find.byType(TextField));
    expect(field.bottom, lessThanOrEqualTo(160));
  });

  testWidgets('criar documento horizontal: nome e extensão lado a lado',
      (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showCreateDocumentDialog(context),
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('abrir'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('Criar documento'), findsOneWidget);
    expect(find.text('Criar e anexar'), findsOneWidget);
    final name = tester.getRect(find.byKey(const ValueKey('document-name')));
    final extension =
        tester.getRect(find.byKey(const ValueKey('document-extension')));
    // Lado a lado: mesma faixa vertical, extensão à direita do nome.
    expect(extension.left, greaterThan(name.right));
    expect(extension.top, name.top);
    expect(name.top, lessThan(160));
  });

  testWidgets('vertical: pop-up aparece com o cabeçalho padrão',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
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

    expect(tester.takeException(), isNull);
    expect(find.text('Renomear nota'), findsOneWidget);
    expect(find.text('Cancelar'), findsOneWidget);
    expect(find.text('Salvar'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('diálogo padrão: cabeçalho com ícone e botões embaixo',
      (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog<bool>(
                context: context,
                builder: (context) => StandardDialog(
                  icon: Icons.delete_outline,
                  title: const Text('Excluir nota?'),
                  content: const Text('Isso apaga tudo.'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Cancelar'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Excluir'),
                    ),
                  ],
                ),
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

    expect(tester.takeException(), isNull);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    // Botões embaixo do conteúdo, na ordem de sempre, sem tela cheia.
    final content = tester.getRect(find.text('Isso apaga tudo.'));
    final cancel = tester.getRect(find.text('Cancelar'));
    final delete = tester.getRect(find.text('Excluir'));
    expect(cancel.top, greaterThan(content.bottom));
    expect(delete.left, greaterThan(cancel.right));
    expect(delete.bottom, lessThan(360));
  });
}
