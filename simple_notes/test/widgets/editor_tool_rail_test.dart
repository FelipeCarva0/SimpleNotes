import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/editor_tool_rail.dart';

void main() {
  testWidgets(
    'trilho mantém a largura cheia com inset lateral do sistema',
    (tester) async {
      // Horizontal no aparelho: botões de navegação do Android na
      // borda direita. A área segura da raiz (app.dart) reserva o
      // inset fora do trilho; dentro dele, o SafeArea lateral
      // consumia o inset dos 76 fixos e espremia os ícones.
      tester.view.physicalSize = const Size(1600, 720);
      tester.view.devicePixelRatio = 2;
      tester.view.padding = const FakeViewPadding(right: 96);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => SafeArea(
            top: false,
            bottom: false,
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            body: Row(
              children: [
                const Expanded(child: SizedBox.shrink()),
                EditorToolRail(
                  children: [
                    EditorRailButton(
                      icon: const Icon(Icons.brush_outlined),
                      label: 'Desenhar',
                      selected: true,
                      onPressed: () {},
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );

      // 800 de largura lógica - 48 de inset = 752 úteis; o trilho
      // ocupa os 76 inteiros encostado na borda da área segura.
      final rail = tester.getRect(find.byType(EditorToolRail));
      expect(rail.width, 76);
      expect(rail.right, 752);
      expect(find.text('Desenhar'), findsOneWidget);
    },
  );
}
