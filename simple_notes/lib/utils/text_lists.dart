import 'package:flutter/services.dart';

class TextLists {
  static TextEditingValue applyPrefix(TextEditingValue value, String prefix) {
    final selected = _selectedRange(value);
    final lines = selected.text.split('\n');
    final numbered = prefix == '1.';
    final converted = <String>[];

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final clean = removePrefixFromLine(line);
      converted.add(numbered ? '${i + 1}. $clean' : '$prefix $clean');
    }

    final replacement = converted.join('\n');
    return value.replaced(selected.range, replacement);
  }

  static TextEditingValue removePrefix(TextEditingValue value) {
    final selected = _selectedRange(value);
    final replacement = selected.text
        .split('\n')
        .map(removePrefixFromLine)
        .join('\n');
    return value.replaced(selected.range, replacement);
  }

  static String removePrefixFromLine(String line) {
    final match = RegExp(r'^(?:-\s+|•\s+|\d+\.\s+)').firstMatch(line);
    return match == null ? line : line.substring(match.end);
  }

  static TextEditingValue renumber(TextEditingValue value) {
    final selected = _selectedRange(value);
    final replacement = selected.text
        .split('\n')
        .asMap()
        .entries
        .map((entry) {
          final clean = removePrefixFromLine(entry.value);
          return '${entry.key + 1}. $clean';
        })
        .join('\n');
    return value.replaced(selected.range, replacement);
  }

  static TextEditingValue? continueOnEnter(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.length <= oldValue.text.length) return null;
    final caret = newValue.selection.baseOffset;
    if (caret < 1 || newValue.text[caret - 1] != '\n') return null;
    final lineStart = newValue.text.lastIndexOf('\n', caret - 2) + 1;
    final previous = newValue.text.substring(lineStart, caret - 1);
    final match = RegExp(r'^(\d+)\.\s(?:.*)$').firstMatch(previous);
    if (match != null) {
      if (RegExp(r'^\d+\.\s*$').hasMatch(previous)) {
        final start = lineStart;
        final end = caret;
        final text = newValue.text.replaceRange(start, end, '');
        final offset = start;
        return TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: offset),
        );
      }
      final next = int.parse(match.group(1)!) + 1;
      final prefix = '$next. ';
      final text = newValue.text.replaceRange(caret, caret, prefix);
      return TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: caret + prefix.length),
      );
    }

    final bullet = RegExp(r'^([•-])\s(?:.*)$').firstMatch(previous);
    if (bullet != null) {
      if (previous.trim() == bullet.group(1)) {
        final text = newValue.text.replaceRange(lineStart, caret, '');
        return TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: lineStart),
        );
      }
      final prefix = '${bullet.group(1)} ';
      final text = newValue.text.replaceRange(caret, caret, prefix);
      return TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: caret + prefix.length),
      );
    }
    return null;
  }

  static ({TextSelection range, String text}) _selectedRange(
    TextEditingValue value,
  ) {
    var start = value.selection.isValid
        ? value.selection.start.clamp(0, value.text.length).toInt()
        : value.text.length;
    var end = value.selection.isValid
        ? value.selection.end.clamp(0, value.text.length).toInt()
        : value.text.length;
    if (start > end) {
      final tmp = start;
      start = end;
      end = tmp;
    }
    if (start == end) {
      final lineStart = start <= 0
          ? 0
          : value.text.lastIndexOf('\n', start - 1) + 1;
      var lineEnd = value.text.indexOf('\n', start);
      if (lineEnd == -1) lineEnd = value.text.length;
      return (
        range: TextSelection(baseOffset: lineStart, extentOffset: lineEnd),
        text: value.text.substring(lineStart, lineEnd),
      );
    }
    final lineStart = start <= 0
        ? 0
        : value.text.lastIndexOf('\n', start - 1) + 1;
    var lineEnd = value.text.indexOf('\n', end);
    if (lineEnd == -1) lineEnd = value.text.length;
    return (
      range: TextSelection(baseOffset: lineStart, extentOffset: lineEnd),
      text: value.text.substring(lineStart, lineEnd),
    );
  }
}

class ListContinuationFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return TextLists.continueOnEnter(oldValue, newValue) ?? newValue;
  }
}
