// Send Selected: the selected students' unsent invoices go out as one job.
import 'package:axis_dashboard/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

StudentInvoiceData _invoice(
  String id, {
  double amount = 100,
  InvoiceStatus status = InvoiceStatus.pendingBilling,
  bool sent = false,
}) => StudentInvoiceData(
  invoiceDateFormatted: '01-09-2026',
  address: '1 Test Street',
  amtPayable: amount,
  dueDateFormatted: '15-09-2026',
  entries: const <InvoiceEntry>[],
  invoiceId: id,
  parentName: 'Parent',
  studentName: 'Student',
  invoiceStatus: status,
  terms: '2026 T4',
  lifecycle: InvoiceLifecycle(
    generatedAt: DateTime(2026, 9),
    statusUpdatedAt: DateTime(2026, 9),
    statusHistory: const <InvoiceStatusEvent>[],
    isManual: false,
    issuedAt: sent ? DateTime(2026, 9, 2) : null,
    issueCount: sent ? 1 : 0,
  ),
);

Future<InvoiceDashboardRow> _row(
  FakeFirebaseFirestore db,
  String id,
  String name,
  List<(StudentInvoiceData, DateTime)> invoices, {
  String email = 'parent@example.com',
}) async {
  final reference = db.collection('users').doc(id);
  await reference.set(<String, Object?>{'name': name, 'email': email});
  final DocumentSnapshot<Map<String, dynamic>> document = await reference.get();
  return InvoiceDashboardRow(
    id: id,
    name: name,
    document: document,
    remarks: '',
    classNames: const <String>{},
    invoicesByPeriod: <String, List<DisplayedStudentInvoice>>{
      'all': <DisplayedStudentInvoice>[
        for (final (invoice, date) in invoices)
          DisplayedStudentInvoice(
            invoice: invoice,
            date: date,
            isManual: false,
          ),
      ],
    },
  );
}

void main() {
  late FakeFirebaseFirestore db;
  setUp(() => db = FakeFirebaseFirestore());

  test('sends every unsent invoice of the selected students, any month, '
      'in one plan', () async {
    final rows = [
      await _row(db, 'b', 'Ben', [
        (_invoice('B-OCT'), DateTime(2026, 10, 3)),
        (_invoice('B-SEP'), DateTime(2026, 9, 1)),
      ]),
      await _row(db, 'a', 'Ann', [(_invoice('A-NOV'), DateTime(2026, 11, 1))]),
      await _row(db, 'c', 'Cal', [(_invoice('C-NOV'), DateTime(2026, 11, 1))]),
    ];

    final plan = studentSelectionSendPlan(
      rows: rows,
      selectedIds: const {'a', 'b'},
    );

    // Sorted by student name, then invoice date; Cal was not selected.
    expect(plan.targets.map((t) => t.invoiceId), ['A-NOV', 'B-SEP', 'B-OCT']);
    expect(plan.targets.map((t) => t.recipientId), ['a', 'b', 'b']);
    expect(plan.items.map((i) => i.recipientName), ['Ann', 'Ben', 'Ben']);
    expect(plan.items.every((i) => i.sendable), isTrue);
    expect(plan.studentCount, 2);
    expect(plan.skipped, isEmpty);
    expect(plan.studentsWithNothing, isEmpty);
  });

  test(
    'leaves out sent, archived, paid and \$0 invoices and says why',
    () async {
      final rows = [
        await _row(db, 'a', 'Ann', [
          (_invoice('SENT', sent: true), DateTime(2026, 11, 1)),
          (
            _invoice('ARCH', status: InvoiceStatus.archived),
            DateTime(2026, 11, 1),
          ),
          (
            _invoice('PAID', status: InvoiceStatus.paymentReceived),
            DateTime(2026, 11, 1),
          ),
          (_invoice('ZERO', amount: 0), DateTime(2026, 11, 1)),
          (_invoice('OK'), DateTime(2026, 11, 1)),
        ]),
        await _row(db, 'b', 'Ben', [
          (_invoice('B-SENT', sent: true), DateTime(2026, 11, 1)),
        ]),
      ];

      final plan = studentSelectionSendPlan(
        rows: rows,
        selectedIds: const {'a', 'b'},
      );

      expect(plan.targets.map((t) => t.invoiceId), ['OK']);
      expect(plan.studentCount, 1);
      expect(plan.skipped, {
        InvoiceBatchEligibility.alreadyIssued: 2,
        InvoiceBatchEligibility.archived: 1,
        InvoiceBatchEligibility.notPendingBilling: 1,
        InvoiceBatchEligibility.zeroAmount: 1,
      });
      expect(plan.studentsWithNothing, ['Ben']);
    },
  );

  test('a student without a valid email is listed but not sendable', () async {
    final rows = [
      await _row(db, 'a', 'Ann', [
        (_invoice('A1'), DateTime(2026, 11, 1)),
      ], email: 'not-an-email'),
    ];

    final plan = studentSelectionSendPlan(
      rows: rows,
      selectedIds: const {'a'},
    );

    expect(plan.items.single.sendable, isFalse);
    expect(plan.items.single.problem, 'the student has no valid email address');
  });

  test('an invoice shown twice is sent once', () async {
    final shared = _invoice('DUP');
    final rows = [
      await _row(db, 'a', 'Ann', [
        (shared, DateTime(2026, 11, 1)),
        (shared, DateTime(2026, 11, 1)),
      ]),
    ];

    final plan = studentSelectionSendPlan(
      rows: rows,
      selectedIds: const {'a'},
    );

    expect(plan.targets.map((t) => t.invoiceId), ['DUP']);
  });
}
