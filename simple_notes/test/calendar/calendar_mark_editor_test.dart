import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/screens/calendar_mark_editor.dart';

void main() {
  testWidgets('recurrence fields remain scrollable with keyboard open', (
    tester,
  ) async {
    tester.view.viewInsets = FakeViewPadding(
      top: 0,
      right: 0,
      bottom: 300,
      left: 0,
    );
    addTearDown(tester.view.resetViewInsets);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showCalendarMarkEditor(
                  context,
                  initialDate: DateTime(2026, 12, 9),
                ),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Repetir'));
    await tester.pump();

    expect(find.text('Repetir'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('horizontal com teclado: formulário em duas colunas visível', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => showCalendarMarkEditor(
                  context,
                  initialDate: DateTime(2026, 12, 9),
                ),
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // Campo em edição inteiro acima do teclado (360 - 180 = 180).
    final titleField = find.widgetWithText(TextField, 'Título');
    expect(titleField, findsOneWidget);
    expect(tester.getRect(titleField).bottom, lessThanOrEqualTo(180));
    // Repetição na coluna direita, salvar visível no topo.
    expect(
      tester.getCenter(find.text('Repetir')).dx,
      greaterThan(tester.getCenter(titleField).dx),
    );
    expect(find.text('Salvar'), findsOneWidget);
  });
}
