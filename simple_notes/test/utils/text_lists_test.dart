import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/utils/text_lists.dart';

void main() {
  TextEditingValue value(String text, {int? start, int? end}) {
    return TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: start ?? text.length,
        extentOffset: end ?? start ?? text.length,
      ),
    );
  }

  test('apply and remove prefixes', () {
    final selected = value('um\ndois', start: 0, end: 7);
    final applied = TextLists.applyPrefix(selected, '-');
    expect(applied.text, '- um\n- dois');

    final removed = TextLists.removePrefix(
      TextEditingValue(
        text: applied.text,
        selection: TextSelection(
          baseOffset: 0,
          extentOffset: applied.text.length,
        ),
      ),
    );
    expect(removed.text, 'um\ndois');
  });

  test('renumbers a numbered list', () {
    final source = value('7. um\n4. dois\n9. três', start: 0, end: 25);
    final result = TextLists.renumber(source);
    expect(result.text, '1. um\n2. dois\n3. três');
  });

  test('continues numbered and bullet lists', () {
    final oldNumber = value('1. um');
    final newNumber = value('1. um\n');
    final continued = TextLists.continueOnEnter(oldNumber, newNumber);
    expect(continued?.text, '1. um\n2. ');

    final oldBullet = value('• item');
    final newBullet = value('• item\n');
    final continuedBullet = TextLists.continueOnEnter(oldBullet, newBullet);
    expect(continuedBullet?.text, '• item\n• ');
  });

  test('empty list item ends the list', () {
    final oldNumber = value('1. item\n2. ');
    final newNumber = value('1. item\n2. \n');
    final endedNumber = TextLists.continueOnEnter(oldNumber, newNumber);
    expect(endedNumber?.text, '1. item\n');

    final oldBullet = value('• item\n• ');
    final newBullet = value('• item\n• \n');
    final endedBullet = TextLists.continueOnEnter(oldBullet, newBullet);
    expect(endedBullet?.text, '• item\n');
  });
}
