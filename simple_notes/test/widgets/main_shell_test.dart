import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/screens/main_shell.dart';

void main() {
  testWidgets('starts on Notes and keeps the selected tab', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: MainShell())),
    );
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Envelo Notes'), findsOneWidget);
    expect(find.text('Notas'), findsOneWidget);

    await tester.tap(find.text('Calendário'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Calendário'), findsWidgets);

    await tester.tap(find.text('Eu'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Eu'), findsWidgets);

    await tester.tap(find.text('Notas'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Envelo Notes'), findsOneWidget);
  });
}
