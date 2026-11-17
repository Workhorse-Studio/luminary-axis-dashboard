import 'package:flutter_test/flutter_test.dart';
import 'package:axis_dashboard/main.dart';

void main() {
  group('Operations Tests', () {
    test('TeacherPayout rate calculation', () {
      expect(TeacherPayout.calculateRate(50), 25);
      expect(TeacherPayout.calculateRate(150), 30);
      expect(TeacherPayout.calculateRate(400), 35);
      expect(TeacherPayout.calculateRate(600), 38);
    });

    test('TeacherPayout final payout calculation', () {
      expect(TeacherPayout.calculateFinalPayout(10), 250);
      expect(TeacherPayout.calculateFinalPayout(200), 6000);
    });

    test('StudentAttendanceStore.preservesExistingInvoice', () {
      StudentInvoiceData invoiceWith(InvoiceStatus status) =>
          StudentInvoiceData(
            invoiceDateFormatted: '01-09-2026',
            address: '1 Test Street',
            amtPayable: 190,
            dueDateFormatted: '08-09-2026',
            entries: const <InvoiceEntry>[],
            invoiceId: 'INV1',
            parentName: 'Parent Tan',
            studentName: 'Alice Tan',
            invoiceStatus: status,
            terms: '2026 T3',
          );

      // An archived invoice holds its slot, so nothing replaces it.
      expect(
        StudentAttendanceStore.preservesExistingInvoice(
          invoiceWith(InvoiceStatus.archived),
        ),
        isTrue,
      );
      for (final status in InvoiceStatus.values) {
        if (status == InvoiceStatus.archived) continue;
        expect(
          StudentAttendanceStore.preservesExistingInvoice(
            invoiceWith(status),
          ),
          isFalse,
          reason: '${status.name} stays reconcilable',
        );
      }
      // A term with no invoice is still free to generate one.
      expect(StudentAttendanceStore.preservesExistingInvoice(null), isFalse);
    });

    test('archived invoices are never sent and are hidden by default', () {
      expect(invoiceIsSendable(InvoiceStatus.archived), isFalse);
      for (final status in InvoiceStatus.values) {
        if (status == InvoiceStatus.archived) continue;
        expect(invoiceIsSendable(status), isTrue, reason: '${status.name}');
      }

      expect(
        invoiceVisibleInDashboard(
          InvoiceStatus.archived,
          showArchived: false,
        ),
        isFalse,
      );
      expect(
        invoiceVisibleInDashboard(InvoiceStatus.archived, showArchived: true),
        isTrue,
      );
      expect(
        invoiceVisibleInDashboard(
          InvoiceStatus.pendingBilling,
          showArchived: false,
        ),
        isTrue,
      );
    });

    test('StudentAttendanceStore.invoicePayloadMatches', () {
      final entries = [
        (amt: 190.0, desc: 'Class A', qty: 2, rate: 95.0),
      ];
      final a = StudentInvoiceData(
        invoiceDateFormatted: '01-01-2023',
        address: 'Addr',
        amtPayable: 190.0,
        dueDateFormatted: '08-01-2023',
        entries: entries,
        invoiceId: 'ID1',
        parentName: 'Parent',
        studentName: 'Student',
        invoiceStatus: InvoiceStatus.pendingPayment,
        terms: 'Term 1',
      );

      final b = StudentInvoiceData(
        invoiceDateFormatted: '01-01-2023',
        address: 'Addr',
        amtPayable: 190.0,
        dueDateFormatted: '08-01-2023',
        entries: entries,
        invoiceId: 'ID1',
        parentName: 'Parent',
        studentName: 'Student',
        invoiceStatus: InvoiceStatus.pendingPayment,
        terms: 'Term 1',
      );

      expect(StudentAttendanceStore.invoicePayloadMatches(a, b), isTrue);

      final c = StudentInvoiceData(
        invoiceDateFormatted: '01-01-2023',
        address: 'Addr',
        amtPayable: 200.0, // Different amt
        dueDateFormatted: '08-01-2023',
        entries: entries,
        invoiceId: 'ID1',
        parentName: 'Parent',
        studentName: 'Student',
        invoiceStatus: InvoiceStatus.pendingPayment,
        terms: 'Term 1',
      );
      expect(StudentAttendanceStore.invoicePayloadMatches(a, c), isFalse);
    });

    test('Map/List extension utilities', () {
      final List<int> list = [1, 2];
      list.ensureLength(2, map: 0);
      expect(list.length, 3);
      expect(list[2], 0);

      final Map<String, int> map = {'a': 1};
      expect(map.accessOrElse('a', orElse: 2), 1);
      expect(map.accessOrElse('b', orElse: 2), 2);
      expect(map['b'], 2);

      map.ensureKey('c', map: 3);
      expect(map['c'], 3);
      map.ensureKey('a', map: 5); // Should not overwrite
      expect(map['a'], 1);
    });
  });

  group('openTermInvoiceEntries', () {
    const names = {
      'bio': 'H2/HL BIOLOGY',
      'math': 'H2/HL MATHEMATICS',
      'chem': 'H2/HL CHEMISTRY',
    };
    InvoiceEntry line(String desc, int qty, double rate) =>
        (desc: desc, qty: qty, rate: rate, amt: rate * qty);

    test('with nothing sent, the two largest subjects bill at full rate', () {
      expect(
        openTermInvoiceEntries(
          allocatedSessions: {'bio': 10, 'math': 10, 'chem': 9},
          classNames: names,
          level: StudentLevel.jc1,
        ),
        [
          line('H2/HL BIOLOGY', 10, 95),
          line('H2/HL MATHEMATICS', 10, 95),
          line('H2/HL CHEMISTRY', 9, 47.5),
        ],
      );
    });

    test('a third subject added after a sent two-subject invoice bills alone '
        'at half rate', () {
      expect(
        openTermInvoiceEntries(
          allocatedSessions: {'bio': 10, 'math': 10, 'chem': 9},
          classNames: names,
          level: StudentLevel.jc1,
          issuedEntries: [
            line('H2/HL BIOLOGY', 10, 95),
            line('H2/HL MATHEMATICS', 10, 95),
          ],
        ),
        [line('H2/HL CHEMISTRY', 9, 47.5)],
      );
    });

    test(
      'the third subject is half rate even when it has the most sessions',
      () {
        expect(
          openTermInvoiceEntries(
            allocatedSessions: {'bio': 10, 'math': 10, 'chem': 20},
            classNames: names,
            level: StudentLevel.jc1,
            issuedEntries: [
              line('H2/HL BIOLOGY', 10, 95),
              line('H2/HL MATHEMATICS', 10, 95),
            ],
          ),
          [line('H2/HL CHEMISTRY', 20, 47.5)],
        );
      },
    );

    test('one sent full-rate subject leaves one full-rate slot', () {
      expect(
        openTermInvoiceEntries(
          allocatedSessions: {'bio': 10, 'math': 10, 'chem': 8},
          classNames: names,
          level: StudentLevel.jc1,
          issuedEntries: [line('H2/HL BIOLOGY', 10, 95)],
        ),
        [line('H2/HL MATHEMATICS', 10, 95), line('H2/HL CHEMISTRY', 8, 47.5)],
      );
    });

    test(
      'extra sessions of a sent subject bill at the rate it was sent at',
      () {
        expect(
          openTermInvoiceEntries(
            allocatedSessions: {'bio': 12, 'math': 10, 'chem': 10},
            classNames: names,
            level: StudentLevel.jc1,
            issuedEntries: [
              line('H2/HL BIOLOGY', 10, 95),
              line('H2/HL MATHEMATICS', 10, 95),
              line('H2/HL CHEMISTRY', 8, 47.5),
            ],
          ),
          [line('H2/HL BIOLOGY', 2, 95), line('H2/HL CHEMISTRY', 2, 47.5)],
        );
      },
    );

    test('sessions spread over several sent invoices are all subtracted', () {
      expect(
        openTermInvoiceEntries(
          allocatedSessions: {'bio': 10, 'math': 10, 'chem': 9},
          classNames: names,
          level: StudentLevel.jc1,
          issuedEntries: [
            line('H2/HL BIOLOGY', 10, 95),
            line('H2/HL MATHEMATICS', 10, 95),
            line('H2/HL CHEMISTRY', 5, 47.5),
            line('H2/HL CHEMISTRY', 4, 47.5),
          ],
        ),
        isEmpty,
      );
    });

    test('fewer allocated sessions than sent bills nothing', () {
      expect(
        openTermInvoiceEntries(
          allocatedSessions: {'bio': 8},
          classNames: names,
          level: StudentLevel.jc1,
          issuedEntries: [line('H2/HL BIOLOGY', 10, 95)],
        ),
        isEmpty,
      );
    });

    test('a sent subject no longer allocated still counts as taken', () {
      expect(
        openTermInvoiceEntries(
          allocatedSessions: {'math': 10, 'chem': 9},
          classNames: names,
          level: StudentLevel.jc1,
          issuedEntries: [
            line('H2/HL BIOLOGY', 10, 95),
            line('H2/HL MATHEMATICS', 10, 95),
          ],
        ),
        [line('H2/HL CHEMISTRY', 9, 47.5)],
      );
    });

    test('registration fee lines are not subjects', () {
      expect(
        openTermInvoiceEntries(
          allocatedSessions: {'bio': 10, 'math': 10},
          classNames: names,
          level: StudentLevel.jc1,
          issuedEntries: [
            line('H2/HL BIOLOGY', 10, 95),
            line(StudentAttendanceStore.registrationFeeDescription, 1, 50),
          ],
        ),
        [line('H2/HL MATHEMATICS', 10, 95)],
      );
    });

    test('secondary students use the secondary rates', () {
      expect(
        openTermInvoiceEntries(
          allocatedSessions: {'bio': 10, 'math': 10, 'chem': 6},
          classNames: names,
          level: StudentLevel.secondary3,
          issuedEntries: [
            line('H2/HL BIOLOGY', 10, 80),
            line('H2/HL MATHEMATICS', 10, 80),
          ],
        ),
        [line('H2/HL CHEMISTRY', 6, 40)],
      );
    });
  });
}
