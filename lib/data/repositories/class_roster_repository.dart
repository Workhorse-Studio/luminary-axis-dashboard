part of axis_dashboard;

/// Class enrolment and teacher assignments.
///
/// A student is enrolled in a class when they are on its roster and not
/// marked withdrawn from it. Session counts live only in the term allocation
/// documents (`global/state/allocations/{term}`) that Term Details edits and
/// invoices are generated from.
class ClassRosterRepository {
  ClassRosterRepository({
    FirebaseFirestore? database,
    DateTime Function()? clock,
  }) : _database = database,
       _clock = clock ?? DateTime.now;

  final FirebaseFirestore? _database;
  final DateTime Function() _clock;

  FirebaseFirestore get database => _database ?? firestore;

  CollectionReference<JSON> get _teacherAssignments =>
      database.collection('classTeacherAssignments');
  CollectionReference<JSON> get _teacherAssignmentStreams =>
      database.collection('classTeacherAssignmentStreams');
  DocumentReference<JSON> get _state =>
      database.collection('global').doc('state');

  /// The classes the student is on the roster of and not withdrawn from.
  Future<Set<String>> activeClassIdsForStudent(String studentId) async {
    final student = await database.collection('users').doc(studentId).get();
    final withdrawn = student.data()?['withdrawn'];
    final roster = await database
        .collection('classes')
        .where('students', arrayContains: studentId)
        .get();
    return <String>{
      for (final document in roster.docs)
        if (withdrawn is! Map || withdrawn[document.id] != true) document.id,
    };
  }

  /// The name of the term running at [moment].
  Future<String> _termNameAt(DateTime moment) async {
    final stateDocument = await _state.get();
    if (!stateDocument.exists || stateDocument.data() == null) {
      throw StateError('global/state does not exist.');
    }
    final state = GlobalState.fromJson(stateDocument.data()!);
    final termIndex = timestampToTermIndex(
      state,
      moment.millisecondsSinceEpoch,
    );
    if (termIndex == null) {
      throw StateError('No term contains ${moment.toIso8601String()}.');
    }
    return state.terms[termIndex].termName;
  }

  Future<List<ClassTeacherAssignment>> teacherAssignmentsForClass(
    String classId,
  ) async {
    final snapshot = await _teacherAssignments
        .where('classId', isEqualTo: classId)
        .get();
    final assignments = <ClassTeacherAssignment>[
      for (final document in snapshot.docs)
        ClassTeacherAssignment.fromJson(document.data()),
    ];
    assignments.sort(
      (left, right) => right.interval.validFrom.compareTo(
        left.interval.validFrom,
      ),
    );
    return assignments;
  }

  Future<String?> currentTeacherIdForClass(String classId) async {
    final stream = await _teacherAssignmentStreams.doc(classId).get();
    final currentId = stream.data()?['currentAssignmentId'] as String?;
    if (currentId != null) {
      final assignment = await _teacherAssignments.doc(currentId).get();
      if (assignment.exists && assignment.data()?['active'] == true) {
        return assignment.data()?['teacherId'] as String?;
      }
    }

    // Compatibility fallback while temporal assignments are being populated.
    final staff = await database
        .collection('users')
        .where('classes', arrayContains: classId)
        .get();
    for (final document in staff.docs) {
      if (const <String>{
        'teacher',
        'admin',
      }.contains(document.data()['role'])) {
        return document.id;
      }
    }
    return null;
  }

  /// Adds the student to the class for the current term.
  ///
  /// A session count the admin has already allocated is kept; otherwise the
  /// student starts with [sessionCount] sessions in Term Details.
  Future<void> registerStudent({
    required String studentId,
    required String classId,
    int sessionCount = 0,
    DateTime? effectiveAt,
  }) async {
    if (sessionCount < 0) {
      throw ArgumentError.value(sessionCount, 'sessionCount', 'must be >= 0');
    }
    final termName = await _termNameAt(effectiveAt ?? _clock());
    final classReference = database.collection('classes').doc(classId);
    final studentReference = database.collection('users').doc(studentId);
    final allocationReference = _state.collection('allocations').doc(termName);
    await database.runTransaction((transaction) async {
      final classDocument = await transaction.get(classReference);
      if (!classDocument.exists) {
        throw StateError('Class $classId does not exist.');
      }
      final studentDocument = await transaction.get(studentReference);
      if (!studentDocument.exists) {
        throw StateError('Student $studentId does not exist.');
      }
      final allocation = await transaction.get(allocationReference);
      final existing = allocation.data()?[classId];
      transaction.update(classReference, <String, Object?>{
        'students': FieldValue.arrayUnion(<String>[studentId]),
      });
      transaction.update(studentReference, <String, Object?>{
        'withdrawn.$classId': false,
      });
      if (existing is! Map || !existing.containsKey(studentId)) {
        transaction.set(allocationReference, <String, Object?>{
          classId: <String, int>{studentId: sessionCount},
        }, SetOptions(merge: true));
      }
    });
  }

  /// Marks the student withdrawn from the class from [effectiveAt].
  ///
  /// Sessions already allocated for the term stay billed.
  Future<void> withdrawStudent({
    required String studentId,
    required String classId,
    DateTime? effectiveAt,
    String reason = 'withdrawn',
    String? recordedBy,
    bool provisional = false,
  }) async {
    final effective = effectiveAt ?? _clock();
    final recordedAt = _clock();
    final classReference = database.collection('classes').doc(classId);
    final studentReference = database.collection('users').doc(studentId);
    await database.runTransaction((transaction) async {
      final classDocument = await transaction.get(classReference);
      final attendance = classDocument.data()?['attendance'];
      if (attendance is Map) {
        for (final entry in attendance.entries) {
          final studentAttendance = entry.value;
          if (entry.key is String &&
              studentAttendance is Map &&
              studentAttendance.containsKey(studentId) &&
              !attendanceKeyToDateTime(entry.key as String).isBefore(
                DateTime(effective.year, effective.month, effective.day),
              )) {
            throw StateError(
              'Attendance is recorded for this student on or after the '
              'withdrawal date. Remove those attendance records or choose '
              'a later effective date.',
            );
          }
        }
      }
      transaction.update(studentReference, <String, Object?>{
        'withdrawn.$classId': true,
        'withdrawalMetadata.$classId': <String, Object?>{
          'effectiveAt': Timestamp.fromDate(effective),
          'recordedAt': Timestamp.fromDate(recordedAt),
          'recordedBy': recordedBy,
          'reason': reason,
          'provisional': provisional,
        },
      });
    });
  }

  /// Saves the student's profile and moves them between classes.
  ///
  /// A move carries the current term's allocated sessions to the new class,
  /// so the student is billed for the subject once.
  Future<void> updateStudentInformation({
    required String studentId,
    required StudentProfileUpdate profile,
    List<StudentClassMove> moves = const <StudentClassMove>[],
  }) async {
    final requiredValues = <String>[
      profile.name,
      profile.email,
      profile.studentContactNo,
      profile.parentName,
      profile.parentContactNo,
      profile.address,
      profile.postalCode,
      profile.school,
      profile.subjectCombi,
    ];
    if (requiredValues.any((value) => value.trim().isEmpty)) {
      throw ArgumentError('Student information fields cannot be empty.');
    }
    final targets = moves.map((move) => move.toClassId).toList();
    if (targets.toSet().length != targets.length) {
      throw StateError('A student cannot be moved into the same class twice.');
    }
    final activeClassIds = await activeClassIdsForStudent(studentId);
    for (final move in moves) {
      if (!activeClassIds.contains(move.fromClassId)) {
        throw StateError('The student is not enrolled in ${move.fromClassId}.');
      }
      final remaining = activeClassIds.difference(
        moves.map((move) => move.fromClassId).toSet(),
      );
      if (remaining.contains(move.toClassId)) {
        throw StateError('The student is already enrolled in that class.');
      }
    }

    final termName = moves.isEmpty ? null : await _termNameAt(_clock());
    final studentReference = database.collection('users').doc(studentId);
    final allocationReference = termName == null
        ? null
        : _state.collection('allocations').doc(termName);
    await database.runTransaction((transaction) async {
      final studentDocument = await transaction.get(studentReference);
      if (!studentDocument.exists || studentDocument.data() == null) {
        throw StateError('Student $studentId does not exist.');
      }
      final allocation = allocationReference == null
          ? null
          : await transaction.get(allocationReference);
      final student = StudentData.fromJson(studentDocument.data()!);
      final withdrawn = Map<String, bool>.from(student.withdrawn);
      final allocationUpdates = <String, Object?>{};
      for (final move in moves) {
        withdrawn[move.fromClassId] = true;
        final fromSessions = allocation?.data()?[move.fromClassId];
        if (fromSessions is Map && fromSessions[studentId] is num) {
          allocationUpdates['${move.toClassId}.$studentId'] =
              (fromSessions[studentId] as num).toInt();
          allocationUpdates['${move.fromClassId}.$studentId'] =
              FieldValue.delete();
        }
        transaction.update(
          database.collection('classes').doc(move.toClassId),
          <String, Object?>{
            'students': FieldValue.arrayUnion(<String>[studentId]),
          },
        );
      }
      for (final move in moves) {
        withdrawn[move.toClassId] = false;
      }
      transaction.update(studentReference, <String, Object?>{
        ...profile.toJson(),
        'withdrawn': withdrawn,
      });
      // Sessions are carried only from an existing allocation document.
      if (allocationReference != null && allocationUpdates.isNotEmpty) {
        transaction.update(allocationReference, allocationUpdates);
      }
    });
  }

  Future<void> syncTeacherAssignments({
    required String teacherId,
    required Set<String> previousClassIds,
    required Set<String> nextClassIds,
    DateTime? effectiveAt,
    String? recordedBy,
  }) async {
    final effective = effectiveAt ?? _clock();
    for (final classId in previousClassIds.difference(nextClassIds)) {
      await _assignTeacher(
        classId: classId,
        teacherId: null,
        releasingTeacherId: teacherId,
        effectiveAt: effective,
        recordedBy: recordedBy,
      );
    }
    for (final classId in nextClassIds) {
      await _assignTeacher(
        classId: classId,
        teacherId: teacherId,
        effectiveAt: effective,
        recordedBy: recordedBy,
      );
    }
  }

  /// Every recorded teacher assignment, grouped by class.
  Future<Map<String, List<ClassTeacherAssignment>>> assignmentsByClass() async {
    final result = <String, List<ClassTeacherAssignment>>{};
    for (final document in (await _teacherAssignments.get()).docs) {
      final assignment = ClassTeacherAssignment.fromJson(document.data());
      result
          .putIfAbsent(assignment.classId, () => <ClassTeacherAssignment>[])
          .add(assignment);
    }
    return result;
  }

  /// The assignment history of [classIds] only, by class.
  Future<Map<String, List<ClassTeacherAssignment>>> assignmentsForClasses(
    Iterable<String> classIds,
  ) async {
    final snapshots = await Future.wait([
      for (final batch in whereInBatches(classIds))
        _teacherAssignments.where('classId', whereIn: batch).get(),
    ]);
    final result = <String, List<ClassTeacherAssignment>>{};
    for (final snapshot in snapshots) {
      for (final document in snapshot.docs) {
        final assignment = ClassTeacherAssignment.fromJson(document.data());
        result
            .putIfAbsent(assignment.classId, () => <ClassTeacherAssignment>[])
            .add(assignment);
      }
    }
    return result;
  }

  /// Every class [teacherId] has been assigned, now or before.
  Future<Set<String>> classIdsEverAssignedTo(String teacherId) async {
    final snapshot = await _teacherAssignments
        .where('teacherId', isEqualTo: teacherId)
        .get();
    return <String>{
      for (final document in snapshot.docs)
        if (document.data()['classId'] is String)
          document.data()['classId'] as String,
    };
  }

  /// Takes [classIds] off every other staff member before [teacherId] is
  /// given them, so each class has one teacher and the move is dated in the
  /// assignment history. Returns the IDs of the teachers who lost a class.
  Future<Set<String>> releaseClassesFromOtherTeachers({
    required String teacherId,
    required Set<String> classIds,
    DateTime? effectiveAt,
    String? recordedBy,
  }) async {
    if (classIds.isEmpty) return const <String>{};
    final effective = effectiveAt ?? _clock();
    final staff = await database
        .collection('users')
        .where('role', whereIn: const ['teacher', 'admin'])
        .get();
    final released = <String>{};
    for (final document in staff.docs) {
      if (document.id == teacherId) continue;
      final held = ((document.data()['classes'] as List?) ?? const [])
          .cast<String>()
          .toSet();
      final remaining = held.difference(classIds);
      if (remaining.length == held.length) continue;
      await document.reference.update({
        'classes': FieldValue.arrayRemove(
          held.intersection(classIds).toList(),
        ),
      });
      await syncTeacherAssignments(
        teacherId: document.id,
        previousClassIds: held,
        nextClassIds: remaining,
        effectiveAt: effective,
        recordedBy: recordedBy,
      );
      released.add(document.id);
    }
    return released;
  }

  /// [releasingTeacherId] is the teacher a class is being taken off when
  /// [teacherId] is null. Only their own active assignment is ended, so
  /// tidying up a teacher who still lists a class that has since moved does
  /// not end the new teacher's assignment.
  Future<void> _assignTeacher({
    required String classId,
    required String? teacherId,
    String? releasingTeacherId,
    required DateTime effectiveAt,
    required String? recordedBy,
  }) async {
    final streamReference = _teacherAssignmentStreams.doc(classId);
    final newReference = teacherId == null ? null : _teacherAssignments.doc();
    final recordedAt = _clock();
    await database.runTransaction((transaction) async {
      final stream = await transaction.get(streamReference);
      final currentId = stream.data()?['currentAssignmentId'] as String?;
      if (currentId != null) {
        final currentReference = _teacherAssignments.doc(currentId);
        final currentDocument = await transaction.get(currentReference);
        if (currentDocument.exists &&
            currentDocument.data()?['active'] == true) {
          final current = ClassTeacherAssignment.fromJson(
            currentDocument.data()!,
          );
          if (current.teacherId == teacherId) return;
          if (teacherId == null &&
              releasingTeacherId != null &&
              current.teacherId != releasingTeacherId) {
            return;
          }
          if (effectiveAt.isBefore(current.interval.validFrom)) {
            throw StateError(
              'Teacher assignment change predates the active assignment.',
            );
          }
          transaction.update(currentReference, <String, Object?>{
            'validTo': Timestamp.fromDate(effectiveAt),
            'active': false,
            'updatedAt': Timestamp.fromDate(recordedAt),
          });
        }
      }
      // A class with no assignment history yet is credited to the teacher
      // it is taken from up to the move, so their past sessions stay theirs.
      if (!stream.exists && teacherId == null && releasingTeacherId != null) {
        transaction.set(
          _teacherAssignments.doc(),
          ClassTeacherAssignment(
            classId: classId,
            teacherId: releasingTeacherId,
            interval: EffectiveInterval(
              validFrom: DateTime(2000),
              validTo: effectiveAt,
            ),
            active: false,
            recordedAt: recordedAt,
            recordedBy: recordedBy,
            inferred: true,
          ).toJson(),
        );
      }
      if (newReference != null && teacherId != null) {
        transaction.set(
          newReference,
          ClassTeacherAssignment(
            classId: classId,
            teacherId: teacherId,
            interval: EffectiveInterval(validFrom: effectiveAt),
            active: true,
            recordedAt: recordedAt,
            recordedBy: recordedBy,
          ).toJson(),
        );
      }
      transaction.set(streamReference, <String, Object?>{
        'schemaVersion': 1,
        'classId': classId,
        'currentAssignmentId': newReference?.id,
        'revision': FieldValue.increment(1),
        'updatedAt': Timestamp.fromDate(recordedAt),
      }, SetOptions(merge: true));
    });
  }
}

final ClassRosterRepository classRosterRepository = ClassRosterRepository();
