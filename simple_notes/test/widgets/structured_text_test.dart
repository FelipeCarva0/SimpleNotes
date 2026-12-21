import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/structured_text.dart';

void main() {
  group('checklist', () {
    test('replaceChecklist não duplica itens fora do primeiro bloco', () {
      const text = '- [ ] a\n\ntexto no meio\n- [x] b';
      final updated = replaceChecklist(text, [('a', true), ('b', false)]);
      expect(updated, '- [x] a\n- [ ] b\n\ntexto no meio');
      expect(checklistItems(updated), [('a', true), ('b', false)]);
    });

    test('replaceChecklist em texto sem checklist devolve só a lista', () {
      expect(replaceChecklist('', [('x', false)]), '- [ ] x');
    });
  });

  group('tabela', () {
    test('célula com | e quebra de linha sobrevive ao ida-e-volta', () {
      final rows = [
        ['Nome', 'Obs'],
        ['a|b', 'linha1\nlinha2'],
      ];
      final markdown = tableToMarkdown(rows);
      expect(tableRows(markdown), rows);
      expect(isTableText(markdown), isTrue);
    });

    test('replaceTable preserva o texto ao redor', () {
      const text = 'antes\n| A |\n| --- |\n| 1 |\ndepois';
      final updated = replaceTable(text, [
        ['B'],
        ['2'],
      ]);
      expect(updated, 'antes\n| B |\n| --- |\n| 2 |\ndepois');
    });
  });

  testWidgets('editor abre tabela com linha irregular sem quebrar', (
    tester,
  ) async {
    const text = '| A | B | C |\n| --- | --- | --- |\n| só uma |';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StructuredTextView(
            text: text,
            style: const TextStyle(),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    // Sem botões abaixo da tabela: tocar nela abre a tela única.
    await tester.tap(find.text('só uma'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Desfazer/refazer presentes na barra da tela de tabela.
    expect(find.byIcon(Icons.undo), findsOneWidget);
    expect(find.byIcon(Icons.redo), findsOneWidget);
    // Salvar visível também no modo Visualizar.
    await tester.tap(find.text('Visualizar'));
    await tester.pumpAndSettle();
    expect(find.text('Salvar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('selecionar última linha e remover não quebra a barra', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StructuredTextView(
            text: '| A |\n| --- |\n| 1 |',
            style: const TextStyle(),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('1'));
    await tester.pumpAndSettle();
    // Seleciona a linha 2 (a última) pelo número à esquerda.
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();
    expect(find.text('Excluir linha'), findsOneWidget);
    // Remove a última linha pelo botão geral: a seleção não pode
    // ficar apontando pra fora da grade.
    await tester.tap(find.byIcon(Icons.remove).first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Excluir linha'), findsNothing);
  });

  testWidgets('tocar no item abre a lista e item novo recebe o foco', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StructuredTextView(
            text: '- [ ] leite',
            style: const TextStyle(),
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('leite'));
    await tester.pumpAndSettle();
    expect(find.text('Lista de tarefas'), findsOneWidget);
    await tester.tap(find.text('Adicionar item'));
    await tester.pumpAndSettle();
    final fields = tester.widgetList<TextField>(find.byType(TextField));
    expect(fields.last.focusNode?.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('marcar item da checklist reescreve o texto', (tester) async {
    String? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StructuredTextView(
            text: '- [ ] leite\n- [x] pão',
            style: const TextStyle(),
            onChanged: (value) => changed = value,
          ),
        ),
      ),
    );
    await tester.tap(find.byType(Checkbox).first);
    expect(changed, '- [x] leite\n- [x] pão');
  });
}
