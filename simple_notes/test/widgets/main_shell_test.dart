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

  testWidgets('horizontal com teclado: trilho achata sem estourar',
      (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: MainShell())),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(NavigationRail), findsOneWidget);
    // Altura visível de ~187, como no log do aparelho.
    tester.view.viewInsets = const FakeViewPadding(bottom: 173);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
