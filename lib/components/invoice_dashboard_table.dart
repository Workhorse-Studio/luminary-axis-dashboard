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

class InvoiceDashboardTable extends StatelessWidget {
  final List<InvoiceDashboardRow> rows;
  final List<InvoiceTablePeriod> periods;
  final Set<String> selectedRowIds;
  final TextEditingController searchController;
  final String searchQuery;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<String> onSearchSubmitted;
  final VoidCallback onClearSearch;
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
    final allSelected =
        rows.isNotEmpty && rows.every((row) => selectedRowIds.contains(row.id));
    final someSelected = rows.any((row) => selectedRowIds.contains(row.id));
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
          Padding(
            padding: const EdgeInsets.all(12),
            child: Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: SizedBox(
                  height: 44,
                  child: TextField(
                    key: const ValueKey('invoice-name-search'),
                    controller: searchController,
                    onChanged: onSearchChanged,
                    onSubmitted: onSearchSubmitted,
                    style: body2,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Filter table',
                      hintStyle: body2,
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: searchQuery.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear table filter',
                              onPressed: onClearSearch,
                              icon: const Icon(Icons.close, size: 20),
                            ),
                      border: const OutlineInputBorder(),
                    ),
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
                      minWidth: 510 + periods.length * 164,
                      columnSpacing: 0,
                      horizontalMargin: 0,
                      headingRowHeight: 48,
                      dataRowHeight: 68,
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
                                Checkbox(
                                  key: const ValueKey('invoice-select-all'),
                                  value: allSelected
                                      ? true
                                      : (someSelected ? null : false),
                                  tristate: true,
                                  onChanged: (value) =>
                                      onSelectAll(value ?? false),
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
                            fixedWidth: 164,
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
                            selected: selectedRowIds.contains(row.id),
                            cells: [
                              DataCell(
                                _TableBodyCell(
                                  color: AxisColors.blackPurple50,
                                  child: Row(
                                    children: [
                                      Checkbox(
                                        key: ValueKey(
                                          'invoice-select-${row.id}',
                                        ),
                                        value: selectedRowIds.contains(row.id),
                                        onChanged: (value) =>
                                            onSelectRow(row.id, value ?? false),
                                      ),
                                      const SizedBox(width: 4),
                                      Expanded(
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
                                    ],
                                  ),
                                ),
                              ),
                              DataCell(
                                _TableBodyCell(
                                  child: TextField(
                                    key: ValueKey('student-remarks-${row.id}'),
                                    controller: remarksControllerFor(row),
                                    onChanged: (value) =>
                                        onRemarksChanged(row, value),
                                    style: body2.copyWith(fontSize: 14),
                                    maxLines: 1,
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: 'Add remark',
                                      hintStyle: body2.copyWith(fontSize: 14),
                                      border: InputBorder.none,
                                    ),
                                  ),
                                ),
                              ),
                              for (final period in periods)
                                DataCell(
                                  _InvoicePeriodCell(
                                    entries:
                                        row.invoicesByPeriod[period.key] ??
                                        const <DisplayedStudentInvoice>[],
                                    onTap: (invoice) =>
                                        onInvoiceTap(row, invoice),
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
  final Color? color;
  const _TableBodyCell({required this.child, this.color});

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: ColoredBox(
      color: color ?? Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: child,
      ),
    ),
  );
}

class _InvoicePeriodCell extends StatelessWidget {
  final List<DisplayedStudentInvoice> entries;
  final ValueChanged<DisplayedStudentInvoice> onTap;

  const _InvoicePeriodCell({required this.entries, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final backgroundColor = _invoiceCellColor(entries);
    return SizedBox.expand(
      child: ColoredBox(
        color: backgroundColor,
        child: entries.isEmpty
            ? const SizedBox.shrink()
            : SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final entry in entries)
                      InkWell(
                        key: ValueKey(
                          'open-invoice-${entry.invoice.invoiceId}',
                        ),
                        onTap: () => onTap(entry),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (entry.isManual) ...[
                                const Icon(
                                  Icons.description_outlined,
                                  size: 14,
                                ),
                                const SizedBox(width: 5),
                              ],
                              Flexible(
                                child: Text(
                                  '\$${entry.invoice.amtPayable.toStringAsFixed(2)}',
                                  style: body2.copyWith(
                                    color: _invoiceStatusForeground(
                                      entry.invoice.invoiceStatus,
                                    ),
                                    decoration: TextDecoration.underline,
                                    decorationColor: _invoiceStatusForeground(
                                      entry.invoice.invoiceStatus,
                                    ),
                                    fontWeight: FontWeight.w600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

Color _invoiceCellColor(List<DisplayedStudentInvoice> entries) {
  if (entries.isEmpty) {
    return AxisColors.blackPurple20.withValues(alpha: 0.12);
  }
  final statuses = entries.map((entry) => entry.invoice.invoiceStatus).toSet();
  if (statuses.contains(InvoiceStatus.pendingLatePayment)) {
    return Colors.red.withValues(alpha: 0.18);
  }
  if (statuses.contains(InvoiceStatus.pendingPayment)) {
    return Colors.amber.withValues(alpha: 0.18);
  }
  if (statuses.contains(InvoiceStatus.pendingBilling)) {
    return Colors.blue.withValues(alpha: 0.16);
  }
  return Colors.green.withValues(alpha: 0.16);
}

Color _invoiceStatusForeground(InvoiceStatus status) => switch (status) {
  InvoiceStatus.pendingBilling => Colors.lightBlueAccent,
  InvoiceStatus.pendingPayment => Colors.amberAccent,
  InvoiceStatus.pendingLatePayment => Colors.redAccent,
  InvoiceStatus.paymentReceived => Colors.greenAccent,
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
    return AlertDialog(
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
              decoration: const InputDecoration(
                labelText: 'Property',
                border: OutlineInputBorder(),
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
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey('invoice-filter-done'),
          onPressed: values.isEmpty
              ? null
              : () => Navigator.of(context).pop(
                  InvoiceViewFilter(property: property, values: Set.of(values)),
                ),
          child: const Text('Done'),
        ),
      ],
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
  Widget build(BuildContext context) => AlertDialog(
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
              style: body2.copyWith(
                color: error == null ? body2.color : Colors.redAccent,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('invoice-date-range-apply'),
        onPressed: _apply,
        child: const Text('Apply'),
      ),
    ],
  );

  Widget _buildField(
    String label,
    TextEditingController controller, {
    required bool isStart,
  }) => TextField(
    key: ValueKey('invoice-${isStart ? 'start' : 'end'}-date-time'),
    controller: controller,
    style: body2,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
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
