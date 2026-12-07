import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/biometric_setup_dialog.dart';

void main() {
  testWidgets('shows password errors and confirms successful setup', (
    tester,
  ) async {
    late Future<bool?> result;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                result = showBiometricSetupDialog(
                  context,
                  conversationTitle: 'Pessoal',
                  onSetup: (password) async =>
                      password == 'correta' ? null : 'Senha incorreta.',
                );
              },
              child: const Text('Abrir configuração'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Abrir configuração'));
    await tester.pumpAndSettle();
    expect(find.text('Configurar biometria'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'errada');
    await tester.tap(find.text('Ativar biometria'));
    await tester.pumpAndSettle();
    expect(find.text('Senha incorreta.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'correta');
    await tester.tap(find.text('Ativar biometria'));
    await tester.pumpAndSettle();
    expect(find.text('Biometria configurada'), findsOneWidget);
    expect(find.text('Concluir'), findsOneWidget);

    await tester.tap(find.text('Concluir'));
    await tester.pumpAndSettle();
    expect(await result, isTrue);
  });
}
