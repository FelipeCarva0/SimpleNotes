import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/theme/app_theme.dart';
import 'package:simple_notes/widgets/app_state_view.dart';

void main() {
  testWidgets('keeps state content usable on a narrow, scaled screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var actionPressed = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: AppStateView(
            icon: Icons.forum_outlined,
            title: 'Ainda não há conversas',
            message: 'Crie uma conversa para começar.',
            action: FilledButton(
              onPressed: () => actionPressed = true,
              child: const Text('Criar conversa'),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Ainda não há conversas'), findsOneWidget);
    expect(find.text('Crie uma conversa para começar.'), findsOneWidget);
    expect(find.text('Criar conversa'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('Criar conversa'));
    await tester.tap(find.text('Criar conversa'));
    expect(actionPressed, isTrue);
  });
}
