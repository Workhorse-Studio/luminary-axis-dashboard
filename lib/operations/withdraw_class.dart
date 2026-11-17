part of axis_dashboard;

String withdrawalFailureMessage(Object error) {
  if (error is StateError && error.message.toString().trim().isNotEmpty) {
    return error.message.toString();
  }
  return 'Failed to withdraw student from class. Please try again.';
}

Future<void> withdrawStudentFromClass({
  required String studentId,
  required String classId,
  DateTime? effectiveAt,
  bool provisional = false,
}) async {
  await runArmTrackedAction<void>(
    feature: 'class_roster',
    operation: 'withdraw_student_from_class',
    severity: ArmSeverity.moderate,
    category: 'data_integrity',
    tags: <String, dynamic>{
      'studentId': studentId,
      'classId': classId,
      'effectiveAt': effectiveAt?.toIso8601String(),
    },
    recoverySnapshotBuilder: () => <String, dynamic>{
      'studentId': studentId,
      'classId': classId,
      'withdrawn': true,
      'effectiveAt': effectiveAt?.toIso8601String(),
      'provisional': provisional,
    },
    action: () async {
      await classRosterRepository.withdrawStudent(
        studentId: studentId,
        classId: classId,
        effectiveAt: effectiveAt,
        recordedBy: auth.currentUser?.uid,
        provisional: provisional,
      );
    },
  );
}
