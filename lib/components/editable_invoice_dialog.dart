part of axis_dashboard;

class EditableInvoiceDialog extends StatefulWidget {
  final StudentInvoiceData? studentInvoiceData;
  final TeacherInvoiceData? teacherInvoiceData;

  /// The invoice document edits are written to. Defaults to the invoice's
  /// document in the archives collection.
  final DocumentReference<JSON>? invoiceReference;
  const EditableInvoiceDialog({
    this.studentInvoiceData,
    this.teacherInvoiceData,
    this.invoiceReference,
    super.key,
  });
  @override
  State<StatefulWidget> createState() => EditableInvoiceDialogState();
}

typedef RowControllerGroup = ({
  TextEditingController descController,
  TextEditingController qtyController,
  TextEditingController rateController,
});

class EditableInvoiceDialogState extends State<EditableInvoiceDialog> {
  static const Duration _saveDelay = Duration(milliseconds: 600);

  late double total;
  final TextEditingController dueDateController = TextEditingController();
  late final List<InvoiceEntry> entries;
  final List<RowControllerGroup> controllers = [];
  StudentInvoiceData? studentInvoiceData;
  TeacherInvoiceData? teacherInvoiceData;
  Timer? _saveTimer;
  bool _hasUnsavedChanges = false;
  // Saves run one after another so an older write can never land last.
  Future<void> _saveQueue = Future<void>.value();
  bool get isIssued =>
      (studentInvoiceData?.lifecycle ?? teacherInvoiceData?.lifecycle)
          ?.issuedAt !=
      null;
  @override
  void initState() {
    studentInvoiceData = widget.studentInvoiceData;
    teacherInvoiceData = widget.teacherInvoiceData;
    total =
        (widget.studentInvoiceData?.amtPayable) ??
        (widget.teacherInvoiceData!.amtDue);
    dueDateController.text =
        (widget.studentInvoiceData?.dueDateFormatted) ??
        (widget.teacherInvoiceData!.dueDateFormatted);
    // A copy, so unsaved edits never leak into the page's cached invoice.
    entries = List.of(
      (widget.studentInvoiceData?.entries) ??
          (widget.teacherInvoiceData!.entries),
    );
    for (final e in entries) {
      controllers.add((
        descController: TextEditingController(text: e.desc),
        qtyController: TextEditingController(text: e.qty.toString()),
        rateController: TextEditingController(text: e.rate.toStringAsFixed(2)),
      ));
    }
    super.initState();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    dueDateController.dispose();
    for (final controllerGroup in controllers) {
      controllerGroup.descController.dispose();
      controllerGroup.qtyController.dispose();
      controllerGroup.rateController.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentStudentInvoice = studentInvoiceData;
    final currentTeacherInvoice = teacherInvoiceData;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await flushPendingSave();
        if (mounted) Navigator.of(this.context).pop();
      },
      child: Material(
        color: Colors.transparent,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final double horizontalPadding = constraints.maxWidth > 1440
                ? 48
                : 24;
            final double verticalPadding = constraints.maxHeight > 900
                ? 32
                : 20;
            final double maxDialogWidth = min(
              constraints.maxWidth - horizontalPadding * 2,
              1200,
            );
            final double maxDialogHeight =
                constraints.maxHeight - verticalPadding * 2;
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: maxDialogWidth,
                  maxHeight: maxDialogHeight,
                ),
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: horizontalPadding,
                    vertical: verticalPadding,
                  ),
                  child: currentStudentInvoice != null
                      ? StudentInvoiceWidget(
                          studentInvoiceData: currentStudentInvoice,
                          overrideEntries: entries,
                          total: total,
                          descriptionFieldBuilder: _buildDescriptionField,
                          quantityFieldBuilder: _buildQuantityField,
                          rateFieldBuilder: _buildRateField,
                        )
                      : TeacherInvoiceWidget(
                          teacherInvoiceData: currentTeacherInvoice!,
                          overrideEntries: entries,
                          total: total,
                        ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  void _updateEntryAndTotal(int index, InvoiceEntry newEntry) {
    entries[index] = newEntry;
    total = entries.fold(0.0, (acc, item) => acc + item.amt);
    setState(() {});
    _hasUnsavedChanges = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(_saveDelay, () => unawaited(flushPendingSave()));
  }

  // Row fields read entries[index] rather than the entry handed to the
  // builder, so each edit starts from the latest values of the other columns.
  Widget _buildDescriptionField(
    BuildContext context,
    int index,
    InvoiceEntry _,
  ) => _buildTableField(
    controller: controllers[index].descController,
    onChanged: (value) {
      final entry = entries[index];
      _updateEntryAndTotal(index, (
        qty: entry.qty,
        amt: entry.amt,
        rate: entry.rate,
        desc: value,
      ));
    },
  );

  Widget _buildQuantityField(
    BuildContext context,
    int index,
    InvoiceEntry _,
  ) => _buildTableField(
    controller: controllers[index].qtyController,
    textAlign: TextAlign.right,
    keyboardType: TextInputType.number,
    onChanged: (value) {
      final entry = entries[index];
      final int parsedQty = int.tryParse(value) ?? 0;
      _updateEntryAndTotal(index, (
        qty: parsedQty,
        amt: parsedQty * entry.rate,
        rate: entry.rate,
        desc: entry.desc,
      ));
    },
  );

  Widget _buildRateField(
    BuildContext context,
    int index,
    InvoiceEntry _,
  ) => _buildTableField(
    controller: controllers[index].rateController,
    textAlign: TextAlign.right,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    onChanged: (value) {
      final entry = entries[index];
      final double parsedRate = double.tryParse(value) ?? 0.0;
      _updateEntryAndTotal(index, (
        qty: entry.qty,
        amt: parsedRate * entry.qty,
        rate: parsedRate,
        desc: entry.desc,
      ));
    },
  );

  Widget _buildTableField({
    required TextEditingController controller,
    required ValueChanged<String> onChanged,
    TextAlign textAlign = TextAlign.left,
    TextInputType? keyboardType,
  }) {
    // DataTable sizes columns by intrinsic width, which a LayoutBuilder cannot
    // report, so the field is placed in the cell directly.
    return TextField(
      controller: controller,
      style: body3,
      textAlign: textAlign,
      keyboardType: keyboardType,
      maxLines: 1,
      readOnly: isIssued,
      decoration: const InputDecoration(
        isDense: true,
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        contentPadding: EdgeInsets.zero,
      ),
      onChanged: onChanged,
    );
  }

  /// Writes any edits not yet saved and completes once every queued save has
  /// finished, so callers reloading the invoice afterwards see the new data.
  Future<void> flushPendingSave() {
    _saveTimer?.cancel();
    _saveTimer = null;
    if (_hasUnsavedChanges) {
      _hasUnsavedChanges = false;
      final snapshot = List<InvoiceEntry>.of(entries);
      final messenger = ScaffoldMessenger.maybeOf(context);
      _saveQueue = _saveQueue.then((_) async {
        try {
          await updateInvoice(snapshot);
        } catch (error, stackTrace) {
          debugPrint('Could not save invoice edits: $error\n$stackTrace');
          messenger?.showSnackBar(
            SnackBar(content: Text('Could not save invoice changes: $error')),
          );
        }
      });
    }
    return _saveQueue;
  }

  Future<void> updateInvoice(List<InvoiceEntry> updatedEntries) async {
    final invoiceReference =
        widget.invoiceReference ??
        firestore
            .collection('global')
            .doc('archives')
            .collection('invoices')
            .doc(
              widget.studentInvoiceData?.invoiceId ??
                  widget.teacherInvoiceData!.invoiceId,
            );
    final updatedTotal = updatedEntries.fold(0.0, (a, b) => a + b.amt);
    await updateDraftInvoice(invoiceReference, <String, Object?>{
      if (widget.studentInvoiceData == null) 'amtDue': updatedTotal,
      if (widget.teacherInvoiceData == null) 'amtPayable': updatedTotal,
      'entries': updatedEntries
          .map(
            (e) => {
              'amt': e.amt,
              'desc': e.desc,
              'qty': e.qty,
              'rate': e.rate,
            },
          )
          .toList(),
      'invoiceDateFormatted': DateTime.now().toTimestampStringShort(),
      invoiceManuallyEditedAtField: FieldValue.serverTimestamp(),
    });
  }
}
