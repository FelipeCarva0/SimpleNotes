import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/search/message_filter.dart';
import 'package:simple_notes/widgets/search_options_sheet.dart';

void main() {
  testWidgets('offers advanced search instead of a separate date-range mode', (
    tester,
  ) async {
    late Future<SearchRequest?> request;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => request = showSearchOptionsSheet(context),
              child: const Text('Abrir pesquisa'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir pesquisa'));
    await tester.pumpAndSettle();

    expect(find.text('Faixa de datas'), findsNothing);
    await tester.tap(find.text('Pesquisa avançada'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'relatório');
    await tester.tap(find.text('Buscar'));
    await tester.pumpAndSettle();

    final result = await request;
    expect(result?.mode, SearchMode.resultsList);
    expect(result?.query, 'relatório');
  });

  testWidgets('keeps date fields inside the advanced filter sheet', (
    tester,
  ) async {
    late Future<MessageFilter?> result;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                result = showSearchFilterSheet(
                  context,
                  filter: MessageFilter.empty,
                  availableTags: const [],
                );
              },
              child: const Text('Abrir filtros'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir filtros'));
    await tester.pumpAndSettle();

    expect(find.text('Data inicial'), findsOneWidget);
    expect(find.text('Data final'), findsOneWidget);
    expect(find.text('Tipo'), findsOneWidget);
    expect(find.text('Tag'), findsOneWidget);

    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });
}
