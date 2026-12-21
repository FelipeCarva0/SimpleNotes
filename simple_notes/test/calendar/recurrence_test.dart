import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/calendar/calendar_mark.dart';
import 'package:simple_notes/calendar/recurrence.dart';

CalendarMark mark({
  required DateTime date,
  RecurrenceType type = RecurrenceType.none,
  int interval = 1,
  int days = 0,
  DateTime? until,
  int? count,
  List<DateTime> exceptions = const [],
}) => CalendarMark(
  id: 'm1',
  title: null,
  description: null,
  date: date,
  timeMinutes: null,
  conversationId: null,
  messageId: null,
  recurrenceType: type,
  recurrenceInterval: interval,
  recurrenceDays: days,
  recurrenceUntil: until,
  recurrenceCount: count,
  exceptions: exceptions,
  createdAt: date,
);

void main() {
  test('generates daily occurrences at the configured interval', () {
    final occurrences = occurrencesBetween(
      mark(date: DateTime(2026, 12, 1), type: RecurrenceType.daily, interval: 2),
      DateTime(2026, 12, 2),
      DateTime(2026, 12, 7),
    );

    expect(
      occurrences.map((occurrence) => occurrence.date),
      [DateTime(2026, 12, 3), DateTime(2026, 12, 5), DateTime(2026, 12, 7)],
    );
  });

  test('supports weekly weekdays and interval from the starting week', () {
    final occurrences = occurrencesBetween(
      mark(
        date: DateTime(2026, 12, 2),
        type: RecurrenceType.weekly,
        interval: 2,
        days: (1 << 2) | (1 << 4),
      ),
      DateTime(2026, 12, 1),
      DateTime(2026, 12, 20),
    );

    expect(
      occurrences.map((occurrence) => occurrence.date),
      [
        DateTime(2026, 12, 2),
        DateTime(2026, 12, 4),
        DateTime(2026, 12, 16),
        DateTime(2026, 12, 18),
      ],
    );
  });

  test('clamps monthly 31st and leap-day yearly occurrences', () {
    final monthly = occurrencesBetween(
      mark(date: DateTime(2026, 1, 31), type: RecurrenceType.monthly),
      DateTime(2026, 2, 1),
      DateTime(2026, 3, 31),
    );
    final yearly = occurrencesBetween(
      mark(date: DateTime(2024, 2, 29), type: RecurrenceType.yearly),
      DateTime(2025, 1, 1),
      DateTime(2028, 3, 1),
    );

    expect(monthly.map((occurrence) => occurrence.date), [
      DateTime(2026, 2, 28),
      DateTime(2026, 3, 31),
    ]);
    expect(yearly.map((occurrence) => occurrence.date), [
      DateTime(2025, 2, 28),
      DateTime(2026, 2, 28),
      DateTime(2027, 2, 28),
      DateTime(2028, 2, 29),
    ]);
  });

  test('honors occurrence count, end date and exceptions', () {
    final occurrences = occurrencesBetween(
      mark(
        date: DateTime(2026, 12, 1),
        type: RecurrenceType.daily,
        count: 5,
        exceptions: [DateTime(2026, 12, 3)],
      ),
      DateTime(2026, 12, 1),
      DateTime(2026, 12, 10),
    );
    final until = occurrencesBetween(
      mark(
        date: DateTime(2026, 12, 1),
        type: RecurrenceType.daily,
        until: DateTime(2026, 12, 3),
      ),
      DateTime(2026, 12, 1),
      DateTime(2026, 12, 10),
    );

    expect(
      occurrences.map((occurrence) => occurrence.date),
      [DateTime(2026, 12, 1), DateTime(2026, 12, 2), DateTime(2026, 12, 4), DateTime(2026, 12, 5)],
    );
    expect(
      until.map((occurrence) => occurrence.date),
      [DateTime(2026, 12, 1), DateTime(2026, 12, 2), DateTime(2026, 12, 3)],
    );
  });
}
