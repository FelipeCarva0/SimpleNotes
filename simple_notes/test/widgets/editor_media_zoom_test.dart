import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/editor_media_zoom.dart';

void main() {
  Widget app(
    TransformationController controller, {
    VoidCallback? onTap,
    VoidCallback? onTwoFingerStart,
    bool panWithOneFingerWhenZoomed = false,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: EditorMediaZoom(
          controller: controller,
          onTap: onTap,
          onTwoFingerStart: onTwoFingerStart,
          panWithOneFingerWhenZoomed: panWithOneFingerWhenZoomed,
          child: Container(
            key: const Key('midia'),
            color: Colors.black,
          ),
        ),
      ),
    );
  }

  testWidgets('mídia fica com a borda mínima em volta', (tester) async {
    final controller = TransformationController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(app(controller));

    final area = tester.getRect(find.byType(EditorMediaZoom));
    final media = tester.getRect(find.byKey(const Key('midia')));
    expect(media.left - area.left, editorMediaMargin);
    expect(media.top - area.top, editorMediaMargin);
    expect(area.right - media.right, editorMediaMargin);
    expect(area.bottom - media.bottom, editorMediaMargin);
    expect(controller.value.getMaxScaleOnAxis(), editorMediaMinScale);
  });

  testWidgets('pinça amplia até o teto e avisa o segundo dedo',
      (tester) async {
    final controller = TransformationController();
    addTearDown(controller.dispose);
    var twoFingerStarts = 0;
    await tester.pumpWidget(
      app(controller, onTwoFingerStart: () => twoFingerStarts++),
    );

    final first = await tester.startGesture(const Offset(350, 300));
    final second = await tester.startGesture(const Offset(450, 300));
    await second.moveTo(const Offset(750, 300));
    await tester.pump();
    expect(twoFingerStarts, 1);
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(1.5));

    // Pinça bem além do teto: para em editorMediaMaxScale.
    await first.moveTo(const Offset(50, 300));
    await tester.pump();
    expect(controller.value.getMaxScaleOnAxis(), editorMediaMaxScale);

    await first.up();
    await second.up();
    await tester.pump();
  });

  testWidgets('toque curto chama onTap; arrastar ampliado navega sem toque',
      (tester) async {
    final controller = TransformationController();
    addTearDown(controller.dispose);
    var taps = 0;
    await tester.pumpWidget(
      app(
        controller,
        onTap: () => taps++,
        panWithOneFingerWhenZoomed: true,
      ),
    );

    await tester.tap(find.byType(EditorMediaZoom));
    await tester.pump();
    expect(taps, 1);

    // Amplia com pinça e solta.
    final first = await tester.startGesture(const Offset(350, 300));
    final second = await tester.startGesture(const Offset(450, 300));
    await second.moveTo(const Offset(650, 300));
    await tester.pump();
    await first.up();
    await second.up();
    await tester.pump();
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(1.5));

    // Arrastar um dedo ampliado move a mídia e não vira toque.
    final before = controller.value.storage[12];
    final drag = await tester.startGesture(const Offset(400, 300));
    await drag.moveTo(const Offset(300, 300));
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(controller.value.storage[12], lessThan(before));
    expect(taps, 1);
  });
}
