part of axis_dashboard;

class TermReportWidget extends StatefulWidget {
  final String teacherId;
  final int termIndex;

  const TermReportWidget({
    required this.teacherId,
    required this.termIndex,
    super.key,
  });

  @override
  State<StatefulWidget> createState() => TermReportWidgetState();
}

class TermReportWidgetState extends State<TermReportWidget> {
  final GenericCache<DocumentSnapshot<JSON>> studentCache = GenericCache(
    (studentId) async =>
        await firestore.collection('users').doc(studentId).get(),
  );
  late TeacherData teacherData;
  late GlobalState globalState;
  late TermAllocation allocData;
  final Map<String, ClassData> classes = {};

  /// The held session keys of each class credited to this teacher.
  Map<String, List<String>> sessionKeysByClass = {};
  ({int month, int term, int allTime}) totals = (
    month: 0,
    term: 0,
    allTime: 0,
  );

  /// Whether the date columns cover the whole term rather than this month.
  bool? wholeTerm;
  Future<int>? loaded;

  Future<int> load() async {
    globalState = GlobalState.fromJson(
      (await firestore.collection('global').doc('state').get()).data()!,
    );
    final teacherJson =
        (await firestore.collection('users').doc(widget.teacherId).get())
            .data()!;
    teacherData = TeacherData.fromJson(teacherJson);
    final assignmentsByClass = await classRosterRepository.assignmentsByClass();
    final classIds = {
      ...teacherData.classIds,
      for (final entry in assignmentsByClass.entries)
        if (entry.value.any((a) => a.teacherId == widget.teacherId)) entry.key,
    };
    for (final classId in classIds) {
      final json = (await firestore.collection('classes').doc(classId).get())
          .data();
      if (json != null) classes[classId] = ClassData.fromJson(json);
    }
    sessionKeysByClass = teacherSessionKeysByClass(
      teacherId: widget.teacherId,
      currentClassIds: teacherData.classIds.toSet(),
      classes: classes,
      assignmentsByClass: assignmentsByClass,
    );
    totals = teacherSessionTotals(
      sessionKeysByClass: sessionKeysByClass,
      classes: classes,
      globalState: globalState,
      termIndex: widget.termIndex,
      priorSessionCount:
          (teacherJson['priorSessionCount'] as num?)?.toInt() ?? 0,
    );
    final allocDoc = await firestore
        .collection('global')
        .doc('state')
        .collection('allocations')
        .doc(globalState.terms[widget.termIndex].termName)
        .get();
    allocData = (!allocDoc.exists || allocDoc.data() == null)
        ? TermAllocation(sessions: {})
        : TermAllocation.fromJson(allocDoc.data()!);
    // This month's dates only make sense while the term is running.
    wholeTerm ??=
        widget.termIndex !=
        monthKeyToTermIndex(
          globalState,
          DateTime.now().toTimestampStringShort(),
        );
    return 0;
  }

  bool _inTerm(String key) =>
      monthKeyToTermIndex(globalState, key) == widget.termIndex;

  bool _inThisMonth(String key) {
    final day = attendanceKeyToDateTime(key);
    final now = DateTime.now();
    return day.year == now.year && day.month == now.month;
  }

  String _dateLabel(String attendanceKey) {
    final parts = attendanceBaseDateKey(attendanceKey).split('-');
    return '${parts[0]}-${parts[1]} ${attendanceSessionLabel(attendanceKey)}';
  }

  Future<({List<DataRow> rows, String className, List<String> dates})>
  generateReportContent(String classId) async {
    final cd = classes[classId]!;
    final credited = sessionKeysByClass[classId] ?? const <String>[];
    final List<String> shownDates = [
      for (final key in credited)
        if (_inTerm(key) && (wholeTerm! || _inThisMonth(key))) key,
    ];
    // A student's balance is against every session of the class this term,
    // whoever taught it.
    final List<String> classTermDates = [
      for (final key in heldAttendanceKeys(cd))
        if (_inTerm(key)) key,
    ];

    // Students allocated sessions this term are listed even before they
    // attend one.
    final Set<String> studentIds = {
      for (final date in shownDates) ...cd.attendance[date]!.keys,
      for (final entry in (allocData.sessions[classId] ?? {}).entries)
        if (entry.value > 0) entry.key,
    };
    final students = <({String id, StudentData data})>[];
    for (final studentId in studentIds) {
      final json = (await studentCache.get(studentId)).data();
      if (json == null) continue;
      final data = StudentData.fromJson(json);
      // A withdrawn student's leftover allocation is not billed, so they are
      // only listed for sessions they actually have records for.
      if (data.withdrawn[classId] == true &&
          !classTermDates.any(
            (key) => cd.attendance[key]!.containsKey(studentId),
          )) {
        continue;
      }
      students.add((id: studentId, data: data));
    }
    students.sort(
      (a, b) => a.data.name.toLowerCase().compareTo(b.data.name.toLowerCase()),
    );

    final List<DataRow> rows = [];
    for (final student in students) {
      final int attendedSessions = classTermDates
          .where((key) => cd.attendance[key]![student.id]?.isPresent ?? false)
          .length;
      // Matches invoicing: only the allocation is billed, so an unallocated
      // student starts at 0 and attending shows as a negative balance.
      final int allocated = allocData.sessions[classId]?[student.id] ?? 0;
      final int initialCount = allocated < 0 ? 0 : allocated;
      final int finalCount = initialCount - attendedSessions;

      rows.add(
        DataRow(
          cells: [
            DataCell(Text(student.data.name, style: body2)),
            DataCell(Text(student.data.level?.label ?? '', style: body2)),
            for (final key in shownDates)
              DataCell(
                Text(
                  switch (cd.attendance[key]![student.id]) {
                    null => ' ',
                    final status when status.isPresent => _dateLabel(key),
                    _ => 'X',
                  },
                  style: body2,
                ),
              ),
            DataCell(Text('$initialCount', style: body2)),
            DataCell(Text('$finalCount', style: body2)),
          ],
        ),
      );
    }
    // Calendar month, like the teacher's monthly total, even where the month
    // straddles two terms.
    return (
      rows: rows,
      className:
          '${cd.name} · ${credited.where(_inThisMonth).length} this month · '
          '${credited.where(_inTerm).length} this term',
      dates: shownDates.map(_dateLabel).toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilderTemplate(
      future: loaded ??= load(),
      builder: (context, _) {
        return Padding(
          padding: const EdgeInsets.only(left: 40, right: 40),
          child: Column(
            children: [
              const SizedBox(height: 40),

              SizedBox(
                width: double.infinity,
                height: 110,
                child: Padding(
                  padding: const EdgeInsetsGeometry.only(left: 40),
                  child: Row(
                    children: [
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            teacherData.name,
                            style: heading1,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'This month: ${totals.month} · '
                            '${globalState.terms[widget.termIndex].termName}: '
                            '${totals.term} · All-time: ${totals.allTime}',
                            style: heading3,
                          ),
                        ],
                      ),
                      const Spacer(),
                      AxisButton.text(
                        width: 220,
                        label: wholeTerm!
                            ? 'Show This Month'
                            : 'Show Whole Term',
                        icon: Icons.date_range,
                        onPressed: () => setState(() {
                          wholeTerm = !wholeTerm!;
                        }),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.vertical,
                  child: Column(
                    children: [
                      for (final clId in sessionKeysByClass.keys) ...[
                        FutureBuilderTemplate(
                          key: ValueKey((clId, wholeTerm)),
                          future: generateReportContent(clId),
                          builder: (context, snapshot) => AxisCard(
                            header: snapshot.data!.className,
                            width: MediaQuery.of(context).size.width * 0.85,
                            height: null,
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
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
                                  for (final c in [
                                    'Name',
                                    'Level',
                                    ...snapshot.data!.dates,
                                    'Initial Count',
                                    'Final Count',
                                  ])
                                    DataColumn(
                                      columnWidth: IntrinsicColumnWidth(
                                        flex: 1,
                                      ),
                                      label: Text(
                                        c.toString(),
                                        style: body2.copyWith(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                ],
                                rows: snapshot.data!.rows,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 30),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        );
      },
    );
  }
}

/// The signed-in teacher's own term report: session dates per student and
/// session totals, with a term picker.
class TeacherSessionsView extends StatefulWidget {
  const TeacherSessionsView({super.key});

  @override
  State<StatefulWidget> createState() => TeacherSessionsViewState();
}

class TeacherSessionsViewState extends State<TeacherSessionsView> {
  List<TermData>? terms;
  int termIndex = 0;

  @override
  Widget build(BuildContext context) {
    return FutureBuilderTemplate(
      future: () async {
        if (terms == null) {
          final globalState = GlobalState.fromJson(
            (await firestore.collection('global').doc('state').get()).data()!,
          );
          terms = globalState.terms;
          termIndex = monthKeyToTermIndex(
            globalState,
            DateTime.now().toTimestampStringShort(),
          );
        }
        return terms!;
      }(),
      builder: (context, snapshot) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 80, top: 30),
            child: AxisDropdownButton<int>(
              width: 140,
              entries: [
                for (final (i, term) in snapshot.data!.indexed)
                  (term.termName, i),
              ],
              initialSelection: termIndex,
              onSelected: (value) => setState(() {
                if (value != null) termIndex = value;
              }),
            ),
          ),
          Expanded(
            child: TermReportWidget(
              key: ValueKey(termIndex),
              teacherId: auth.currentUser!.uid,
              termIndex: termIndex,
            ),
          ),
        ],
      ),
    );
  }
}
