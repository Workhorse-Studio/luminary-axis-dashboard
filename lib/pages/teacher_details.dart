part of axis_dashboard;

/// Everything the Teacher Details page shows, loaded for one teacher: their
/// classes (now or before), those classes' students and the allocations.
class TeacherDetailsData {
  final String teacherId;
  final TeacherData teacher;
  final int priorSessionCount;
  final GlobalState globalState;
  final Map<String, ClassData> classes;
  final Map<String, StudentData> students;
  final Map<String, TermAllocation> allocations;
  final Map<String, List<String>> sessionKeysByClass;

  TeacherDetailsData({
    required this.teacherId,
    required this.teacher,
    required this.priorSessionCount,
    required this.globalState,
    required this.classes,
    required this.students,
    required this.allocations,
    required this.sessionKeysByClass,
  });

  /// Loads one teacher's page.
  ///
  /// What other pages have just read (the shared [dashboardCache]: staff,
  /// classes, assignment history, students) is used as it is; only what is
  /// missing is read, and reads that do not depend on each other run side by
  /// side. Opened from the Teachers page after the Dashboard, the only reads
  /// are the term allocations, which Term Details changes.
  static Future<TeacherDetailsData> load(String teacherId) async {
    final stateFuture = dashboardCache.globalState.get();
    // Allocations change in Term Details, so they are always read afresh.
    final allocationsFuture = dashboardCache.allocations.get(force: true);
    final cachedStaff = dashboardCache.staff.fresh;
    final cachedClasses = dashboardCache.classes.fresh;
    final cachedAssignments = dashboardCache.assignmentsByClass.fresh;
    final cachedStudents = dashboardCache.students.fresh;

    // The teacher, and every class they have been assigned (now or before).
    final cachedTeacher = cachedStaff?[teacherId];
    final (teacherJson, everAssigned) = await (
      cachedTeacher != null
          ? Future<JSON?>.value(cachedTeacher)
          : firestoreRead(
              () =>
                  firestore.collection('users').doc(teacherId).get(serverRead),
            ).then((doc) => doc.data()),
      cachedAssignments != null
          ? Future<Set<String>>.value({
              for (final MapEntry(key: classId, value: history)
                  in cachedAssignments.entries)
                if (history.any((a) => a.teacherId == teacherId)) classId,
            })
          : firestoreRead(
              () => classRosterRepository.classIdsEverAssignedTo(teacherId),
            ),
    ).wait;
    if (teacherJson == null) {
      throw StateError('Teacher $teacherId does not exist.');
    }
    final teacher = TeacherData.fromJson(teacherJson);
    final classIds = {...teacher.classIds, ...everAssigned};

    // Those classes and their assignment history.
    final missingClassIds = cachedClasses == null
        ? classIds
        : classIds.where((id) => !cachedClasses.containsKey(id)).toSet();
    final (classJson, assignments) = await (
      missingClassIds.isEmpty
          ? Future<Map<String, JSON>>.value(const {})
          : documentsByIds('classes', missingClassIds),
      cachedAssignments != null
          ? Future<Map<String, List<ClassTeacherAssignment>>>.value({
              for (final id in classIds) id: ?cachedAssignments[id],
            })
          : firestoreRead(
              () => classRosterRepository.assignmentsForClasses(classIds),
            ),
    ).wait;
    final classes = <String, ClassData>{
      for (final id in classIds) id: ?cachedClasses?[id],
      for (final MapEntry(key: id, value: json) in classJson.entries)
        id: ClassData.fromJson(json),
    };
    final sessionKeysByClass = teacherSessionKeysByClass(
      teacherId: teacherId,
      currentClassIds: teacher.classIds.toSet(),
      classes: classes,
      assignmentsByClass: assignments,
    );

    // The students of the classes they taught, with the term and allocations.
    final studentIds = <String>{
      for (final classId in sessionKeysByClass.keys) ...[
        ...?classes[classId]?.studentIds,
        for (final marks
            in classes[classId]?.attendance.values ??
                const <Map<String, AttendanceType>>[])
          ...marks.keys,
      ],
    };
    final missingStudentIds = cachedStudents == null
        ? studentIds
        : studentIds.where((id) => !cachedStudents.containsKey(id)).toSet();
    final (studentJson, globalState, allocations) = await (
      missingStudentIds.isEmpty
          ? Future<Map<String, JSON>>.value(const {})
          : documentsByIds('users', missingStudentIds),
      stateFuture,
      allocationsFuture,
    ).wait;
    final students = <String, StudentData>{};
    void addStudent(String id, JSON json) {
      try {
        students[id] = StudentData.fromJson(json);
      } catch (error) {
        debugPrint('Skipping student $id with an unreadable profile: $error');
      }
    }

    for (final id in studentIds) {
      if (cachedStudents?[id] case final json?) addStudent(id, json);
    }
    for (final MapEntry(key: id, value: json) in studentJson.entries) {
      addStudent(id, json);
    }
    return TeacherDetailsData(
      teacherId: teacherId,
      teacher: teacher,
      priorSessionCount:
          (teacherJson['priorSessionCount'] as num?)?.toInt() ?? 0,
      globalState: globalState,
      classes: classes,
      students: students,
      allocations: allocations,
      sessionKeysByClass: sessionKeysByClass,
    );
  }

  /// The months the range selector offers (worked out once): from the first lesson this
  /// teacher taught (or the first term) to this month.
  late final List<MonthKey> selectableMonths = _selectableMonths();

  List<MonthKey> _selectableMonths() {
    final current = MonthKey.of(DateTime.now());
    MonthKey? first;
    for (final keys in sessionKeysByClass.values) {
      for (final key in keys) {
        final month = MonthKey.of(attendanceKeyToDateTime(key));
        if (first == null || month.compareTo(first) < 0) first = month;
      }
    }
    if (first == null && globalState.terms.isNotEmpty) {
      first = MonthKey.of(globalState.terms.first.startDay);
    }
    final start = first ?? current;
    return monthsBetween(
      start.compareTo(current) > 0 ? current : start,
      current,
    );
  }
}

/// A full page about one teacher: their details, then tabs of session counts
/// and attendance for the chosen months.
class TeacherDetailsPage extends StatefulWidget {
  final String teacherId;
  final int? initialTermIndex;

  const TeacherDetailsPage({
    required this.teacherId,
    this.initialTermIndex,
    super.key,
  });

  @override
  State<TeacherDetailsPage> createState() => TeacherDetailsPageState();
}

class TeacherDetailsPageState extends State<TeacherDetailsPage> {
  late Future<TeacherDetailsData> _future = TeacherDetailsData.load(
    widget.teacherId,
  );
  MonthKey? _from;
  MonthKey? _to;

  void _reload() => setState(() {
    _future = TeacherDetailsData.load(widget.teacherId);
  });

  /// Defaults to the months of the term the Teachers page was showing.
  void _initRange(TeacherDetailsData data) {
    if (_from != null) return;
    final months = data.selectableMonths;
    final terms = data.globalState.terms;
    final termIndex =
        widget.initialTermIndex ??
        (terms.isEmpty
            ? null
            : monthKeyToTermIndex(
                data.globalState,
                DateTime.now().toTimestampStringShort(),
              ));
    if (termIndex == null || termIndex >= terms.length) {
      _from = _to = months.last;
      return;
    }
    final term = terms[termIndex];
    MonthKey clamp(MonthKey month) => month.compareTo(months.first) < 0
        ? months.first
        : (month.compareTo(months.last) > 0 ? months.last : month);
    _from = clamp(MonthKey.of(term.startDay));
    _to = clamp(
      term.hasEndDateSet
          ? MonthKey.of(term.endDay.subtract(const Duration(days: 1)))
          : months.last,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AxisColors.blackPurple50,
      appBar: AppBar(
        leading: BackButton(
          key: const ValueKey('teacher-details-back'),
          color: AxisColors.lilacPurple20,
          // Opened from a link or a refresh there may be nothing to go back
          // to: the Teachers page is the page above this one.
          onPressed: () async {
            final navigator = Navigator.of(context);
            if (!await navigator.maybePop()) {
              navigator.pushReplacementNamed(Routes.teachers.slug);
            }
          },
        ),
        title: Text('Teacher Details', style: appBarTitle),
        actions: [
          IconButton(
            tooltip: 'Reload',
            icon: const Icon(Icons.refresh),
            onPressed: _reload,
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: FutureBuilder<TeacherDetailsData>(
        future: _future,
        builder: (context, snapshot) {
          final Widget child;
          if (snapshot.hasData) {
            final data = snapshot.data!;
            _initRange(data);
            child = _buildLoaded(data);
          } else if (snapshot.hasError) {
            child = Align(
              alignment: Alignment.topLeft,
              child: AxisLoadError(
                message: 'This teacher could not be loaded.',
                error: snapshot.error,
                onRetry: _reload,
              ),
            );
          } else {
            child = const Padding(
              padding: EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AxisShimmer(
                    child: Row(
                      children: [
                        AxisSkeletonBox(width: 280, height: 28),
                        SizedBox(width: 24),
                        AxisSkeletonBox(width: 120, height: 60),
                        SizedBox(width: 12),
                        AxisSkeletonBox(width: 120, height: 60),
                        SizedBox(width: 12),
                        AxisSkeletonBox(width: 120, height: 60),
                      ],
                    ),
                  ),
                  SizedBox(height: 24),
                  Expanded(child: AxisTableSkeleton()),
                ],
              ),
            );
          }
          return AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: KeyedSubtree(
              key: ValueKey(snapshot.hasData ? 'loaded' : 'loading'),
              child: child,
            ),
          );
        },
      ),
    );
  }

  Widget _buildLoaded(TeacherDetailsData data) {
    final months = data.selectableMonths;
    final from = _from!, to = _to!;
    final start = from.start, endExclusive = to.end;
    final terms = data.globalState.terms;
    final termIndex = terms.isEmpty
        ? null
        : (widget.initialTermIndex ??
                  monthKeyToTermIndex(
                    data.globalState,
                    DateTime.now().toTimestampStringShort(),
                  ))
              .clamp(0, terms.length - 1);
    final totals = teacherSessionTotals(
      sessionKeysByClass: data.sessionKeysByClass,
      classes: data.classes,
      globalState: data.globalState,
      termIndex: termIndex ?? 0,
      priorSessionCount: data.priorSessionCount,
    );
    final currentClasses = [
      for (final id in data.teacher.classIds)
        if (data.classes[id] != null) data.classes[id]!.name,
    ]..sort();

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 260, maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data.teacher.name,
                      key: const ValueKey('teacher-details-name'),
                      style: heading2,
                    ),
                    const SizedBox(height: 4),
                    Text(data.teacher.email, style: caption),
                    if (data.teacher.agencyName.isNotEmpty &&
                        data.teacher.agencyName != data.teacher.name)
                      Text(
                        'Agency: ${data.teacher.agencyName}',
                        style: caption,
                      ),
                    const SizedBox(height: 4),
                    Text(
                      currentClasses.isEmpty
                          ? 'No current classes'
                          : 'Classes: ${currentClasses.join(', ')}',
                      style: caption,
                    ),
                  ],
                ),
              ),
              _StatTile(
                label: 'Classes taught',
                value: '${currentClasses.length}',
              ),
              _StatTile(label: 'Sessions all-time', value: '${totals.allTime}'),
              if (termIndex != null)
                _StatTile(
                  label: 'Sessions ${terms[termIndex].termName}',
                  value: '${totals.term}',
                ),
              _StatTile(label: 'Sessions this month', value: '${totals.month}'),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: DefaultTabController(
              length: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TabBar(
                          isScrollable: true,
                          tabAlignment: TabAlignment.start,
                          labelColor: AxisColors.lilacPurple20,
                          unselectedLabelColor: AxisColors.blackPurple20,
                          indicatorColor: AxisColors.lilacPurple20,
                          dividerColor: Colors.transparent,
                          labelStyle: body2.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                          unselectedLabelStyle: body2,
                          tabs: const [
                            Tab(text: 'Session Counts'),
                            Tab(text: 'Attendance Sheets'),
                          ],
                        ),
                      ),
                      _MonthRangeSelector(
                        months: months,
                        from: from,
                        to: to,
                        onChanged: (newFrom, newTo) => setState(() {
                          _from = newFrom;
                          _to = newTo;
                        }),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: TabBarView(
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        _SessionCountsTab(
                          key: ValueKey('counts-${from.id}-${to.id}'),
                          data: data,
                          from: start,
                          toExclusive: endExclusive,
                        ),
                        _AttendanceSheetsTab(
                          key: ValueKey('attendance-${from.id}-${to.id}'),
                          data: data,
                          firstMonth: from,
                          lastMonth: to,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  const _StatTile({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Container(
    width: 150,
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    decoration: BoxDecoration(
      border: Border.all(
        color: AxisColors.blackPurple20.withValues(alpha: 0.45),
      ),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: caption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 4),
        Text(value, style: heading3),
      ],
    ),
  );
}

/// "From" and "To" month pickers. Picking a start after the end moves the
/// end with it, and the other way round.
class _MonthRangeSelector extends StatelessWidget {
  final List<MonthKey> months;
  final MonthKey from;
  final MonthKey to;
  final void Function(MonthKey from, MonthKey to) onChanged;

  const _MonthRangeSelector({
    required this.months,
    required this.from,
    required this.to,
    required this.onChanged,
  });

  Widget _picker(
    String key,
    String label,
    MonthKey value,
    ValueChanged<MonthKey> onPicked,
  ) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(label, style: caption),
      const SizedBox(width: 8),
      DropdownButton<MonthKey>(
        key: ValueKey(key),
        value: value,
        dropdownColor: AxisColors.blackPurple30,
        style: body2,
        underline: const SizedBox(),
        items: [
          for (final month in months)
            DropdownMenuItem(value: month, child: Text(month.label)),
        ],
        onChanged: (month) {
          if (month != null) onPicked(month);
        },
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.date_range, size: 18, color: AxisColors.blackPurple20),
      const SizedBox(width: 8),
      _picker(
        'teacher-range-from',
        'From',
        from,
        (month) => onChanged(month, to.compareTo(month) < 0 ? month : to),
      ),
      const SizedBox(width: 16),
      _picker(
        'teacher-range-to',
        'To',
        to,
        (month) => onChanged(from.compareTo(month) > 0 ? month : from, month),
      ),
    ],
  );
}

/// The filters both tabs share: classes, levels and a search.
mixin _TeacherTableFilters<T extends StatefulWidget> on State<T> {
  final TextEditingController search = TextEditingController();
  Set<String> classFilter = <String>{};
  Set<StudentLevel?> levelFilter = <StudentLevel?>{};
  String query = '';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  bool matches({
    required String classId,
    required StudentLevel? level,
    required String studentName,
    required String className,
  }) {
    final text = query.trim().toLowerCase();
    return (classFilter.isEmpty || classFilter.contains(classId)) &&
        termLevelFilterMatches(level, levelFilter) &&
        (text.isEmpty ||
            studentName.toLowerCase().contains(text) ||
            className.toLowerCase().contains(text));
  }

  List<Widget> filterControls(TeacherDetailsData data, String prefix) {
    final classOptions = [
      for (final id in data.sessionKeysByClass.keys)
        if (data.classes[id] != null) (id, data.classes[id]!.name),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    return [
      AxisMultiSelectMenu(
        menuKey: '$prefix-class-filter',
        emptyLabel: 'All classes',
        options: classOptions,
        selected: classFilter,
        onChanged: (value) => setState(() => classFilter = value),
      ),
      LevelFilterMenu(
        selected: levelFilter,
        onChanged: (value) => setState(() => levelFilter = value),
      ),
    ];
  }

  String get filterSummary => [
    if (classFilter.isNotEmpty) '${classFilter.length} class filter(s)',
    if (levelFilter.isNotEmpty) 'Levels: ${termLevelFilterLabel(levelFilter)}',
    if (query.trim().isNotEmpty) 'Search: "${query.trim()}"',
  ].join('; ');
}

class _SessionCountsTab extends StatefulWidget {
  final TeacherDetailsData data;
  final DateTime from;
  final DateTime toExclusive;

  const _SessionCountsTab({
    required this.data,
    required this.from,
    required this.toExclusive,
    super.key,
  });

  @override
  State<_SessionCountsTab> createState() => _SessionCountsTabState();
}

class _SessionCountsTabState extends State<_SessionCountsTab>
    with _TeacherTableFilters, AutomaticKeepAliveClientMixin {
  late final List<StudentSessionCountRow> _rows = buildStudentSessionCounts(
    sessionKeysByClass: widget.data.sessionKeysByClass,
    classes: widget.data.classes,
    students: widget.data.students,
    globalState: widget.data.globalState,
    allocationsByTerm: widget.data.allocations,
    from: widget.from,
    toExclusive: widget.toExclusive,
  );

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final rows = [
      for (final row in _rows)
        if (matches(
          classId: row.classId,
          level: row.level,
          studentName: row.studentName,
          className: row.className,
        ))
          row,
    ];
    final taught = rows.fold(0, (total, row) => total + row.sessionsTaught);
    return AxisDataTable(
      tableKey: 'session-counts',
      fixedLeftColumns: 2,
      columns: const [
        AxisTableColumn('Student Name', width: 240),
        AxisTableColumn('Class', width: 200),
        AxisTableColumn('Level', width: 110),
        AxisTableColumn('Initial Count', width: 130, numeric: true),
        AxisTableColumn('Final Count', width: 130, numeric: true),
        AxisTableColumn('Sessions Taught', width: 150, numeric: true),
      ],
      rowCount: rows.length,
      rowKey: (index) => '${rows[index].studentId}-${rows[index].classId}',
      toolbarControls: [
        ...filterControls(widget.data, 'counts'),
        Text(
          '${rows.length} students · $taught sessions taught',
          key: const ValueKey('session-counts-summary'),
          style: caption,
        ),
      ],
      searchController: search,
      searchHint: 'Search student or class',
      onSearchChanged: (value) => setState(() => query = value),
      emptyMessage: _rows.isEmpty
          ? 'No students in these months.'
          : 'No students match the filters.',
      cellBuilder: (context, index, column) {
        final row = rows[index];
        return switch (column) {
          0 => Text.rich(
            TextSpan(
              text: row.studentName,
              children: [
                if (row.withdrawn)
                  TextSpan(text: '  withdrawn', style: caption),
              ],
            ),
            style: body2,
            overflow: TextOverflow.ellipsis,
          ),
          1 => Text(
            row.className,
            style: body2,
            overflow: TextOverflow.ellipsis,
          ),
          2 => Text(row.level?.label ?? '–', style: body2),
          3 => Text('${row.initialCount}', style: body2),
          4 => Text('${row.finalCount}', style: body2),
          _ => Text('${row.sessionsTaught}', style: body2),
        };
      },
    );
  }
}

class _AttendanceSheetsTab extends StatefulWidget {
  final TeacherDetailsData data;
  final MonthKey firstMonth;
  final MonthKey lastMonth;

  const _AttendanceSheetsTab({
    required this.data,
    required this.firstMonth,
    required this.lastMonth,
    super.key,
  });

  @override
  State<_AttendanceSheetsTab> createState() => _AttendanceSheetsTabState();
}

class _AttendanceSheetsTabState extends State<_AttendanceSheetsTab>
    with _TeacherTableFilters, AutomaticKeepAliveClientMixin {
  late final AttendanceSheet _sheet = buildAttendanceSheet(
    sessionKeysByClass: widget.data.sessionKeysByClass,
    classes: widget.data.classes,
    students: widget.data.students,
    from: widget.firstMonth.start,
    toExclusive: widget.lastMonth.end,
  );
  bool _exporting = false;

  @override
  bool get wantKeepAlive => true;

  AttendanceSheet get _visible => _sheet.where(
    (row) => matches(
      classId: row.classId,
      level: row.level,
      studentName: row.studentName,
      className: row.className,
    ),
  );

  Future<void> _export(String format) async {
    final sheet = _visible;
    final info = AttendanceSheetExportInfo(
      teacherName: widget.data.teacher.name,
      firstMonth: widget.firstMonth,
      lastMonth: widget.lastMonth,
      exportedAt: DateTime.now(),
      filters: filterSummary,
    );
    setState(() => _exporting = true);
    try {
      switch (format) {
        case 'xlsx':
          downloadBytes(
            attendanceSheetToXlsx(sheet, info),
            '${info.fileStem}.xlsx',
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          );
        case 'pdf':
          downloadBytes(
            await attendanceSheetToPdf(sheet, info),
            '${info.fileStem}.pdf',
            'application/pdf',
          );
        case 'png':
          downloadBytes(
            await attendanceSheetToPng(sheet, info),
            '${info.fileStem}.png',
            'image/png',
          );
      }
    } catch (error, stackTrace) {
      debugPrint('Attendance export failed: $error\n$stackTrace');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Export failed. Please try again.')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final sheet = _visible;
    final days = sheet.days;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            for (final type in const [
              AttendanceType.presentPhysical,
              AttendanceType.presentOnline,
              AttendanceType.presentRecording,
              AttendanceType.absent,
            ])
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: Color(attendanceColorValue(type)),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(attendanceTypeLabel(type), style: caption),
                ],
              ),
            Text(
              'A number is the lessons attended that day.',
              style: caption,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: AxisDataTable(
            tableKey: 'attendance-sheet',
            fixedLeftColumns: 2,
            dataRowHeight: 44,
            columns: [
              const AxisTableColumn('Student Name', width: 220),
              const AxisTableColumn('Class', width: 180),
              const AxisTableColumn('Level', width: 100),
              for (final day in days)
                // DD/MM, as in the exports; the table widens a column to
                // its whole header if need be.
                AxisTableColumn(attendanceSheetDayLabel(day), width: 96),
            ],
            rowCount: sheet.rows.length,
            rowKey: (index) =>
                '${sheet.rows[index].studentId}-${sheet.rows[index].classId}',
            toolbarControls: [
              ...filterControls(widget.data, 'attendance'),
              PopupMenuButton<String>(
                key: const ValueKey('attendance-export'),
                enabled: !_exporting && sheet.rows.isNotEmpty,
                tooltip: 'Export for auditing',
                color: AxisColors.blackPurple30,
                onSelected: _export,
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: 'xlsx',
                    child: Text('Excel (.xlsx), with colours', style: body2),
                  ),
                  PopupMenuItem(
                    value: 'pdf',
                    child: Text('PDF', style: body2),
                  ),
                  PopupMenuItem(
                    value: 'png',
                    child: Text('Image (.png)', style: body2),
                  ),
                ],
                child: Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: AxisColors.blackPurple30.withValues(alpha: 0.8),
                    ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _exporting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.download,
                              size: 18,
                              color: AxisColors.lilacPurple20,
                            ),
                      const SizedBox(width: 8),
                      Text('Export', style: body2),
                    ],
                  ),
                ),
              ),
            ],
            searchController: search,
            searchHint: 'Search student or class',
            onSearchChanged: (value) => setState(() => query = value),
            emptyMessage: _sheet.rows.isEmpty
                ? 'No attendance in these months.'
                : 'No students match the filters.',
            cellColor: (row, column) {
              if (column < 3) return null;
              final cell = sheet.rows[row].cells[days[column - 3]];
              return cell == null
                  ? null
                  : Color(attendanceColorValue(cell.status));
            },
            cellBuilder: (context, index, column) {
              final row = sheet.rows[index];
              switch (column) {
                case 0:
                  return Text(
                    row.studentName,
                    style: body2,
                    overflow: TextOverflow.ellipsis,
                  );
                case 1:
                  return Text(
                    row.className,
                    style: body2,
                    overflow: TextOverflow.ellipsis,
                  );
                case 2:
                  return Text(row.level?.label ?? '–', style: body2);
              }
              final cell = row.cells[days[column - 3]];
              if (cell == null) return const SizedBox.shrink();
              return Tooltip(
                message: cell.description,
                child: SizedBox.expand(
                  child: Center(
                    child: Text(
                      cell.text,
                      style: body2.copyWith(
                        color: const Color(attendanceTextColorValue),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
