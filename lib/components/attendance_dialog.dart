part of axis_dashboard;

class AttendanceDialog extends StatefulWidget {
  final String classId;

  const AttendanceDialog({
    required this.classId,
    super.key,
  });

  @override
  State<StatefulWidget> createState() => AttendanceDialogState();
}

class AttendanceDialogState extends State<AttendanceDialog> {
  String className = '';
  List<({StudentData data, String id})> studentsData = [];
  AttendanceType selectedBulkType = AttendanceType.presentPhysical;
  final Set<String> selectedStudentIds = {};
  Map<String, int> sessionsLoggedByStudent = {};

  /// Each student's sessions in the term of [date].
  Map<String, SessionBalance> balanceByStudent = {};

  /// Students who have no session left to be marked present with.
  Set<String> blockedStudentIds = {};
  String termName = '';
  DateTime date = DateTime.now();
  int refreshNonce = 0;

  int _sessionsLoggedForStudent({
    required Map<String, Map<String, AttendanceType>> attendance,
    required Iterable<String> sessionKeys,
    required String studentId,
  }) => sessionKeys.where((sessionKey) {
    return attendance[sessionKey]?[studentId]?.isPresent ?? false;
  }).length;

  String? _latestPresentSessionKeyForStudent({
    required Map<String, Map<String, AttendanceType>> attendance,
    required Iterable<String> sessionKeys,
    required String studentId,
  }) {
    for (final sessionKey in sessionKeys) {
      if (attendance[sessionKey]?[studentId]?.isPresent ?? false) {
        return sessionKey;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: MediaQuery.of(context).size.width * 0.7,
        height: MediaQuery.of(context).size.height * 0.8,
        foregroundDecoration: dialogForegroundDecoration,
        child: Scaffold(
          backgroundColor: AxisColors.blackPurple50,
          body: FutureBuilderTemplate(
            key: ValueKey((date, refreshNonce)),
            future: () async {
              final classDoc = await firestore
                  .collection('classes')
                  .doc(widget.classId)
                  .get();
              final classData = ClassData.fromJson(classDoc.data()!);
              final fetchedStudentsData = <({StudentData data, String id})>[];
              for (final studentId in classData.studentIds.toSet()) {
                final studentDoc = await firestore
                    .collection('users')
                    .doc(studentId)
                    .get();
                final studentJson = studentDoc.data();
                if (!studentDoc.exists || studentJson == null) {
                  continue;
                }
                final studentData = StudentData.fromJson(studentJson);
                if (studentData.withdrawn[widget.classId] == true) {
                  continue;
                }
                fetchedStudentsData.add((data: studentData, id: studentDoc.id));
              }
              final globalState = GlobalState.fromJson(
                (await firestore.collection('global').doc('state').get())
                    .data()!,
              );
              final allocations = await loadTermAllocations();
              fetchedStudentsData.sort(
                (a, b) => a.data.name.toLowerCase().compareTo(
                  b.data.name.toLowerCase(),
                ),
              );

              className = classData.name;
              studentsData = fetchedStudentsData;
              selectedStudentIds.removeWhere(
                (id) => !studentsData.any((student) => student.id == id),
              );
              final sessionKeysForDate =
                  classData.attendance.keys
                      .where((k) => attendanceKeyMatchesDate(k, date))
                      .toList()
                    ..sort(compareAttendanceKeys);
              if (globalState.terms.isEmpty) {
                termName = '';
                balanceByStudent = {};
                blockedStudentIds = {};
              } else {
                final probeKey = buildAttendanceSessionKey(
                  date: date,
                  sessionNumber: nextAttendanceSessionNumberForDate(
                    classData.attendance.keys,
                    date,
                  ),
                );
                final termIndex = monthKeyToTermIndex(globalState, probeKey);
                termName = globalState.terms[termIndex].termName;
                final balances = sessionBalancesByTerm(
                  classId: widget.classId,
                  classData: classData,
                  globalState: globalState,
                  allocationsByTerm: allocations,
                );
                balanceByStudent = {
                  for (final student in fetchedStudentsData)
                    student.id:
                        balances[termIndex][student.id] ?? SessionBalance.empty,
                };
                blockedStudentIds = studentsOverSessionLimit(
                  classId: widget.classId,
                  classData: classData,
                  lessonKey: probeKey,
                  studentIds: fetchedStudentsData.map((s) => s.id),
                  globalState: globalState,
                  allocationsByTerm: allocations,
                );
              }
              selectedStudentIds.removeAll(blockedStudentIds);
              sessionsLoggedByStudent = {
                for (final student in fetchedStudentsData)
                  student.id: _sessionsLoggedForStudent(
                    attendance: classData.attendance,
                    sessionKeys: sessionKeysForDate,
                    studentId: student.id,
                  ),
              };
              return 0;
            }(),
            builder: (ctx, snapshot) {
              final bool hasStudents = studentsData.isNotEmpty;
              final eligibleIds = [
                for (final student in studentsData)
                  if (!blockedStudentIds.contains(student.id)) student.id,
              ];
              final bool allSelected =
                  eligibleIds.isNotEmpty &&
                  selectedStudentIds.length == eligibleIds.length;
              final bool hasPartialSelection =
                  selectedStudentIds.isNotEmpty && !allSelected;
              final bool canDeleteSelected =
                  selectedStudentIds.isNotEmpty &&
                  selectedStudentIds.every(
                    (id) => (sessionsLoggedByStudent[id] ?? 0) > 0,
                  );

              return Stack(
                children: [
                  Positioned(
                    top: 140,
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 30),
                      child: SingleChildScrollView(
                        child: DataTable(
                          dividerThickness: 0.5,
                          border: TableBorder(
                            verticalInside: BorderSide(
                              color: AxisColors.blackPurple20.withValues(
                                alpha: 0.15,
                              ),
                              width: 1,
                            ),
                            horizontalInside: BorderSide(
                              color: AxisColors.blackPurple20.withValues(
                                alpha: 0.15,
                              ),
                              width: 1,
                            ),
                          ),
                          columns: [
                            DataColumn(
                              label: Checkbox(
                                tristate: true,
                                value: allSelected
                                    ? true
                                    : hasPartialSelection
                                    ? null
                                    : false,
                                onChanged: eligibleIds.isEmpty
                                    ? null
                                    : (value) => setState(() {
                                        if (value == true) {
                                          selectedStudentIds
                                            ..clear()
                                            ..addAll(eligibleIds);
                                        } else {
                                          selectedStudentIds.clear();
                                        }
                                      }),
                              ),
                            ),
                            DataColumn(
                              label: Text(
                                'Student',
                                style: body2.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            DataColumn(
                              label: Text(
                                'Sessions Logged',
                                style: body2.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            DataColumn(
                              label: Tooltip(
                                message:
                                    'Sessions left in $termName: allocated '
                                    'this term plus unused sessions carried '
                                    'over, minus sessions attended.',
                                child: Text(
                                  'Sessions Left',
                                  style: body2.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                            DataColumn(
                              label: Text(
                                'School',
                                style: body2.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                          rows: [
                            for (final student in studentsData)
                              DataRow(
                                selected: selectedStudentIds.contains(
                                  student.id,
                                ),
                                cells: [
                                  DataCell(
                                    Checkbox(
                                      key: ValueKey(
                                        'attendance-select-${student.id}',
                                      ),
                                      value: selectedStudentIds.contains(
                                        student.id,
                                      ),
                                      onChanged:
                                          blockedStudentIds.contains(
                                            student.id,
                                          )
                                          ? null
                                          : (value) => setState(() {
                                              if (value == true) {
                                                selectedStudentIds.add(
                                                  student.id,
                                                );
                                              } else {
                                                selectedStudentIds.remove(
                                                  student.id,
                                                );
                                              }
                                            }),
                                    ),
                                  ),
                                  DataCell(
                                    _StudentNameCell(
                                      name: student.data.name,
                                      blockedReason:
                                          blockedStudentIds.contains(
                                            student.id,
                                          )
                                          ? _blockedReason(
                                              balanceByStudent[student.id] ??
                                                  SessionBalance.empty,
                                            )
                                          : null,
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      '${sessionsLoggedByStudent[student.id] ?? 0}',
                                      style: body2,
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      _balanceLabel(
                                        balanceByStudent[student.id] ??
                                            SessionBalance.empty,
                                      ),
                                      style:
                                          blockedStudentIds.contains(
                                            student.id,
                                          )
                                          ? body2.copyWith(
                                              color: attendanceBlockedTextColor,
                                            )
                                          : body2,
                                    ),
                                  ),
                                  DataCell(
                                    Text(
                                      student.data.school,
                                      style: body2,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: 20,
                    left: 0,
                    right: 0,
                    height: 110,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 40),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            className,
                            style: heading1,
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              AxisButton.text(
                                width: 210,
                                label: date.toTimestampStringShort(),
                                icon: Icons.edit_calendar,
                                onPressed: () async {
                                  final dt = await showDatePicker(
                                    context: context,
                                    firstDate: DateTime.now().subtract(
                                      const Duration(days: 30 * 12),
                                    ),
                                    // Sessions cannot be logged ahead of
                                    // time.
                                    lastDate: DateTime.now(),
                                  );
                                  if (dt == null) return;
                                  setState(() {
                                    date = dt;
                                    selectedStudentIds.clear();
                                  });
                                },
                              ),
                              const SizedBox(width: 16),
                              SizedBox(
                                width: 220,
                                child: AxisDropdownButton<AttendanceType>(
                                  width: 220,
                                  initialSelection: selectedBulkType,
                                  entries: [
                                    for (final label in const [
                                      'Present Online',
                                      'Present Physical',
                                      'Present Recording',
                                      'Absent',
                                    ])
                                      (
                                        label,
                                        AttendanceType.fromLabel(label),
                                      ),
                                  ],
                                  customBgColoring: (attendanceType) =>
                                      switch (attendanceType) {
                                        AttendanceType.absent =>
                                          Colors.red.withValues(alpha: 0.3),
                                        AttendanceType.presentOnline =>
                                          Colors.green.withValues(alpha: 0.3),
                                        AttendanceType.presentPhysical =>
                                          Colors.green.withValues(alpha: 0.3),
                                        AttendanceType.presentRecording =>
                                          Colors.blue.withValues(alpha: 0.3),
                                      },
                                  onSelected: (value) => setState(() {
                                    if (value != null) {
                                      selectedBulkType = value;
                                    }
                                  }),
                                ),
                              ),
                              const Spacer(),
                              AxisButton.text(
                                width: 200,
                                label:
                                    'Log Session (${selectedStudentIds.length})',
                                icon: Icons.playlist_add_check,
                                onPressed: !hasStudents
                                    ? null
                                    : () async {
                                        if (selectedStudentIds.isEmpty) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Select at least one student first.',
                                              ),
                                            ),
                                          );
                                          return;
                                        }

                                        // Picking the session number and
                                        // writing it in one transaction stops
                                        // two concurrent logs from taking the
                                        // same key and overwriting each other.
                                        final classRef = firestore
                                            .collection('classes')
                                            .doc(widget.classId);
                                        final selected = {
                                          ...selectedStudentIds,
                                        };
                                        final bulkType = selectedBulkType;
                                        final Set<String>
                                        overLimit = await firestore.runTransaction((
                                          transaction,
                                        ) async {
                                          final classData = ClassData.fromJson(
                                            (await transaction.get(
                                              classRef,
                                            )).data()!,
                                          );
                                          final String
                                          sessionKey = buildAttendanceSessionKey(
                                            date: date,
                                            sessionNumber:
                                                nextAttendanceSessionNumberForDate(
                                                  classData.attendance.keys,
                                                  date,
                                                ),
                                          );
                                          if (bulkType.isPresent) {
                                            // Re-checked against fresh data so
                                            // a stale dialog or a concurrent
                                            // log cannot go over the limit.
                                            final stateRef = firestore
                                                .collection('global')
                                                .doc('state');
                                            final globalState =
                                                GlobalState.fromJson(
                                                  (await transaction.get(
                                                    stateRef,
                                                  )).data()!,
                                                );
                                            final allocations =
                                                <String, TermAllocation>{};
                                            for (final term
                                                in globalState.terms) {
                                              final document = await transaction
                                                  .get(
                                                    stateRef
                                                        .collection(
                                                          'allocations',
                                                        )
                                                        .doc(term.termName),
                                                  );
                                              if (document.data()
                                                  case final data?) {
                                                allocations[term.termName] =
                                                    TermAllocation.fromJson(
                                                      data,
                                                    );
                                              }
                                            }
                                            final blocked =
                                                studentsOverSessionLimit(
                                                  classId: widget.classId,
                                                  classData: classData,
                                                  lessonKey: sessionKey,
                                                  studentIds: selected,
                                                  globalState: globalState,
                                                  allocationsByTerm:
                                                      allocations,
                                                );
                                            if (blocked.isNotEmpty) {
                                              return blocked;
                                            }
                                          }
                                          transaction.update(classRef, {
                                            'attendance.$sessionKey': {
                                              for (final student
                                                  in studentsData)
                                                student.id:
                                                    selected.contains(
                                                      student.id,
                                                    )
                                                    ? bulkType.name
                                                    : AttendanceType
                                                          .absent
                                                          .name,
                                            },
                                          });
                                          return const <String>{};
                                        });
                                        if (overLimit.isNotEmpty) {
                                          final names = [
                                            for (final student in studentsData)
                                              if (overLimit.contains(
                                                student.id,
                                              ))
                                                student.data.name,
                                          ];
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(
                                              context,
                                            ).showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  'Nothing was logged. No '
                                                  'sessions left for: '
                                                  '${names.join(', ')}. Ask an '
                                                  'admin to allocate more.',
                                                ),
                                              ),
                                            );
                                            setState(() {
                                              refreshNonce += 1;
                                            });
                                          }
                                          return;
                                        }
                                        studentAttendanceStore.markStale();
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Attendance updated successfully!',
                                              ),
                                            ),
                                          );
                                          setState(() {
                                            refreshNonce += 1;
                                          });
                                        }
                                      },
                              ),
                              const SizedBox(width: 12),
                              AxisButton.text(
                                width: 220,
                                label:
                                    'Delete Session (${selectedStudentIds.length})',
                                icon: Icons.playlist_remove,
                                onPressed: !canDeleteSelected
                                    ? null
                                    : () async {
                                        final confirmed = await showDialog<bool>(
                                          context: context,
                                          builder: (_) => ConfirmationDialog(
                                            confirmationMsg:
                                                'Remove the latest session on this date for ${selectedStudentIds.length} selected student(s)? This cannot be undone.',
                                          ),
                                        );
                                        if (confirmed != true) return;
                                        // Only this date's sessions are
                                        // rewritten, inside a transaction, so
                                        // sessions logged meanwhile (or on
                                        // other dates) are never clobbered.
                                        final classRef = firestore
                                            .collection('classes')
                                            .doc(widget.classId);
                                        final bool
                                        deleted = await firestore.runTransaction((
                                          transaction,
                                        ) async {
                                          final classData = ClassData.fromJson(
                                            (await transaction.get(
                                              classRef,
                                            )).data()!,
                                          );
                                          final sessionKeysForDate =
                                              classData.attendance.keys
                                                  .where(
                                                    (key) =>
                                                        attendanceKeyMatchesDate(
                                                          key,
                                                          date,
                                                        ),
                                                  )
                                                  .toList()
                                                ..sort(
                                                  (a, b) =>
                                                      compareAttendanceKeys(
                                                        b,
                                                        a,
                                                      ),
                                                );
                                          final updatedSessions = {
                                            for (final key
                                                in sessionKeysForDate)
                                              key:
                                                  Map<
                                                    String,
                                                    AttendanceType
                                                  >.from(
                                                    classData.attendance[key]!,
                                                  ),
                                          };

                                          for (final studentId
                                              in selectedStudentIds) {
                                            final sessionKey =
                                                _latestPresentSessionKeyForStudent(
                                                  attendance: updatedSessions,
                                                  sessionKeys:
                                                      sessionKeysForDate,
                                                  studentId: studentId,
                                                );
                                            if (sessionKey == null) {
                                              return false;
                                            }
                                            updatedSessions[sessionKey]![studentId] =
                                                AttendanceType.absent;
                                          }

                                          transaction.update(classRef, {
                                            for (final MapEntry(
                                                  :key,
                                                  :value,
                                                )
                                                in updatedSessions.entries)
                                              'attendance.$key':
                                                  value.values.any(
                                                    (status) =>
                                                        status.isPresent,
                                                  )
                                                  ? {
                                                      for (final e
                                                          in value.entries)
                                                        e.key: e.value.name,
                                                    }
                                                  : FieldValue.delete(),
                                          });
                                          return true;
                                        });
                                        if (!deleted) {
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(
                                              context,
                                            ).showSnackBar(
                                              const SnackBar(
                                                content: Text(
                                                  'One or more selected students no longer has a session to delete.',
                                                ),
                                              ),
                                            );
                                          }
                                          return;
                                        }
                                        studentAttendanceStore.markStale();
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Attendance updated successfully!',
                                              ),
                                            ),
                                          );
                                          setState(() {
                                            refreshNonce += 1;
                                          });
                                        }
                                      },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  static String _balanceLabel(SessionBalance balance) {
    final carried = balance.carriedIn > 0
        ? ' (${balance.carriedIn} carried over)'
        : '';
    return '${max(0, balance.remaining)} of ${balance.available}$carried';
  }

  String _blockedReason(SessionBalance balance) {
    if (balance.available == 0) {
      return 'No sessions allocated for $termName. Ask an admin to allocate '
          'sessions.';
    }
    if (balance.remaining <= 0) {
      final used = balance.available == 1
          ? 'The only session'
          : 'All ${balance.available} sessions';
      return '$used for $termName used. Ask an admin to allocate more.';
    }
    return 'Marking this lesson would overdraw sessions already used in a '
        'later term.';
  }
}

/// A student's name, greyed out with the reason beside it when they cannot
/// be marked present.
/// Blocked students are dimmer than the normal rows (body2 is white at 40%)
/// so they read as greyed out on the dark theme; the reason stays legible.
final Color attendanceBlockedTextColor = AxisColors.white50.withValues(
  alpha: 0.18,
);
final Color attendanceBlockedReasonColor = AxisColors.white50.withValues(
  alpha: 0.5,
);

class _StudentNameCell extends StatelessWidget {
  const _StudentNameCell({required this.name, required this.blockedReason});

  final String name;
  final String? blockedReason;

  @override
  Widget build(BuildContext context) {
    final reason = blockedReason;
    if (reason == null) return Text(name, style: body2);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(name, style: body2.copyWith(color: attendanceBlockedTextColor)),
        const SizedBox(width: 10),
        Icon(Icons.block, size: 14, color: attendanceBlockedReasonColor),
        const SizedBox(width: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Text(
            reason,
            style: caption.copyWith(
              color: attendanceBlockedReasonColor,
              fontStyle: FontStyle.italic,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 2,
          ),
        ),
      ],
    );
  }
}
