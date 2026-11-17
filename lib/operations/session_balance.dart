part of axis_dashboard;

/// Unused sessions carry over from terms starting on or after this day.
///
/// Attendance was not logged consistently before 2026 T4, so earlier terms
/// are treated as fully used and carry nothing over (decided 2026-11-09).
final DateTime sessionRolloverStartDay = DateTime(2026, 10, 4);

/// A student's sessions in one class for one term.
///
/// [allocated] is what the admin allocated (and the student is billed for)
/// that term; [carriedIn] is what was left unused from earlier terms and is
/// never billed again. A student can be marked present at most [available]
/// times in the term.
class SessionBalance {
  const SessionBalance({
    required this.allocated,
    required this.carriedIn,
    required this.used,
  });

  static const SessionBalance empty = SessionBalance(
    allocated: 0,
    carriedIn: 0,
    used: 0,
  );

  final int allocated;
  final int carriedIn;
  final int used;

  int get available => allocated + carriedIn;
  int get remaining => available - used;

  /// The unused sessions this term passes on to the next one.
  int get carriedOut => max(0, remaining).toInt();
}

/// Each student's session balance in [classId] for every term, in term
/// order: `result[termIndex][studentId]`.
///
/// Unallocated (missing or -1) counts as 0 sessions. A term's unused
/// sessions roll into the next term when the term starts on or after
/// [rolloverStart] (by default [sessionRolloverStartDay]).
List<Map<String, SessionBalance>> sessionBalancesByTerm({
  required String classId,
  required ClassData classData,
  required GlobalState globalState,
  required Map<String, TermAllocation> allocationsByTerm,
  DateTime? rolloverStart,
}) {
  final start = rolloverStart ?? sessionRolloverStartDay;
  final usedByTerm = List<Map<String, int>>.generate(
    globalState.terms.length,
    (_) => <String, int>{},
  );
  for (final MapEntry(key: lessonKey, value: marks)
      in classData.attendance.entries) {
    if (globalState.terms.isEmpty) break;
    final termIndex = monthKeyToTermIndex(globalState, lessonKey);
    for (final MapEntry(key: studentId, value: status) in marks.entries) {
      if (!status.isPresent) continue;
      usedByTerm[termIndex][studentId] =
          (usedByTerm[termIndex][studentId] ?? 0) + 1;
    }
  }

  final result = <Map<String, SessionBalance>>[];
  var carry = <String, int>{};
  for (var termIndex = 0; termIndex < globalState.terms.length; termIndex++) {
    final term = globalState.terms[termIndex];
    final allocated =
        allocationsByTerm[term.termName]?.sessions[classId] ??
        const <String, int>{};
    final studentIds = <String>{
      ...allocated.keys,
      ...carry.keys,
      ...usedByTerm[termIndex].keys,
    };
    final balances = <String, SessionBalance>{
      for (final studentId in studentIds)
        studentId: SessionBalance(
          allocated: max(0, allocated[studentId] ?? 0).toInt(),
          carriedIn: carry[studentId] ?? 0,
          used: usedByTerm[termIndex][studentId] ?? 0,
        ),
    };
    result.add(balances);
    carry = term.startDay.isBefore(start)
        ? <String, int>{}
        : <String, int>{
            for (final MapEntry(key: studentId, value: balance)
                in balances.entries)
              if (balance.carriedOut > 0) studentId: balance.carriedOut,
          };
  }
  return result;
}

/// The students in [studentIds] who cannot be marked present at the lesson
/// [lessonKey] without going over their sessions in that term or, because
/// it would shrink what rolls over, in any later term.
Set<String> studentsOverSessionLimit({
  required String classId,
  required ClassData classData,
  required String lessonKey,
  required Iterable<String> studentIds,
  required GlobalState globalState,
  required Map<String, TermAllocation> allocationsByTerm,
  DateTime? rolloverStart,
}) {
  final ids = studentIds.toSet();
  if (ids.isEmpty || globalState.terms.isEmpty) return const <String>{};
  final withLesson = ClassData(
    name: classData.name,
    studentIds: classData.studentIds,
    templateReference: classData.templateReference,
    attendance: <String, Map<String, AttendanceType>>{
      ...classData.attendance,
      lessonKey: <String, AttendanceType>{
        ...?classData.attendance[lessonKey],
        for (final id in ids) id: AttendanceType.presentPhysical,
      },
    },
  );
  List<Map<String, SessionBalance>> balancesFor(ClassData data) =>
      sessionBalancesByTerm(
        classId: classId,
        classData: data,
        globalState: globalState,
        allocationsByTerm: allocationsByTerm,
        rolloverStart: rolloverStart,
      );
  final before = balancesFor(classData);
  final after = balancesFor(withLesson);
  final firstTerm = monthKeyToTermIndex(globalState, lessonKey);
  // A later term that was already over (from older records) only blocks
  // the lesson if the lesson makes it worse.
  return <String>{
    for (final id in ids)
      for (var t = firstTerm; t < after.length; t++)
        if ((after[t][id]?.remaining ?? 0) < 0 &&
            (after[t][id]?.remaining ?? 0) <
                (before[t][id]?.remaining ?? 0))
          id,
  };
}

/// Every term's allocation document, keyed by term name.
Future<Map<String, TermAllocation>> loadTermAllocations({
  FirebaseFirestore? database,
}) async {
  final snapshot = await (database ?? firestore)
      .collection('global')
      .doc('state')
      .collection('allocations')
      .get();
  return <String, TermAllocation>{
    for (final document in snapshot.docs)
      document.id: TermAllocation.fromJson(document.data()),
  };
}
