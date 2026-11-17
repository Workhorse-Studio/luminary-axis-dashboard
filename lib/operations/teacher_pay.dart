part of axis_dashboard;

/// Teacher invoices are generated from this month on. Earlier months were paid
/// outside the dashboard, so generating them would invite double payment.
final DateTime teacherPayStartMonth = DateTime(2026, 9);

/// From this month on, teachers are paid per lesson held: each lesson adds
/// one session per student actively enrolled in the class at the lesson,
/// present or not. Earlier months keep pay credited from sent student
/// invoices.
final DateTime teacherPayByLessonStartMonth = DateTime(2026, 11);

/// The `M-YYYY` key teacher invoices are filed under.
String teacherPayMonthId(DateTime date) => '${date.month}-${date.year}';

/// One student invoice line credited to a teacher.
class TeacherPaySource {
  const TeacherPaySource({
    required this.invoiceId,
    required this.studentId,
    required this.studentName,
    required this.description,
    required this.sessions,
    required this.classId,
    this.lessonKey,
  });

  /// One lesson held by the teacher, paid at its class size.
  const TeacherPaySource.lesson({
    required String this.lessonKey,
    required this.description,
    required this.sessions,
    required this.classId,
  }) : invoiceId = '',
       studentId = '',
       studentName = '';

  final String invoiceId;
  final String studentId;
  final String studentName;
  final String description;
  final int sessions;
  final String classId;

  /// The attendance key of the lesson, for lesson-based pay.
  final String? lessonKey;

  JSON toJson() => <String, Object?>{
    'invoiceId': invoiceId,
    'studentId': studentId,
    'studentName': studentName,
    'desc': description,
    'qty': sessions,
    'classId': classId,
    if (lessonKey != null) 'lesson': lessonKey,
  };
}

/// A student invoice line that could not be credited to any teacher.
class UnmatchedTeacherPayLine {
  const UnmatchedTeacherPayLine({
    required this.invoiceId,
    required this.studentName,
    required this.description,
    required this.sessions,
    required this.monthId,
    required this.reason,
  });

  final String invoiceId;
  final String studentName;
  final String description;
  final int sessions;
  final String monthId;
  final String reason;
}

class TeacherMonthPay {
  TeacherMonthPay();

  final Map<String, int> sessionsByClass = <String, int>{};
  final List<TeacherPaySource> sources = <TeacherPaySource>[];

  int get totalSessions => sessionsByClass.values.fold(0, (a, b) => a + b);
  double get rate => TeacherPayout.calculateRate(totalSessions);
  double get amount => rate * totalSessions;

  /// One line per class, ordered by class name.
  List<InvoiceEntry> entries(Map<String, String> classNames) {
    final lines = <InvoiceEntry>[
      for (final entry in sessionsByClass.entries)
        if (entry.value > 0)
          (
            desc: classNames[entry.key] ?? entry.key,
            qty: entry.value,
            rate: rate,
            amt: rate * entry.value,
          ),
    ]..sort((left, right) => left.desc.compareTo(right.desc));
    return lines;
  }
}

class TeacherPayCalculation {
  TeacherPayCalculation();

  /// teacherId -> monthId -> pay.
  final Map<String, Map<String, TeacherMonthPay>> byTeacher =
      <String, Map<String, TeacherMonthPay>>{};
  final List<UnmatchedTeacherPayLine> unmatched = <UnmatchedTeacherPayLine>[];

  TeacherMonthPay? payFor(String teacherId, String monthId) =>
      byTeacher[teacherId]?[monthId];
}

class TeacherPayClass {
  const TeacherPayClass({required this.name, required this.studentIds});

  final String name;
  final Set<String> studentIds;
}

const Set<String> _teacherPayLevelTokens = <String>{
  'h1',
  'h2',
  'h3',
  'hl',
  'sl',
  'jc1',
  'jc2',
  'ib',
  'secondary',
  'sec',
  'additional',
};

String _normalisedClassName(String value) =>
    value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// The subject a class name or invoice line refers to, if recognisable.
String? teacherPaySubject(String value) {
  final text = value.toLowerCase();
  if (text.contains('additional') || RegExp(r'\ba[\s.-]?math').hasMatch(text)) {
    return 'additional mathematics';
  }
  if (text.contains('math')) return 'mathematics';
  if (text.contains('chem')) return 'chemistry';
  if (text.contains('econ')) return 'economics';
  if (text.contains('phys')) return 'physics';
  if (text.contains('bio')) return 'biology';
  return null;
}

Set<String> _levelTokens(String value) => value
    .toLowerCase()
    .split(RegExp(r'[^a-z0-9]+'))
    .where(_teacherPayLevelTokens.contains)
    .toSet();

bool _isRegistrationFeeLine(InvoiceEntry entry) =>
    entry.desc.trim().toLowerCase().contains('registration fee');

/// Credits the sessions on sent student invoices to the teachers of the
/// classes they were for.
///
/// A student invoice counts in the month it was first emailed (`issuedAt`).
/// Invoices never emailed, archived invoices and invoices first sent before
/// [startMonth] are ignored. Each line is matched to a class by its exact
/// class name, or else by its subject among the classes the student is
/// enrolled in (preferring the classes allocated in the invoice's own term).
/// Lines that cannot be
/// matched to exactly one class are reported in
/// [TeacherPayCalculation.unmatched] rather than guessed.
TeacherPayCalculation calculateTeacherPay({
  required Map<String, JSON> studentInvoices,
  required Map<String, TeacherPayClass> classes,
  required Map<String, Set<String>> enrolledClassIdsByStudent,
  Map<String, Map<String, Set<String>>> enrolledClassIdsByTerm = const {},
  required Map<String, List<ClassTeacherAssignment>> assignmentsByClass,
  required Map<String, String> fallbackTeacherByClass,
  DateTime? startMonth,
  Map<String, ClassData> lessonClasses = const {},
  GlobalState? globalState,
  DateTime? lessonStartMonth,
}) {
  final start = startMonth ?? teacherPayStartMonth;
  final lessonStart = lessonStartMonth ?? teacherPayByLessonStartMonth;
  final result = TeacherPayCalculation();
  final classIdsByName = <String, List<String>>{};
  for (final entry in classes.entries) {
    classIdsByName
        .putIfAbsent(_normalisedClassName(entry.value.name), () => <String>[])
        .add(entry.key);
  }

  String? teacherFor(String classId, DateTime at) {
    for (final assignment
        in assignmentsByClass[classId] ?? const <ClassTeacherAssignment>[]) {
      if (assignment.interval.contains(at)) return assignment.teacherId;
    }
    return fallbackTeacherByClass[classId];
  }

  for (final invoiceEntry in studentInvoices.entries) {
    final data = invoiceEntry.value;
    if ((data['invoiceType'] ?? 'student') != 'student') continue;
    final StudentInvoiceData invoice;
    try {
      invoice = StudentInvoiceData.fromJson(data);
    } catch (_) {
      continue;
    }
    if (invoice.invoiceStatus.isArchived) continue;
    final issuedAt = invoiceLifecycleDate(data['issuedAt']);
    if (issuedAt == null ||
        issuedAt.isBefore(start) ||
        !issuedAt.isBefore(lessonStart)) {
      continue;
    }
    final monthId = teacherPayMonthId(issuedAt);
    final studentId = (data['studentId'] as String?) ?? '';
    final enrolled = enrolledClassIdsByStudent[studentId] ?? const <String>{};
    final enrolledThisTerm =
        enrolledClassIdsByTerm[invoice.terms]?[studentId] ?? const <String>{};

    for (final line in invoice.entries) {
      if (line.qty <= 0 || _isRegistrationFeeLine(line)) continue;

      void unmatched(String reason) => result.unmatched.add(
        UnmatchedTeacherPayLine(
          invoiceId: invoice.invoiceId,
          studentName: invoice.studentName,
          description: line.desc,
          sessions: line.qty,
          monthId: monthId,
          reason: reason,
        ),
      );

      String? classId;
      if (classId == null) {
        final named =
            classIdsByName[_normalisedClassName(line.desc)] ?? const <String>[];
        if (named.length == 1) {
          classId = named.single;
        } else if (named.length > 1) {
          final inTerm = named.where(enrolledThisTerm.contains).toList();
          final enrolledNamed = inTerm.length == 1
              ? inTerm
              : named.where(enrolled.contains).toList();
          if (enrolledNamed.length == 1) {
            classId = enrolledNamed.single;
          } else {
            unmatched(
              'More than one "${line.desc}" class and the student is '
              '${enrolledNamed.isEmpty ? 'in none' : 'in several'} of them.',
            );
            continue;
          }
        }
      }

      if (classId == null) {
        final subject = teacherPaySubject(line.desc);
        if (subject == null) {
          unmatched('No class matches this description.');
          continue;
        }
        List<String> narrow(Iterable<String> classIds) {
          final sameSubject = classIds
              .where(
                (id) =>
                    classes.containsKey(id) &&
                    teacherPaySubject(classes[id]!.name) == subject,
              )
              .toList();
          if (sameSubject.length <= 1) return sameSubject;
          final levels = _levelTokens(line.desc);
          if (levels.isEmpty) return sameSubject;
          final sameLevel = sameSubject
              .where(
                (id) => _levelTokens(
                  classes[id]!.name,
                ).intersection(levels).isNotEmpty,
              )
              .toList();
          return sameLevel.isEmpty ? sameSubject : sameLevel;
        }

        final fromTerm = narrow(enrolledThisTerm);
        final fromEnrolment = fromTerm.length == 1
            ? fromTerm
            : narrow(enrolled);
        final candidates = fromEnrolment.isNotEmpty
            ? fromEnrolment
            : narrow(classes.keys);
        if (candidates.length != 1) {
          unmatched(
            candidates.isEmpty
                ? 'No $subject class found for this student.'
                : 'Several $subject classes could match.',
          );
          continue;
        }
        classId = candidates.single;
      }

      final teacherId = teacherFor(classId, issuedAt);
      if (teacherId == null) {
        unmatched('No teacher is assigned to ${classes[classId]?.name}.');
        continue;
      }
      final pay = result.byTeacher
          .putIfAbsent(teacherId, () => <String, TeacherMonthPay>{})
          .putIfAbsent(monthId, TeacherMonthPay.new);
      pay.sessionsByClass[classId] =
          (pay.sessionsByClass[classId] ?? 0) + line.qty;
      pay.sources.add(
        TeacherPaySource(
          invoiceId: invoice.invoiceId,
          studentId: studentId,
          studentName: invoice.studentName,
          description: line.desc,
          sessions: line.qty,
          classId: classId,
        ),
      );
    }
  }

  if (globalState != null) {
    _addLessonPay(
      result: result,
      lessonClasses: lessonClasses,
      assignmentsByClass: assignmentsByClass,
      fallbackTeacherByClass: fallbackTeacherByClass,
      lessonStart: lessonStart,
    );
  }
  return result;
}

/// The number of students a lesson pays its teacher for: everyone in the
/// lesson record. A record lists every student actively enrolled when the
/// lesson was logged, present or absent, and withdrawn students are left
/// out of it (a withdrawal cannot take effect before a recorded lesson).
int lessonClassSize(ClassData classData, String lessonKey) =>
    classData.attendance[lessonKey]?.length ?? 0;

/// Pays each lesson held from [lessonStart] on to the teacher of its class
/// that day, at one session per student actively enrolled in the class at
/// the lesson, whether or not they attended.
void _addLessonPay({
  required TeacherPayCalculation result,
  required Map<String, ClassData> lessonClasses,
  required Map<String, List<ClassTeacherAssignment>> assignmentsByClass,
  required Map<String, String> fallbackTeacherByClass,
  required DateTime lessonStart,
}) {
  for (final MapEntry(key: classId, value: classData)
      in lessonClasses.entries) {
    for (final lessonKey in heldAttendanceKeys(classData)) {
      final day = attendanceKeyToDateTime(lessonKey);
      if (day.isBefore(lessonStart)) continue;
      final monthId = teacherPayMonthId(day);
      final description =
          '${classData.name} ${attendanceBaseDateKey(lessonKey)} '
          '${attendanceSessionLabel(lessonKey)}';

      void unmatched(String reason, int sessions) => result.unmatched.add(
        UnmatchedTeacherPayLine(
          invoiceId: '',
          studentName: '',
          description: description,
          sessions: sessions,
          monthId: monthId,
          reason: reason,
        ),
      );

      final classSize = lessonClassSize(classData, lessonKey);
      final teacherId = teacherForClassOn(
        assignments:
            assignmentsByClass[classId] ?? const <ClassTeacherAssignment>[],
        currentTeacherId: fallbackTeacherByClass[classId],
        day: day,
      );
      if (teacherId == null) {
        unmatched('No teacher is assigned to ${classData.name}.', classSize);
        continue;
      }
      final pay = result.byTeacher
          .putIfAbsent(teacherId, () => <String, TeacherMonthPay>{})
          .putIfAbsent(monthId, TeacherMonthPay.new);
      pay.sessionsByClass[classId] =
          (pay.sessionsByClass[classId] ?? 0) + classSize;
      pay.sources.add(
        TeacherPaySource.lesson(
          lessonKey: lessonKey,
          description: description,
          sessions: classSize,
          classId: classId,
        ),
      );
    }
  }
}
