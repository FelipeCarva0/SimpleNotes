import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/create_document_dialog.dart';

void main() {
  testWidgets('returns a text document name, extension, and initial content', (
    tester,
  ) async {
    late Future<CreateDocumentRequest?> result;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => result = showCreateDocumentDialog(context),
              child: const Text('Criar'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Criar'));
    await tester.pumpAndSettle();
    // Extensão nasce vazia, sem padrão imposto.
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('document-extension')))
          .controller
          ?.text,
      isEmpty,
    );
    await tester.enterText(
      find.byKey(const ValueKey('document-name')),
      'notas da reunião',
    );
    await tester.enterText(
      find.byKey(const ValueKey('document-extension')),
      'md',
    );
    await tester.enterText(
      find.byKey(const ValueKey('document-content')),
      '# Reunião\nPontos importantes',
    );
    await tester.tap(find.text('Criar e anexar'));
    await tester.pumpAndSettle();

    final request = await result;
    expect(request?.filename, 'notas da reunião.md');
    expect(request?.content, '# Reunião\nPontos importantes');
  });

  testWidgets('rejects path separators in the document name', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showCreateDocumentDialog(context),
              child: const Text('Criar'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Criar'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('document-name')),
      '..\\fora',
    );
    await tester.tap(find.text('Criar e anexar'));
    await tester.pumpAndSettle();

    expect(find.text('Informe um nome de arquivo válido.'), findsOneWidget);
    expect(find.text('Criar documento'), findsOneWidget);
  });
}
