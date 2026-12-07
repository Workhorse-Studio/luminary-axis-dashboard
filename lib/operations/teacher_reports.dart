part of axis_dashboard;

/// A calendar month: the Teachers table's columns and the range selector's
/// steps.
@immutable
class MonthKey implements Comparable<MonthKey> {
  final int year;
  final int month;

  const MonthKey(this.year, this.month);

  factory MonthKey.of(DateTime day) => MonthKey(day.year, day.month);

  /// The first day of the month.
  DateTime get start => DateTime(year, month);

  /// The first day of the next month.
  DateTime get end => DateTime(year, month + 1);

  MonthKey get next => MonthKey.of(end);

  String get id => '$year-${month.toString().padLeft(2, '0')}';

  String get label => DateFormat('MMM yyyy').format(start);

  @override
  int compareTo(MonthKey other) =>
      year != other.year ? year - other.year : month - other.month;

  bool operator <=(MonthKey other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      other is MonthKey && other.year == year && other.month == month;

  @override
  int get hashCode => Object.hash(year, month);

  @override
  String toString() => id;
}

/// Every month from [first] to [last], both included.
List<MonthKey> monthsBetween(MonthKey first, MonthKey last) => [
  for (var month = first; month <= last; month = month.next) month,
];

/// The student-sessions a held lesson credits its teacher with: from
/// [teacherPayByLessonStartMonth] on, one per student on the register,
/// present or not; before that, one per student marked present.
int teacherLessonSessions(
  String lessonKey,
  Map<String, AttendanceType>? marks,
) {
  final register = marks ?? const <String, AttendanceType>{};
  return attendanceKeyToDateTime(lessonKey).isBefore(
        teacherPayByLessonStartMonth,
      )
      ? register.values.where((status) => status.isPresent).length
      : register.length;
}

/// A teacher's student-sessions in each calendar month, up to [now].
Map<MonthKey, int> teacherSessionsByMonth({
  required Map<String, List<String>> sessionKeysByClass,
  required Map<String, ClassData> classes,
  DateTime? now,
}) {
  final today = now ?? DateTime.now();
  final result = <MonthKey, int>{};
  for (final MapEntry(key: classId, value: keys)
      in sessionKeysByClass.entries) {
    final attendance = classes[classId]?.attendance ?? const {};
    for (final key in keys) {
      final day = attendanceKeyToDateTime(key);
      if (day.isAfter(today)) continue;
      final month = MonthKey.of(day);
      result[month] =
          (result[month] ?? 0) + teacherLessonSessions(key, attendance[key]);
    }
  }
  return result;
}

/// One teacher's row on the Teachers page.
class TeacherOverviewRow {
  final String teacherId;
  final String name;
  final int classesTaught;
  final int allTime;
  final int term;
  final Map<MonthKey, int> byMonth;

  const TeacherOverviewRow({
    required this.teacherId,
    required this.name,
    required this.classesTaught,
    required this.allTime,
    required this.term,
    required this.byMonth,
  });
}

/// The Teachers page's rows, sorted by name. The month columns run from the
/// first month anyone taught to the current month.
({List<TeacherOverviewRow> rows, List<MonthKey> months}) buildTeacherOverview({
  required Map<String, JSON> staff,
  required Map<String, ClassData> classes,
  required Map<String, List<ClassTeacherAssignment>> assignmentsByClass,
  required GlobalState globalState,
  required int termIndex,
  DateTime? now,
}) {
  final today = now ?? DateTime.now();
  final rows = <TeacherOverviewRow>[];
  MonthKey? first;
  for (final MapEntry(key: teacherId, value: json) in staff.entries) {
    final teacher = TeacherData.fromJson(json);
    final keys = teacherSessionKeysByClass(
      teacherId: teacherId,
      currentClassIds: teacher.classIds.toSet(),
      classes: classes,
      assignmentsByClass: assignmentsByClass,
    );
    final totals = teacherSessionTotals(
      sessionKeysByClass: keys,
      classes: classes,
      globalState: globalState,
      termIndex: termIndex,
      priorSessionCount: (json['priorSessionCount'] as num?)?.toInt() ?? 0,
      now: today,
    );
    final byMonth = teacherSessionsByMonth(
      sessionKeysByClass: keys,
      classes: classes,
      now: today,
    );
    for (final month in byMonth.keys) {
      if (first == null || month.compareTo(first) < 0) first = month;
    }
    rows.add(
      TeacherOverviewRow(
        teacherId: teacherId,
        name: teacher.name,
        classesTaught: teacher.classIds.length,
        allTime: totals.allTime,
        term: totals.term,
        byMonth: byMonth,
      ),
    );
  }
  rows.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  final current = MonthKey.of(today);
  return (
    rows: rows,
    months: monthsBetween(first ?? current, current),
  );
}

/// The sessions [studentId] has left in a class at the start of [day]: the
/// term's allocation plus what carried in, less the lessons attended in that
/// term before [day]. [balances] is [sessionBalancesByTerm] for the class.
int sessionsRemainingBefore({
  required List<Map<String, SessionBalance>> balances,
  required ClassData classData,
  required GlobalState globalState,
  required String studentId,
  required DateTime day,
}) {
  if (globalState.terms.isEmpty || balances.isEmpty) return 0;
  final term = monthKeyToTermIndex(globalState, day.toTimestampStringShort());
  final available = balances[term][studentId]?.available ?? 0;
  var used = 0;
  for (final MapEntry(key: lessonKey, value: marks)
      in classData.attendance.entries) {
    if (marks[studentId]?.isPresent != true) continue;
    if (!attendanceKeyToDateTime(lessonKey).isBefore(day)) continue;
    if (monthKeyToTermIndex(globalState, lessonKey) != term) continue;
    used++;
  }
  return available - used;
}

/// The sessions [studentId] has left in a class at the end of [lastDay], in
/// the term [lastDay] falls in.
int sessionsRemainingAfter({
  required List<Map<String, SessionBalance>> balances,
  required ClassData classData,
  required GlobalState globalState,
  required String studentId,
  required DateTime lastDay,
}) {
  if (globalState.terms.isEmpty || balances.isEmpty) return 0;
  final term = monthKeyToTermIndex(
    globalState,
    lastDay.toTimestampStringShort(),
  );
  final available = balances[term][studentId]?.available ?? 0;
  final dayAfter = DateTime(lastDay.year, lastDay.month, lastDay.day + 1);
  var used = 0;
  for (final MapEntry(key: lessonKey, value: marks)
      in classData.attendance.entries) {
    if (marks[studentId]?.isPresent != true) continue;
    if (!attendanceKeyToDateTime(lessonKey).isBefore(dayAfter)) continue;
    if (monthKeyToTermIndex(globalState, lessonKey) != term) continue;
    used++;
  }
  return available - used;
}

/// A student in one of a teacher's classes, over a range of months.
class StudentSessionCountRow {
  final String studentId;
  final String studentName;
  final String classId;
  final String className;
  final StudentLevel? level;

  /// Sessions left at the start of the range.
  final int initialCount;

  /// Sessions left at the end of the range.
  final int finalCount;

  /// Lessons in the range this teacher taught the student (present).
  final int sessionsTaught;
  final bool withdrawn;

  const StudentSessionCountRow({
    required this.studentId,
    required this.studentName,
    required this.classId,
    required this.className,
    required this.level,
    required this.initialCount,
    required this.finalCount,
    required this.sessionsTaught,
    required this.withdrawn,
  });
}

bool _inRange(String lessonKey, DateTime from, DateTime toExclusive) {
  final day = attendanceKeyToDateTime(lessonKey);
  return !day.isBefore(from) && day.isBefore(toExclusive);
}

/// Session counts for the students of a teacher's classes between [from]
/// and [toExclusive]. A student withdrawn from a class is listed only if
/// they have a record in the range; students with no profile are left out.
List<StudentSessionCountRow> buildStudentSessionCounts({
  required Map<String, List<String>> sessionKeysByClass,
  required Map<String, ClassData> classes,
  required Map<String, StudentData> students,
  required GlobalState globalState,
  required Map<String, TermAllocation> allocationsByTerm,
  required DateTime from,
  required DateTime toExclusive,
}) {
  final lastDay = toExclusive.subtract(const Duration(days: 1));
  final rows = <StudentSessionCountRow>[];
  for (final MapEntry(key: classId, value: credited)
      in sessionKeysByClass.entries) {
    final classData = classes[classId];
    if (classData == null) continue;
    final balances = sessionBalancesByTerm(
      classId: classId,
      classData: classData,
      globalState: globalState,
      allocationsByTerm: allocationsByTerm,
    );
    final creditedInRange = [
      for (final key in credited)
        if (_inRange(key, from, toExclusive)) key,
    ];
    final recordedInRange = <String>{
      for (final MapEntry(key: lessonKey, value: marks)
          in classData.attendance.entries)
        if (_inRange(lessonKey, from, toExclusive)) ...marks.keys,
    };
    final studentIds = <String>{...classData.studentIds, ...recordedInRange};
    // Each lesson's day and term, worked out once for the class instead of
    // once per student (the same counts as [sessionsRemainingBefore] and
    // [sessionsRemainingAfter]).
    final hasTerms = globalState.terms.isNotEmpty && balances.isNotEmpty;
    final lessons = hasTerms
        ? [
            for (final MapEntry(key: lessonKey, value: marks)
                in classData.attendance.entries)
              (
                day: attendanceKeyToDateTime(lessonKey),
                term: monthKeyToTermIndex(globalState, lessonKey),
                marks: marks,
              ),
          ]
        : const <
            ({DateTime day, int term, Map<String, AttendanceType> marks})
          >[];
    final fromTerm = hasTerms
        ? monthKeyToTermIndex(globalState, from.toTimestampStringShort())
        : 0;
    final lastTerm = hasTerms
        ? monthKeyToTermIndex(globalState, lastDay.toTimestampStringShort())
        : 0;
    final dayAfterLast = DateTime(lastDay.year, lastDay.month, lastDay.day + 1);
    int remaining(String studentId, int term, DateTime before) {
      if (!hasTerms) return 0;
      var used = 0;
      for (final lesson in lessons) {
        if (lesson.term != term || !lesson.day.isBefore(before)) continue;
        if (lesson.marks[studentId]?.isPresent == true) used++;
      }
      return (balances[term][studentId]?.available ?? 0) - used;
    }

    for (final studentId in studentIds) {
      final student = students[studentId];
      if (student == null) continue;
      final withdrawn = student.withdrawn[classId] == true;
      if (withdrawn && !recordedInRange.contains(studentId)) continue;
      rows.add(
        StudentSessionCountRow(
          studentId: studentId,
          studentName: student.name,
          classId: classId,
          className: classData.name,
          level: student.level,
          initialCount: remaining(studentId, fromTerm, from),
          finalCount: remaining(studentId, lastTerm, dayAfterLast),
          sessionsTaught: creditedInRange
              .where(
                (key) =>
                    classData.attendance[key]?[studentId]?.isPresent == true,
              )
              .length,
          withdrawn: withdrawn,
        ),
      );
    }
  }
  rows.sort(
    (a, b) => _compareStudentRows(
      (studentName: a.studentName, className: a.className),
      (studentName: b.studentName, className: b.className),
    ),
  );
  return rows;
}

int _compareStudentRows(
  ({String studentName, String className}) a,
  ({String studentName, String className}) b,
) {
  final byName = a.studentName.toLowerCase().compareTo(
    b.studentName.toLowerCase(),
  );
  return byName != 0
      ? byName
      : a.className.toLowerCase().compareTo(b.className.toLowerCase());
}

/// One student's lessons in a class on one day.
class AttendanceSheetCell {
  /// How many of the day's lessons had each mark.
  final Map<AttendanceType, int> counts;

  const AttendanceSheetCell(this.counts);

  /// Lessons attended that day, in any way.
  int get attended => counts.entries
      .where((entry) => entry.key.isPresent)
      .fold(0, (total, entry) => total + entry.value);

  /// The colour the cell takes: absent if they attended nothing, otherwise
  /// the way they attended most lessons (in person first on a tie).
  AttendanceType get status {
    if (attended == 0) return AttendanceType.absent;
    AttendanceType? best;
    for (final type in const [
      AttendanceType.presentPhysical,
      AttendanceType.presentOnline,
      AttendanceType.presentRecording,
    ]) {
      if ((counts[type] ?? 0) > (best == null ? 0 : counts[best]!)) {
        best = type;
      }
    }
    return best!;
  }

  /// Blank for absent, otherwise the number of lessons attended.
  String get text => attended == 0 ? '' : '$attended';

  /// What the colour does not show: e.g. "1 present physical, 1 absent".
  String get description => [
    for (final type in AttendanceType.values)
      if ((counts[type] ?? 0) > 0)
        '${counts[type]} ${attendanceTypeLabel(type).toLowerCase()}',
  ].join(', ');
}

String attendanceTypeLabel(AttendanceType type) => switch (type) {
  AttendanceType.absent => 'Absent',
  AttendanceType.presentPhysical => 'Present',
  AttendanceType.presentOnline => 'Present online',
  AttendanceType.presentRecording => 'Present by recording',
};

/// The background of an attendance cell, as ARGB.
int attendanceColorValue(AttendanceType type) => switch (type) {
  AttendanceType.absent => 0xFFF8D2D2,
  AttendanceType.presentPhysical => 0xFFD3F0D6,
  AttendanceType.presentRecording => 0xFFD3E5F8,
  AttendanceType.presentOnline => 0xFFFBF0C4,
};

/// Text on an attendance cell's light background.
const int attendanceTextColorValue = 0xFF1F2330;

class AttendanceSheetRow {
  final String studentId;
  final String studentName;
  final String classId;
  final String className;
  final StudentLevel? level;
  final Map<DateTime, AttendanceSheetCell> cells;

  const AttendanceSheetRow({
    required this.studentId,
    required this.studentName,
    required this.classId,
    required this.className,
    required this.level,
    required this.cells,
  });
}

/// A teacher's attendance register: a column for each day they taught in
/// the range (a day's lessons merged), a row for each student and class.
class AttendanceSheet {
  final List<DateTime> days;
  final List<AttendanceSheetRow> rows;

  const AttendanceSheet({required this.days, required this.rows});

  /// The same sheet with only [keep]'s rows, and only the days they have
  /// records on.
  AttendanceSheet where(bool Function(AttendanceSheetRow row) keep) {
    final kept = rows.where(keep).toList();
    final shownDays = <DateTime>{
      for (final row in kept) ...row.cells.keys,
    };
    return AttendanceSheet(
      days: days.where(shownDays.contains).toList(),
      rows: kept,
    );
  }
}

AttendanceSheet buildAttendanceSheet({
  required Map<String, List<String>> sessionKeysByClass,
  required Map<String, ClassData> classes,
  required Map<String, StudentData> students,
  required DateTime from,
  required DateTime toExclusive,
}) {
  final days = <DateTime>{};
  final rows = <AttendanceSheetRow>[];
  for (final MapEntry(key: classId, value: credited)
      in sessionKeysByClass.entries) {
    final classData = classes[classId];
    if (classData == null) continue;
    final cellsByStudent = <String, Map<DateTime, Map<AttendanceType, int>>>{};
    for (final key in credited) {
      if (!_inRange(key, from, toExclusive)) continue;
      final day = attendanceKeyToDateTime(key);
      days.add(day);
      for (final MapEntry(key: studentId, value: status)
          in (classData.attendance[key] ?? const {}).entries) {
        final counts = cellsByStudent
            .putIfAbsent(studentId, () => {})
            .putIfAbsent(day, () => {});
        counts[status] = (counts[status] ?? 0) + 1;
      }
    }
    for (final MapEntry(key: studentId, value: cells)
        in cellsByStudent.entries) {
      final student = students[studentId];
      rows.add(
        AttendanceSheetRow(
          studentId: studentId,
          studentName: student?.name ?? studentId,
          classId: classId,
          className: classData.name,
          level: student?.level,
          cells: {
            for (final MapEntry(key: day, value: counts) in cells.entries)
              day: AttendanceSheetCell(counts),
          },
        ),
      );
    }
  }
  rows.sort(
    (a, b) => _compareStudentRows(
      (studentName: a.studentName, className: a.className),
      (studentName: b.studentName, className: b.className),
    ),
  );
  return AttendanceSheet(days: days.toList()..sort(), rows: rows);
}
