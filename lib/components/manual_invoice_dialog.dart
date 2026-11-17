part of axis_dashboard;

/// Saves and sends one manual invoice per student, returning whether the
/// send was handed to the server.
typedef ManualInvoiceSendCallback =
    Future<bool> Function(
      List<({StudentData student, StudentInvoiceData invoice})> invoices,
    );

typedef _ManualInvoiceEntryControllers = ({
  TextEditingController description,
  FocusNode descriptionFocus,
  TextEditingController quantity,
  TextEditingController rate,
});

InvoiceEntry createManualInvoiceEntry({
  required String description,
  required int quantity,
  required double rate,
}) => (
  desc: description,
  qty: quantity,
  rate: rate,
  amt: quantity * rate,
);

StudentInvoiceData createManualStudentInvoice({
  required StudentData student,
  required List<InvoiceEntry> entries,
  DateTime? generatedAt,
  String? invoiceId,
}) {
  final createdAt = generatedAt ?? DateTime.now();
  return StudentInvoiceData(
    invoiceDateFormatted: createdAt.toTimestampStringShort(),
    address: student.address,
    amtPayable: entries.fold(0, (total, entry) => total + entry.amt),
    dueDateFormatted: createdAt
        .add(const Duration(days: 7))
        .toTimestampStringShort(),
    entries: entries,
    invoiceId: invoiceId ?? generateInvoiceId(),
    parentName: student.parentName,
    studentName: student.name,
    invoiceStatus: InvoiceStatus.pendingBilling,
    terms: 'Custom',
    lifecycle: InvoiceLifecycle.generated(
      status: InvoiceStatus.pendingBilling,
      isManual: true,
      generatedAt: createdAt,
      source: 'manual_invoice_created',
    ),
  );
}

/// Saves a new unsent manual invoice for [studentId] carrying [source]'s
/// lines, so a sent invoice can be corrected and sent again.
Future<StudentInvoiceData> duplicateAsManualStudentInvoice({
  required CollectionReference<JSON> invoices,
  required StudentInvoiceData source,
  required StudentData student,
  required String studentId,
}) async {
  final reference = await newInvoiceDocumentReference(invoices);
  final copy = createManualStudentInvoice(
    student: student,
    entries: List.of(source.entries),
    invoiceId: reference.id,
  );
  await reference.set(copy.toJson()..['studentId'] = studentId);
  return copy;
}

/// Class names to suggest while [query] is typed into a manual invoice line.
///
/// Teacher pay credits a line to a class by its description, so suggesting
/// exact class names keeps extra lessons attributable. A name matches when it
/// contains every word of [query]. The student's own classes come first, then
/// names starting with the query, then the rest alphabetically. A query that
/// already equals a class name gets no suggestions.
List<String> manualInvoiceDescriptionSuggestions({
  required String query,
  required Iterable<String> classNames,
  Set<String> enrolledClassNames = const {},
  int limit = 8,
}) {
  final normalised = _normalisedClassName(query);
  if (normalised.isEmpty) return const [];
  final words = normalised.split(' ');
  final names = <String>{
    for (final name in classNames)
      if (name.trim().isNotEmpty) name.trim(),
  };
  if (names.any((name) => _normalisedClassName(name) == normalised)) {
    return const [];
  }
  int rank(String name) {
    final lower = _normalisedClassName(name);
    return (enrolledClassNames.contains(name) ? 0 : 2) +
        (lower.startsWith(normalised) ? 0 : 1);
  }

  final matches =
      names
          .where((name) => words.every(_normalisedClassName(name).contains))
          .toList()
        ..sort((left, right) {
          final byRank = rank(left).compareTo(rank(right));
          return byRank != 0 ? byRank : left.compareTo(right);
        });
  return matches.take(limit).toList();
}

class ManualInvoiceDialog extends StatefulWidget {
  final List<StudentData> students;
  final ManualInvoiceSendCallback onSend;

  /// Every class name, suggested while a line description is typed.
  final List<String> classNames;

  /// The names of the classes [StudentData] is enrolled in, suggested first.
  final Set<String> Function(StudentData student)? enrolledClassNamesOf;

  /// When two or more students are given, the dialog drafts one set of lines
  /// for all of them instead of asking for a student, suggests only the
  /// classes every one of them is in, and sends each their own invoice.
  final List<StudentData> bulkStudents;

  const ManualInvoiceDialog({
    required this.students,
    required this.onSend,
    this.classNames = const [],
    this.enrolledClassNamesOf,
    this.bulkStudents = const [],
    super.key,
  });

  @override
  State<ManualInvoiceDialog> createState() => _ManualInvoiceDialogState();
}

class _ManualInvoiceDialogState extends State<ManualInvoiceDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final List<_ManualInvoiceEntryControllers> _entryControllers = [];
  final TextEditingController _studentSearchController =
      TextEditingController();
  StudentData? _selectedStudent;
  List<({StudentData student, StudentInvoiceData invoice})>? _previews;

  /// Each student's invoice ID, kept across previews so a send retried after
  /// editing the draft overwrites the unsent invoice instead of adding one.
  final Map<StudentData, String> _invoiceIds = Map.identity();

  bool get _isBulk => widget.bulkStudents.length > 1;

  /// The bulk students still being invoiced; any can be removed but the last.
  late final List<StudentData> _bulkStudents = List.of(widget.bulkStudents);

  /// The classes every bulk student is enrolled in.
  Set<String> get _sharedClassNames => _isBulk
      ? _bulkStudents
            .map(
              (student) =>
                  widget.enrolledClassNamesOf?.call(student) ??
                  const <String>{},
            )
            .reduce((shared, names) => shared.intersection(names))
      : const <String>{};

  List<StudentData> get _invoicedStudents =>
      _isBulk ? _bulkStudents : [?_selectedStudent];
  bool _isSending = false;

  /// Set once a send has been handed to [ManualInvoiceDialog.onSend], which
  /// may have saved drafts; students can no longer be left out after that.
  bool _sendAttempted = false;

  @override
  void initState() {
    super.initState();
    _addEntry(rebuild: false);
    _studentSearchController.addListener(_handleStudentQueryChanged);
  }

  @override
  void dispose() {
    _studentSearchController
      ..removeListener(_handleStudentQueryChanged)
      ..dispose();
    for (final controllers in _entryControllers) {
      _disposeEntry(controllers);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    final dialogWidth = min(1200.0, max(0.0, mediaSize.width - 48));
    final dialogHeight = max(0.0, mediaSize.height - 48);
    return Dialog(
      backgroundColor: AxisColors.blackPurple50,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: AxisColors.blackPurple20),
      ),
      child: SizedBox(
        width: dialogWidth,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: dialogHeight),
          child: _previews == null ? _buildDraft() : _buildPreview(_previews!),
        ),
      ),
    );
  }

  Widget _buildDraft() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Manual Invoice', style: heading2),
                const SizedBox(height: 28),
                if (_isBulk)
                  ..._buildBulkHeader()
                else ...[
                  Text('Student', style: heading3),
                  const SizedBox(height: 10),
                  LayoutBuilder(
                    builder: (context, constraints) =>
                        DropdownMenu<StudentData>(
                          key: const ValueKey(
                            'manual-invoice-student-dropdown',
                          ),
                          controller: _studentSearchController,
                          width: constraints.maxWidth,
                          enableFilter: true,
                          enableSearch: true,
                          requestFocusOnTap: true,
                          leadingIcon: const Icon(Icons.person_search_outlined),
                          hintText: 'Search by student name',
                          textStyle: buttonLabel,
                          inputDecorationTheme: InputDecorationTheme(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 20,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(20),
                              borderSide: const BorderSide(
                                color: AxisColors.blackPurple20,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(20),
                              borderSide: const BorderSide(
                                color: AxisColors.lilacPurple20,
                              ),
                            ),
                          ),
                          menuStyle: const MenuStyle(
                            side: WidgetStatePropertyAll(
                              BorderSide(color: AxisColors.blackPurple20),
                            ),
                            backgroundColor: WidgetStatePropertyAll(
                              AxisColors.blackPurple30,
                            ),
                          ),
                          dropdownMenuEntries: [
                            for (final student in widget.students)
                              DropdownMenuEntry<StudentData>(
                                value: student,
                                label: student.name,
                                style: menuEntryStyle,
                              ),
                          ],
                          onSelected: (student) {
                            setState(() {
                              _selectedStudent = student;
                            });
                          },
                        ),
                  ),
                  if (widget.students.isEmpty) ...[
                    const SizedBox(height: 8),
                    Text('No students found.', style: body2),
                  ],
                ],
                if (_invoicedStudents.isNotEmpty) ...[
                  const SizedBox(height: 28),
                  for (int index = 0; index < _entryControllers.length; index++)
                    Padding(
                      key: ValueKey('manual-invoice-entry-$index'),
                      padding: const EdgeInsets.only(bottom: 16),
                      child: _buildEntryRow(index),
                    ),
                  AxisButton.text(
                    key: const ValueKey('manual-invoice-add-entry'),
                    width: 150,
                    height: 52,
                    icon: Icons.add,
                    label: 'Add Entry',
                    onPressed: _addEntry,
                  ),
                  const SizedBox(height: 32),
                  Align(
                    alignment: Alignment.centerRight,
                    child: AxisButton.text(
                      key: const ValueKey('manual-invoice-preview'),
                      width: 140,
                      height: 56,
                      icon: Icons.preview_outlined,
                      label: 'Preview',
                      onPressed: _showPreview,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildBulkHeader() => [
    Text(
      'Students (${_bulkStudents.length})',
      key: const ValueKey('manual-invoice-bulk-header'),
      style: heading3,
    ),
    const SizedBox(height: 6),
    Text(
      'Each student gets their own invoice with these lines.',
      style: body2,
    ),
    const SizedBox(height: 12),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final (index, student) in _bulkStudents.indexed)
          Chip(
            key: ValueKey('manual-invoice-bulk-student-$index'),
            backgroundColor: AxisColors.blackPurple30,
            side: const BorderSide(color: AxisColors.blackPurple20),
            label: Text(
              student.name,
              style: body2.copyWith(color: AxisColors.white50),
            ),
            deleteIcon: const Icon(Icons.close, size: 16),
            deleteIconColor: AxisColors.white50,
            deleteButtonTooltipMessage: 'Leave ${student.name} out',
            onDeleted: _bulkStudents.length > 1 && !_sendAttempted
                ? () => setState(() => _bulkStudents.remove(student))
                : null,
          ),
      ],
    ),
    if (_sharedClassNames.isEmpty) ...[
      const SizedBox(height: 12),
      Text(
        'These students share no class, so no entry names are suggested.',
        key: const ValueKey('manual-invoice-no-shared-classes'),
        style: body2,
      ),
    ],
  ];

  Widget _buildEntryRow(int index) {
    final controllers = _entryControllers[index];
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: _buildDescriptionField(index, controllers),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 2,
          child: _buildEntryField(
            fieldKey: ValueKey('manual-invoice-entry-$index-quantity'),
            controller: controllers.quantity,
            label: 'Qty',
            keyboardType: TextInputType.number,
            validator: (value) {
              final quantity = int.tryParse(value?.trim() ?? '');
              return quantity == null || quantity <= 0
                  ? 'Enter a valid quantity'
                  : null;
            },
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 2,
          child: _buildEntryField(
            fieldKey: ValueKey('manual-invoice-entry-$index-rate'),
            controller: controllers.rate,
            label: 'Rate',
            prefixText: r'$ ',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (value) {
              final rate = _parseRate(value);
              return rate == null || rate <= 0 ? 'Enter a valid rate' : null;
            },
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 48,
          height: 48,
          child: IconButton(
            key: ValueKey('manual-invoice-entry-$index-remove'),
            tooltip: 'Remove entry',
            onPressed: _entryControllers.length == 1
                ? null
                : () => _removeEntry(index),
            icon: const Icon(Icons.delete_outline),
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 680
          ? row
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(width: 680, child: row),
            ),
    );
  }

  /// The line description, suggesting class names as it is typed. Enter
  /// accepts the highlighted suggestion.
  Widget _buildDescriptionField(
    int index,
    _ManualInvoiceEntryControllers controllers,
  ) {
    final student = _selectedStudent;
    final enrolled = _isBulk
        ? _sharedClassNames
        : student == null
        ? const <String>{}
        : widget.enrolledClassNamesOf?.call(student) ?? const <String>{};
    return RawAutocomplete<String>(
      textEditingController: controllers.description,
      focusNode: controllers.descriptionFocus,
      optionsBuilder: (value) => manualInvoiceDescriptionSuggestions(
        query: value.text,
        classNames: _isBulk ? _sharedClassNames : widget.classNames,
        enrolledClassNames: enrolled,
      ),
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) =>
          _buildEntryField(
            fieldKey: ValueKey('manual-invoice-entry-$index-description'),
            controller: controller,
            focusNode: focusNode,
            onFieldSubmitted: (_) => onFieldSubmitted(),
            label: 'Entry name',
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Enter an entry name'
                : null,
          ),
      optionsViewBuilder: (context, onSelected, options) {
        final highlighted = AutocompleteHighlightedOption.of(context);
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            key: ValueKey('manual-invoice-entry-$index-suggestions'),
            color: AxisColors.blackPurple30,
            elevation: 4,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: AxisColors.blackPurple20),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280, maxWidth: 420),
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 4),
                shrinkWrap: true,
                children: [
                  for (final (optionIndex, option) in options.indexed)
                    InkWell(
                      onTap: () => onSelected(option),
                      child: Container(
                        color: optionIndex == highlighted
                            ? AxisColors.blackPurple20
                            : null,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: Text(
                          option,
                          style: body2.copyWith(color: AxisColors.white50),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEntryField({
    required Key fieldKey,
    required TextEditingController controller,
    required String label,
    required FormFieldValidator<String> validator,
    FocusNode? focusNode,
    ValueChanged<String>? onFieldSubmitted,
    TextInputType? keyboardType,
    String? prefixText,
  }) {
    return TextFormField(
      key: fieldKey,
      controller: controller,
      focusNode: focusNode,
      onFieldSubmitted: onFieldSubmitted,
      keyboardType: keyboardType,
      style: body2.copyWith(color: AxisColors.white50),
      validator: validator,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: body2,
        prefixText: prefixText,
        prefixStyle: body2.copyWith(color: AxisColors.white50),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AxisColors.blackPurple20),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AxisColors.lilacPurple20),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.redAccent),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: Colors.redAccent),
        ),
      ),
    );
  }

  Widget _buildPreview(
    List<({StudentData student, StudentInvoiceData invoice})> previews,
  ) {
    final invoice = previews.first.invoice;
    final noEmail = [
      for (final preview in previews)
        if (!isValidInvoiceEmail(preview.student.email)) preview.student.name,
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (previews.length > 1) ...[
            Text(
              'Showing ${previews.first.student.name}\'s invoice. '
              '${previews.length} invoices will be sent, one to each of: '
              '${previews.map((preview) => preview.student.name).join(', ')}.',
              key: const ValueKey('manual-invoice-bulk-summary'),
              style: body2,
            ),
            const SizedBox(height: 16),
          ],
          if (noEmail.isNotEmpty) ...[
            Text(
              '${noEmail.join(', ')} ${noEmail.length == 1 ? 'has' : 'have'} '
              'no valid email address, so nothing can be sent. '
              '${previews.length > 1 && !_sendAttempted ? 'Choose Edit Draft and remove '
                        '${noEmail.length == 1 ? 'that student' : 'those students'}, '
                        'or fix the address first.' : 'Fix the address first.'}',
              key: const ValueKey('manual-invoice-invalid-email'),
              style: body2.copyWith(color: Colors.redAccent),
            ),
            const SizedBox(height: 16),
          ],
          StudentInvoiceWidget(
            studentInvoiceData: invoice,
            total: invoice.amtPayable,
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              AxisButton.text(
                key: const ValueKey('manual-invoice-edit-draft'),
                width: 150,
                height: 56,
                icon: Icons.edit_outlined,
                label: 'Edit Draft',
                onPressed: _isSending
                    ? null
                    : () => setState(() => _previews = null),
              ),
              const SizedBox(width: 16),
              _isSending
                  ? const SizedBox(
                      width: 150,
                      height: 56,
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : AxisButton.text(
                      key: const ValueKey('manual-invoice-send'),
                      width: 150,
                      height: 56,
                      icon: Icons.send,
                      label: previews.length > 1
                          ? 'Send ${previews.length}'
                          : 'Send',
                      onPressed: noEmail.isEmpty ? _send : null,
                    ),
            ],
          ),
        ],
      ),
    );
  }

  void _addEntry({bool rebuild = true}) {
    final controllers = (
      description: TextEditingController(),
      descriptionFocus: FocusNode(),
      quantity: TextEditingController(text: '1'),
      rate: TextEditingController(),
    );
    if (rebuild) {
      setState(() => _entryControllers.add(controllers));
    } else {
      _entryControllers.add(controllers);
    }
  }

  void _removeEntry(int index) {
    final removed = _entryControllers.removeAt(index);
    _disposeEntry(removed);
    setState(() {});
  }

  void _disposeEntry(_ManualInvoiceEntryControllers controllers) {
    controllers.description.dispose();
    controllers.descriptionFocus.dispose();
    controllers.quantity.dispose();
    controllers.rate.dispose();
  }

  void _showPreview() {
    final entriesValid = _formKey.currentState?.validate() ?? false;
    final students = _invoicedStudents;
    if (students.isEmpty || !entriesValid) return;

    final entries = [
      for (final controllers in _entryControllers)
        if (_parseRate(controllers.rate.text) case final double rate)
          createManualInvoiceEntry(
            description: controllers.description.text.trim(),
            quantity: int.parse(controllers.quantity.text.trim()),
            rate: rate,
          ),
    ];
    setState(() {
      _previews = [
        for (final student in students)
          (
            student: student,
            invoice: createManualStudentInvoice(
              student: student,
              entries: entries,
              invoiceId: _invoiceIds.putIfAbsent(student, generateInvoiceId),
            ),
          ),
      ];
    });
  }

  Future<void> _send() async {
    final previews = _previews;
    if (previews == null || _isSending) return;

    setState(() {
      _isSending = true;
      _sendAttempted = true;
    });
    final sent = await widget.onSend(previews);
    if (!mounted) return;
    if (sent) {
      // Sending several invoices opens Mail Reports above this dialog, so
      // close this dialog's own route rather than whichever route is on top.
      final route = ModalRoute.of(context);
      if (route == null || route.isCurrent) {
        Navigator.of(context).pop();
      } else if (route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    } else {
      setState(() => _isSending = false);
    }
  }

  double? _parseRate(String? value) =>
      double.tryParse((value ?? '').trim().replaceAll(',', ''));

  void _handleStudentQueryChanged() {
    final student = _selectedStudent;
    if (student != null && _studentSearchController.text != student.name) {
      setState(() {
        _selectedStudent = null;
        _previews = null;
      });
    }
  }
}
