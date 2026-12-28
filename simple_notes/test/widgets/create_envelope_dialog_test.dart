import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/create_envelope_dialog.dart';

void main() {
  testWidgets('nome vazio mostra aviso no campo e não fecha o diálogo',
      (tester) async {
    String? result;
    var completed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showCreateEnvelopeDialog(context);
                completed = true;
              },
              child: const Text('abrir'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.text('Novo envelope'), findsOneWidget);

    // Criar com nome vazio (ou só espaços): aviso interno no campo,
    // diálogo continua aberto.
    await tester.tap(find.text('Criar'));
    await tester.pumpAndSettle();
    expect(find.text('Informe um nome.'), findsOneWidget);
    expect(find.text('Novo envelope'), findsOneWidget);
    expect(completed, isFalse);

    await tester.enterText(find.byType(TextField), '   ');
    await tester.tap(find.text('Criar'));
    await tester.pumpAndSettle();
    expect(find.text('Informe um nome.'), findsOneWidget);
    expect(completed, isFalse);

    // Digitar limpa o aviso; criar devolve o nome sem espaços.
    await tester.enterText(find.byType(TextField), '  Documentos  ');
    await tester.pump();
    expect(find.text('Informe um nome.'), findsNothing);
    await tester.tap(find.text('Criar'));
    await tester.pumpAndSettle();
    expect(completed, isTrue);
    expect(result, 'Documentos');
  });
}
