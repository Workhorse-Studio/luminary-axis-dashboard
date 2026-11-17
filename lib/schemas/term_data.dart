part of axis_dashboard;

class TermData extends JSONSerialisable {
  final String termName;
  final int termStartDate;
  final int termEndDate;

  const TermData({
    required this.termEndDate,
    required this.termName,
    required this.termStartDate,
  });

  bool get hasEndDateSet => termEndDate != 0;

  /// The first day of the term.
  DateTime get startDay => _calendarDay(termStartDate);

  /// The term ends at 00:00 on this day, so the day itself belongs to the
  /// next term.
  DateTime get endDay => _calendarDay(termEndDate);

  /// Whether [moment] falls on a day from [startDay] up to, but not
  /// including, [endDay].
  bool containsDay(DateTime moment) {
    final day = DateTime(moment.year, moment.month, moment.day);
    return !day.isBefore(startDay) && (!hasEndDateSet || day.isBefore(endDay));
  }

  static DateTime _calendarDay(int millis) {
    final value = DateTime.fromMillisecondsSinceEpoch(millis);
    return DateTime(value.year, value.month, value.day);
  }

  TermData.fromJson(JSON json)
    : termEndDate = json['termEndDate'] as int,
      termStartDate = json['termStartDate'] as int,
      termName = json['termName'] as String;

  @override
  JSON toJson() => {
    'termName': termName,
    'termStartDate': termStartDate,
    'termEndDate': termEndDate,
  };
}

/// The name the term after [terms] most likely has: `2026 T2` is followed by
/// `2026 T3` and `2026 T4` by `2027 T1`. Never returns a name already in use.
String suggestNextTermName(List<TermData> terms) {
  var candidate = 'New Term';
  if (terms.isNotEmpty) {
    final match = RegExp(
      r'^(\d{4}) T(\d+)$',
    ).firstMatch(terms.last.termName.trim());
    if (match != null) {
      final year = int.parse(match[1]!);
      final number = int.parse(match[2]!);
      candidate = number >= 4 ? '${year + 1} T1' : '$year T${number + 1}';
    }
  }
  final used = {for (final term in terms) term.termName};
  var name = candidate;
  for (var suffix = 2; used.contains(name); suffix++) {
    name = '$candidate ($suffix)';
  }
  return name;
}
