import 'package:axis_dashboard/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

JSON _studentInvoice({
  required String id,
  required String studentId,
  required List<(String, int, double)> lines,
  String status = 'pendingPayment',
  DateTime? issuedAt,
  String terms = '2026 T3',
}) => <String, Object?>{
  'invoiceType': 'student',
  'invoiceId': id,
  'studentId': studentId,
  'studentName': 'Student $studentId',
  'parentName': 'Parent',
  'invoiceStatus': status,
  'invoiceDateFormatted': '01-09-2026',
  'dueDateFormatted': '08-09-2026',
  'terms': terms,
  'amtPayable': lines.fold<double>(
    0,
    (total, line) => total + line.$2 * line.$3,
  ),
  'issuedAt': issuedAt == null ? null : Timestamp.fromDate(issuedAt),
  'issueCount': issuedAt == null ? 0 : 1,
  'entries': [
    for (final line in lines)
      <String, Object?>{
        'desc': line.$1,
        'qty': line.$2,
        'rate': line.$3,
        'amt': line.$2 * line.$3,
      },
  ],
};

ClassTeacherAssignment _assignment(String classId, String teacherId) =>
    ClassTeacherAssignment(
      classId: classId,
      teacherId: teacherId,
      interval: EffectiveInterval(validFrom: DateTime(2026)),
      active: true,
      recordedAt: DateTime(2026),
      recordedBy: null,
    );

void main() {
  group('invoiceBatchEligibility', () {
    test('only unsent, positive, Pending Billing invoices in period', () {
      InvoiceBatchEligibility check({
        InvoiceStatus status = InvoiceStatus.pendingBilling,
        bool issued = false,
        double amount = 100,
        bool inPeriod = true,
      }) => invoiceBatchEligibility(
        status: status,
        issued: issued,
        amount: amount,
        inPeriod: inPeriod,
      );

      expect(check(), InvoiceBatchEligibility.eligible);
      expect(
        check(status: InvoiceStatus.paymentReceived),
        InvoiceBatchEligibility.notPendingBilling,
      );
      expect(
        check(status: InvoiceStatus.pendingPayment),
        InvoiceBatchEligibility.notPendingBilling,
      );
      expect(
        check(status: InvoiceStatus.archived),
        InvoiceBatchEligibility.archived,
      );
      // An issued invoice set back to Pending Billing is still not resent.
      expect(check(issued: true), InvoiceBatchEligibility.alreadyIssued);
      expect(check(amount: 0), InvoiceBatchEligibility.zeroAmount);
      expect(check(inPeriod: false), InvoiceBatchEligibility.outsidePeriod);
    });

    test('isSameCalendarMonth compares month and year', () {
      final now = DateTime(2026, 9, 25);
      expect(isSameCalendarMonth(DateTime(2026, 9, 1), now), isTrue);
      expect(isSameCalendarMonth(DateTime(2026, 8, 31), now), isFalse);
      expect(isSameCalendarMonth(DateTime(2025, 9, 25), now), isFalse);
    });

    test('isValidInvoiceEmail rejects notes and blanks', () {
      expect(isValidInvoiceEmail('parent@example.com'), isTrue);
      expect(isValidInvoiceEmail('  parent@example.com '), isTrue);
      expect(isValidInvoiceEmail(''), isFalse);
      expect(isValidInvoiceEmail('Unknown'), isFalse);
      expect(
        isValidInvoiceEmail(
          'parent@example.test (doesn’t check email often, prefers whatsapp)',
        ),
        isFalse,
      );
    });
  });

  group('calculateTeacherPay', () {
    final classes = <String, TeacherPayClass>{
      'econ': const TeacherPayClass(
        name: 'H2/HL ECONOMICS',
        studentIds: <String>{},
      ),
      'chem': const TeacherPayClass(
        name: 'H2/HL CHEMISTRY',
        studentIds: <String>{},
      ),
      'mathA': const TeacherPayClass(
        name: 'H2/HL MATHEMATICS',
        studentIds: <String>{},
      ),
      'mathB': const TeacherPayClass(
        name: 'H2/HL MATHEMATICS',
        studentIds: <String>{},
      ),
      'slMath': const TeacherPayClass(
        name: 'SL Mathematics',
        studentIds: <String>{},
      ),
    };
    final assignments = <String, List<ClassTeacherAssignment>>{
      'econ': [_assignment('econ', 'dylan')],
      'chem': [_assignment('chem', 'chevie')],
      'mathA': [_assignment('mathA', 'hannah')],
      'mathB': [_assignment('mathB', 'jevan')],
      'slMath': [_assignment('slMath', 'jevan')],
    };
    final september = DateTime(2026, 9, 10);

    TeacherPayCalculation run(
      Map<String, JSON> invoices, {
      Map<String, Set<String>> enrolled = const {},
      Map<String, Map<String, Set<String>>> byTerm = const {},
    }) => calculateTeacherPay(
      studentInvoices: invoices,
      classes: classes,
      enrolledClassIdsByStudent: enrolled,
      enrolledClassIdsByTerm: byTerm,
      assignmentsByClass: assignments,
      fallbackTeacherByClass: const {},
      startMonth: DateTime(2026, 9),
    );

    test('credits sent term invoice lines by class, ignoring the fee', () {
      final pay = run({
        'a': _studentInvoice(
          id: 'a',
          studentId: 's1',
          issuedAt: september,
          lines: [
            ('H2/HL ECONOMICS', 8, 95),
            ('H2/HL CHEMISTRY', 4, 95),
            ('Registration Fee', 1, 50),
          ],
        ),
      });
      expect(pay.payFor('dylan', '9-2026')!.totalSessions, 8);
      expect(pay.payFor('dylan', '9-2026')!.amount, 8 * 25);
      expect(pay.payFor('chevie', '9-2026')!.totalSessions, 4);
      expect(pay.unmatched, isEmpty);
    });

    test('counts an invoice in the month it was first sent', () {
      final pay = run({
        'aug': _studentInvoice(
          id: 'aug',
          studentId: 's1',
          issuedAt: DateTime(2026, 8, 30),
          lines: [('H2/HL ECONOMICS', 8, 95)],
        ),
        'oct': _studentInvoice(
          id: 'oct',
          studentId: 's2',
          issuedAt: DateTime(2026, 10, 2),
          lines: [('H2/HL ECONOMICS', 3, 95)],
        ),
      });
      expect(pay.payFor('dylan', '8-2026'), isNull);
      expect(pay.payFor('dylan', '10-2026')!.totalSessions, 3);
    });

    test('ignores unsent, archived and paid-but-never-sent invoices', () {
      final pay = run({
        'draft': _studentInvoice(
          id: 'draft',
          studentId: 's1',
          status: 'pendingBilling',
          lines: [('H2/HL ECONOMICS', 2, 95)],
        ),
        'paidUnsent': _studentInvoice(
          id: 'paidUnsent',
          studentId: 's1',
          status: 'paymentReceived',
          lines: [('H2/HL ECONOMICS', 13, 95)],
        ),
        'archived': _studentInvoice(
          id: 'archived',
          studentId: 's1',
          status: 'archived',
          issuedAt: september,
          lines: [('H2/HL ECONOMICS', 5, 95)],
        ),
      });
      expect(pay.byTeacher, isEmpty);
      expect(pay.unmatched, isEmpty);
    });

    test('resolves same-named classes by the student\'s term allocation', () {
      final pay = run(
        {
          'm': _studentInvoice(
            id: 'm',
            studentId: 's1',
            issuedAt: september,
            lines: [('H2/HL MATHEMATICS', 10, 95)],
          ),
        },
        enrolled: {
          's1': {'mathA', 'mathB'},
        },
        byTerm: {
          '2026 T3': {
            's1': {'mathB'},
          },
        },
      );
      expect(pay.payFor('jevan', '9-2026')!.totalSessions, 10);
      expect(pay.payFor('hannah', '9-2026'), isNull);
    });

    test('reports an ambiguous class instead of guessing', () {
      final pay = run({
        'm': _studentInvoice(
          id: 'm',
          studentId: 's1',
          issuedAt: september,
          lines: [('H2/HL MATHEMATICS', 10, 95)],
        ),
      });
      expect(pay.byTeacher, isEmpty);
      expect(pay.unmatched.single.sessions, 10);
      expect(pay.unmatched.single.monthId, '9-2026');
    });

    test('matches manual extra lessons by subject and level', () {
      final pay = run(
        {
          'x': _studentInvoice(
            id: 'x',
            studentId: 's1',
            terms: 'Custom',
            issuedAt: september,
            lines: [
              ('H2 Chemistry (Extra Lessons)', 2, 95),
              ('H2/HL Mathematics (September)', 7, 110),
            ],
          ),
        },
        enrolled: {
          's1': {'chem', 'mathA', 'slMath'},
        },
      );
      expect(pay.payFor('chevie', '9-2026')!.totalSessions, 2);
      // "H2" narrows H2/HL MATHEMATICS over SL Mathematics.
      expect(pay.payFor('hannah', '9-2026')!.totalSessions, 7);
      expect(pay.unmatched, isEmpty);
    });

    test('reports lines with no recognisable class', () {
      final pay = run({
        'x': _studentInvoice(
          id: 'x',
          studentId: 's1',
          terms: 'Custom',
          issuedAt: september,
          lines: [('Late fee', 1, 20)],
        ),
      });
      expect(pay.byTeacher, isEmpty);
      expect(pay.unmatched.single.description, 'Late fee');
    });

    test('applies the monthly rate tier to every session', () {
      final pay = run({
        for (var index = 0; index < 13; index++)
          'i$index': _studentInvoice(
            id: 'i$index',
            studentId: 's$index',
            issuedAt: september,
            lines: [('H2/HL ECONOMICS', 8, 95)],
          ),
      });
      final dylan = pay.payFor('dylan', '9-2026')!;
      expect(dylan.totalSessions, 104);
      expect(dylan.rate, 30);
      expect(dylan.amount, 104 * 30);
      final entries = dylan.entries({'econ': 'H2/HL ECONOMICS'});
      expect(entries.single.qty, 104);
      expect(entries.single.amt, 3120);
      expect(dylan.sources.length, 13);
    });
  });

  group('InvoiceSendConfirmationDialog', () {
    testWidgets('counts only sendable invoices and lists blocked ones', (
      tester,
    ) async {
      InvoiceSendDecision? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<InvoiceSendDecision>(
                  context: context,
                  builder: (_) => const InvoiceSendConfirmationDialog(
                    title: 'Send',
                    items: [
                      InvoiceSendItem(
                        invoiceId: 'A',
                        recipientName: 'Ann',
                        recipientEmail: 'ann@example.com',
                        amount: 190,
                      ),
                      InvoiceSendItem(
                        invoiceId: 'B',
                        recipientName: 'Ben',
                        recipientEmail: 'nope',
                        amount: 95,
                        problem: 'no valid email',
                      ),
                    ],
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.textContaining('1 invoice, \$190.00 in total'), findsOne);
      expect(find.textContaining('Will not be sent: no valid email'), findsOne);
      expect(find.text('Send 1 invoice'), findsOne);

      expect(find.byKey(const ValueKey('invoice-send-message')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('invoice-send-confirm')));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.message, isNull);
    });

    testWidgets('returns the optional message when allowed', (tester) async {
      InvoiceSendDecision? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<InvoiceSendDecision>(
                  context: context,
                  builder: (_) => const InvoiceSendConfirmationDialog(
                    title: 'Send',
                    allowMessage: true,
                    items: [
                      InvoiceSendItem(
                        invoiceId: 'A',
                        recipientName: 'Ann',
                        recipientEmail: 'ann@example.com',
                        amount: 190,
                      ),
                    ],
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('invoice-send-message')),
        '  This one is due.  ',
      );
      await tester.tap(find.byKey(const ValueKey('invoice-send-confirm')));
      await tester.pumpAndSettle();
      expect(result!.message, 'This one is due.');
    });

    testWidgets('cancelling returns nothing', (tester) async {
      InvoiceSendDecision? result = const InvoiceSendDecision();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDialog<InvoiceSendDecision>(
                  context: context,
                  builder: (_) => const InvoiceSendConfirmationDialog(
                    title: 'Send',
                    items: [
                      InvoiceSendItem(
                        invoiceId: 'A',
                        recipientName: 'Ann',
                        recipientEmail: 'ann@example.com',
                        amount: 190,
                      ),
                    ],
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('invoice-send-cancel')));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('cannot confirm when nothing is sendable', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: InvoiceSendConfirmationDialog(
              title: 'Send',
              items: [
                InvoiceSendItem(
                  invoiceId: 'B',
                  recipientName: 'Ben',
                  recipientEmail: 'nope',
                  amount: 95,
                  problem: 'no valid email',
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Nothing can be sent.'), findsOne);
      final confirm = tester.widget<AxisButton>(
        find.byKey(const ValueKey('invoice-send-confirm')),
      );
      expect(confirm.onPressed, isNull);
    });
  });
}
