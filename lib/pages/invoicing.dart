part of axis_dashboard;

/// Whether deleting an invoice should offer to tell the recipient to ignore
/// it: only for invoices that were sent and are still awaiting payment.
bool invoiceDeletionOffersCorrectionEmail(InvoiceStatus status) =>
    status == InvoiceStatus.pendingPayment ||
    status == InvoiceStatus.pendingLatePayment;

/// Whether an invoice may be mailed. Archived invoices are set aside, so they
/// are skipped by Send All and offer no Send button of their own.
bool invoiceIsSendable(InvoiceStatus status) => !status.isArchived;

/// Whether an invoice belongs in the billing dashboard. Archived invoices stay
/// out of the table until "Show Archived" asks for them.
bool invoiceVisibleInDashboard(
  InvoiceStatus status, {
  required bool showArchived,
}) => showArchived || !status.isArchived;

String invoiceDeletionPrompt(InvoiceStatus status) => switch (status) {
  _ when invoiceDeletionOffersCorrectionEmail(status) =>
    'This invoice has already been sent. Delete it, and email the recipient a '
        'correction notice?',
  InvoiceStatus.paymentReceived =>
    'This invoice has been paid. Deleting it removes the payment from Metrics. '
        'Delete it anyway?',
  _ => 'Are you sure you want to delete this invoice?',
};

enum _InvoiceDeleteChoice { delete, deleteAndNotify }

bool invoiceNameMatchesSearch(String name, String query) {
  final normalizedName = name.toLowerCase().trim();
  final normalizedQuery = query.toLowerCase().trim();
  if (normalizedQuery.isEmpty) return true;

  final nameTerms = normalizedName
      .split(RegExp(r'\s+'))
      .where((term) => term.isNotEmpty);
  final queryTerms = normalizedQuery
      .split(RegExp(r'\s+'))
      .where((term) => term.isNotEmpty);

  return queryTerms.every(
    (queryTerm) =>
        normalizedName.contains(queryTerm) ||
        nameTerms.any(
          (nameTerm) =>
              _invoiceSearchEditDistance(nameTerm, queryTerm) <=
              (queryTerm.length < 3 ? 0 : (queryTerm.length >= 7 ? 2 : 1)),
        ),
  );
}

int _invoiceSearchEditDistance(String left, String right) {
  if (left == right) return 0;
  if (left.isEmpty) return right.length;
  if (right.isEmpty) return left.length;

  var previous = List<int>.generate(right.length + 1, (index) => index);
  for (var leftIndex = 0; leftIndex < left.length; leftIndex++) {
    final current = List<int>.filled(right.length + 1, 0);
    current[0] = leftIndex + 1;
    for (var rightIndex = 0; rightIndex < right.length; rightIndex++) {
      final substitutionCost = left[leftIndex] == right[rightIndex] ? 0 : 1;
      current[rightIndex + 1] = min(
        min(current[rightIndex] + 1, previous[rightIndex + 1] + 1),
        previous[rightIndex] + substitutionCost,
      );
    }
    previous = current;
  }
  return previous.last;
}

class _InvoicePartyRow {
  final String id;
  final String name;
  final DocumentSnapshot<JSON> document;

  const _InvoicePartyRow({
    required this.id,
    required this.name,
    required this.document,
  });
}

class _StudentInvoiceProjection {
  final List<InvoiceTablePeriod> periods;
  final List<InvoiceDashboardRow> rows;

  const _StudentInvoiceProjection({
    required this.periods,
    required this.rows,
  });
}

class InvoicingPage extends StatefulWidget {
  const InvoicingPage({super.key});

  @override
  State<StatefulWidget> createState() => InvoicingPageState();
}

class InvoicingScrollableViewport extends StatelessWidget {
  final Widget header;
  final Widget table;

  const InvoicingScrollableViewport({
    required this.header,
    required this.table,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Column(
    children: [
      header,
      Expanded(
        child: SizedBox(
          key: const ValueKey('invoicing-table-viewport'),
          width: double.infinity,
          child: table,
        ),
      ),
    ],
  );
}

class InvoicingControlRow extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry padding;
  final MainAxisAlignment alignment;

  const InvoicingControlRow({
    required this.children,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    this.alignment = MainAxisAlignment.start,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: constraints.maxWidth),
          child: Row(
            mainAxisAlignment: alignment,
            children: [
              for (var index = 0; index < children.length; index++) ...[
                if (index > 0) const SizedBox(width: 12),
                children[index],
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class InvoicingActionBar extends StatelessWidget {
  final ScrollController controller;
  final List<Widget> actions;

  const InvoicingActionBar({
    required this.controller,
    required this.actions,
    super.key,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    child: LayoutBuilder(
      builder: (context, constraints) => Scrollbar(
        controller: controller,
        child: SingleChildScrollView(
          key: const ValueKey('invoicing-action-scroll'),
          controller: controller,
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: Row(
              key: const ValueKey('invoicing-action-row'),
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                for (var index = 0; index < actions.length; index++) ...[
                  if (index > 0) const SizedBox(width: 8),
                  actions[index],
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class InvoicingViewSelector extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;

  const InvoicingViewSelector({
    required this.value,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    key: const ValueKey('billing-view-selector'),
    child: AxisDropdownButton<int>(
      key: ValueKey('billing-view-dropdown-$value'),
      width: 230,
      initialSelection: value,
      entries: const [
        ('Students', 0),
        ('Teachers', 1),
      ],
      seaprateInitialSelectionEntry: false,
      onSelected: (nextValue) {
        if (nextValue != null && nextValue != value) onChanged(nextValue);
      },
    ),
  );
}

class InvoicingPageState extends State<InvoicingPage> {
  int currentTabIndex = 0;
  final TextEditingController searchController = TextEditingController();
  final ScrollController actionScrollController = ScrollController();
  final GenericCache<DocumentSnapshot<JSON>> studentCache = GenericCache(
    (studentId) async =>
        await firestore.collection('users').doc(studentId).get(),
  );
  final GenericCache<DocumentSnapshot<JSON>> teachersCache = GenericCache(
    (teacherId) async =>
        await firestore.collection('users').doc(teacherId).get(),
  );
  final GenericCache<DocumentSnapshot<JSON>> classesCache = GenericCache(
    (classId) async => await firestore.collection('classes').doc(classId).get(),
  );
  GlobalState? globalState;
  final GenericCache<DocumentSnapshot<JSON>> studentInvoicesCache =
      GenericCache(
        (invoiceId) async => firestore
            .collection('global')
            .doc('archives')
            .collection('invoices')
            .doc(invoiceId)
            .get(),
      );
  final GenericCache<DocumentSnapshot<JSON>> teachersInvoiceCache =
      GenericCache(
        (invoiceId) async => firestore
            .collection('global')
            .doc('archives')
            .collection('invoices')
            .doc(invoiceId)
            .get(),
      );

  /// The last teacher pay calculation, from Refresh Invoices.
  TeacherPayCalculation? _teacherPay;

  /// Sent teacher invoices whose amount no longer matches the calculation,
  /// by invoice ID. Sent invoices are never rewritten, so this is shown.
  final Map<String, String> _teacherInvoiceMismatches = {};
  final Map<String, String> classIdToTeacherNameMap = {};
  final Map<String, TextEditingController> studentRemarksControllers = {};
  final Map<String, Timer> studentRemarksSaveTimers = {};
  Future<Map<String, DocumentSnapshot<JSON>>>? _studentTabFuture;
  Future<Map<String, DocumentSnapshot<JSON>>>? _teacherTabFuture;
  Timer? _searchTimer;
  String _searchQuery = '';
  bool _submittingMailJob = false;
  InvoiceTableGrouping _studentGrouping = InvoiceTableGrouping.month;
  DateTimeRange? _studentDateRange;
  bool _includeManualInvoices = true;
  bool _showOnlyUnpaid = false;
  bool _showArchived = false;
  final List<InvoiceViewFilter> _invoiceFilters = [];
  final ValueNotifier<Set<String>> _selectedStudentIds = ValueNotifier(
    <String>{},
  );
  _StudentInvoiceProjection? _studentProjectionCache;

  int year = DateTime.now().year;
  String selectedTeacherMonthId =
      "${DateTime.now().month}-${DateTime.now().year}";

  @override
  void dispose() {
    searchController.dispose();
    actionScrollController.dispose();
    _selectedStudentIds.dispose();
    _searchTimer?.cancel();
    for (final controller in studentRemarksControllers.values) {
      controller.dispose();
    }
    for (final timer in studentRemarksSaveTimers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Navbar(
      pageTitle: 'Billings',
      actions: [
        IconButton(
          tooltip: 'Invoice mailing errors',
          onPressed: _showHistoricalMailIssuesDialog,
          icon: const Icon(Icons.error_outline),
        ),
      ],
      body: (context) => AxisControlTheme(
        child: InvoicingScrollableViewport(
          header: Column(
            children: [
              _buildDashboardActionRow(),
              if (currentTabIndex == 0) _buildStudentControls(),
            ],
          ),
          table: Align(
            alignment: Alignment.topLeft,
            child: currentTabIndex == 0
                ? generateTabView('student')
                : generateTabView('teacher'),
          ),
        ),
      ),
    );
  }

  Widget _buildDashboardActionRow() => InvoicingActionBar(
    controller: actionScrollController,
    actions: [
      InvoicingViewSelector(
        value: currentTabIndex,
        onChanged: (value) => setState(() => currentTabIndex = value),
      ),
      if (currentTabIndex == 1) _buildTeacherYearSelector(),
      if (currentTabIndex == 1) _buildTeacherMonthSelector(),
      AxisButton.text(
        key: const ValueKey('refresh-invoices'),
        icon: Icons.refresh,
        label: 'Refresh Invoices',
        onPressed: _refreshInvoices,
      ),
      AxisButton.text(
        key: const ValueKey('send-all-invoices'),
        icon: Icons.send_outlined,
        label: 'Send All',
        onPressed: !_submittingMailJob ? _sendAllInvoices : null,
      ),
      if (currentTabIndex == 0)
        ValueListenableBuilder<Set<String>>(
          valueListenable: _selectedStudentIds,
          builder: (context, selected, _) => AxisButton.text(
            key: const ValueKey('send-selected-invoices'),
            icon: Icons.forward_to_inbox_outlined,
            label: selected.isEmpty
                ? 'Send Selected'
                : 'Send Selected (${selected.length})',
            onPressed: !_submittingMailJob && selected.isNotEmpty
                ? _sendSelectedInvoices
                : null,
          ),
        ),
      AxisButton.text(
        key: const ValueKey('invoice-mail-reports'),
        icon: Icons.mark_email_read_outlined,
        label: 'Mail Reports',
        onPressed: () => showInvoiceMailReports(context),
      ),
      if (currentTabIndex == 0)
        AxisButton.text(
          key: const ValueKey('show-unpaid-invoices'),
          icon: _showOnlyUnpaid
              ? Icons.visibility_off_outlined
              : Icons.visibility_outlined,
          label: _showOnlyUnpaid ? 'Show All' : 'Show Unpaid',
          isHighlighted: _showOnlyUnpaid,
          onPressed: () => setState(
            () => _showOnlyUnpaid = !_showOnlyUnpaid,
          ),
        ),
      if (currentTabIndex == 0)
        AxisButton.text(
          key: const ValueKey('show-archived-invoices'),
          icon: _showArchived ? Icons.inventory_2 : Icons.inventory_2_outlined,
          label: _showArchived ? 'Hide Archived' : 'Show Archived',
          isHighlighted: _showArchived,
          onPressed: () => setState(() {
            _showArchived = !_showArchived;
            _invalidateStudentProjection();
          }),
        ),
      if (currentTabIndex == 0)
        AxisButton.text(
          key: const ValueKey('manual-invoice-open'),
          icon: Icons.note_add_outlined,
          label: 'Manual Invoice',
          onPressed: _showManualInvoiceDialog,
        ),
    ],
  );

  Widget _buildStudentControls() => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(
        bottom: BorderSide(
          color: AxisColors.blackPurple20.withValues(alpha: 0.35),
        ),
      ),
    ),
    child: InvoicingControlRow(
      key: const ValueKey('invoice-filter-row'),
      children: [
        ActionChip(
          key: const ValueKey('add-invoice-filter'),
          avatar: const Icon(Icons.add, size: 18),
          label: const Text('Add Filter'),
          onPressed: _showAddFilterDialog,
        ),
        for (var index = 0; index < _invoiceFilters.length; index++)
          InputChip(
            key: ValueKey('invoice-filter-chip-$index'),
            label: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(
                _filterDisplayLabel(_invoiceFilters[index]),
              ),
            ),
            onDeleted: () => setState(
              () => _invoiceFilters.removeAt(index),
            ),
          ),
      ],
    ),
  );

  List<Widget> _buildStudentTableControls() => [
    Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'By Month',
          style: body2.copyWith(
            color: _studentGrouping == InvoiceTableGrouping.month
                ? AxisColors.white50
                : body2.color,
          ),
        ),
        Switch(
          key: const ValueKey('invoice-grouping-toggle'),
          value: _studentGrouping == InvoiceTableGrouping.term,
          onChanged: (byTerm) => setState(() {
            _studentGrouping = byTerm
                ? InvoiceTableGrouping.term
                : InvoiceTableGrouping.month;
            _invalidateStudentProjection();
            _invoiceFilters.removeWhere(
              (filter) => filter.property == InvoiceFilterProperty.period,
            );
          }),
        ),
        Text(
          'By Term',
          style: body2.copyWith(
            color: _studentGrouping == InvoiceTableGrouping.term
                ? AxisColors.white50
                : body2.color,
          ),
        ),
      ],
    ),
    AxisButton.text(
      key: const ValueKey('invoice-date-range-button'),
      onPressed: _showDateRangeDialog,
      icon: Icons.calendar_month_outlined,
      label: _dateRangeLabel(_effectiveStudentDateRange),
    ),
    Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Checkbox(
          key: const ValueKey('include-manual-invoices'),
          value: _includeManualInvoices,
          onChanged: (value) => setState(() {
            _includeManualInvoices = value ?? false;
            _invalidateStudentProjection();
          }),
        ),
        Text('Include manual invoices', style: body2),
      ],
    ),
  ];

  Widget _buildTeacherYearSelector() => Row(
    key: const ValueKey('teacher-year-selector'),
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: 'Previous year',
        onPressed: () => setState(() {
          year--;
          syncSelectedTeacherMonthIdForYear();
        }),
        icon: const Icon(Icons.chevron_left),
      ),
      Text('$year', style: heading3),
      IconButton(
        tooltip: 'Next year',
        onPressed: DateTime.now().year > year
            ? () => setState(() {
                year++;
                syncSelectedTeacherMonthIdForYear();
              })
            : null,
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );

  /// The month teacher Send All mails.
  Widget _buildTeacherMonthSelector() {
    final monthId = selectedTeacherMonthIdForYear();
    return AxisDropdownButton<String>(
      key: ValueKey('teacher-month-selector-$monthId'),
      width: 230,
      entries: [
        for (final id in generateMonthIds().reversed)
          (formatMonthIdLabel(id), id),
      ],
      seaprateInitialSelectionEntry: false,
      initalLabel: formatMonthIdLabel(monthId),
      initialSelection: monthId,
      onSelected: (value) {
        if (value != null) setState(() => selectedTeacherMonthId = value);
      },
    );
  }

  Future<void> _refreshInvoices() async {
    try {
      var numUpdated = 0;
      if (currentTabIndex == 0) {
        globalState = GlobalState.fromJson(
          (await firestore.collection('global').doc('state').get()).data()!,
        );
        await studentCache.initAll(
          query: firestore
              .collection('users')
              .where('role', isEqualTo: 'student'),
          force: true,
        );
        await classesCache.initAll(
          collection: firestore.collection('classes'),
          force: true,
        );
        studentAttendanceStore.markStale();
        numUpdated = await studentAttendanceStore.run(
          globalState: globalState!,
          classesCache: classesCache,
          studentCache: studentCache,
        );
        await studentInvoicesCache.initAll(
          query: firestore
              .collection('global')
              .doc('archives')
              .collection('invoices')
              .where('invoiceType', isEqualTo: 'student'),
          force: true,
        );
        _invalidateStudentProjection();
        // FutureBuilder retains a completed (or failed) future. Replace it
        // after the refresh so a prior load error cannot keep the dashboard
        // on its error view despite a successful reconciliation.
        _studentTabFuture = Future<Map<String, DocumentSnapshot<JSON>>>.value(
          studentCache.registry,
        );
      } else {
        numUpdated = await fetchUpdatedTeacherInvoices();
        _teacherTabFuture = Future<Map<String, DocumentSnapshot<JSON>>>.value(
          teachersCache.registry,
        );
      }
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$numUpdated invoices were updated.')),
      );
    } catch (error, stackTrace) {
      debugPrint('Refresh Invoices failed: $error\n$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Invoice refresh failed. Please try again.'),
        ),
      );
    }
  }

  Widget generateTabView(String viewType) {
    return FutureBuilderTemplate(
      future: _tabFuture(viewType),
      loading: (_) => const Padding(
        padding: EdgeInsets.only(top: 12),
        child: AxisTableSkeleton(),
      ),
      builder: (context, _) {
        if (viewType == 'student') {
          return _buildStudentInvoiceTable();
        }
        final rows = _visibleTeacherRows();
        final theme = Theme.of(context);
        if (rows.isEmpty) {
          return Center(
            child: Text('No invoice entries found.', style: body2),
          );
        }
        final unmatched = _teacherPay?.unmatched ?? const [];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (unmatched.isNotEmpty)
              _buildUnmatchedTeacherPayBanner(unmatched),
            Expanded(child: _buildTeacherTable(theme, rows, viewType)),
          ],
        );
      },
    );
  }

  Widget _buildUnmatchedTeacherPayBanner(List<UnmatchedTeacherPayLine> lines) {
    final sessions = lines.fold(0, (total, line) => total + line.sessions);
    return Padding(
      key: const ValueKey('teacher-pay-unmatched-banner'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded, color: Colors.amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${lines.length} student invoice '
              '${lines.length == 1 ? 'line or lesson' : 'lines or lessons'} '
              '($sessions ${sessions == 1 ? 'session' : 'sessions'}) could '
              'not be credited to a teacher, so no one is paid for them yet.',
              style: body2,
            ),
          ),
          AxisButton.text(
            key: const ValueKey('teacher-pay-unmatched-details'),
            label: 'Details',
            onPressed: () => showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                backgroundColor: AxisColors.blackPurple30,
                title: Text('Uncredited lines and lessons', style: heading2),
                content: SizedBox(
                  width: 720,
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final line in lines)
                        ListTile(
                          dense: true,
                          title: Text(
                            line.invoiceId.isEmpty
                                ? 'Lesson · ${formatMonthIdLabel(line.monthId)}'
                                : '${line.studentName} · ${line.invoiceId} · '
                                      '${formatMonthIdLabel(line.monthId)}',
                            style: body2,
                          ),
                          subtitle: Text(
                            '"${line.description}" × ${line.sessions}: '
                            '${line.reason}',
                            style: caption,
                          ),
                        ),
                    ],
                  ),
                ),
                actions: [
                  AxisButton.text(
                    label: 'Close',
                    onPressed: () => Navigator.of(dialogContext).pop(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTeacherTable(
    ThemeData theme,
    List<_InvoicePartyRow> rows,
    String viewType,
  ) {
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(bodySmall: body2),
      ),
      child: DataTable2(
        key: ValueKey('$viewType-$year-$_searchQuery'),
        rows: [for (final row in rows) _buildTeacherInvoiceRow(row)],
        showCheckboxColumn: false,
        fixedLeftColumns: 1,
        dataRowHeight: 110,
        dividerThickness: 0.2,
        border: TableBorder(
          verticalInside: BorderSide(
            color: AxisColors.blackPurple20.withValues(alpha: 0.35),
            width: 1,
          ),
          horizontalInside: BorderSide(
            color: AxisColors.blackPurple20.withValues(alpha: 0.15),
            width: 0.5,
          ),
        ),
        columns: [
          DataColumn2(
            fixedWidth: 160,
            label: Text(
              'Name',
              style: body2.copyWith(fontWeight: FontWeight.bold),
            ),
          ),
          for (final monthId in generateMonthIds())
            DataColumn2(
              minWidth: 560,
              label: Center(
                child: Text(
                  "${monthId.split('-')[0]}/${monthId.split('-')[1].substring(2)}",
                  style: body2.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            ),
        ],
      ),
    );
  }

  DateTimeRange get _effectiveStudentDateRange {
    final selected = _studentDateRange;
    if (selected != null) return selected;
    final terms = globalState?.terms ?? const <TermData>[];
    if (terms.isNotEmpty) {
      final start = DateTime.fromMillisecondsSinceEpoch(
        terms.map((term) => term.termStartDate).reduce(min),
      );
      final configuredEnds = terms
          .where((term) => term.hasEndDateSet)
          .map((term) => term.termEndDate)
          .toList();
      var end = configuredEnds.isEmpty
          ? DateTime.now()
          : DateTime.fromMillisecondsSinceEpoch(configuredEnds.reduce(max));
      if (!end.isAfter(start)) end = start.add(const Duration(days: 1));
      return DateTimeRange(start: start, end: end);
    }
    final now = DateTime.now();
    return DateTimeRange(
      start: DateTime(now.year, 1, 1),
      end: DateTime(now.year, 12, 31, 23, 59, 59),
    );
  }

  String _dateRangeLabel(DateTimeRange range) {
    final format = DateFormat('dd/MM/yy');
    return '${format.format(range.start)} – ${format.format(range.end)}';
  }

  Widget _buildStudentInvoiceTable() {
    final projection = _studentProjectionCache ??= _buildStudentProjection();
    final dashboardRows = projection.rows
        .where(_studentDashboardRowIsVisible)
        .toList();

    return Padding(
      padding: const EdgeInsets.all(16),
      child: InvoiceDashboardTable(
        rows: dashboardRows,
        periods: projection.periods,
        selectedRowIds: _selectedStudentIds,
        searchController: searchController,
        searchQuery: _searchQuery,
        onSearchChanged: _scheduleSearch,
        onSearchSubmitted: _applySearch,
        onClearSearch: () {
          searchController.clear();
          _applySearch('');
        },
        toolbarControls: _buildStudentTableControls(),
        onSelectAll: (selected) {
          final next = Set<String>.of(_selectedStudentIds.value);
          if (selected) {
            next.addAll(dashboardRows.map((row) => row.id));
          } else {
            next.removeAll(dashboardRows.map((row) => row.id));
          }
          _selectedStudentIds.value = next;
        },
        onSelectRow: (rowId, selected) {
          final next = Set<String>.of(_selectedStudentIds.value);
          selected ? next.add(rowId) : next.remove(rowId);
          _selectedStudentIds.value = next;
        },
        onNameTap: (row) => _showStudentInfo(row.id, row.document),
        remarksControllerFor: _studentBillingRemarksController,
        onRemarksChanged: _scheduleStudentBillingRemarksSave,
        onInvoiceTap: _showStudentInvoiceDetails,
      ),
    );
  }

  void _invalidateStudentProjection() => _studentProjectionCache = null;

  _StudentInvoiceProjection _buildStudentProjection() {
    final range = _effectiveStudentDateRange;
    final terms = globalState?.terms ?? const <TermData>[];
    final periods = buildInvoiceTablePeriods(
      grouping: _studentGrouping,
      range: range,
      terms: terms,
    );
    final classIdsByStudent = <String, Set<String>>{};
    final classNamesByStudent = <String, Set<String>>{};
    for (final classDocument in classesCache.registry.values) {
      final classData = ClassData.fromJson(classDocument.data()!);
      for (final studentId in classData.studentIds) {
        classIdsByStudent
            .putIfAbsent(studentId, () => <String>{})
            .add(
              classDocument.id,
            );
        classNamesByStudent
            .putIfAbsent(studentId, () => <String>{})
            .add(
              classData.name,
            );
      }
    }

    final parties = <_InvoicePartyRow>[];
    for (final entry in studentCache.registry.entries) {
      final student = StudentData.fromJson(entry.value.data()!);
      final classIds = classIdsByStudent[entry.key] ?? const <String>{};
      final completelyWithdrawn =
          classIds.isNotEmpty &&
          !classIds.any((classId) => student.withdrawn[classId] != true);
      final hasCurrentInvoice =
          globalState != null &&
          studentAttendanceStore.invoicesData.length >
              globalState!.effectiveCurrentTermNum &&
          studentAttendanceStore
              .invoicesData[globalState!.effectiveCurrentTermNum]
              .containsKey(entry.key);
      if (!completelyWithdrawn || hasCurrentInvoice) {
        parties.add(
          _InvoicePartyRow(
            id: entry.key,
            name: student.name,
            document: entry.value,
          ),
        );
      }
    }

    final partyById = {for (final party in parties) party.id: party};
    final partyIdsByName = <String, List<String>>{};
    for (final party in parties) {
      partyIdsByName.putIfAbsent(party.name, () => <String>[]).add(party.id);
    }
    final entriesByStudent = <String, List<DisplayedStudentInvoice>>{
      for (final party in parties) party.id: <DisplayedStudentInvoice>[],
    };
    final seenByStudent = <String, Set<String>>{
      for (final party in parties) party.id: <String>{},
    };

    for (
      var termIndex = 0;
      termIndex < studentAttendanceStore.invoicesData.length;
      termIndex++
    ) {
      for (final invoiceEntry in [
        for (final MapEntry(key: studentId, value: invoices)
            in studentAttendanceStore.invoicesData[termIndex].entries)
          for (final invoice in invoices) MapEntry(studentId, invoice),
      ]) {
        if (!partyById.containsKey(invoiceEntry.key)) continue;
        final invoice = invoiceEntry.value;
        if (invoice.amtPayable == 0) continue;
        if (!seenByStudent[invoiceEntry.key]!.add(invoice.invoiceId)) continue;
        final fallbackDate = termIndex < terms.length
            ? DateTime.fromMillisecondsSinceEpoch(
                terms[termIndex].termStartDate,
              )
            : range.start;
        final date =
            parseArchivedInvoiceDate(invoice.invoiceDateFormatted) ??
            fallbackDate;
        if (date.isBefore(range.start) || date.isAfter(range.end)) continue;
        entriesByStudent[invoiceEntry.key]!.add(
          DisplayedStudentInvoice(
            invoice: invoice,
            date: date,
            termIndex: termIndex,
            isManual: false,
          ),
        );
      }
    }

    for (final document in studentInvoicesCache.registry.values) {
      final data = document.data();
      if (data == null) continue;
      StudentInvoiceData invoice;
      try {
        invoice = StudentInvoiceData.fromJson(data);
      } catch (_) {
        continue;
      }
      if (invoice.amtPayable == 0) continue;
      final isManual =
          invoice.invoiceId.startsWith('MANUAL-') ||
          invoice.terms.toLowerCase() == 'custom';
      if (isManual && !_includeManualInvoices) continue;
      final date = parseArchivedInvoiceDate(invoice.invoiceDateFormatted);
      if (date == null ||
          date.isBefore(range.start) ||
          date.isAfter(range.end)) {
        continue;
      }
      var termIndex = terms.indexWhere(
        (term) => term.termName == invoice.terms,
      );
      if (termIndex < 0) {
        termIndex = terms.indexWhere((term) => term.containsDay(date));
      }
      final storedStudentId = data['studentId'];
      final studentIds =
          storedStudentId is String && partyById.containsKey(storedStudentId)
          ? <String>[storedStudentId]
          : partyIdsByName[invoice.studentName] ?? const <String>[];
      for (final studentId in studentIds) {
        if (!seenByStudent[studentId]!.add(invoice.invoiceId)) continue;
        entriesByStudent[studentId]!.add(
          DisplayedStudentInvoice(
            invoice: invoice,
            date: date,
            termIndex: termIndex < 0 ? null : termIndex,
            isManual: isManual,
          ),
        );
      }
    }

    final rows = <InvoiceDashboardRow>[
      for (final party in parties)
        _buildStudentDashboardRow(
          party,
          periods,
          entries: entriesByStudent[party.id]!,
          classNames: classNamesByStudent[party.id] ?? const <String>{},
        ),
    ]..sort((left, right) => left.name.compareTo(right.name));
    return _StudentInvoiceProjection(periods: periods, rows: rows);
  }

  InvoiceDashboardRow _buildStudentDashboardRow(
    _InvoicePartyRow party,
    List<InvoiceTablePeriod> periods, {
    required List<DisplayedStudentInvoice> entries,
    required Set<String> classNames,
  }) {
    final byPeriod = <String, List<DisplayedStudentInvoice>>{
      for (final period in periods) period.key: [],
    };
    for (final entry in entries) {
      // Archived invoices stay out of the table until they are asked for.
      if (!invoiceVisibleInDashboard(
        entry.invoice.invoiceStatus,
        showArchived: _showArchived,
      )) {
        continue;
      }
      for (final period in periods) {
        final inPeriod = _studentGrouping == InvoiceTableGrouping.term
            ? entry.termIndex == period.termIndex
            : !entry.date.isBefore(period.start) &&
                  !entry.date.isAfter(period.end);
        if (inPeriod) byPeriod[period.key]!.add(entry);
      }
    }
    for (final periodEntries in byPeriod.values) {
      periodEntries.sort(compareDisplayedStudentInvoices);
    }
    final rawRemarks = party.document.data()?['billingRemarks'];
    final invoiceRemarks = entries
        .map((entry) => entry.invoice.remarks.trim())
        .where((remarks) => remarks.isNotEmpty);
    return InvoiceDashboardRow(
      id: party.id,
      name: party.name,
      document: party.document,
      remarks: rawRemarks is String && rawRemarks.trim().isNotEmpty
          ? rawRemarks
          : (invoiceRemarks.isEmpty ? '' : invoiceRemarks.first),
      classNames: classNames,
      invoicesByPeriod: byPeriod,
    );
  }

  bool _studentDashboardRowIsVisible(InvoiceDashboardRow row) {
    final invoices = row.invoices.toList();
    if (_showOnlyUnpaid &&
        !invoices.any(
          (entry) =>
              entry.invoice.invoiceStatus != InvoiceStatus.paymentReceived &&
              !entry.invoice.invoiceStatus.isArchived,
        )) {
      return false;
    }
    if (!invoiceDashboardRowMatchesFilters(row, _invoiceFilters)) return false;
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return true;
    final searchable = <String>[
      row.name,
      row.remarks,
      ...row.classNames,
      for (final entry in invoices) ...[
        entry.invoice.invoiceId,
        entry.invoice.invoiceStatus.label,
        entry.invoice.amtPayable.toStringAsFixed(2),
        entry.invoice.terms,
      ],
    ].join(' ').toLowerCase();
    return searchable.contains(query) ||
        invoiceNameMatchesSearch(row.name, query);
  }

  TextEditingController _studentBillingRemarksController(
    InvoiceDashboardRow row,
  ) {
    final key = 'student::${row.id}';
    return studentRemarksControllers.putIfAbsent(
      key,
      () => TextEditingController(text: row.remarks),
    );
  }

  void _scheduleStudentBillingRemarksSave(
    InvoiceDashboardRow row,
    String remarks,
  ) {
    final key = 'student::${row.id}';
    studentRemarksSaveTimers[key]?.cancel();
    studentRemarksSaveTimers[key] = Timer(
      const Duration(milliseconds: 500),
      () async {
        try {
          await row.document.reference.set(
            <String, Object?>{'billingRemarks': remarks.trim()},
            SetOptions(merge: true),
          );
        } catch (error, stackTrace) {
          debugPrint('Could not save billing remarks: $error\n$stackTrace');
        }
      },
    );
  }

  String _filterDisplayLabel(InvoiceViewFilter filter) {
    if (filter.property != InvoiceFilterProperty.period) return filter.label;
    final periodLabels = {
      for (final period in buildInvoiceTablePeriods(
        grouping: _studentGrouping,
        range: _effectiveStudentDateRange,
        terms: globalState?.terms ?? const <TermData>[],
      ))
        period.key: period.label,
    };
    final labels = filter.values.map((value) => periodLabels[value] ?? value);
    return '${filter.property.label}: ${labels.join(', ')}';
  }

  Future<void> _showAddFilterDialog() async {
    final projection = _studentProjectionCache ??= _buildStudentProjection();
    final periods = projection.periods;
    final rows = projection.rows;
    final amounts =
        rows
            .expand((row) => row.invoices)
            .map((entry) => entry.invoice.amtPayable.toStringAsFixed(2))
            .toSet()
            .toList()
          ..sort(
            (left, right) => (double.tryParse(left) ?? 0).compareTo(
              double.tryParse(right) ?? 0,
            ),
          );
    final names = rows.map((row) => row.name).toSet().toList()..sort();
    final classNames = rows.expand((row) => row.classNames).toSet().toList()
      ..sort();
    final filter = await showDialog<InvoiceViewFilter>(
      context: context,
      builder: (_) => InvoiceFilterDialog(
        options: {
          InvoiceFilterProperty.name: [
            for (final name in names) (name, name),
          ],
          InvoiceFilterProperty.className: [
            for (final className in classNames) (className, className),
          ],
          InvoiceFilterProperty.amount: [
            for (final amount in amounts) ('\$$amount', amount),
          ],
          InvoiceFilterProperty.period: [
            for (final period in periods) (period.label, period.key),
          ],
          InvoiceFilterProperty.status: [
            for (final status in InvoiceStatus.values)
              (status.label, status.label),
          ],
        },
      ),
    );
    if (filter != null && mounted) setState(() => _invoiceFilters.add(filter));
  }

  Future<void> _showDateRangeDialog() async {
    final selected = await showDialog<DateTimeRange>(
      context: context,
      builder: (_) => InvoiceDateTimeRangeDialog(
        initialRange: _effectiveStudentDateRange,
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      _studentDateRange = selected;
      _invalidateStudentProjection();
      _invoiceFilters.removeWhere(
        (filter) => filter.property == InvoiceFilterProperty.period,
      );
    });
  }

  Future<Map<String, DocumentSnapshot<JSON>>> _tabFuture(String viewType) {
    if (viewType == 'student') {
      return _studentTabFuture ??= _loadStudentTab();
    }
    return _teacherTabFuture ??= _loadTeacherTab();
  }

  Future<Map<String, DocumentSnapshot<JSON>>> _loadStudentTab() async {
    // Independent reads, so they run side by side.
    final (state, _, _, _) = await (
      firestore.collection('global').doc('state').get(),
      studentCache.initAll(
        query: firestore
            .collection('users')
            .where('role', isEqualTo: 'student'),
      ),
      classesCache.initAll(collection: firestore.collection('classes')),
      studentInvoicesCache.initAll(
        query: firestore
            .collection('global')
            .doc('archives')
            .collection('invoices')
            .where('invoiceType', isEqualTo: 'student'),
      ),
    ).wait;
    globalState = GlobalState.fromJson(state.data()!);
    await studentAttendanceStore.loadExistingInvoices(
      globalState: globalState!,
      studentCache: studentCache,
      invoiceDocuments: studentInvoicesCache.registry,
    );
    _invalidateStudentProjection();
    return studentCache.registry;
  }

  Future<Map<String, DocumentSnapshot<JSON>>> _loadTeacherTab() async {
    await Future.wait([
      classesCache.initAll(collection: firestore.collection('classes')),
      teachersCache.initAll(
        query: firestore
            .collection('users')
            .where('role', whereIn: const ['teacher', 'admin']),
        force: true,
      ),
      teachersInvoiceCache.initAll(
        query: firestore
            .collection('global')
            .doc('archives')
            .collection('invoices')
            .where('invoiceType', isEqualTo: 'teacher'),
      ),
    ]);
    return teachersCache.registry;
  }

  /// Teacher rows. The teacher view has no search box, so the student search
  /// never hides teachers here.
  List<_InvoicePartyRow> _visibleTeacherRows() => [
    for (final entry in teachersCache.registry.entries)
      if (TeacherData.fromJson(entry.value.data()!) case final teacher)
        _InvoicePartyRow(
          id: entry.key,
          name: teacher.name,
          document: entry.value,
        ),
  ]..sort((left, right) => left.name.compareTo(right.name));

  DataRow _buildTeacherInvoiceRow(_InvoicePartyRow row) => DataRow2(
    key: ValueKey('teacher-${row.id}'),
    cells: [
      DataCell(Text(row.name, style: body2)),
      ..._teacherInvoiceCells(row),
    ],
  );

  void _scheduleSearch(String query) {
    _searchTimer?.cancel();
    _searchTimer = Timer(
      const Duration(milliseconds: 160),
      () => _applySearch(query),
    );
  }

  void _applySearch(String query) {
    _searchTimer?.cancel();
    final normalizedQuery = query.trim();
    if (!mounted || normalizedQuery == _searchQuery) return;
    setState(() => _searchQuery = normalizedQuery);
  }

  Future<void> _showStudentInvoiceDetails(
    InvoiceDashboardRow row,
    DisplayedStudentInvoice displayed,
  ) async {
    var invoice = displayed.invoice;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          key: ValueKey('invoice-details-${invoice.invoiceId}'),
          backgroundColor: AxisColors.blackPurple50,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: const BorderSide(color: AxisColors.blackPurple20),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180, maxHeight: 920),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(row.name, style: heading2),
                                Text(invoice.invoiceId, style: body2),
                                Text(
                                  'Generated ${DateFormat('d MMM yyyy, HH:mm:ss').format(invoice.lifecycle.generatedAt)}',
                                  style: caption,
                                ),
                                Text(
                                  invoice.lifecycle.issuedAt == null
                                      ? 'Not issued yet'
                                      : 'First issued ${DateFormat('d MMM yyyy, HH:mm:ss').format(invoice.lifecycle.issuedAt!)}',
                                  style: caption,
                                ),
                                if (invoiceWasManuallyEdited(
                                  studentInvoicesCache
                                      .registry[invoice.invoiceId]
                                      ?.data(),
                                ))
                                  Text(
                                    'Edited manually · Refresh Invoices leaves it unchanged',
                                    key: const ValueKey(
                                      'invoice-details-manually-edited',
                                    ),
                                    style: caption,
                                  ),
                                if (invoice.lifecycle.issuedAt != null)
                                  Text(
                                    'Sent invoices cannot be edited',
                                    key: const ValueKey(
                                      'invoice-details-edit-locked',
                                    ),
                                    style: caption,
                                  ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Close invoice',
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        key: const ValueKey('invoice-details-action-scroll'),
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          key: const ValueKey('invoice-details-action-row'),
                          children: [
                            // A sent invoice's lines are fixed; the
                            // dialog, save helper and rules all refuse edits.
                            Tooltip(
                              message: invoice.lifecycle.issuedAt == null
                                  ? ''
                                  : 'Sent invoices cannot be edited',
                              child: AxisButton.text(
                                key: const ValueKey('invoice-details-edit'),
                                width: 104,
                                height: 46,
                                icon: Icons.edit_outlined,
                                label: 'Edit',
                                onPressed: invoice.lifecycle.issuedAt != null
                                    ? null
                                    : () async {
                                        await showDialog<void>(
                                          context: dialogContext,
                                          builder: (_) => EditableInvoiceDialog(
                                            studentInvoiceData: invoice,
                                          ),
                                        );
                                        final updated =
                                            await _reloadStudentInvoice(
                                              invoice,
                                            );
                                        if (!mounted || updated == null) {
                                          return;
                                        }
                                        invoice = updated;
                                        setDialogState(() {});
                                        setState(() {});
                                      },
                              ),
                            ),
                            const SizedBox(width: 8),
                            AxisButton.text(
                              key: const ValueKey('invoice-details-duplicate'),
                              width: 140,
                              height: 46,
                              icon: Icons.copy_outlined,
                              label: 'Duplicate',
                              onPressed: () async {
                                final copy = await _duplicateStudentInvoice(
                                  row: row,
                                  invoice: invoice,
                                );
                                if (copy == null || !dialogContext.mounted) {
                                  return;
                                }
                                // Show the copy in place of the original, so
                                // it can be edited and sent from here.
                                Navigator.of(dialogContext).pop();
                                unawaited(
                                  _showStudentInvoiceDetails(row, copy),
                                );
                              },
                            ),
                            AxisButton.text(
                              key: const ValueKey(
                                'invoice-details-add-remarks',
                              ),
                              width: 170,
                              height: 46,
                              icon: Icons.chat_bubble_outline,
                              label: 'Add Remarks',
                              onPressed: () => _showBillingRemarksDialog(row),
                            ),
                            const SizedBox(width: 8),
                            // An archived invoice offers no way to send it.
                            if (invoiceIsSendable(invoice.invoiceStatus)) ...[
                              AxisButton.text(
                                key: const ValueKey('invoice-details-send'),
                                width: 108,
                                height: 46,
                                icon: Icons.send_outlined,
                                label: 'Send',
                                onPressed: !_submittingMailJob
                                    ? () async {
                                        await _sendDisplayedStudentInvoice(
                                          row: row,
                                          displayed: displayed,
                                          invoice: invoice,
                                        );
                                        // Show the new status and issue date.
                                        invoice =
                                            await _reloadStudentInvoice(
                                              invoice,
                                            ) ??
                                            invoice;
                                        if (!mounted) return;
                                        setDialogState(() {});
                                        setState(() {});
                                      }
                                    : null,
                              ),
                              const SizedBox(width: 8),
                            ],
                            AxisButton.text(
                              key: const ValueKey('invoice-details-view-pdf'),
                              width: 130,
                              height: 46,
                              icon: Icons.picture_as_pdf_outlined,
                              label: 'View PDF',
                              onPressed: () =>
                                  _viewInvoicePdf(invoice.invoiceId),
                            ),
                            const SizedBox(width: 8),
                            AxisButton.text(
                              key: const ValueKey('invoice-details-delete'),
                              width: 118,
                              height: 46,
                              icon: Icons.delete_outline,
                              label: 'Delete',
                              onPressed: () async {
                                final deleted = await _deleteStudentInvoice(
                                  row: row,
                                  displayed: displayed,
                                  invoice: invoice,
                                );
                                if (deleted && dialogContext.mounted) {
                                  Navigator.of(dialogContext).pop();
                                }
                              },
                            ),
                            const SizedBox(width: 8),
                            AxisDropdownButton<InvoiceStatus>(
                              key: ValueKey(
                                'invoice-status-${invoice.invoiceId}-${invoice.invoiceStatus.name}',
                              ),
                              width: 240,
                              seaprateInitialSelectionEntry: false,
                              initialSelection: invoice.invoiceStatus,
                              entries: [
                                for (final status in InvoiceStatus.values)
                                  (status.label, status),
                              ],
                              onSelected: (status) async {
                                if (status == null ||
                                    status == invoice.invoiceStatus) {
                                  return;
                                }
                                final invoiceReference = firestore
                                    .collection('global')
                                    .doc('archives')
                                    .collection('invoices')
                                    .doc(invoice.invoiceId);
                                await transitionInvoiceStatus(
                                  invoiceReference,
                                  status,
                                  source: 'billing_dashboard_status_selector',
                                );
                                invoice =
                                    await _reloadStudentInvoice(invoice) ??
                                    _copyStudentInvoice(
                                      invoice,
                                      invoiceStatus: status,
                                    );
                                _replaceStudentInvoice(invoice);
                                if (!mounted) return;
                                setDialogState(() {});
                                setState(() {});
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  color: AxisColors.blackPurple20.withValues(alpha: 0.45),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    // An unsent invoice shows the due date its first send
                    // will give it.
                    child: StudentInvoiceWidget(
                      studentInvoiceData:
                          invoice.lifecycle.issuedAt == null &&
                              invoice.lifecycle.issueCount == 0
                          ? _copyStudentInvoice(
                              invoice,
                              dueDateFormatted: doc.invoiceDueDateForFirstSend(
                                DateTime.now(),
                              ),
                            )
                          : invoice,
                      total: invoice.amtPayable,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _sendDisplayedStudentInvoice({
    required InvoiceDashboardRow row,
    required DisplayedStudentInvoice displayed,
    required StudentInvoiceData invoice,
  }) async {
    if (_submittingMailJob) return;
    final current = await _reloadStudentInvoiceById(invoice.invoiceId);
    if (current == null) return;
    final student = StudentData.fromJson(row.document.data()!);
    final issued = _studentInvoiceIsIssued(current);
    final decision = await _confirmInvoiceSend(
      allowMessage: true,
      title: 'Send invoice ${current.invoiceId} to ${row.name}',
      items: <InvoiceSendItem>[
        InvoiceSendItem(
          invoiceId: current.invoiceId,
          recipientName: row.name,
          recipientEmail: student.email,
          amount: current.amtPayable,
          problem: current.invoiceStatus.isArchived
              ? 'the invoice is archived'
              : current.amtPayable <= 0
              ? 'the invoice bills nothing'
              : isValidInvoiceEmail(student.email)
              ? null
              : 'the student has no valid email address',
        ),
      ],
      warnings: <String>[
        if (issued)
          _sendHistoryWarning(
            issuedAt: current.lifecycle.issuedAt,
            issueCount: current.lifecycle.issueCount,
            status: current.invoiceStatus,
          ),
      ],
    );
    if (decision == null) return;
    await _submitInvoiceMailJob(
      kind: InvoiceMailJobKind.student,
      period: 'Invoice ${current.invoiceId}',
      targets: <InvoiceMailTarget>[
        InvoiceMailTarget(invoiceId: current.invoiceId, recipientId: row.id),
      ],
      note: decision.message,
      resend: issued,
    );
    _invalidateStudentProjection();
    if (mounted) setState(() {});
  }

  Future<DisplayedStudentInvoice?> _duplicateStudentInvoice({
    required InvoiceDashboardRow row,
    required StudentInvoiceData invoice,
  }) async {
    try {
      final copy = await duplicateAsManualStudentInvoice(
        invoices: firestore
            .collection('global')
            .doc('archives')
            .collection('invoices'),
        source: invoice,
        student: StudentData.fromJson(row.document.data()!),
        studentId: row.id,
      );
      studentInvoicesCache.registry[copy.invoiceId] = await _invoiceReference(
        copy.invoiceId,
      ).get();
      _invalidateStudentProjection();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Created manual invoice ${copy.invoiceId} from '
              '${invoice.invoiceId}. It has not been sent.',
            ),
          ),
        );
      }
      return DisplayedStudentInvoice(
        invoice: copy,
        date: copy.lifecycle.generatedAt,
        isManual: true,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not duplicate ${invoice.invoiceId}: $error'),
          ),
        );
      }
      return null;
    }
  }

  Future<bool> _deleteStudentInvoice({
    required InvoiceDashboardRow row,
    required DisplayedStudentInvoice displayed,
    required StudentInvoiceData invoice,
  }) async {
    final choice = await _confirmInvoiceDeletion(invoice.invoiceStatus);
    if (choice == null) return false;

    final student = StudentData.fromJson(row.document.data()!);
    if (choice == _InvoiceDeleteChoice.deleteAndNotify) {
      final correctionSent = await _sendInvoiceCorrectionEmail(
        recipient: student.email,
        invoiceId: invoice.invoiceId,
      );
      if (!correctionSent) return false;
    }

    final invoiceReference = firestore
        .collection('global')
        .doc('archives')
        .collection('invoices')
        .doc(invoice.invoiceId);
    final batch = firestore.batch()..delete(invoiceReference);

    final termIndex = displayed.termIndex;
    if (!displayed.isManual && termIndex != null) {
      final unlink = <Object, Object?>{};
      if (termIndex < student.invoiceIds.length &&
          student.invoiceIds[termIndex] == invoice.invoiceId) {
        unlink['invoiceIds'] = List<String?>.from(student.invoiceIds)
          ..[termIndex] = null;
      }
      final supplemental = student.supplementalInvoiceIds[invoice.terms];
      if (supplemental != null && supplemental.contains(invoice.invoiceId)) {
        final remaining = [...supplemental]..remove(invoice.invoiceId);
        unlink[FieldPath(['supplementalInvoiceIds', invoice.terms])] =
            remaining.isEmpty ? FieldValue.delete() : remaining;
      }
      if (unlink.isNotEmpty) {
        batch.update(row.document.reference, <Object, Object?>{
          ...unlink,
          if (StudentAttendanceStore.containsRegistrationFee(invoice.entries))
            'registrationFeeInvoiced': false,
        });
      }
    }

    await batch.commit();

    studentInvoicesCache.registry.remove(invoice.invoiceId);
    for (final termInvoices in studentAttendanceStore.invoicesData) {
      for (final invoices in termInvoices.values) {
        invoices.removeWhere(
          (current) => current.invoiceId == invoice.invoiceId,
        );
      }
      termInvoices.removeWhere((_, invoices) => invoices.isEmpty);
    }
    _invalidateStudentProjection();
    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Invoice ${invoice.invoiceId} deleted.')),
      );
    }
    return true;
  }

  Future<_InvoiceDeleteChoice?> _confirmInvoiceDeletion(
    InvoiceStatus status,
  ) async {
    final offersCorrection = invoiceDeletionOffersCorrectionEmail(status);
    return showDialog<_InvoiceDeleteChoice>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('invoice-delete-confirmation'),
        backgroundColor: AxisColors.blackPurple30,
        title: Text('Delete invoice', style: heading2),
        content: Text(invoiceDeletionPrompt(status), style: body2),
        actions: [
          // Cancel is always offered: before, answering "No" to the
          // correction email question still deleted a sent invoice.
          AxisButton.text(
            key: const ValueKey('invoice-delete-no'),
            label: 'Cancel',
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
          if (offersCorrection)
            AxisButton.text(
              key: const ValueKey('invoice-delete-without-email'),
              label: 'Delete only',
              onPressed: () =>
                  Navigator.of(dialogContext).pop(_InvoiceDeleteChoice.delete),
            ),
          AxisButton.text(
            key: const ValueKey('invoice-delete-yes'),
            label: offersCorrection ? 'Delete and email' : 'Delete',
            isHighlighted: true,
            onPressed: () => Navigator.of(dialogContext).pop(
              offersCorrection
                  ? _InvoiceDeleteChoice.deleteAndNotify
                  : _InvoiceDeleteChoice.delete,
            ),
          ),
        ],
      ),
    );
  }

  Future<bool> _sendInvoiceCorrectionEmail({
    required String recipient,
    required String invoiceId,
  }) async {
    try {
      final idToken = await auth.currentUser?.getIdToken();
      if (idToken == null || idToken.isEmpty) {
        throw StateError('Please sign in again before sending email.');
      }
      final response = await makeRequest(
        url:
            'https://axis-server-850501828016.asia-southeast1.run.app/api/invoices/correction',
        body: jsonEncode(<String, Object?>{
          'recipient': recipient,
          'invoiceId': invoiceId,
        }).toJS,
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $idToken',
        },
      );
      if (!response.ok || response.body?['delivered'] != true) {
        final error = response.body?['error'];
        throw StateError(
          error is Map
              ? error['message']?.toString() ?? 'Correction email failed.'
              : 'Correction email failed.',
        );
      }
      return true;
    } catch (error, stackTrace) {
      debugPrint('Invoice correction email failed: $error\n$stackTrace');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'The correction email could not be sent. The invoice was not deleted.',
            ),
          ),
        );
      }
      return false;
    }
  }

  Future<void> _showBillingRemarksDialog(InvoiceDashboardRow row) async {
    final controller = _studentBillingRemarksController(row);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AxisColors.blackPurple30,
        title: Text('Remarks for ${row.name}', style: heading2),
        content: SizedBox(
          width: 520,
          child: TextField(
            key: const ValueKey('invoice-details-remarks-field'),
            controller: controller,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            style: body2,
            decoration: axisInputDecoration(
              hintText: 'Add student billing remarks',
            ),
          ),
        ),
        actions: [
          AxisButton.text(
            label: 'Cancel',
            onPressed: () => Navigator.of(context).pop(false),
          ),
          AxisButton.text(
            key: const ValueKey('invoice-details-save-remarks'),
            label: 'Save',
            isHighlighted: true,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (saved != true) return;
    studentRemarksSaveTimers['student::${row.id}']?.cancel();
    await row.document.reference.set(
      <String, Object?>{'billingRemarks': controller.text.trim()},
      SetOptions(merge: true),
    );
    if (mounted) setState(() {});
  }

  Future<StudentInvoiceData?> _reloadStudentInvoice(
    StudentInvoiceData current,
  ) => _reloadStudentInvoiceById(current.invoiceId);

  Future<StudentInvoiceData?> _reloadStudentInvoiceById(
    String invoiceId,
  ) async {
    final document = await _invoiceReference(invoiceId).get();
    if (!document.exists || document.data() == null) return null;
    studentInvoicesCache.registry[document.id] = document;
    final updated = StudentInvoiceData.fromJson(document.data()!);
    _replaceStudentInvoice(updated);
    return updated;
  }

  void _replaceStudentInvoice(StudentInvoiceData updated) {
    for (final termInvoices in studentAttendanceStore.invoicesData) {
      for (final invoices in termInvoices.values) {
        for (var i = 0; i < invoices.length; i++) {
          if (invoices[i].invoiceId == updated.invoiceId) {
            invoices[i] = updated;
          }
        }
      }
    }
    _invalidateStudentProjection();
  }

  StudentInvoiceData _copyStudentInvoice(
    StudentInvoiceData source, {
    InvoiceStatus? invoiceStatus,
    String? invoiceId,
    String? dueDateFormatted,
  }) => StudentInvoiceData(
    invoiceDateFormatted: source.invoiceDateFormatted,
    address: source.address,
    amtPayable: source.amtPayable,
    remarks: source.remarks,
    dueDateFormatted: dueDateFormatted ?? source.dueDateFormatted,
    entries: source.entries,
    invoiceId: invoiceId ?? source.invoiceId,
    parentName: source.parentName,
    studentName: source.studentName,
    invoiceStatus: invoiceStatus ?? source.invoiceStatus,
    terms: source.terms,
    lifecycle: source.lifecycle,
  );

  Future<void> _showStudentInfo(
    String studentId,
    DocumentSnapshot<JSON> studentDocument,
  ) async {
    if (!mounted) return;
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => StudentInfoDialog(
        studentId: studentId,
        studentData: studentDocument,
        classIdToTeacherNameMap: classIdToTeacherNameMap,
      ),
    );
    if (changed == true) {
      studentCache.registry[studentId] = await firestore
          .collection('users')
          .doc(studentId)
          .get();
      _invalidateStudentProjection();
      if (mounted) setState(() {});
    }
  }

  Future<void> _showManualInvoiceDialog() async {
    await studentCache.initAll(
      query: firestore.collection('users').where('role', isEqualTo: 'student'),
    );
    await classesCache.initAll(collection: firestore.collection('classes'));
    if (!mounted) return;

    final classNames = <String>[];
    final classNamesByStudentId = <String, Set<String>>{};
    for (final document in classesCache.registry.values) {
      final classData = ClassData.fromJson(document.data()!);
      classNames.add(classData.name);
      for (final studentId in classData.studentIds) {
        classNamesByStudentId
            .putIfAbsent(studentId, () => <String>{})
            .add(classData.name);
      }
    }

    // The dialog hands back the StudentData it was given, so the ID is looked
    // up by identity. Emails are not unique enough to identify a student.
    final studentIds = Map<StudentData, String>.identity();
    final studentsById = <String, StudentData>{};
    for (final entry in studentCache.registry.entries) {
      final student = StudentData.fromJson(entry.value.data()!);
      studentIds[student] = entry.key;
      studentsById[entry.key] = student;
    }
    final students = studentIds.keys.toList()
      ..sort((left, right) => left.name.compareTo(right.name));
    // Two or more selected rows invoice those students together.
    final selectedStudents = [
      for (final studentId in _selectedStudentIds.value)
        ?studentsById[studentId],
    ]..sort((left, right) => left.name.compareTo(right.name));

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => ManualInvoiceDialog(
        students: students,
        bulkStudents: selectedStudents.length > 1
            ? selectedStudents
            : const <StudentData>[],
        classNames: classNames,
        enrolledClassNamesOf: (student) =>
            classNamesByStudentId[studentIds[student]] ?? const <String>{},
        onSend: (drafts) async {
          if (_submittingMailJob) return false;
          final invalidEmails = [
            for (final draft in drafts)
              if (!isValidInvoiceEmail(draft.student.email))
                '${draft.student.name} ("${draft.student.email}")',
          ];
          if (invalidEmails.isNotEmpty) {
            await _showMailJobProblem(
              'No invoices were created',
              'These students have no valid email address.',
              invalidEmails,
            );
            return false;
          }
          final invoices = firestore
              .collection('global')
              .doc('archives')
              .collection('invoices');
          final targets = <InvoiceMailTarget>[];
          for (final draft in drafts) {
            final studentId = studentIds[draft.student];
            if (studentId == null) return false;
            var invoiceToSend = draft.invoice;
            var reference = invoices.doc(draft.invoice.invoiceId);
            final existing = (await reference.get()).data();
            // A retry after a failed send overwrites the unsent draft it
            // created, with any edits, instead of adding a second invoice.
            final isRetry =
                existing != null &&
                existing['studentId'] == studentId &&
                !invoiceIsIssued(existing);
            if (existing != null && !isRetry) {
              reference = await newInvoiceDocumentReference(invoices);
              invoiceToSend = _copyStudentInvoice(
                draft.invoice,
                invoiceId: reference.id,
              );
            }
            await reference.set(
              invoiceToSend.toJson()..['studentId'] = studentId,
            );
            studentInvoicesCache.registry[reference.id] = await reference.get();
            targets.add(
              InvoiceMailTarget(
                invoiceId: reference.id,
                recipientId: studentId,
              ),
            );
          }
          _invalidateStudentProjection();
          if (!mounted) return false;
          final jobId = await _submitInvoiceMailJob(
            kind: InvoiceMailJobKind.student,
            period: targets.length == 1
                ? 'Manual invoice ${targets.single.invoiceId}'
                : 'Manual invoices for ${targets.length} students',
            targets: targets,
          );
          if (jobId != null && targets.length > 1) {
            _selectedStudentIds.value = <String>{};
          }
          _invalidateStudentProjection();
          if (mounted) setState(() {});
          return jobId != null;
        },
      ),
    );
  }

  List<String> generateMonthIds() {
    final List<String> res = [];
    void generateForYear(int year) {
      for (int i = 1; i < 13; i++) {
        if (year < DateTime.now().year ||
            (year == DateTime.now().year && i <= DateTime.now().month)) {
          res.add("$i-$year");
        }
      }
    }

    generateForYear(year);

    return res;
  }

  String selectedTeacherMonthIdForYear() {
    final monthIds = generateMonthIds();
    final currentMonthId = "${DateTime.now().month}-${DateTime.now().year}";
    if (monthIds.isEmpty) return currentMonthId;
    if (monthIds.contains(selectedTeacherMonthId))
      return selectedTeacherMonthId;
    if (monthIds.contains(currentMonthId)) return currentMonthId;
    return monthIds.last;
  }

  void syncSelectedTeacherMonthIdForYear() {
    selectedTeacherMonthId = selectedTeacherMonthIdForYear();
  }

  String formatMonthIdLabel(String monthId) {
    final parts = monthId.split('-');
    final month = int.tryParse(parts[0]) ?? 1;
    final y = int.tryParse(parts[1]) ?? year;
    return DateFormat('MMMM y').format(DateTime(y, month));
  }

  String formatTeacherInvoiceEmailTimestamp(String monthId) {
    final parts = monthId.split('-');
    final month = (int.tryParse(parts[0]) ?? 1).toString().padLeft(2, '0');
    final y = ((int.tryParse(parts[1]) ?? year) % 100).toString().padLeft(
      2,
      '0',
    );
    return '$month/$y';
  }

  List<DataCell> _teacherInvoiceCells(_InvoicePartyRow row) {
    final teacher = TeacherData.fromJson(row.document.data()!);
    return <DataCell>[
      for (final monthId in generateMonthIds())
        _teacherInvoiceCell(row, teacher, monthId),
    ];
  }

  DataCell _teacherInvoiceCell(
    _InvoicePartyRow row,
    TeacherData teacher,
    String monthId,
  ) {
    final invoiceId = teacher.invoiceIds[monthId];
    final document = invoiceId == null
        ? null
        : teachersInvoiceCache.registry[invoiceId];
    final data = document?.data();
    if (invoiceId == null || document == null || data == null) {
      return const DataCell(Text(''));
    }
    final invoice = TeacherInvoiceData.fromJson(data);
    final sessions = invoice.entries.fold(
      0,
      (total, entry) => total + entry.qty,
    );
    final issued = invoiceIsIssued(data);
    final mismatch = _teacherInvoiceMismatches[invoiceId];
    return DataCell(
      Center(
        child: Container(
          key: ValueKey('teacher-invoice-$invoiceId'),
          padding: const EdgeInsets.symmetric(vertical: 10),
          width: 510,
          height: 100,
          child: Row(
            children: [
              const SizedBox(width: 10),
              RichText(
                text: TextSpan(
                  text: '$sessions sessions${issued ? ' · sent' : ''}\n',
                  style: body2.copyWith(
                    fontSize: body2.fontSize! - 4,
                    color: body2.color?.withValues(alpha: 0.7),
                  ),
                  children: [
                    TextSpan(text: '\$${invoice.amtDue.toStringAsFixed(2)}'),
                  ],
                ),
              ),
              if (mismatch != null) ...[
                const SizedBox(width: 6),
                Tooltip(
                  message: mismatch,
                  child: const Icon(
                    Icons.warning_amber_rounded,
                    color: Colors.amber,
                  ),
                ),
              ],
              const SizedBox(width: 20),
              AxisDropdownButton<InvoiceStatus>(
                key: ValueKey(
                  'teacher-invoice-status-$invoiceId-${invoice.invoiceStatus.name}',
                ),
                width: 230,
                entries: [
                  for (final status in InvoiceStatus.values)
                    (status.label, status),
                ],
                seaprateInitialSelectionEntry: false,
                initalLabel: invoice.invoiceStatus.label,
                initialSelection: invoice.invoiceStatus,
                onSelected: (invoiceStatus) async {
                  if (invoiceStatus == null ||
                      invoiceStatus == invoice.invoiceStatus) {
                    return;
                  }
                  await transitionInvoiceStatus(
                    document.reference,
                    invoiceStatus,
                    source: 'teacher_status_selector',
                  );
                  teachersInvoiceCache.registry[invoiceId] = await document
                      .reference
                      .get();
                  if (!mounted) return;
                  setState(() {});
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Status updated!')),
                  );
                },
              ),
              const Spacer(),
              // An archived invoice offers no way to send it.
              if (invoiceIsSendable(invoice.invoiceStatus))
                AxisButton.text(
                  key: ValueKey('teacher-invoice-send-$invoiceId'),
                  width: 120,
                  height: 60,
                  icon: Icons.send,
                  label: 'Send',
                  onPressed: !_submittingMailJob && invoice.amtDue > 0
                      ? () => _sendTeacherInvoice(
                          teacherId: row.id,
                          teacher: teacher,
                          monthId: monthId,
                        )
                      : null,
                ),
            ],
          ),
        ),
      ),
      onTap: () async {
        final current = await document.reference.get();
        if (!current.exists || current.data() == null || !mounted) return;
        teachersInvoiceCache.registry[invoiceId] = current;
        final teacherInvData = TeacherInvoiceData.fromJson(
          current.data()!,
        ).withAgencyDetailsFromTeacher(teacher);
        await showDialog(
          context: context,
          builder: (_) => Center(
            child: SizedBox(
              width: MediaQuery.of(context).size.width * 0.7,
              height: MediaQuery.of(context).size.height * 0.85,
              child: SingleChildScrollView(
                child: TeacherInvoiceWidget(
                  teacherInvoiceData: teacherInvData,
                  total: teacherInvData.amtDue,
                ),
              ),
            ),
          ),
        );
        if (mounted) setState(() {});
      },
    );
  }

  /// Sends [targets] through a server mail job. Every invoice is read
  /// afresh and fingerprinted, so the server sends exactly what was checked
  /// here and refuses anything that changes in between. Returns the job ID,
  /// or null when nothing was submitted.
  Future<String?> _submitInvoiceMailJob({
    required InvoiceMailJobKind kind,
    required String period,
    required List<InvoiceMailTarget> targets,
    List<String> notes = const <String>[],
    String? note,
    bool resend = false,
  }) async {
    if (_submittingMailJob || targets.isEmpty) return null;
    setState(() => _submittingMailJob = true);
    final progress = ValueNotifier<String>(
      'Checking ${targets.length} invoices…',
    );
    var progressOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          backgroundColor: AxisColors.blackPurple30,
          content: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 20),
              Expanded(
                child: ValueListenableBuilder<String>(
                  valueListenable: progress,
                  builder: (_, text, _) => Text(text, style: body2),
                ),
              ),
            ],
          ),
        ),
      ).whenComplete(() => progressOpen = false),
    );
    void closeProgress() {
      if (progressOpen && mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        progressOpen = false;
      }
    }

    try {
      final drafts = <InvoiceMailDraft>[];
      final problems = <String>[];
      for (var start = 0; start < targets.length; start += 10) {
        final batch = targets.sublist(start, min(start + 10, targets.length));
        final results = await Future.wait(
          <Future<({InvoiceMailDraft? draft, String? problem})>>[
            for (final target in batch)
              draftInvoiceMail(kind, target, note: note, resend: resend),
          ],
        );
        for (final (index, result) in results.indexed) {
          if (result.draft != null) {
            drafts.add(result.draft!);
          } else {
            problems.add('${batch[index].invoiceId}: ${result.problem}');
          }
        }
        progress.value =
            'Checked ${min(start + 10, targets.length)} of ${targets.length} invoices…';
      }
      if (problems.isNotEmpty) {
        closeProgress();
        await _showMailJobProblem(
          'Nothing was sent',
          'These invoices changed or cannot be sent. Review the list and try again.',
          problems,
        );
        return null;
      }
      progress.value = 'Handing ${drafts.length} invoices to the server…';
      final jobId = newInvoiceMailJobId();
      final response = await callInvoiceMailJobApi(
        '',
        body: <String, Object?>{
          'version': 1,
          'jobId': jobId,
          'kind': kind.name,
          'period': period.length > 100 ? period.substring(0, 100) : period,
          'notes': <String>[
            for (final line in notes.take(10))
              line.length > 500 ? line.substring(0, 500) : line,
          ],
          'items': <Object?>[for (final draft in drafts) draft.toJson()],
        },
      );
      closeProgress();
      if (!response.ok) {
        final details = response.errorDetails;
        await _showMailJobProblem(
          'Nothing was sent',
          response.errorMessage ?? 'The server refused the request.',
          <String>[
            if (details is List)
              for (final detail in details)
                if (detail is Map)
                  '${detail['invoiceId']}: ${detail['reason']}',
          ],
          activeJobId: response.errorCode == 'job_active' && details is Map
              ? details['jobId']?.toString()
              : null,
        );
        return null;
      }
      if (mounted) {
        final launchError = response.body?['launchError'];
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 8),
              content: Text(
                launchError is String
                    ? launchError
                    : drafts.length == 1
                    ? 'The server is sending invoice ${drafts.single.invoiceId}. '
                          'Progress is in Mail Reports.'
                    : 'The server is sending ${drafts.length} invoices. You can '
                          'close this page; progress is in Mail Reports.',
              ),
            ),
          );
        if (drafts.length > 1 || launchError is String) {
          unawaited(showInvoiceMailReports(context, jobId: jobId));
        }
      }
      return jobId;
    } catch (error, stackTrace) {
      closeProgress();
      debugPrint('Mail job submission failed: $error\n$stackTrace');
      await _showMailJobProblem(
        'Nothing was sent',
        'The invoices could not be handed to the server: $error',
        const <String>[],
      );
      return null;
    } finally {
      progress.dispose();
      if (mounted) setState(() => _submittingMailJob = false);
    }
  }

  Future<void> _showMailJobProblem(
    String title,
    String message,
    List<String> lines, {
    String? activeJobId,
  }) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AxisColors.blackPurple30,
        title: Text(title, style: heading2),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 420),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(message, style: body2),
                if (lines.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  SelectableText(lines.join('\n'), style: caption),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (activeJobId != null)
            TextButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                unawaited(showInvoiceMailReports(context, jobId: activeJobId));
              },
              child: const Text('Open its report'),
            ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  /// Opens the invoice as the server would email it.
  Future<void> _viewInvoicePdf(String invoiceId, {String? teacherId}) async {
    try {
      final invoice = (await _invoiceReference(invoiceId).get()).data();
      if (invoice == null) throw StateError('The invoice no longer exists.');
      final teacher = teacherId == null
          ? null
          : (await firestore.collection('users').doc(teacherId).get()).data();
      openPdfInNewTab(
        await renderStoredInvoicePdf(invoice: invoice, teacher: teacher),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('The PDF could not be drawn: $error')),
      );
    }
  }

  void _sendAllInvoices() {
    unawaited(_sendAllInvoicesAsync());
  }

  Future<void> _sendAllInvoicesAsync() async {
    if (_submittingMailJob) return;
    final plan = currentTabIndex == 0
        ? _studentSendAllPlan(DateTime.now())
        : _teacherSendAllPlan(DateTime.now());
    if (plan.items.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                [
                  'There are no unsent invoices to send.',
                  ...plan.notes,
                ].join(' '),
              ),
            ),
          );
      }
      return;
    }
    final decision = await _confirmInvoiceSend(
      title: plan.title,
      items: plan.items,
      notes: plan.notes,
      warnings: plan.warnings,
    );
    if (decision == null) return;
    await _submitInvoiceMailJob(
      kind: currentTabIndex == 0
          ? InvoiceMailJobKind.student
          : InvoiceMailJobKind.teacher,
      period: plan.period,
      targets: <InvoiceMailTarget>[
        for (final (index, item) in plan.items.indexed)
          if (item.sendable) plan.targets[index],
      ],
      notes: plan.notes,
    );
  }

  /// Shows what is about to be sent. Returns null when cancelled.
  Future<InvoiceSendDecision?> _confirmInvoiceSend({
    required String title,
    required List<InvoiceSendItem> items,
    List<String> notes = const <String>[],
    List<String> warnings = const <String>[],
    bool allowMessage = false,
  }) async {
    if (!mounted) return null;
    return showDialog<InvoiceSendDecision>(
      context: context,
      builder: (_) => InvoiceSendConfirmationDialog(
        title: title,
        items: items,
        notes: notes,
        warnings: warnings,
        allowMessage: allowMessage,
      ),
    );
  }

  void _sendSelectedInvoices() {
    unawaited(_sendSelectedInvoicesAsync());
  }

  /// Sends the selected students' unsent invoices together as one mail job.
  Future<void> _sendSelectedInvoicesAsync() async {
    if (_submittingMailJob) return;
    final selectedIds = Set<String>.of(_selectedStudentIds.value);
    if (selectedIds.isEmpty) return;
    final projection = _studentProjectionCache ??= _buildStudentProjection();
    final plan = studentSelectionSendPlan(
      rows: projection.rows,
      selectedIds: selectedIds,
    );
    final rangeLabel = _dateRangeLabel(_effectiveStudentDateRange);
    if (plan.items.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                selectedIds.length == 1
                    ? 'The selected student has no unsent invoices in '
                          '$rangeLabel.'
                    : 'None of the ${selectedIds.length} selected students has '
                          'unsent invoices in $rangeLabel.',
              ),
            ),
          );
      }
      return;
    }
    final skippedTotal = plan.skipped.values.fold<int>(0, (a, b) => a + b);
    final notes = <String>[
      'Every invoice shown for the selected students between $rangeLabel '
          'that has never been sent, is Pending Billing and bills more than '
          '\$0 is included, whatever month it is dated.',
      if (skippedTotal > 0)
        '$skippedTotal ${skippedTotal == 1 ? 'invoice was' : 'invoices were'} '
            'left out: ${[for (final MapEntry(key: reason, value: count) in plan.skipped.entries) '${reason.label} ($count)'].join(', ')}. '
            'Resend those one at a time.',
      if (plan.studentsWithNothing.isNotEmpty)
        'Nothing to send for: ${plan.studentsWithNothing.join(', ')}.',
    ];
    final decision = await _confirmInvoiceSend(
      title: plan.studentCount == 1
          ? 'Send ${plan.items.length == 1 ? 'invoice' : '${plan.items.length} invoices'} to ${plan.items.first.recipientName}'
          : 'Send ${plan.items.length} invoices to ${plan.studentCount} students',
      items: plan.items,
      notes: notes,
    );
    if (decision == null) return;
    final jobId = await _submitInvoiceMailJob(
      kind: InvoiceMailJobKind.student,
      period: plan.studentCount == 1
          ? 'Selected invoices for ${plan.items.first.recipientName}'
          : 'Selected invoices for ${plan.studentCount} students',
      targets: <InvoiceMailTarget>[
        for (final (index, item) in plan.items.indexed)
          if (item.sendable) plan.targets[index],
      ],
      notes: notes,
    );
    if (jobId != null) _selectedStudentIds.value = <String>{};
    _invalidateStudentProjection();
    if (mounted) setState(() {});
  }

  /// Student Send All: every unsent invoice dated this month, among the
  /// students the table currently shows.
  _InvoiceSendPlan _studentSendAllPlan(DateTime now) {
    final projection = _studentProjectionCache ??= _buildStudentProjection();
    final items = <InvoiceSendItem>[];
    final targets = <InvoiceMailTarget>[];
    final seen = <String>{};
    var olderUnsent = 0;
    for (final row in projection.rows.where(_studentDashboardRowIsVisible)) {
      final student = StudentData.fromJson(row.document.data()!);
      for (final entry in row.invoices) {
        final invoice = entry.invoice;
        if (!seen.add(invoice.invoiceId)) continue;
        final eligibility = invoiceBatchEligibility(
          status: invoice.invoiceStatus,
          issued: _studentInvoiceIsIssued(invoice),
          amount: invoice.amtPayable,
          inPeriod: isSameCalendarMonth(entry.date, now),
        );
        if (eligibility == InvoiceBatchEligibility.outsidePeriod) {
          olderUnsent++;
        }
        if (eligibility != InvoiceBatchEligibility.eligible) continue;
        items.add(
          InvoiceSendItem(
            invoiceId: invoice.invoiceId,
            recipientName: row.name,
            recipientEmail: student.email,
            amount: invoice.amtPayable,
            problem: isValidInvoiceEmail(student.email)
                ? null
                : 'the student has no valid email address',
          ),
        );
        targets.add(
          InvoiceMailTarget(invoiceId: invoice.invoiceId, recipientId: row.id),
        );
      }
    }
    final filtered =
        _searchQuery.trim().isNotEmpty ||
        _invoiceFilters.isNotEmpty ||
        _studentDateRange != null ||
        !_includeManualInvoices;
    return _InvoiceSendPlan(
      title: 'Send ${DateFormat('MMMM y').format(now)} invoices',
      period: DateFormat('MMMM y').format(now),
      items: items,
      targets: targets,
      notes: <String>[
        'Only invoices that have never been sent, are Pending Billing and are '
            'dated ${DateFormat('MMMM y').format(now)} are included.',
        if (olderUnsent > 0)
          '$olderUnsent unsent ${olderUnsent == 1 ? 'invoice is' : 'invoices are'} '
              'dated before this month and ${olderUnsent == 1 ? 'is' : 'are'} not '
              'included. Tick those students and use Send Selected to send '
              '${olderUnsent == 1 ? 'it' : 'them'}.',
        if (filtered)
          'Only students matching the current search, filters, date range and '
              'manual-invoice setting are included.',
      ],
    );
  }

  /// Teacher Send All: every unsent invoice for the selected month, among the
  /// teachers the table currently shows.
  _InvoiceSendPlan _teacherSendAllPlan(DateTime now) {
    final monthId = selectedTeacherMonthIdForYear();
    final monthLabel = formatMonthIdLabel(monthId);
    final items = <InvoiceSendItem>[];
    final targets = <InvoiceMailTarget>[];
    for (final row in _visibleTeacherRows()) {
      final teacher = TeacherData.fromJson(row.document.data()!);
      final invoiceId = teacher.invoiceIds[monthId];
      if (invoiceId == null) continue;
      final data = teachersInvoiceCache.registry[invoiceId]?.data();
      if (data == null) continue;
      final invoice = TeacherInvoiceData.fromJson(data);
      final eligibility = invoiceBatchEligibility(
        status: invoice.invoiceStatus,
        issued: invoiceIsIssued(data),
        amount: invoice.amtDue,
        inPeriod: true,
      );
      if (eligibility != InvoiceBatchEligibility.eligible) continue;
      items.add(
        InvoiceSendItem(
          invoiceId: invoiceId,
          recipientName: teacher.name,
          recipientEmail: teacher.email,
          amount: invoice.amtDue,
          problem: isValidInvoiceEmail(teacher.email)
              ? null
              : 'the teacher has no valid email address',
        ),
      );
      targets.add(
        InvoiceMailTarget(
          invoiceId: invoiceId,
          recipientId: row.id,
          monthId: monthId,
        ),
      );
    }
    final monthEnded = !isSameCalendarMonth(
      DateTime(
        int.parse(monthId.split('-')[1]),
        int.parse(monthId.split('-')[0]),
      ),
      now,
    );
    return _InvoiceSendPlan(
      title: 'Send $monthLabel teacher invoices',
      period: monthLabel,
      items: items,
      targets: targets,
      warnings: <String>[
        if (!monthEnded)
          '$monthLabel is not over yet. Student invoices sent later this month '
              'will add sessions these teacher invoices do not include.',
      ],
      notes: <String>[
        'Only $monthLabel invoices that have never been sent, are Pending '
            'Billing and pay more than \$0 are included.',
      ],
    );
  }

  bool _studentInvoiceIsIssued(StudentInvoiceData invoice) =>
      invoice.lifecycle.issuedAt != null || invoice.lifecycle.issueCount > 0;

  DocumentReference<JSON> _invoiceReference(String invoiceId) => firestore
      .collection('global')
      .doc('archives')
      .collection('invoices')
      .doc(invoiceId);

  String _sendHistoryWarning({
    required DateTime? issuedAt,
    required int issueCount,
    required InvoiceStatus status,
  }) {
    final when = issuedAt == null
        ? ''
        : ' on ${DateFormat('d MMM yyyy, HH:mm').format(issuedAt)}';
    final times = issueCount > 1 ? ' ($issueCount times so far)' : '';
    return 'This invoice was already sent$when$times and is '
        '${status.label}. Sending it will email it again.';
  }

  Future<void> _sendTeacherInvoice({
    required String teacherId,
    required TeacherData teacher,
    required String monthId,
  }) async {
    final invoiceId = teacher.invoiceIds[monthId];
    if (invoiceId == null || _submittingMailJob) return;
    final document = await _invoiceReference(invoiceId).get();
    final data = document.data();
    if (data == null) return;
    teachersInvoiceCache.registry[invoiceId] = document;
    final invoice = TeacherInvoiceData.fromJson(data);
    final issued = invoiceIsIssued(data);
    final decision = await _confirmInvoiceSend(
      allowMessage: true,
      title: 'Send ${formatMonthIdLabel(monthId)} invoice to ${teacher.name}',
      items: <InvoiceSendItem>[
        InvoiceSendItem(
          invoiceId: invoiceId,
          recipientName: teacher.name,
          recipientEmail: teacher.email,
          amount: invoice.amtDue,
          problem: invoice.invoiceStatus.isArchived
              ? 'the invoice is archived'
              : invoice.amtDue <= 0
              ? 'the invoice pays nothing'
              : isValidInvoiceEmail(teacher.email)
              ? null
              : 'the teacher has no valid email address',
        ),
      ],
      warnings: <String>[
        if (issued)
          _sendHistoryWarning(
            issuedAt: invoice.lifecycle.issuedAt,
            issueCount: invoice.lifecycle.issueCount,
            status: invoice.invoiceStatus,
          ),
      ],
    );
    if (decision == null) return;
    await _submitInvoiceMailJob(
      kind: InvoiceMailJobKind.teacher,
      period: '${formatMonthIdLabel(monthId)} · ${teacher.name}',
      targets: <InvoiceMailTarget>[
        InvoiceMailTarget(
          invoiceId: invoiceId,
          recipientId: teacherId,
          monthId: monthId,
        ),
      ],
      note: decision.message,
      resend: issued,
    );
    if (mounted) setState(() {});
  }

  InvoiceMailIssueRepository get _invoiceMailIssueRepository =>
      InvoiceMailIssueRepository(firestore);

  Future<void> _showHistoricalMailIssuesDialog() async {
    try {
      final issues = await _invoiceMailIssueRepository.loadOutstanding();
      if (!mounted) return;
      await _showInvoiceMailIssuesDialog(issues, includeResolve: true);
    } catch (error, stackTrace) {
      String? caseId;
      try {
        final capture = await armClient.captureException(
          error: error,
          stackTrace: stackTrace,
          feature: 'invoicing',
          operation: 'load_invoice_mail_issues',
          severity: ArmSeverity.moderate,
          category: 'data_read',
          handled: true,
        );
        caseId = capture.caseId;
      } catch (_) {}
      if (mounted) {
        showArmSnackBar(
          context,
          'Invoice mailing issues could not be loaded.',
          caseId: caseId,
        );
      }
    }
  }

  Future<void> _showInvoiceMailIssuesDialog(
    List<InvoiceMailIssue> initialIssues, {
    required bool includeResolve,
  }) async {
    if (!mounted) return;
    final issues = List<InvoiceMailIssue>.of(initialIssues);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => InvoiceMailIssuesDialog(
          issues: issues,
          onClose: () => Navigator.of(dialogContext).pop(),
          onResolve: includeResolve
              ? (issue) async {
                  final documentId = issue.documentId;
                  if (documentId == null) return;
                  await _invoiceMailIssueRepository.resolve(
                    issue,
                    resolvedBy: auth.currentUser?.email,
                  );
                  issues.remove(issue);
                  setDialogState(() {});
                }
              : null,
        ),
      ),
    );
  }

  /// Recalculates teacher pay from sent student invoices and brings the
  /// teacher invoices in line with it.
  ///
  /// Unsent invoices are created, updated or, when nothing is owed any more,
  /// deleted. Sent invoices are never rewritten; a difference is recorded in
  /// [_teacherInvoiceMismatches] and shown on the invoice instead.
  Future<int> fetchUpdatedTeacherInvoices() async {
    await classesCache.initAll(
      collection: firestore.collection('classes'),
      force: true,
    );
    await teachersCache.initAll(
      query: firestore
          .collection('users')
          .where('role', whereIn: const ['teacher', 'admin']),
      force: true,
    );
    final invoices = firestore
        .collection('global')
        .doc('archives')
        .collection('invoices');
    final studentInvoiceSnapshot = await invoices
        .where('invoiceType', isEqualTo: 'student')
        .get();
    final termAllocationSnapshot = await firestore
        .collection('global')
        .doc('state')
        .collection('allocations')
        .get();
    final assignmentSnapshot = await firestore
        .collection('classTeacherAssignments')
        .get();

    final classes = <String, TeacherPayClass>{};
    final classNames = <String, String>{};
    final enrolled = <String, Set<String>>{};
    final enrolledByTerm = <String, Map<String, Set<String>>>{};
    void enrol(String studentId, String classId, [String? termName]) {
      enrolled.putIfAbsent(studentId, () => <String>{}).add(classId);
      if (termName != null) {
        enrolledByTerm
            .putIfAbsent(termName, () => <String, Set<String>>{})
            .putIfAbsent(studentId, () => <String>{})
            .add(classId);
      }
    }

    for (final entry in classesCache.registry.entries) {
      final classData = ClassData.fromJson(entry.value.data()!);
      classes[entry.key] = TeacherPayClass(
        name: classData.name,
        studentIds: classData.studentIds.toSet(),
      );
      classNames[entry.key] = classData.name;
      for (final studentId in classData.studentIds) {
        enrol(studentId, entry.key);
      }
    }
    for (final document in termAllocationSnapshot.docs) {
      final allocation = TermAllocation.fromJson(document.data());
      for (final classEntry in allocation.sessions.entries) {
        for (final studentEntry in classEntry.value.entries) {
          if (studentEntry.value > 0) {
            enrol(studentEntry.key, classEntry.key, document.id);
          }
        }
      }
    }
    final assignmentsByClass = <String, List<ClassTeacherAssignment>>{};
    for (final document in assignmentSnapshot.docs) {
      final assignment = ClassTeacherAssignment.fromJson(document.data());
      assignmentsByClass
          .putIfAbsent(assignment.classId, () => <ClassTeacherAssignment>[])
          .add(assignment);
    }
    final fallbackTeacherByClass = <String, String>{};
    for (final entry in teachersCache.registry.entries) {
      for (final classId in TeacherData.fromJson(
        entry.value.data()!,
      ).classIds) {
        fallbackTeacherByClass.putIfAbsent(classId, () => entry.key);
      }
    }

    final pay = calculateTeacherPay(
      studentInvoices: {
        for (final document in studentInvoiceSnapshot.docs)
          document.id: document.data(),
      },
      classes: classes,
      enrolledClassIdsByStudent: enrolled,
      enrolledClassIdsByTerm: enrolledByTerm,
      assignmentsByClass: assignmentsByClass,
      fallbackTeacherByClass: fallbackTeacherByClass,
      lessonClasses: {
        for (final entry in classesCache.registry.entries)
          entry.key: ClassData.fromJson(entry.value.data()!),
      },
      globalState: GlobalState.fromJson(
        (await firestore.collection('global').doc('state').get()).data()!,
      ),
    );

    var numUpdated = 0;
    _teacherInvoiceMismatches.clear();
    final currency = NumberFormat.currency(symbol: r'$');
    for (final teacherEntry in teachersCache.registry.entries) {
      final teacherId = teacherEntry.key;
      final teacher = TeacherData.fromJson(teacherEntry.value.data()!);
      final monthIds = <String>{
        ...?pay.byTeacher[teacherId]?.keys,
        for (final monthId in teacher.invoiceIds.keys)
          if (_teacherMonthStart(monthId) case final start?
              when !start.isBefore(teacherPayStartMonth))
            monthId,
      };
      for (final monthId in monthIds) {
        final monthPay = pay.payFor(teacherId, monthId);
        final entries = monthPay?.entries(classNames) ?? const <InvoiceEntry>[];
        final amount = monthPay?.amount ?? 0;
        final existingId = teacher.invoiceIds[monthId];
        final existingDocument = existingId == null
            ? null
            : await invoices.doc(existingId).get();
        final existingData = existingDocument?.data();

        if (existingData != null) {
          final existing = TeacherInvoiceData.fromJson(existingData);
          final unchanged =
              (existing.amtDue - amount).abs() < 0.005 &&
              _sameInvoiceEntries(existing.entries, entries);
          if (invoiceIsIssued(existingData)) {
            if (!unchanged) {
              _teacherInvoiceMismatches[existingId!] =
                  'Sent as ${currency.format(existing.amtDue)}, but sent '
                  'student invoices now add up to ${currency.format(amount)}. '
                  'Sent invoices are not changed; settle the difference '
                  'manually.';
            }
            teachersInvoiceCache.registry[existingId!] = existingDocument!;
            continue;
          }
          if (monthPay == null || amount <= 0) {
            // Nothing is owed any more and the invoice was never sent.
            final batch = firestore.batch()
              ..delete(existingDocument!.reference)
              ..update(teacherEntry.value.reference, <String, Object?>{
                'invoiceIds.$monthId': FieldValue.delete(),
              });
            await batch.commit();
            teachersInvoiceCache.registry.remove(existingId);
            numUpdated++;
            continue;
          }
          if (unchanged) {
            teachersInvoiceCache.registry[existingId!] = existingDocument!;
            continue;
          }
          await updateDraftInvoice(
            existingDocument!.reference,
            <String, Object?>{
              'amtDue': amount,
              'entries': <JSON>[
                for (final entry in entries)
                  <String, Object?>{
                    'amt': entry.amt,
                    'desc': entry.desc,
                    'qty': entry.qty,
                    'rate': entry.rate,
                  },
              ],
              'teacherId': teacherId,
              'billingPeriod': monthId,
              'paySources': [
                for (final source in monthPay.sources) source.toJson(),
              ],
            },
          );
          teachersInvoiceCache.registry[existingId!] = await existingDocument
              .reference
              .get();
          numUpdated++;
          continue;
        }

        if (monthPay == null || amount <= 0) {
          if (existingId != null) {
            // The linked invoice no longer exists.
            await teacherEntry.value.reference.update(<String, Object?>{
              'invoiceIds.$monthId': FieldValue.delete(),
            });
            numUpdated++;
          }
          continue;
        }
        final reference = await newInvoiceDocumentReference(invoices);
        final generatedAt = DateTime.now();
        final invoice = TeacherInvoiceData(
          invoiceDateFormatted: generatedAt.toTimestampStringShort(),
          amtDue: amount,
          dueDateFormatted: generatedAt
              .add(const Duration(days: 14))
              .toTimestampStringShort(),
          invoiceStatus: InvoiceStatus.pendingBilling,
          entries: entries,
          invoiceId: reference.id,
          agencyName: teacher.agencyName.isNotEmpty
              ? teacher.agencyName
              : teacher.name,
          agencyContact: teacher.agencyContact,
          agencyEmail: teacher.agencyEmail,
          agencyAddress: teacher.agencyAddress,
          lifecycle: InvoiceLifecycle.generated(
            status: InvoiceStatus.pendingBilling,
            isManual: false,
            generatedAt: generatedAt,
            source: 'teacher_pay_from_student_invoices',
          ),
        );
        final batch = firestore.batch()
          ..set(reference, <String, Object?>{
            ...invoice.toJson(),
            'teacherId': teacherId,
            'billingPeriod': monthId,
            'paySources': [
              for (final source in monthPay.sources) source.toJson(),
            ],
          })
          ..update(teacherEntry.value.reference, <String, Object?>{
            'invoiceIds.$monthId': reference.id,
          });
        await batch.commit();
        teachersInvoiceCache.registry[reference.id] = await reference.get();
        numUpdated++;
      }
      teachersCache.registry[teacherId] = await teacherEntry.value.reference
          .get();
    }
    _teacherPay = pay;
    return numUpdated;
  }

  /// The first day of an `M-YYYY` month ID, or null when it is malformed.
  DateTime? _teacherMonthStart(String monthId) {
    final parts = monthId.split('-');
    if (parts.length != 2) return null;
    final month = int.tryParse(parts[0]);
    final year = int.tryParse(parts[1]);
    if (month == null || year == null || month < 1 || month > 12) return null;
    return DateTime(year, month);
  }

  bool _sameInvoiceEntries(List<InvoiceEntry> left, List<InvoiceEntry> right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      final a = left[index], b = right[index];
      if (a.desc != b.desc ||
          a.qty != b.qty ||
          (a.rate - b.rate).abs() >= 0.005 ||
          (a.amt - b.amt).abs() >= 0.005) {
        return false;
      }
    }
    return true;
  }
}
