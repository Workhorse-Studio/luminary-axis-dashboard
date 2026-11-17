part of axis_dashboard;

enum InvoiceTableGrouping { month, term }

enum InvoiceFilterProperty {
  name('Name'),
  className('Class'),
  amount('Amount'),
  period('Term / Month'),
  status('Status');

  final String label;
  const InvoiceFilterProperty(this.label);
}

class InvoiceViewFilter {
  final InvoiceFilterProperty property;
  final Set<String> values;

  const InvoiceViewFilter({required this.property, required this.values});

  String get label {
    final sortedValues = values.toList()..sort();
    return '${property.label}: ${sortedValues.join(', ')}';
  }
}

class InvoiceTablePeriod {
  final String key;
  final String label;
  final DateTime start;
  final DateTime end;
  final int? termIndex;

  const InvoiceTablePeriod({
    required this.key,
    required this.label,
    required this.start,
    required this.end,
    this.termIndex,
  });
}

class DisplayedStudentInvoice {
  final StudentInvoiceData invoice;
  final DateTime date;
  final int? termIndex;
  final bool isManual;

  const DisplayedStudentInvoice({
    required this.invoice,
    required this.date,
    required this.isManual,
    this.termIndex,
  });
}

class InvoiceDashboardRow {
  final String id;
  final String name;
  final DocumentSnapshot<JSON> document;
  final String remarks;
  final Set<String> classNames;
  final Map<String, List<DisplayedStudentInvoice>> invoicesByPeriod;

  const InvoiceDashboardRow({
    required this.id,
    required this.name,
    required this.document,
    required this.remarks,
    required this.classNames,
    required this.invoicesByPeriod,
  });

  Iterable<DisplayedStudentInvoice> get invoices =>
      invoicesByPeriod.values.expand((entries) => entries);
}

DateTime? parseArchivedInvoiceDate(String value) {
  for (final pattern in const <String>[
    'dd-MM-yyyy HH:mm:ss',
    'dd-MM-yyyy',
    'd-M-yyyy',
  ]) {
    try {
      return DateFormat(pattern).parseStrict(value);
    } on FormatException {
      // Try the next supported archive format.
    }
  }
  return null;
}

List<InvoiceTablePeriod> buildInvoiceTablePeriods({
  required InvoiceTableGrouping grouping,
  required DateTimeRange range,
  required List<TermData> terms,
}) {
  if (grouping == InvoiceTableGrouping.term) {
    return [
      for (var index = 0; index < terms.length; index++)
        if (terms[index] case final term)
          if (DateTime.fromMillisecondsSinceEpoch(
                term.termStartDate,
              ).isBefore(range.end) &&
              DateTime.fromMillisecondsSinceEpoch(
                term.hasEndDateSet
                    ? term.termEndDate
                    : range.end.millisecondsSinceEpoch,
              ).isAfter(range.start))
            InvoiceTablePeriod(
              key: 'term-$index',
              label: term.termName,
              start: DateTime.fromMillisecondsSinceEpoch(term.termStartDate),
              end: DateTime.fromMillisecondsSinceEpoch(
                term.hasEndDateSet
                    ? term.termEndDate
                    : range.end.millisecondsSinceEpoch,
              ),
              termIndex: index,
            ),
    ];
  }

  final periods = <InvoiceTablePeriod>[];
  var cursor = DateTime(range.start.year, range.start.month);
  final lastMonth = DateTime(range.end.year, range.end.month);
  while (!cursor.isAfter(lastMonth)) {
    final nextMonth = DateTime(cursor.year, cursor.month + 1);
    periods.add(
      InvoiceTablePeriod(
        key: 'month-${cursor.year}-${cursor.month}',
        label: DateFormat('MMM yyyy').format(cursor),
        start: cursor,
        end: nextMonth.subtract(const Duration(microseconds: 1)),
      ),
    );
    cursor = nextMonth;
  }
  return periods;
}

bool invoiceDashboardRowMatchesFilters(
  InvoiceDashboardRow row,
  List<InvoiceViewFilter> filters,
) {
  final invoices = row.invoices.toList();
  return filters.every((filter) {
    return switch (filter.property) {
      InvoiceFilterProperty.name => filter.values.contains(row.name),
      InvoiceFilterProperty.className => row.classNames.any(
        filter.values.contains,
      ),
      InvoiceFilterProperty.amount => invoices.any(
        (entry) => filter.values.contains(
          entry.invoice.amtPayable.toStringAsFixed(2),
        ),
      ),
      InvoiceFilterProperty.period => row.invoicesByPeriod.entries.any(
        (entry) => entry.value.isNotEmpty && filter.values.contains(entry.key),
      ),
      InvoiceFilterProperty.status => invoices.any(
        (entry) => filter.values.contains(entry.invoice.invoiceStatus.label),
      ),
    };
  });
}

/// The height of one invoice link in a period cell. The row height is derived
/// from it, so a cell always fits every invoice it lists.
const double invoiceDashboardEntryHeight = 26;

double invoiceDashboardRowHeight(InvoiceDashboardRow row) {
  final largestCell = row.invoicesByPeriod.values.fold<int>(
    0,
    (largest, entries) => max(largest, entries.length),
  );
  // 12 for the cell's vertical padding, plus a little breathing room.
  return max(68, 16 + largestCell * invoiceDashboardEntryHeight).toDouble();
}

/// Whole days past the due date in Singapore time (0 until it is overdue).
/// Uses the same rule as the server's automatic Pending Late Payment change.
int invoiceOverdueDays(StudentInvoiceData invoice, {DateTime? now}) => max(
  0,
  doc.invoiceDaysPastDue(invoice.dueDateFormatted, now ?? DateTime.now()) ?? 0,
);

String _days(int count) => count == 1 ? '1 day' : '$count days';

/// Where an invoice stands on payment, for its tooltip.
String invoicePaymentTimingLabel(StudentInvoiceData invoice, {DateTime? now}) {
  switch (invoice.invoiceStatus) {
    case InvoiceStatus.pendingBilling:
      return 'Not sent yet';
    case InvoiceStatus.paymentReceived:
      return 'Paid';
    case InvoiceStatus.archived:
      return 'Archived';
    case InvoiceStatus.pendingPayment:
    case InvoiceStatus.pendingLatePayment:
      final days = doc.invoiceDaysPastDue(
        invoice.dueDateFormatted,
        now ?? DateTime.now(),
      );
      if (days == null) return 'Due date unknown';
      if (days < 0) return 'Due in ${_days(-days)}';
      if (days == 0) return 'Due today';
      return 'Overdue by ${_days(days)}';
  }
}

String invoiceDashboardTooltip(
  DisplayedStudentInvoice entry, {
  DateTime? now,
}) =>
    'Invoiced ${DateFormat('dd/MM/yy').format(entry.date)}\n'
    '${invoicePaymentTimingLabel(entry.invoice, now: now)}';

int compareDisplayedStudentInvoices(
  DisplayedStudentInvoice left,
  DisplayedStudentInvoice right,
) {
  if (left.isManual != right.isManual) return left.isManual ? 1 : -1;
  final dateComparison = left.date.compareTo(right.date);
  if (dateComparison != 0) return dateComparison;
  return left.invoice.invoiceId.compareTo(right.invoice.invoiceId);
}

class InvoiceDashboardTable extends StatelessWidget {
  final List<InvoiceDashboardRow> rows;
  final List<InvoiceTablePeriod> periods;
  final ValueNotifier<Set<String>> selectedRowIds;
  final TextEditingController searchController;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<String> onSearchSubmitted;
  final VoidCallback onClearSearch;
  final List<Widget> toolbarControls;
  final ValueChanged<bool> onSelectAll;
  final void Function(String rowId, bool selected) onSelectRow;
  final ValueChanged<InvoiceDashboardRow> onNameTap;
  final TextEditingController Function(InvoiceDashboardRow row)
  remarksControllerFor;
  final void Function(InvoiceDashboardRow row, String value) onRemarksChanged;
  final void Function(
    InvoiceDashboardRow row,
    DisplayedStudentInvoice invoice,
  )
  onInvoiceTap;

  const InvoiceDashboardTable({
    required this.rows,
    required this.periods,
    required this.selectedRowIds,
    required this.searchController,
    required this.searchQuery,
    required this.onSearchChanged,
    required this.onSearchSubmitted,
    required this.onClearSearch,
    this.toolbarControls = const <Widget>[],
    required this.onSelectAll,
    required this.onSelectRow,
    required this.onNameTap,
    required this.remarksControllerFor,
    required this.onRemarksChanged,
    required this.onInvoiceTap,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(
          color: AxisColors.blackPurple20.withValues(alpha: 0.45),
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        children: [
          _InvoiceTableToolbar(
            controls: toolbarControls,
            searchField: SizedBox(
              width: 360,
              height: 44,
              child: TextField(
                key: const ValueKey('invoice-name-search'),
                controller: searchController,
                onChanged: onSearchChanged,
                onSubmitted: onSearchSubmitted,
                style: body2,
                textInputAction: TextInputAction.search,
                decoration: axisInputDecoration(
                  hintText: 'Filter table',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: searchQuery.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear table filter',
                          onPressed: onClearSearch,
                          icon: const Icon(Icons.close, size: 20),
                        ),
                ),
              ),
            ),
          ),
          Divider(
            height: 1,
            color: AxisColors.blackPurple20.withValues(alpha: 0.35),
          ),
          Expanded(
            child: rows.isEmpty
                ? Center(
                    child: Text(
                      searchQuery.isEmpty
                          ? 'No invoice entries found.'
                          : 'No table entries match the current filters.',
                      style: body2,
                    ),
                  )
                : Theme(
                    data: theme.copyWith(
                      textTheme: theme.textTheme.copyWith(bodySmall: body2),
                    ),
                    child: DataTable2(
                      key: ValueKey(
                        'student-invoice-table-${periods.map((e) => e.key).join('-')}',
                      ),
                      fixedLeftColumns: 1,
                      // One pixel wider than the fixed columns, which
                      // DataTable2 requires to lay out without clipping.
                      minWidth: 510 + periods.length * 180 + 1,
                      columnSpacing: 0,
                      horizontalMargin: 0,
                      headingRowHeight: 48,
                      dataRowHeight: 68,
                      isVerticalScrollBarVisible: true,
                      isHorizontalScrollBarVisible: true,
                      dividerThickness: 0.5,
                      showCheckboxColumn: false,
                      border: TableBorder(
                        verticalInside: BorderSide(
                          color: AxisColors.blackPurple20.withValues(
                            alpha: 0.3,
                          ),
                        ),
                        horizontalInside: BorderSide(
                          color: AxisColors.blackPurple20.withValues(
                            alpha: 0.22,
                          ),
                        ),
                      ),
                      columns: [
                        DataColumn2(
                          fixedWidth: 250,
                          label: _TableHeaderCell(
                            child: Row(
                              children: [
                                ValueListenableBuilder<Set<String>>(
                                  valueListenable: selectedRowIds,
                                  builder: (context, selectedIds, _) {
                                    final allSelected =
                                        rows.isNotEmpty &&
                                        rows.every(
                                          (row) => selectedIds.contains(row.id),
                                        );
                                    final someSelected = rows.any(
                                      (row) => selectedIds.contains(row.id),
                                    );
                                    return Checkbox(
                                      key: const ValueKey(
                                        'invoice-select-all',
                                      ),
                                      value: allSelected
                                          ? true
                                          : (someSelected ? null : false),
                                      tristate: true,
                                      onChanged: (value) =>
                                          onSelectAll(value ?? false),
                                    );
                                  },
                                ),
                                const SizedBox(width: 4),
                                const Text('Name'),
                              ],
                            ),
                          ),
                        ),
                        const DataColumn2(
                          fixedWidth: 260,
                          label: _TableHeaderCell(child: Text('Remarks')),
                        ),
                        for (final period in periods)
                          DataColumn2(
                            fixedWidth: 180,
                            label: _TableHeaderCell(
                              child: Text(
                                period.label,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                      ],
                      rows: [
                        for (final row in rows)
                          DataRow2(
                            key: ValueKey('student-invoice-row-${row.id}'),
                            specificRowHeight: invoiceDashboardRowHeight(row),
                            cells: [
                              DataCell(
                                _InvoiceSelectionHighlight(
                                  rowId: row.id,
                                  selectedRowIds: selectedRowIds,
                                  child: _TableBodyCell(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        ValueListenableBuilder<Set<String>>(
                                          valueListenable: selectedRowIds,
                                          builder: (context, selectedIds, _) =>
                                              Checkbox(
                                                key: ValueKey(
                                                  'invoice-select-${row.id}',
                                                ),
                                                value: selectedIds.contains(
                                                  row.id,
                                                ),
                                                onChanged: (value) =>
                                                    onSelectRow(
                                                      row.id,
                                                      value ?? false,
                                                    ),
                                              ),
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              top: 13,
                                            ),
                                            child: InkWell(
                                              onTap: () => onNameTap(row),
                                              child: Text(
                                                row.name,
                                                style: body2.copyWith(
                                                  color: AxisColors.white50
                                                      .withValues(alpha: 0.78),
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              DataCell(
                                _InvoiceSelectionHighlight(
                                  rowId: row.id,
                                  selectedRowIds: selectedRowIds,
                                  child: _TableBodyCell(
                                    child: TextField(
                                      key: ValueKey(
                                        'student-remarks-${row.id}',
                                      ),
                                      controller: remarksControllerFor(row),
                                      onChanged: (value) =>
                                          onRemarksChanged(row, value),
                                      style: caption,
                                      maxLines: 1,
                                      decoration: InputDecoration(
                                        isDense: true,
                                        hintText: 'Add remark',
                                        hintStyle: caption,
                                        border: InputBorder.none,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              for (final period in periods)
                                DataCell(
                                  _InvoiceSelectionHighlight(
                                    rowId: row.id,
                                    selectedRowIds: selectedRowIds,
                                    child: _InvoicePeriodCell(
                                      entries:
                                          row.invoicesByPeriod[period.key] ??
                                          const <DisplayedStudentInvoice>[],
                                      onTap: (invoice) =>
                                          onInvoiceTap(row, invoice),
                                    ),
                                  ),
                                ),
                            ],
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

class _InvoiceTableToolbar extends StatelessWidget {
  final List<Widget> controls;
  final Widget searchField;

  const _InvoiceTableToolbar({
    required this.controls,
    required this.searchField,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 76,
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: Row(
        key: const ValueKey('invoice-table-toolbar'),
        children: [
          for (var index = 0; index < controls.length; index++) ...[
            if (index > 0) const SizedBox(width: 12),
            controls[index],
          ],
          if (controls.isNotEmpty) const SizedBox(width: 24),
          searchField,
        ],
      ),
    ),
  );
}

class _InvoiceSelectionHighlight extends StatelessWidget {
  final String rowId;
  final ValueNotifier<Set<String>> selectedRowIds;
  final Widget child;

  const _InvoiceSelectionHighlight({
    required this.rowId,
    required this.selectedRowIds,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Set<String>>(
    valueListenable: selectedRowIds,
    child: child,
    builder: (context, selectedIds, child) => Semantics(
      selected: selectedIds.contains(rowId),
      child: ColoredBox(
        key: ValueKey('invoice-row-highlight-$rowId'),
        color: selectedIds.contains(rowId)
            ? AxisColors.lilacPurple50.withValues(alpha: 0.14)
            : Colors.transparent,
        child: child!,
      ),
    ),
  );
}

class _TableHeaderCell extends StatelessWidget {
  final Widget child;
  const _TableHeaderCell({required this.child});

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: DefaultTextStyle(
          style: body2.copyWith(fontWeight: FontWeight.w600),
          child: child,
        ),
      ),
    ),
  );
}

class _TableBodyCell extends StatelessWidget {
  final Widget child;
  const _TableBodyCell({required this.child});

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: child,
    ),
  );
}

class _InvoicePeriodCell extends StatelessWidget {
  final List<DisplayedStudentInvoice> entries;
  final ValueChanged<DisplayedStudentInvoice> onTap;

  const _InvoicePeriodCell({required this.entries, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final orderedEntries = entries.toList()
      ..sort(compareDisplayedStudentInvoices);
    return SizedBox.expand(
      child: orderedEntries.isEmpty
          ? const SizedBox.shrink()
          : Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 6,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in orderedEntries)
                    TooltipVisibility(
                      visible: true,
                      child: Tooltip(
                        message: invoiceDashboardTooltip(entry),
                        waitDuration: const Duration(milliseconds: 150),
                        showDuration: const Duration(seconds: 5),
                        child: InkWell(
                          key: ValueKey(
                            'open-invoice-${entry.invoice.invoiceId}',
                          ),
                          onTap: () => onTap(entry),
                          child: SizedBox(
                            height: invoiceDashboardEntryHeight,
                            child: Builder(
                              builder: (context) {
                                final labelColor = _invoiceStatusForeground(
                                  entry.invoice.invoiceStatus,
                                );
                                return Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (entry.isManual) ...[
                                      Icon(
                                        Icons.description_outlined,
                                        size: 14,
                                        color: labelColor.withValues(
                                          alpha: 0.5,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                    ],
                                    Text(
                                      '\$${entry.invoice.amtPayable.toStringAsFixed(2)}',
                                      style: body2.copyWith(
                                        color: labelColor,
                                        decoration: TextDecoration.underline,
                                        decorationColor: labelColor,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

Color _invoiceStatusForeground(InvoiceStatus status) => switch (status) {
  InvoiceStatus.pendingBilling => Colors.lightBlueAccent,
  InvoiceStatus.pendingPayment => Colors.amberAccent,
  InvoiceStatus.pendingLatePayment => Colors.redAccent,
  InvoiceStatus.paymentReceived => Colors.greenAccent,
  InvoiceStatus.archived => Colors.white38,
};

class InvoiceFilterDialog extends StatefulWidget {
  final Map<InvoiceFilterProperty, List<(String, String)>> options;

  const InvoiceFilterDialog({required this.options, super.key});

  @override
  State<InvoiceFilterDialog> createState() => _InvoiceFilterDialogState();
}

class _InvoiceFilterDialogState extends State<InvoiceFilterDialog> {
  InvoiceFilterProperty property = InvoiceFilterProperty.name;
  final Set<String> values = {};

  @override
  Widget build(BuildContext context) {
    final options = widget.options[property] ?? const <(String, String)>[];
    return AxisControlTheme(
      child: AlertDialog(
        key: const ValueKey('invoice-filter-dialog'),
        backgroundColor: AxisColors.blackPurple30,
        title: Text('Add filter', style: heading2),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<InvoiceFilterProperty>(
                key: const ValueKey('invoice-filter-property'),
                initialValue: property,
                dropdownColor: AxisColors.blackPurple30,
                style: body2,
                decoration: axisInputDecoration(
                  labelText: 'Property',
                ),
                items: [
                  for (final item in InvoiceFilterProperty.values)
                    DropdownMenuItem(value: item, child: Text(item.label)),
                ],
                onChanged: (newProperty) {
                  if (newProperty == null) return;
                  setState(() {
                    property = newProperty;
                    values.clear();
                  });
                },
              ),
              const SizedBox(height: 16),
              Text('Values', style: heading3),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: options.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text('No values are available.', style: body2),
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: [
                          for (final option in options)
                            CheckboxListTile(
                              key: ValueKey(
                                'invoice-filter-value-${property.name}-${option.$2}',
                              ),
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(option.$1, style: body2),
                              value: values.contains(option.$2),
                              onChanged: (selected) => setState(() {
                                if (selected ?? false) {
                                  values.add(option.$2);
                                } else {
                                  values.remove(option.$2);
                                }
                              }),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
        actions: [
          AxisButton.text(
            label: 'Cancel',
            onPressed: () => Navigator.of(context).pop(),
          ),
          AxisButton.text(
            key: const ValueKey('invoice-filter-done'),
            label: 'Done',
            isHighlighted: true,
            onPressed: values.isEmpty
                ? null
                : () => Navigator.of(context).pop(
                    InvoiceViewFilter(
                      property: property,
                      values: Set.of(values),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class InvoiceDateTimeRangeDialog extends StatefulWidget {
  final DateTimeRange initialRange;

  const InvoiceDateTimeRangeDialog({required this.initialRange, super.key});

  @override
  State<InvoiceDateTimeRangeDialog> createState() =>
      _InvoiceDateTimeRangeDialogState();
}

class _InvoiceDateTimeRangeDialogState
    extends State<InvoiceDateTimeRangeDialog> {
  static final DateFormat _format = DateFormat('yyyy-MM-dd HH:mm:ss');
  late final TextEditingController startController;
  late final TextEditingController endController;
  String? error;

  @override
  void initState() {
    super.initState();
    startController = TextEditingController(
      text: _format.format(widget.initialRange.start),
    );
    endController = TextEditingController(
      text: _format.format(widget.initialRange.end),
    );
  }

  @override
  void dispose() {
    startController.dispose();
    endController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AxisControlTheme(
    child: AlertDialog(
      key: const ValueKey('invoice-date-range-dialog'),
      backgroundColor: AxisColors.blackPurple30,
      title: Text('Choose date and time range', style: heading2),
      content: SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildField('Start', startController, isStart: true),
            const SizedBox(height: 16),
            _buildField('End', endController, isStart: false),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                error ?? 'Use yyyy-MM-dd HH:mm:ss for second-level precision.',
                style: caption.copyWith(
                  color: error == null ? body2.color : Colors.redAccent,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        AxisButton.text(
          label: 'Cancel',
          onPressed: () => Navigator.of(context).pop(),
        ),
        AxisButton.text(
          key: const ValueKey('invoice-date-range-apply'),
          label: 'Apply',
          isHighlighted: true,
          onPressed: _apply,
        ),
      ],
    ),
  );

  Widget _buildField(
    String label,
    TextEditingController controller, {
    required bool isStart,
  }) => TextField(
    key: ValueKey('invoice-${isStart ? 'start' : 'end'}-date-time'),
    controller: controller,
    style: body2,
    decoration: axisInputDecoration(
      labelText: label,
      suffixIcon: IconButton(
        tooltip: 'Choose $label date and time',
        icon: const Icon(Icons.calendar_month_outlined),
        onPressed: () => _pickDateTime(controller),
      ),
    ),
  );

  Future<void> _pickDateTime(TextEditingController controller) async {
    DateTime initial;
    try {
      initial = _format.parseStrict(controller.text.trim());
    } on FormatException {
      initial = DateTime.now();
    }
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return;
    controller.text = _format.format(
      DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
        initial.second,
      ),
    );
  }

  void _apply() {
    try {
      final start = _format.parseStrict(startController.text.trim());
      final end = _format.parseStrict(endController.text.trim());
      if (!end.isAfter(start)) {
        setState(() => error = 'End must be later than start.');
        return;
      }
      Navigator.of(context).pop(DateTimeRange(start: start, end: end));
    } on FormatException {
      setState(() => error = 'Enter both values as yyyy-MM-dd HH:mm:ss.');
    }
  }
}
