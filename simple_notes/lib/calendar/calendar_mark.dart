import 'dart:convert';
import '../utils/format.dart';
import '../l10n/translations.dart';

enum RecurrenceType { none, daily, weekly, monthly, yearly }

enum OccurrenceChangeScope { thisOccurrence, thisAndFuture, all }

class CalendarMark {
  final String id;
  final String? title;
  final String? description;
  final DateTime date;
  final int? timeMinutes;
  final String? conversationId;
  final String? messageId;
  final RecurrenceType recurrenceType;
  final int recurrenceInterval;
  final int recurrenceDays;
  final DateTime? recurrenceUntil;
  final int? recurrenceCount;
  final List<DateTime> exceptions;
  final DateTime createdAt;

  const CalendarMark({
    required this.id,
    required this.title,
    required this.description,
    required this.date,
    required this.timeMinutes,
    required this.conversationId,
    required this.messageId,
    required this.recurrenceType,
    required this.recurrenceInterval,
    required this.recurrenceDays,
    required this.recurrenceUntil,
    required this.recurrenceCount,
    required this.exceptions,
    required this.createdAt,
  });

  bool get isRecurring => recurrenceType != RecurrenceType.none;

  static DateTime dateOnly(DateTime date) =>
      DateTime(date.year, date.month, date.day);

  static List<DateTime> decodeExceptions(String encoded) {
    final decoded = jsonDecode(encoded);
    if (decoded is! List) {
      throw FormatException(tr('Exceções de recorrência inválidas.'));
    }
    return decoded
        .map((value) => dateOnly(DateTime.parse(value as String)))
        .toSet()
        .toList()
      ..sort();
  }

  String encodeExceptions() => encodeExceptionDates(exceptions);

  /// Único encode das exceções (ordenado e sem duplicados): o
  /// repositório tinha cópias inline divergentes.
  static String encodeExceptionDates(Iterable<DateTime> dates) => jsonEncode(
    dates.map((date) => dateOnly(date).toIso8601String()).toSet().toList()
      ..sort(),
  );
}

class CalendarMarkDraft {
  final String? title;
  final String? description;
  final DateTime date;
  final int? timeMinutes;
  final String? conversationId;
  final String? messageId;
  final RecurrenceType recurrenceType;
  final int recurrenceInterval;
  final int recurrenceDays;
  final DateTime? recurrenceUntil;
  final int? recurrenceCount;
  final List<DateTime> exceptions;

  const CalendarMarkDraft({
    this.title,
    this.description,
    required this.date,
    this.timeMinutes,
    this.conversationId,
    this.messageId,
    this.recurrenceType = RecurrenceType.none,
    this.recurrenceInterval = 1,
    this.recurrenceDays = 0,
    this.recurrenceUntil,
    this.recurrenceCount,
    this.exceptions = const [],
  });
}

class MarkReminder {
  final String id;
  final String markId;
  final int offsetMinutes;

  const MarkReminder({
    required this.id,
    required this.markId,
    required this.offsetMinutes,
  });
}

class CalendarMarkOccurrence {
  final CalendarMark mark;
  final DateTime date;

  const CalendarMarkOccurrence({required this.mark, required this.date});

  String get key => '${mark.id}:${isoDateOnly(date)}';
}
