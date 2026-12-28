import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/widgets/message_bubble.dart';

void main() {
  testWidgets('shows a pin only when the message has a calendar mark', (
    tester,
  ) async {
    final message = Message(
      id: 'message-id',
      conversationId: 'conversation-id',
      position: 0,
      tipo: MessageType.texto,
      conteudoTexto: 'Anotação marcada',
      data: DateTime(2026),
    );

    Future<void> pumpBubble({required bool marked}) => tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: MessageBubble(
              message: message,
              calendarMarked: marked,
            ),
          ),
        ),
      ),
    );

    await pumpBubble(marked: true);
    expect(find.byIcon(Icons.push_pin_outlined), findsOneWidget);
    expect(find.bySemanticsLabel('Marcada no calendário'), findsOneWidget);
    final pinTopLeft = tester.getTopLeft(find.byIcon(Icons.push_pin_outlined));
    final bubbleTopLeft = tester.getTopLeft(find.text('Anotação marcada'));
    expect(pinTopLeft.dx, lessThan(bubbleTopLeft.dx));
    expect(pinTopLeft.dy, lessThan(bubbleTopLeft.dy));

    final markedTextTopLeft = tester.getTopLeft(
      find.text('Anotação marcada'),
    );

    await pumpBubble(marked: false);
    expect(find.byIcon(Icons.push_pin_outlined), findsNothing);
    // Sem calha reservada: o pin é sobreposto e o conteúdo fica
    // exatamente onde ficaria sem marcação.
    expect(
      tester.getTopLeft(find.text('Anotação marcada')),
      markedTextTopLeft,
    );
  });
}
