part of axis_dashboard;

final RegExp _invoiceEmailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// Whether [email] is a single plain address the mail server will accept.
bool isValidInvoiceEmail(String email) =>
    _invoiceEmailPattern.hasMatch(email.trim());

/// Why an invoice is or is not included in a Send All batch.
enum InvoiceBatchEligibility {
  eligible(''),
  archived('Archived'),
  alreadyIssued('Already sent'),
  notPendingBilling('Not Pending Billing'),
  zeroAmount('Nothing to bill'),
  outsidePeriod('Not in the selected period');

  const InvoiceBatchEligibility(this.label);
  final String label;
}

/// Decides whether an invoice may be mailed by Send All.
///
/// Only invoices that have never been issued, are still Pending Billing and
/// bill a positive amount qualify. [inPeriod] narrows the batch to the period
/// the admin is sending for (the current month for students, the selected
/// month for teachers).
InvoiceBatchEligibility invoiceBatchEligibility({
  required InvoiceStatus status,
  required bool issued,
  required double amount,
  required bool inPeriod,
}) {
  if (status.isArchived) return InvoiceBatchEligibility.archived;
  if (issued) return InvoiceBatchEligibility.alreadyIssued;
  if (status != InvoiceStatus.pendingBilling) {
    return InvoiceBatchEligibility.notPendingBilling;
  }
  if (amount <= 0) return InvoiceBatchEligibility.zeroAmount;
  if (!inPeriod) return InvoiceBatchEligibility.outsidePeriod;
  return InvoiceBatchEligibility.eligible;
}

/// Whether [date] falls in the same calendar month as [now].
bool isSameCalendarMonth(DateTime date, DateTime now) =>
    date.year == now.year && date.month == now.month;

/// The amount an invoice document bills, for either invoice type.
double invoiceDocumentAmount(JSON data) =>
    ((data['amtPayable'] ?? data['amtDue']) as num?)?.toDouble() ?? 0;

InvoiceStatus invoiceDocumentStatus(JSON data) => InvoiceStatus.fromJson(
  (data['invoiceStatus'] as String?) ?? InvoiceStatus.pendingBilling.name,
);

/// What Send Selected mails for the students ticked in the invoice table.
class StudentSelectionSendPlan {
  const StudentSelectionSendPlan({
    required this.items,
    required this.targets,
    required this.studentCount,
    required this.skipped,
    required this.studentsWithNothing,
  });

  /// One entry per invoice to send, in step with [targets].
  final List<InvoiceSendItem> items;
  final List<InvoiceMailTarget> targets;

  /// How many students the [items] go to.
  final int studentCount;

  /// Invoices of the selected students left out, counted by reason.
  final Map<InvoiceBatchEligibility, int> skipped;

  /// Selected students with no invoice to send, by name.
  final List<String> studentsWithNothing;
}

/// Send Selected: every invoice the table shows for the [selectedIds]
/// students that has never been sent, is Pending Billing and bills more than
/// \$0, whatever month it is dated. They go out together as one mail job, so
/// the admin does not wait for one send to finish before the next.
StudentSelectionSendPlan studentSelectionSendPlan({
  required Iterable<InvoiceDashboardRow> rows,
  required Set<String> selectedIds,
}) {
  final items = <InvoiceSendItem>[];
  final targets = <InvoiceMailTarget>[];
  final skipped = <InvoiceBatchEligibility, int>{};
  final studentsWithNothing = <String>[];
  final seen = <String>{};
  var studentCount = 0;
  final selectedRows =
      rows.where((row) => selectedIds.contains(row.id)).toList()
        ..sort((left, right) => left.name.compareTo(right.name));
  for (final row in selectedRows) {
    final email = (row.document.data()?['email'] as String?) ?? '';
    final displayed = row.invoices.toList()
      ..sort((left, right) => left.date.compareTo(right.date));
    var added = 0;
    for (final entry in displayed) {
      final invoice = entry.invoice;
      if (!seen.add(invoice.invoiceId)) continue;
      final eligibility = invoiceBatchEligibility(
        status: invoice.invoiceStatus,
        issued:
            invoice.lifecycle.issuedAt != null ||
            invoice.lifecycle.issueCount > 0,
        amount: invoice.amtPayable,
        inPeriod: true,
      );
      if (eligibility != InvoiceBatchEligibility.eligible) {
        skipped[eligibility] = (skipped[eligibility] ?? 0) + 1;
        continue;
      }
      items.add(
        InvoiceSendItem(
          invoiceId: invoice.invoiceId,
          recipientName: row.name,
          recipientEmail: email,
          amount: invoice.amtPayable,
          problem: isValidInvoiceEmail(email)
              ? null
              : 'the student has no valid email address',
        ),
      );
      targets.add(
        InvoiceMailTarget(invoiceId: invoice.invoiceId, recipientId: row.id),
      );
      added++;
    }
    if (added == 0) {
      studentsWithNothing.add(row.name);
    } else {
      studentCount++;
    }
  }
  return StudentSelectionSendPlan(
    items: items,
    targets: targets,
    studentCount: studentCount,
    skipped: skipped,
    studentsWithNothing: studentsWithNothing,
  );
}
