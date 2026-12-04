import 'calendar_mark.dart';

List<CalendarMarkOccurrence> occurrencesBetween(
  CalendarMark mark,
  DateTime from,
  DateTime to, {
  bool includeExceptions = false,
}
) {
  final first = _utcDate(from);
  final last = _utcDate(to);
  final start = _utcDate(mark.date);
  if (last.isBefore(first) || last.isBefore(start)) return const [];
  if (mark.recurrenceType == RecurrenceType.none) {
    if (start.isBefore(first) || start.isAfter(last)) return const [];
    return [CalendarMarkOccurrence(mark: mark, date: _localDate(start))];
  }
  if (mark.recurrenceInterval < 1) {
    throw ArgumentError.value(mark.recurrenceInterval, 'recurrenceInterval');
  }
  if (mark.recurrenceCount != null && mark.recurrenceCount! < 1) {
    return const [];
  }

  final until = mark.recurrenceUntil == null
      ? last
      : _minDate(last, _utcDate(mark.recurrenceUntil!));
  if (until.isBefore(first) || until.isBefore(start)) return const [];
  final rangeStart = _maxDate(first, start);
  final exceptions = mark.exceptions.map(_utcDate).toSet();
  final dates = switch (mark.recurrenceType) {
    RecurrenceType.none => const <DateTime>[],
    RecurrenceType.daily => _dailyDates(mark, start, rangeStart, until),
    RecurrenceType.weekly => _weeklyDates(mark, start, rangeStart, until),
    RecurrenceType.monthly => _monthlyDates(mark, start, rangeStart, until),
    RecurrenceType.yearly => _yearlyDates(mark, start, rangeStart, until),
  };
  return [
    for (final date in dates)
      if (includeExceptions || !exceptions.contains(date))
        CalendarMarkOccurrence(mark: mark, date: _localDate(date)),
  ];
}

List<DateTime> _dailyDates(
  CalendarMark mark,
  DateTime start,
  DateTime first,
  DateTime last,
) {
  final interval = mark.recurrenceInterval;
  final elapsed = first.difference(start).inDays;
  var occurrenceIndex = (elapsed / interval).ceil();
  var date = start.add(Duration(days: occurrenceIndex * interval));
  final result = <DateTime>[];
  while (!date.isAfter(last) &&
      (mark.recurrenceCount == null ||
          occurrenceIndex < mark.recurrenceCount!)) {
    result.add(date);
    occurrenceIndex++;
    date = start.add(Duration(days: occurrenceIndex * interval));
  }
  return result;
}

List<DateTime> _weeklyDates(
  CalendarMark mark,
  DateTime start,
  DateTime first,
  DateTime last,
) {
  final result = <DateTime>[];
  var date = first;
  while (!date.isAfter(last)) {
    final ordinal = _weeklyOrdinal(mark, start, date);
    if (ordinal != null &&
        (mark.recurrenceCount == null || ordinal <= mark.recurrenceCount!)) {
      result.add(date);
    }
    date = date.add(const Duration(days: 1));
  }
  return result;
}

int? _weeklyOrdinal(CalendarMark mark, DateTime start, DateTime date) {
  final weekdayBit = 1 << (date.weekday - 1);
  if ((mark.recurrenceDays & weekdayBit) == 0) return null;

  final startWeek = start.subtract(Duration(days: start.weekday - 1));
  final dateWeek = date.subtract(Duration(days: date.weekday - 1));
  final weekIndex = dateWeek.difference(startWeek).inDays ~/ 7;
  if (weekIndex < 0 || weekIndex % mark.recurrenceInterval != 0) return null;

  final selectedWeekdays = [
    for (var weekday = 1; weekday <= 7; weekday++)
      if ((mark.recurrenceDays & (1 << (weekday - 1))) != 0) weekday,
  ];
  final selectedInFirstWeek = selectedWeekdays
      .where(
        (weekday) =>
            !startWeek.add(Duration(days: weekday - 1)).isBefore(start),
      )
      .length;
  final currentWeekBeforeOrOn = selectedWeekdays
      .where((weekday) => weekday <= date.weekday)
      .length;
  if (weekIndex == 0) {
    return selectedWeekdays
        .where(
          (weekday) =>
              weekday <= date.weekday &&
              !startWeek.add(Duration(days: weekday - 1)).isBefore(start),
        )
        .length;
  }
  final cycleIndex = weekIndex ~/ mark.recurrenceInterval;
  return selectedInFirstWeek +
      (cycleIndex - 1) * selectedWeekdays.length +
      currentWeekBeforeOrOn;
}

List<DateTime> _monthlyDates(
  CalendarMark mark,
  DateTime start,
  DateTime first,
  DateTime last,
) {
  final startMonth = start.year * 12 + start.month - 1;
  final firstMonth = first.year * 12 + first.month - 1;
  var index = ((firstMonth - startMonth) / mark.recurrenceInterval).floor();
  if (index < 0) index = 0;
  var month = _monthDate(start, index * mark.recurrenceInterval);
  while (month.isBefore(first)) {
    index++;
    month = _monthDate(start, index * mark.recurrenceInterval);
  }

  final result = <DateTime>[];
  while (!month.isAfter(last) &&
      (mark.recurrenceCount == null || index < mark.recurrenceCount!)) {
    result.add(month);
    index++;
    month = _monthDate(start, index * mark.recurrenceInterval);
  }
  return result;
}

DateTime _monthDate(DateTime start, int monthOffset) {
  final monthIndex = start.year * 12 + start.month - 1 + monthOffset;
  final year = monthIndex ~/ 12;
  final month = monthIndex % 12 + 1;
  final day = start.day < DateTime.utc(year, month + 1, 0).day
      ? start.day
      : DateTime.utc(year, month + 1, 0).day;
  return DateTime.utc(year, month, day);
}

List<DateTime> _yearlyDates(
  CalendarMark mark,
  DateTime start,
  DateTime first,
  DateTime last,
) {
  var index = ((first.year - start.year) / mark.recurrenceInterval).floor();
  if (index < 0) index = 0;
  var date = _yearDate(start, index * mark.recurrenceInterval);
  while (date.isBefore(first)) {
    index++;
    date = _yearDate(start, index * mark.recurrenceInterval);
  }

  final result = <DateTime>[];
  while (!date.isAfter(last) &&
      (mark.recurrenceCount == null || index < mark.recurrenceCount!)) {
    result.add(date);
    index++;
    date = _yearDate(start, index * mark.recurrenceInterval);
  }
  return result;
}

DateTime _yearDate(DateTime start, int yearOffset) {
  final year = start.year + yearOffset;
  final lastDay = DateTime.utc(year, start.month + 1, 0).day;
  return DateTime.utc(
    year,
    start.month,
    start.day < lastDay ? start.day : lastDay,
  );
}

DateTime _utcDate(DateTime date) => DateTime.utc(date.year, date.month, date.day);

DateTime _localDate(DateTime date) => DateTime(date.year, date.month, date.day);

DateTime _minDate(DateTime left, DateTime right) =>
    left.isBefore(right) ? left : right;

DateTime _maxDate(DateTime left, DateTime right) =>
    left.isAfter(right) ? left : right;
