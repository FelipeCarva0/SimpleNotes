import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/attachment_picker_sheet.dart';

void main() {
  testWidgets('offers document creation from the attachment picker', (
    tester,
  ) async {
    late Future<AttachmentAction?> result;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => result = showAttachmentPickerSheet(context),
              child: const Text('Anexos'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Anexos'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Criar documento'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Criar documento'));
    await tester.pumpAndSettle();

    expect(await result, AttachmentAction.createDocument);
  });
}
