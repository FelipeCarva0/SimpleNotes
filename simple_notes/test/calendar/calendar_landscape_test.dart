import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/calendar/calendar_mark.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/screens/calendar_screen.dart';
import 'package:table_calendar/table_calendar.dart';

void main() {
  testWidgets('horizontal: marcações à esquerda e calendário à direita', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          calendarMarksProvider.overrideWith(
            (ref) => Stream.value(const <CalendarMark>[]),
          ),
        ],
        child: const MaterialApp(
          locale: Locale('pt', 'BR'),
          supportedLocales: [Locale('pt', 'BR')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: CalendarScreen(isTab: true),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(tester.takeException(), isNull);
    final marks = find.text('Nenhuma marcação neste dia');
    final calendar = find.byWidgetPredicate((w) => w is TableCalendar);
    expect(marks, findsOneWidget);
    expect(calendar, findsOneWidget);
    expect(
      tester.getCenter(marks).dx,
      lessThan(tester.getCenter(calendar).dx),
    );
    expect(find.text('Nova marcação'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);

    // Teclado aberto na horizontal: o mês encolhe sem estourar.
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    addTearDown(tester.view.resetViewInsets);
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Altura extrema do log do aparelho (118): painel achata sem
    // estourar.
    tester.view.viewInsets = const FakeViewPadding(bottom: 242);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
