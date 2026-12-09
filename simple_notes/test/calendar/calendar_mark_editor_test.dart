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
}
