import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/utils/envelope_tree.dart';

void main() {
  group('envelope tree', () {
    const parents = <String, String?>{
      'a': null,
      'b': 'a',
      'c': 'b',
      'item': 'c',
      'other': null,
    };

    test('rejects self and descendant parent', () {
      expect(
        wouldCreateCycle(
          movingEnvelopeId: 'b',
          newParentId: 'b',
          parentById: parents,
        ),
        isTrue,
      );
      expect(
        wouldCreateCycle(
          movingEnvelopeId: 'a',
          newParentId: 'c',
          parentById: parents,
        ),
        isTrue,
      );
    });

    test('allows moving to unrelated container and collects descendants', () {
      expect(
        wouldCreateCycle(
          movingEnvelopeId: 'b',
          newParentId: 'other',
          parentById: parents,
        ),
        isFalse,
      );
      expect(collectEnvelopeSubtree('b', parents), {'b', 'c', 'item'});
    });
  });
}
