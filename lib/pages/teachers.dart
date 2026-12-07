part of axis_dashboard;

/// Every teacher's sessions in a table: a frozen name column, totals, then
/// one column per month. A teacher's name opens [TeacherDetailsPage].
class TeachersPage extends StatefulWidget {
  const TeachersPage({super.key});

  @override
  State<StatefulWidget> createState() => TeachersPageState();
}

typedef _TeachersData = ({
  GlobalState globalState,
  Map<String, JSON> staff,
  Map<String, ClassData> classes,
  Map<String, List<ClassTeacherAssignment>> assignmentsByClass,
});

class TeachersPageState extends State<TeachersPage> {
  _TeachersData? _data;
  Object? _error;
  int? currentTermIndex;
  final TextEditingController _search = TextEditingController();
  String _query = '';

  /// The overview for the data and term it was built for, so a rebuild
  /// (typing in the search) does not recount every class.
  ({
    _TeachersData data,
    int term,
    ({List<TeacherOverviewRow> rows, List<MonthKey> months}) overview,
  })?
  _overview;

  @override
  void initState() {
    super.initState();
    // Show what earlier pages already loaded, then refresh behind it.
    // Counts change as attendance is taken, so always reload.
    final cached = _fromCache();
    if (cached != null) _setData(cached);
    _load(force: true);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  _TeachersData? _fromCache() {
    final gs = dashboardCache.globalState.peek;
    final staff = dashboardCache.staff.peek;
    final classes = dashboardCache.classes.peek;
    final assignments = dashboardCache.assignmentsByClass.peek;
    if (gs == null || staff == null || classes == null || assignments == null) {
      return null;
    }
    return (
      globalState: gs,
      staff: staff,
      classes: classes,
      assignmentsByClass: assignments,
    );
  }

  Future<void> _load({bool force = false}) async {
    try {
      final results = await Future.wait<Object>([
        dashboardCache.globalState.get(force: force),
        dashboardCache.staff.get(force: force),
        dashboardCache.classes.get(force: force),
        dashboardCache.assignmentsByClass.get(force: force),
      ]);
      if (!mounted) return;
      setState(
        () => _setData((
          globalState: results[0] as GlobalState,
          staff: results[1] as Map<String, JSON>,
          classes: results[2] as Map<String, ClassData>,
          assignmentsByClass:
              results[3] as Map<String, List<ClassTeacherAssignment>>,
        )),
      );
    } catch (error, stackTrace) {
      debugPrint('Teachers failed to load: $error\n$stackTrace');
      if (mounted && _data == null) setState(() => _error = error);
    }
  }

  void _setData(_TeachersData data) {
    _data = data;
    currentTermIndex ??= monthKeyToTermIndex(
      data.globalState,
      DateTime.now().toTimestampStringShort(),
    );
  }

  ({List<TeacherOverviewRow> rows, List<MonthKey> months}) _overviewFor(
    _TeachersData data,
    int term,
  ) {
    final cached = _overview;
    if (cached != null && identical(cached.data, data) && cached.term == term) {
      return cached.overview;
    }
    final overview = buildTeacherOverview(
      staff: data.staff,
      classes: data.classes,
      assignmentsByClass: data.assignmentsByClass,
      globalState: data.globalState,
      termIndex: term,
    );
    _overview = (data: data, term: term, overview: overview);
    return overview;
  }

  /// Opens the teacher's own link, so a refresh there stays on them.
  void _openTeacher(TeacherOverviewRow row) {
    Navigator.of(context).pushNamed(
      teacherDetailsPath(row.teacherId, termIndex: currentTermIndex),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final terms = data?.globalState.terms ?? const <TermData>[];
    return Navbar(
      pageTitle: 'Teachers',
      actions: [
        if (data != null && terms.isNotEmpty)
          AxisDropdownButton<int>(
            key: const ValueKey('teachers-term'),
            width: termSelectorWidth(context, terms),
            entries: [
              for (var i = 0; i < terms.length; i++) (terms[i].termName, i),
            ],
            initialSelection: currentTermIndex,
            onSelected: (value) {
              if (value != null) setState(() => currentTermIndex = value);
            },
          ),
        IconButton(
          tooltip: 'Reload',
          icon: const Icon(Icons.refresh),
          onPressed: () => _load(force: true),
        ),
      ],
      body: (context) => Padding(
        padding: const EdgeInsets.all(20),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: switch ((data, _error)) {
            (null, final Object error) => Align(
              key: const ValueKey('teachers-error'),
              alignment: Alignment.topLeft,
              child: AxisLoadError(
                message: 'Teachers could not be loaded.',
                error: error,
                onRetry: () {
                  setState(() => _error = null);
                  _load(force: true);
                },
              ),
            ),
            (null, _) => const AxisTableSkeleton(columns: 8),
            (final _TeachersData data, _) => _buildTable(data),
          },
        ),
      ),
    );
  }

  Widget _buildTable(_TeachersData data) {
    if (data.globalState.terms.isEmpty) {
      return Center(child: Text('No terms have been set up.', style: body2));
    }
    final term = currentTermIndex!.clamp(0, data.globalState.terms.length - 1);
    final overview = _overviewFor(data, term);
    final query = _query.trim().toLowerCase();
    final rows = [
      for (final row in overview.rows)
        if (query.isEmpty || row.name.toLowerCase().contains(query)) row,
    ];
    // Newest month first after the totals, so this month needs no scrolling.
    final months = overview.months.reversed.toList();
    final termName = data.globalState.terms[term].termName;
    return AxisDataTable(
      key: const ValueKey('teachers-table'),
      tableKey: 'teachers',
      columns: [
        const AxisTableColumn('Teacher Name', width: 240),
        const AxisTableColumn('Classes Taught', width: 130, numeric: true),
        const AxisTableColumn('Sessions All-Time', width: 150, numeric: true),
        AxisTableColumn('Sessions $termName', width: 160, numeric: true),
        for (final month in months)
          AxisTableColumn(month.label, width: 110, numeric: true),
      ],
      rowCount: rows.length,
      rowKey: (index) => rows[index].teacherId,
      searchController: _search,
      searchHint: 'Search teachers',
      onSearchChanged: (value) => setState(() => _query = value),
      emptyMessage: _query.isEmpty
          ? 'No teachers found.'
          : 'No teachers match the search.',
      cellBuilder: (context, index, column) {
        final row = rows[index];
        return switch (column) {
          0 => AxisLinkText(
            key: ValueKey('teacher-link-${row.teacherId}'),
            text: row.name,
            onTap: () => _openTeacher(row),
          ),
          1 => Text('${row.classesTaught}', style: body2),
          2 => Text('${row.allTime}', style: body2),
          3 => Text('${row.term}', style: body2),
          _ => Text('${row.byMonth[months[column - 4]] ?? 0}', style: body2),
        };
      },
    );
  }
}

/// Wide enough for the longest term name in the term selector (its text,
/// the 20 px inset and the arrow), so no name is cut off ("2026 T…").
double termSelectorWidth(BuildContext context, List<TermData> terms) {
  var widest = 0.0;
  for (final term in terms) {
    final painter = TextPainter(
      text: TextSpan(text: term.termName, style: buttonLabel),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    widest = max(widest, painter.width);
    painter.dispose();
  }
  // Text padding (2 × 16) plus the trailing arrow (48) and a little slack.
  return max(140, (widest + 32 + 48 + 16).ceilToDouble());
}
