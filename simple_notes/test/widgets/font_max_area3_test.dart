import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_notes/calendar/timetable.dart';
import 'package:simple_notes/screens/timetable_view.dart';
import 'package:simple_notes/widgets/editor_tool_rail.dart';
import 'package:simple_notes/widgets/file_viewers.dart';

// Fonte máxima (área 3): calendário/quadro, editores e
// visualizadores. O app vai a 1,5; os testes miram 2,5 para
// margem. Nada pode estourar (overflow) nem cortar o rótulo.
Widget _scaled(double scale, Widget child) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: Scaffold(body: child),
  ),
);

void main() {
  group('trilho e faixa dos editores', () {
    for (final scale in [1.0, 1.5, 2.5]) {
      testWidgets('sem overflow em fonte $scale', (tester) async {
        tester.view.physicalSize = const Size(1600, 720);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _scaled(
            scale,
            Row(
              children: [
                const Expanded(child: SizedBox.shrink()),
                EditorRailSidePanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Espessura'),
                      Slider(value: 0.5, onChanged: (_) {}),
                      const Text('Ao salvar, a imagem é gravada em PNG.'),
                    ],
                  ),
                ),
                EditorToolRail(
                  footer: EditorRailButton(
                    icon: const Icon(Icons.palette_outlined),
                    label: 'Cor',
                    onPressed: () {},
                  ),
                  children: [
                    EditorRailButton(
                      icon: const Icon(Icons.draw_outlined),
                      label: 'Desenhar',
                      selected: true,
                      onPressed: () {},
                    ),
                    EditorRailButton(
                      icon: const Icon(Icons.delete_outline),
                      label: 'Borracha\nSó a parte',
                      onPressed: () {},
                    ),
                    EditorRailButton(
                      icon: const Icon(Icons.touch_app),
                      label: 'Selecionar',
                      onPressed: () {},
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Desenhar'), findsOneWidget);
        // Fonte normal mantém o padrão: trilho 76, faixa 184.
        if (scale == 1.0) {
          expect(tester.getRect(find.byType(EditorToolRail)).width, 76);
          expect(
            tester.getRect(find.byType(EditorRailSidePanel)).width,
            184,
          );
        }
        // Fonte grande alarga os dois (teto 1,8x / 1,3x).
        if (scale == 2.5) {
          expect(
            tester.getRect(find.byType(EditorToolRail)).width,
            closeTo(76 * 1.8, 0.1),
          );
          expect(
            tester.getRect(find.byType(EditorRailSidePanel)).width,
            closeTo(184 * 1.3, 0.1),
          );
        }
      });
    }
  });

  group('métricas da tabela CSV/XLSX', () {
    test('altura da linha e coluna de números acompanham a fonte', () {
      expect(tableRowHeight(1), 36);
      expect(tableRowHeight(1.5), 54);
      expect(tableRowHeight(2.5), 90);
      expect(tableNumberColWidth(1), 48);
      expect(tableNumberColWidth(2.5), 120);
    });

    test('larguras das colunas acompanham a fonte', () {
      final rows = [
        ['nome', 'cidade'],
        ['Ana', 'Casa Branca'],
      ];
      final normal = tableColumnWidths(rows, header: true, colCount: 2);
      final grande = tableColumnWidths(
        rows,
        header: true,
        colCount: 2,
        fontScale: 2.5,
      );
      expect(grande[0], greaterThan(normal[0]));
      expect(grande[1], greaterThan(normal[1]));
      expect(
        tableColumnOffset(grande, 1, fontScale: 2.5),
        120 + grande[0],
      );
    });
  });

  group('quadro de horários', () {
    for (final scale in [1.5, 2.5]) {
      testWidgets('sem overflow em fonte $scale (retrato estreito)', (
        tester,
      ) async {
        SharedPreferences.setMockInitialValues({
          TimetableStore.itemsKey:
              '[{"id":"1","title":"Aula de arquitetura de computadores",'
              '"details":"Sala 204","weekday":1,"startMinutes":480,'
              '"endMinutes":600,"colorIndex":0}]',
        });
        tester.view.physicalSize = const Size(720, 1280);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          _scaled(
            scale,
            TimetableView(
              marks: const [],
              onMarkTap: (_) {},
              onMarkAssignTime: (_, _) async => true,
              initialWeekStart: DateTime(2026, 12, 28),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Sem horário'), findsOneWidget);
      });
    }
  });
}
