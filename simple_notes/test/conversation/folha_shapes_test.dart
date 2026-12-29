import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/folha/folha_document.dart';

void main() {
  test('formas geométricas sobrevivem ao manifesto', () {
    final doc = FolhaDocument(
      shapes: [
        FolhaShape(
          kind: FolhaShapeKind.triangle,
          position: const ui.Offset(10, 20),
          width: 240,
          height: 240,
          strokeColor: 0xFFD32F2F,
          strokeWidth: 6,
          fillColor: 0xFFF9A825,
        ),
        FolhaShape(
          kind: FolhaShapeKind.line,
          position: const ui.Offset(0, 300),
          width: 320,
          height: 40,
          rotation: 0.5,
        ),
      ],
    );
    final decoded = FolhaDocument.fromManifestString(doc.toManifestString());
    expect(decoded.shapes, hasLength(2));
    expect(decoded.shapes.first.kind, FolhaShapeKind.triangle);
    expect(decoded.shapes.first.fillColor, 0xFFF9A825);
    expect(decoded.shapes.first.strokeWidth, 6);
    expect(decoded.shapes.last.kind, FolhaShapeKind.line);
    expect(decoded.shapes.last.fillColor, isNull);
    expect(decoded.shapes.last.rotation, 0.5);
    expect(decoded.isEmpty, isFalse);
    expect(
      decoded.orderedElements.map((e) => e.id).toList(),
      doc.orderedElements.map((e) => e.id).toList(),
    );
  });

  test('risco de borracha em curva sobrevive ao manifesto', () {
    final doc = FolhaDocument(
      strokes: [
        FolhaStroke(
          points: [const ui.Offset(0, 0), const ui.Offset(100, 0)],
          color: 0xFF000000,
          width: 24,
          erasures: [
            FolhaErasePath(
              points: [
                const ui.Offset(10, -5),
                const ui.Offset(50, 5),
                const ui.Offset(90, -5),
              ],
              radius: 2,
            ),
          ],
        ),
      ],
    );
    final decoded = FolhaDocument.fromManifestString(doc.toManifestString());
    expect(decoded.strokes.single.erasures.single.radius, 2);
    expect(decoded.strokes.single.erasures.single.points, hasLength(3));
  });

  test('folha antiga sem formas abre igual', () {
    final decoded = FolhaDocument.fromManifestString(
      '{"version":1,"strokes":[],"texts":[],"images":[]}',
    );
    expect(decoded.shapes, isEmpty);
    expect(decoded.isEmpty, isTrue);
  });
}
