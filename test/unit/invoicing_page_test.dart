import 'dart:math';
import 'dart:ui';

import 'package:axis_dashboard/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:data_table_2/data_table_2.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('invoice mail tracking', () {
    test('status transitions append timestamped audit events', () async {
      final database = FakeFirebaseFirestore();
      final generatedAt = DateTime(2026, 8, 1, 9);
      final invoice = database.collection('invoices').doc('INV-HISTORY');
      await invoice.set(<String, Object?>{
        'invoiceStatus': InvoiceStatus.pendingBilling.name,
        ...InvoiceLifecycle.generated(
          status: InvoiceStatus.pendingBilling,
          isManual: false,
          generatedAt: generatedAt,
        ).toJson(),
      });
      final paidAt = DateTime(2026, 8, 22, 14, 30);

      await transitionInvoiceStatus(
        invoice,
        InvoiceStatus.paymentReceived,
        source: 'unit_test',
        changedAt: paidAt,
      );

      final data = (await invoice.get()).data()!;
      expect(data['invoiceStatus'], InvoiceStatus.paymentReceived.name);
      expect((data['statusUpdatedAt'] as Timestamp).toDate(), paidAt);
      final history = data['statusHistory'] as List;
      expect(history, hasLength(2));
      expect((history.last as Map)['source'], 'unit_test');
    });

    test('issue repository records, orders, and resolves issues', () async {
      final database = FakeFirebaseFirestore();
      final repository = InvoiceMailIssueRepository(database);
      final older = InvoiceMailIssue(
        invoiceId: 'INV-OLD',
        recipientName: 'Older Student',
        recipientEmail: 'older@example.com',
        side: InvoiceMailIssueSide.client,
        stage: 'preparing',
        message: 'Old failure',
        occurredAt: DateTime.utc(2026, 8, 5),
      );
      final newer = InvoiceMailIssue(
        invoiceId: 'INV-NEW',
        recipientName: 'Newer Student',
        recipientEmail: 'newer@example.com',
        side: InvoiceMailIssueSide.server,
        stage: 'smtp_delivery',
        message: 'New failure',
        occurredAt: DateTime.utc(2026, 8, 6),
      );
      final olderReference = await repository.record(older);
      await repository.record(newer);

      final outstanding = await repository.loadOutstanding();
      expect(
        outstanding.map((issue) => issue.invoiceId),
        <String>['INV-NEW', 'INV-OLD'],
      );

      await repository.resolve(
        InvoiceMailIssue.fromJson(
          older.toJson(),
          documentId: olderReference.id,
        ),
        resolvedBy: 'admin@example.com',
        resolvedAt: DateTime.utc(2026, 8, 7),
      );

      expect(
        (await repository.loadOutstanding()).map((issue) => issue.invoiceId),
        <String>['INV-NEW'],
      );
      expect(
        (await olderReference.get()).data()!['resolvedBy'],
        'admin@example.com',
      );
    });

    test('serializes user-readable issue details for history', () {
      final occurredAt = DateTime.utc(2026, 8, 6, 12, 30);
      final issue = InvoiceMailIssue(
        invoiceId: 'INV-3',
        recipientName: 'Carol',
        recipientEmail: 'carol@example.com',
        side: InvoiceMailIssueSide.client,
        stage: 'preparing',
        message: 'PDF rendering failed on page 2.',
        occurredAt: occurredAt,
        armCaseId: 'ARM-456',
      );

      final decoded = InvoiceMailIssue.fromJson(
        issue.toJson(),
        documentId: 'firestore-id',
      );

      expect(decoded.invoiceId, issue.invoiceId);
      expect(decoded.side, InvoiceMailIssueSide.client);
      expect(decoded.message, issue.message);
      expect(decoded.armCaseId, 'ARM-456');
      expect(decoded.documentId, 'firestore-id');
      expect(decoded.occurredAt.toUtc(), occurredAt);
    });

    testWidgets('issue table exposes resolution and ARM details', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1400, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final issue = InvoiceMailIssue(
        invoiceId: 'INV-7',
        recipientName: 'Dina',
        recipientEmail: 'dina@example.com',
        side: InvoiceMailIssueSide.server,
        stage: 'sent_folder_archive',
        message: 'Sent folder was unavailable.',
        occurredAt: DateTime(2026, 8, 6),
        armCaseId: 'ARM-789',
      );
      var resolved = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InvoiceMailIssuesTable(
              issues: <InvoiceMailIssue>[issue],
              onResolve: (_) async => resolved = true,
            ),
          ),
        ),
      );
      final renderException = tester.takeException();
      if (renderException != null) {
        fail('Invoice dashboard rendered with an exception: $renderException');
      }

      expect(find.text('Resolve'), findsNWidgets(2));
      expect(find.text('INV-7'), findsOneWidget);
      expect(find.text('dina@example.com'), findsOneWidget);
      expect(find.text('Server'), findsOneWidget);
      expect(find.text('ARM-789'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('resolve-invoice-mail-INV-7')),
      );
      await tester.pump();
      expect(resolved, isTrue);
    });

    testWidgets('mail issues dialog follows the Axis dialog design system', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var closed = false;
      final issue = InvoiceMailIssue(
        invoiceId: 'INV-DESIGN',
        recipientName: 'Design Student',
        recipientEmail: 'design@example.com',
        side: InvoiceMailIssueSide.client,
        stage: 'preparing',
        message: 'Invoice preparation failed.',
        occurredAt: DateTime(2026, 8, 6),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: AxisColors.blackPurple50,
            body: InvoiceMailIssuesDialog(
              issues: <InvoiceMailIssue>[issue],
              onClose: () => closed = true,
              onResolve: (_) async {},
            ),
          ),
        ),
      );

      final dialog = tester.widget<Dialog>(
        find.byKey(const ValueKey('invoice-mail-issues-dialog')),
      );
      expect(dialog.backgroundColor, AxisColors.blackPurple50);
      expect(dialog.surfaceTintColor, Colors.transparent);
      expect(dialog.insetPadding, const EdgeInsets.all(24));
      expect(
        (dialog.shape! as RoundedRectangleBorder).side.color,
        AxisColors.blackPurple20,
      );

      final title = tester.widget<Text>(find.text('Invoice mailing issues'));
      expect(title.style, heading2);
      expect(
        find.text('Review and resolve outstanding invoice delivery issues.'),
        findsOneWidget,
      );

      final table = tester.widget<DataTable2>(find.byType(DataTable2));
      expect(table.columnSpacing, 20);
      expect(table.horizontalMargin, 20);
      expect(table.headingRowHeight, 56);
      expect(table.dataRowHeight, 76);
      expect(table.headingTextStyle?.fontFamily, 'Urbanist');
      expect(table.dataTextStyle?.fontFamily, 'Urbanist');
      expect(
        find.byKey(const ValueKey('resolve-invoice-mail-INV-DESIGN')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey('close-invoice-mail-issues-dialog')),
      );
      expect(closed, isTrue);
    });
  });

  group('createManualStudentInvoice', () {
    test('generates six-character lowercase alphanumeric invoice IDs', () {
      for (var index = 0; index < 50; index++) {
        expect(generateInvoiceId(), matches(RegExp(r'^[a-z0-9]{6}$')));
      }
    });

    test('skips an invoice ID that already exists', () async {
      final database = FakeFirebaseFirestore();
      final invoices = database.collection('invoices');
      final firstId = generateInvoiceId(random: Random(7));
      await invoices.doc(firstId).set(<String, Object?>{'existing': true});

      final reference = await newInvoiceDocumentReference(
        invoices,
        random: Random(7),
      );

      expect(reference.id, isNot(firstId));
      expect(reference.id, matches(RegExp(r'^[a-z0-9]{6}$')));
    });

    test('computes each entry amount from quantity and rate', () {
      final entry = createManualInvoiceEntry(
        description: 'Custom workshop',
        quantity: 3,
        rate: 42.50,
      );

      expect(entry.desc, 'Custom workshop');
      expect(entry.qty, 3);
      expect(entry.rate, 42.50);
      expect(entry.amt, 127.50);
    });

    test('builds a transient invoice from only the supplied entries', () {
      final generatedAt = DateTime(2026, 7, 24, 10, 30);
      final student = StudentData(
        role: 'student',
        name: 'Alice Tan',
        email: 'alice@example.com',
        invoiceIds: const [],
        studentContactNo: '12345678',
        parentContactNo: '87654321',
        parentName: 'Parent Tan',
        withdrawn: const {},
        address: '1 Test Street',
        postalCode: '123456',
        school: 'Test School',
        subjectCombi: 'Math',
      );
      final entries = <InvoiceEntry>[
        (desc: 'Custom workshop', qty: 2, rate: 75, amt: 150),
        (desc: 'Materials', qty: 1, rate: 20, amt: 20),
      ];

      final invoice = createManualStudentInvoice(
        student: student,
        entries: entries,
        generatedAt: generatedAt,
        invoiceId: 'a1b2c3',
      );

      expect(invoice.entries, same(entries));
      expect(invoice.amtPayable, 170);
      expect(invoice.studentName, 'Alice Tan');
      expect(invoice.parentName, 'Parent Tan');
      expect(invoice.invoiceDateFormatted, '24-07-2026');
      expect(invoice.dueDateFormatted, '31-07-2026');
      expect(invoice.invoiceId, 'a1b2c3');
      expect(invoice.invoiceStatus, InvoiceStatus.pendingBilling);
      expect(invoice.lifecycle.isManual, isTrue);
      expect(invoice.lifecycle.generatedAt, generatedAt);
      expect(invoice.lifecycle.issuedAt, isNull);
    });
  });

  group('duplicateAsManualStudentInvoice', () {
    test(
      'copies a sent invoice\'s lines into a new unsent manual invoice',
      () async {
        final database = FakeFirebaseFirestore();
        final invoices = database.collection('invoices');
        final student = StudentData(
          role: 'student',
          name: 'Alice Tan',
          email: 'alice@example.com',
          invoiceIds: const [],
          studentContactNo: '12345678',
          parentContactNo: '87654321',
          parentName: 'Parent Tan',
          withdrawn: const {},
          address: '1 Test Street',
          postalCode: '123456',
          school: 'Test School',
          subjectCombi: 'Math',
        );
        final source = StudentInvoiceData(
          invoiceDateFormatted: '01-09-2026',
          address: '1 Test Street',
          amtPayable: 210,
          dueDateFormatted: '08-09-2026',
          entries: const [
            (desc: 'Math Class', qty: 2, rate: 95, amt: 190),
            (desc: 'Materials', qty: 1, rate: 20, amt: 20),
          ],
          invoiceId: 'sent01',
          parentName: 'Parent Tan',
          studentName: 'Alice Tan',
          invoiceStatus: InvoiceStatus.pendingPayment,
          terms: 'Term 3',
        );
        await invoices
            .doc('sent01')
            .set(
              source.toJson()..['issuedAt'] = Timestamp.now(),
            );

        final copy = await duplicateAsManualStudentInvoice(
          invoices: invoices,
          source: source,
          student: student,
          studentId: 'student-1',
        );

        expect(copy.invoiceId, isNot('sent01'));
        expect(copy.entries, source.entries);
        expect(copy.entries, isNot(same(source.entries)));
        expect(copy.amtPayable, 210);
        expect(copy.terms, 'Custom');
        expect(copy.invoiceStatus, InvoiceStatus.pendingBilling);
        expect(copy.lifecycle.isManual, isTrue);

        final saved = (await invoices.doc(copy.invoiceId).get()).data()!;
        expect(saved['studentId'], 'student-1');
        expect(invoiceIsIssued(saved), isFalse);
        expect(saved['entries'], hasLength(2));
        // The copy is a draft, so its lines can be edited.
        await updateDraftInvoice(
          invoices.doc(copy.invoiceId),
          <String, Object?>{
            'amtPayable': 190,
          },
        );
        // The original is untouched.
        expect(
          (await invoices.doc('sent01').get()).data()!['invoiceStatus'],
          'pendingPayment',
        );
      },
    );
  });

  group('invoice deletion messaging', () {
    test('offers correction email only for sent, unpaid invoices', () {
      expect(
        invoiceDeletionOffersCorrectionEmail(InvoiceStatus.pendingLatePayment),
        isTrue,
      );
      expect(
        invoiceDeletionOffersCorrectionEmail(InvoiceStatus.paymentReceived),
        isFalse,
      );
      expect(
        invoiceDeletionPrompt(InvoiceStatus.pendingPayment),
        'This invoice has already been sent. Delete it, and email the '
        'recipient a correction notice?',
      );
      expect(
        invoiceDeletionOffersCorrectionEmail(InvoiceStatus.pendingPayment),
        isTrue,
      );
      expect(
        invoiceDeletionOffersCorrectionEmail(InvoiceStatus.pendingBilling),
        isFalse,
      );
      expect(
        invoiceDeletionPrompt(InvoiceStatus.pendingBilling),
        'Are you sure you want to delete this invoice?',
      );
      expect(
        invoiceDeletionPrompt(InvoiceStatus.paymentReceived),
        contains('has been paid'),
      );
    });
  });

  group('studentInvoiceLineLabel', () {
    InvoiceEntry line(String desc) => (desc: desc, qty: 1, rate: 95, amt: 95);

    test('adds the term a class line bills for', () {
      expect(
        studentInvoiceLineLabel(line('H2/HL Mathematics'), 'Term 4'),
        'H2/HL Mathematics (Term 4)',
      );
    });

    test('leaves the registration fee without a period', () {
      expect(
        studentInvoiceLineLabel(
          line(StudentAttendanceStore.registrationFeeDescription),
          'Term 4',
        ),
        StudentAttendanceStore.registrationFeeDescription,
      );
    });

    test('leaves custom invoices and missing terms unlabelled', () {
      expect(studentInvoiceLineLabel(line('Mock exam'), 'Custom'), 'Mock exam');
      expect(studentInvoiceLineLabel(line('Mock exam'), '  '), 'Mock exam');
    });

    test('does not repeat a period already in the description', () {
      expect(
        studentInvoiceLineLabel(line('H2/HL Mathematics (Term 4)'), 'Term 4'),
        'H2/HL Mathematics (Term 4)',
      );
    });
  });

  group('invoiceNameMatchesSearch', () {
    test('matches case-insensitive name fragments', () {
      expect(invoiceNameMatchesSearch('Alice Tan', 'ALIce'), isTrue);
      expect(invoiceNameMatchesSearch('Alice Tan', 'ice t'), isTrue);
    });

    test('matches multiple search terms regardless of extra whitespace', () {
      expect(
        invoiceNameMatchesSearch('Alice Mei Tan', '  alice   tan '),
        isTrue,
      );
      expect(invoiceNameMatchesSearch('Alice Mei Tan', 'alice lim'), isFalse);
    });

    test('matches close misspellings without accepting unrelated names', () {
      expect(invoiceNameMatchesSearch('Jonathan Lim', 'Jonathn'), isTrue);
      expect(invoiceNameMatchesSearch('Jonathan Lim', 'Jonatan'), isTrue);
      expect(invoiceNameMatchesSearch('Jonathan Lim', 'Michael'), isFalse);
      expect(invoiceNameMatchesSearch('Alice Tan', 'z'), isFalse);
    });

    test('empty searches include every name', () {
      expect(invoiceNameMatchesSearch('Alice Tan', '   '), isTrue);
    });
  });

  group('invoice dashboard periods', () {
    test('month grouping creates every calendar month in the range', () {
      final periods = buildInvoiceTablePeriods(
        grouping: InvoiceTableGrouping.month,
        range: DateTimeRange(
          start: DateTime(2026, 1, 15, 8, 30),
          end: DateTime(2026, 3, 2, 17, 45),
        ),
        terms: const <TermData>[],
      );

      expect(periods.map((period) => period.label), <String>[
        'Jan 2026',
        'Feb 2026',
        'Mar 2026',
      ]);
      expect(periods.first.key, 'month-2026-1');
    });

    test('term grouping only includes terms overlapping the exact range', () {
      final terms = <TermData>[
        TermData(
          termName: 'Term 1',
          termStartDate: DateTime(2026, 1, 1).millisecondsSinceEpoch,
          termEndDate: DateTime(2026, 3, 31, 23, 59, 59).millisecondsSinceEpoch,
        ),
        TermData(
          termName: 'Term 2',
          termStartDate: DateTime(2026, 4, 1).millisecondsSinceEpoch,
          termEndDate: DateTime(2026, 6, 30, 23, 59, 59).millisecondsSinceEpoch,
        ),
      ];

      final periods = buildInvoiceTablePeriods(
        grouping: InvoiceTableGrouping.term,
        range: DateTimeRange(
          start: DateTime(2026, 3, 20),
          end: DateTime(2026, 4, 10),
        ),
        terms: terms,
      );

      expect(periods.map((period) => period.label), <String>[
        'Term 1',
        'Term 2',
      ]);
      expect(periods.map((period) => period.termIndex), <int?>[0, 1]);
    });

    test('archive date parsing supports second-level timestamps', () {
      expect(
        parseArchivedInvoiceDate('22-08-2026 14:03:17'),
        DateTime(2026, 8, 22, 14, 3, 17),
      );
      expect(parseArchivedInvoiceDate('not-a-date'), isNull);
    });

    testWidgets('an archived invoice renders in its own muted colour', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1100, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final database = FakeFirebaseFirestore();
      final studentReference = database.collection('users').doc('student-1');
      await studentReference.set(<String, Object?>{'name': 'Alice Tan'});
      final studentDocument = await studentReference.get();
      final archived = StudentInvoiceData(
        invoiceDateFormatted: '02-09-2026',
        address: '1 Test Street',
        amtPayable: 430,
        dueDateFormatted: '09-09-2026',
        entries: const <InvoiceEntry>[],
        invoiceId: 'ARCHIVED-1',
        parentName: 'Parent Tan',
        studentName: 'Alice Tan',
        invoiceStatus: InvoiceStatus.archived,
        terms: '2026 T3',
      );
      final period = InvoiceTablePeriod(
        key: 'month-2026-9',
        label: 'Sep 2026',
        start: DateTime(2026, 9),
        end: DateTime(2026, 10).subtract(const Duration(microseconds: 1)),
      );
      final row = InvoiceDashboardRow(
        id: 'student-1',
        name: 'Alice Tan',
        document: studentDocument,
        remarks: '',
        classNames: const <String>{'Economics'},
        invoicesByPeriod: <String, List<DisplayedStudentInvoice>>{
          period.key: <DisplayedStudentInvoice>[
            DisplayedStudentInvoice(
              invoice: archived,
              date: DateTime(2026, 9, 2),
              isManual: false,
            ),
          ],
        },
      );
      final searchController = TextEditingController();
      final remarksController = TextEditingController();
      final selectedRowIds = ValueNotifier<Set<String>>(<String>{});
      addTearDown(searchController.dispose);
      addTearDown(remarksController.dispose);
      addTearDown(selectedRowIds.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TooltipVisibility(
              visible: false,
              child: InvoiceDashboardTable(
                rows: <InvoiceDashboardRow>[row],
                periods: <InvoiceTablePeriod>[period],
                selectedRowIds: selectedRowIds,
                searchController: searchController,
                searchQuery: '',
                onSearchChanged: (_) {},
                onSearchSubmitted: (_) {},
                onClearSearch: () {},
                toolbarControls: const <Widget>[Text('By Month')],
                onSelectAll: (_) {},
                onSelectRow: (_, _) {},
                onNameTap: (_) {},
                remarksControllerFor: (_) => remarksController,
                onRemarksChanged: (_, _) {},
                onInvoiceTap: (_, _) {},
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      final label = tester.widget<Text>(find.text(r'$430.00'));
      expect(label.style!.color, Colors.white38);
    });

    testWidgets('a cell listing several invoices fits all of them', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1100, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final database = FakeFirebaseFirestore();
      final studentReference = database.collection('users').doc('student-1');
      await studentReference.set(<String, Object?>{'name': 'Alice Tan'});
      final studentDocument = await studentReference.get();
      final period = InvoiceTablePeriod(
        key: 'month-2026-9',
        label: 'Sep 2026',
        start: DateTime(2026, 9),
        end: DateTime(2026, 10).subtract(const Duration(microseconds: 1)),
      );
      // A sent invoice, its unsent duplicate and two more manual invoices.
      final entries = <DisplayedStudentInvoice>[
        for (final (index, status) in <InvoiceStatus>[
          InvoiceStatus.pendingPayment,
          InvoiceStatus.pendingBilling,
          InvoiceStatus.pendingBilling,
          InvoiceStatus.paymentReceived,
        ].indexed)
          DisplayedStudentInvoice(
            invoice: StudentInvoiceData(
              invoiceDateFormatted: '0${index + 1}-09-2026',
              address: '1 Test Street',
              amtPayable: 100.0 + index,
              dueDateFormatted: '09-09-2026',
              entries: const <InvoiceEntry>[],
              invoiceId: 'cell0$index',
              parentName: 'Parent Tan',
              studentName: 'Alice Tan',
              invoiceStatus: status,
              terms: index == 0 ? '2026 T3' : 'Custom',
            ),
            date: DateTime(2026, 9, index + 1),
            isManual: index > 0,
          ),
      ];
      final row = InvoiceDashboardRow(
        id: 'student-1',
        name: 'Alice Tan',
        document: studentDocument,
        remarks: '',
        classNames: const <String>{},
        invoicesByPeriod: <String, List<DisplayedStudentInvoice>>{
          period.key: entries,
        },
      );
      final searchController = TextEditingController();
      final remarksController = TextEditingController();
      final selectedRowIds = ValueNotifier<Set<String>>(<String>{});
      addTearDown(searchController.dispose);
      addTearDown(remarksController.dispose);
      addTearDown(selectedRowIds.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TooltipVisibility(
              visible: false,
              child: InvoiceDashboardTable(
                rows: <InvoiceDashboardRow>[row],
                periods: <InvoiceTablePeriod>[period],
                selectedRowIds: selectedRowIds,
                searchController: searchController,
                searchQuery: '',
                onSearchChanged: (_) {},
                onSearchSubmitted: (_) {},
                onClearSearch: () {},
                toolbarControls: const <Widget>[Text('By Month')],
                onSelectAll: (_) {},
                onSelectRow: (_, _) {},
                onNameTap: (_) {},
                remarksControllerFor: (_) => remarksController,
                onRemarksChanged: (_, _) {},
                onInvoiceTap: (_, _) {},
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      for (final entry in entries) {
        final link = find.byKey(
          ValueKey('open-invoice-${entry.invoice.invoiceId}'),
        );
        expect(link, findsOneWidget);
        expect(tester.getSize(link).height, invoiceDashboardEntryHeight);
      }
      // The cell's padding plus every line fits within the row.
      expect(
        invoiceDashboardRowHeight(row),
        greaterThanOrEqualTo(12 + entries.length * invoiceDashboardEntryHeight),
      );
    });

    testWidgets('compact table renders all rows without pagination', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1100, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final database = FakeFirebaseFirestore();
      final studentReference = database.collection('users').doc('student-1');
      await studentReference.set(<String, Object?>{'name': 'Alice Tan'});
      final studentDocument = await studentReference.get();
      final invoice = StudentInvoiceData(
        invoiceDateFormatted: '22-08-2026',
        address: '1 Test Street',
        amtPayable: 1425,
        dueDateFormatted: '29-08-2026',
        entries: const <InvoiceEntry>[],
        invoiceId: 'MANUAL-1',
        parentName: 'Parent Tan',
        studentName: 'Alice Tan',
        invoiceStatus: InvoiceStatus.pendingPayment,
        terms: 'Custom',
      );
      final periodicInvoice = StudentInvoiceData(
        invoiceDateFormatted: '01-08-2026',
        address: '1 Test Street',
        amtPayable: 1000,
        dueDateFormatted: '08-08-2026',
        entries: const <InvoiceEntry>[],
        invoiceId: 'PERIODIC-1',
        parentName: 'Parent Tan',
        studentName: 'Alice Tan',
        invoiceStatus: InvoiceStatus.pendingPayment,
        terms: '2026 T3',
      );
      final period = InvoiceTablePeriod(
        key: 'month-2026-8',
        label: 'Aug 2026',
        start: DateTime(2026, 8),
        end: DateTime(2026, 9).subtract(const Duration(microseconds: 1)),
      );
      final row = InvoiceDashboardRow(
        id: 'student-1',
        name: 'Alice Tan',
        document: studentDocument,
        remarks: 'Follow up',
        classNames: const <String>{'Mathematics'},
        invoicesByPeriod: <String, List<DisplayedStudentInvoice>>{
          period.key: <DisplayedStudentInvoice>[
            DisplayedStudentInvoice(
              invoice: invoice,
              date: DateTime(2026, 8, 22),
              isManual: true,
            ),
            DisplayedStudentInvoice(
              invoice: periodicInvoice,
              date: DateTime(2026, 8),
              isManual: false,
            ),
          ],
        },
      );
      final searchController = TextEditingController();
      final remarksController = TextEditingController(text: row.remarks);
      final selectedRowIds = ValueNotifier<Set<String>>(<String>{});
      addTearDown(searchController.dispose);
      addTearDown(remarksController.dispose);
      addTearDown(selectedRowIds.dispose);
      var invoiceOpened = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TooltipVisibility(
              visible: false,
              child: InvoiceDashboardTable(
                rows: <InvoiceDashboardRow>[row],
                periods: <InvoiceTablePeriod>[period],
                selectedRowIds: selectedRowIds,
                searchController: searchController,
                searchQuery: '',
                onSearchChanged: (_) {},
                onSearchSubmitted: (_) {},
                onClearSearch: () {},
                toolbarControls: const <Widget>[
                  Text('By Month'),
                  Text('Include manual invoices'),
                ],
                onSelectAll: (_) {},
                onSelectRow: (_, _) {},
                onNameTap: (_) {},
                remarksControllerFor: (_) => remarksController,
                onRemarksChanged: (_, _) {},
                onInvoiceTap: (_, _) => invoiceOpened = true,
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(DataTable2), findsOneWidget);
      expect(find.byType(PaginatedDataTable2), findsNothing);
      expect(find.text(r'$1000.00'), findsOneWidget);
      expect(find.text(r'$1425.00'), findsOneWidget);
      expect(find.byIcon(Icons.description_outlined), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(r'$1000.00')).dy,
        lessThan(tester.getTopLeft(find.text(r'$1425.00')).dy),
      );
      expect(
        tester.getCenter(find.text('By Month')).dy,
        tester.getCenter(find.byKey(const ValueKey('invoice-name-search'))).dy,
      );
      final tooltip = tester.widget<Tooltip>(find.byType(Tooltip).last);
      expect(tooltip.message, contains('Invoiced 22/08/26'));
      final label = tester.widget<Text>(find.text(r'$1425.00'));
      final icon = tester.widget<Icon>(
        find.byIcon(Icons.description_outlined),
      );
      expect(
        icon.color,
        label.style!.color!.withValues(alpha: 0.5),
      );

      selectedRowIds.value = <String>{row.id};
      await tester.pump();
      final highlights = tester.widgetList<ColoredBox>(
        find.byKey(const ValueKey('invoice-row-highlight-student-1')),
      );
      expect(highlights, isNotEmpty);
      expect(
        highlights.every((highlight) => highlight.color != Colors.transparent),
        isTrue,
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text(r'$1425.00')));
      await tester.pump(const Duration(milliseconds: 200));
      // The tooltip counts overdue days against the real clock, so the
      // expectation is computed rather than hard-coded to a fixed day.
      expect(
        find.text(
          invoiceDashboardTooltip(
            row.invoicesByPeriod[period.key]!.firstWhere(
              (entry) => entry.invoice.invoiceId == 'MANUAL-1',
            ),
          ),
        ),
        findsOneWidget,
      );
      await mouse.removePointer();
      await tester.tap(find.byKey(const ValueKey('open-invoice-MANUAL-1')));
      expect(invoiceOpened, isTrue);
    });

    test('invoice rows expand and tooltips report overdue days', () async {
      final database = FakeFirebaseFirestore();
      final studentReference = database.collection('users').doc('student-2');
      await studentReference.set(<String, Object?>{'name': 'Three Invoices'});
      final document = await studentReference.get();
      final invoice = StudentInvoiceData(
        invoiceDateFormatted: '20-08-2026',
        address: '',
        amtPayable: 95,
        dueDateFormatted: '25-08-2026',
        entries: const <InvoiceEntry>[],
        invoiceId: 'INV-HEIGHT',
        parentName: '',
        studentName: 'Three Invoices',
        invoiceStatus: InvoiceStatus.pendingLatePayment,
        terms: 'Term 1',
      );
      final displayed = DisplayedStudentInvoice(
        invoice: invoice,
        date: DateTime(2026, 8, 20),
        isManual: false,
      );
      final row = InvoiceDashboardRow(
        id: 'student-2',
        name: 'Three Invoices',
        document: document,
        remarks: '',
        classNames: const <String>{},
        invoicesByPeriod: <String, List<DisplayedStudentInvoice>>{
          'aug': <DisplayedStudentInvoice>[displayed, displayed, displayed],
        },
      );

      expect(invoiceDashboardRowHeight(row), greaterThan(68));
      expect(
        invoiceDashboardTooltip(displayed, now: DateTime(2026, 8, 30)),
        'Invoiced 20/08/26\nOverdue by 5 days',
      );
    });
  });

  group('invoice payment timing', () {
    StudentInvoiceData invoice(
      InvoiceStatus status, {
      String due = '10-10-2026',
    }) => StudentInvoiceData(
      invoiceDateFormatted: '03-10-2026',
      address: '',
      amtPayable: 95,
      dueDateFormatted: due,
      entries: const [(desc: 'Maths', qty: 1, rate: 95.0, amt: 95.0)],
      invoiceId: 'i1',
      parentName: 'P',
      studentName: 'S',
      invoiceStatus: status,
      terms: '2026 T4',
    );
    // Noon on these days in Singapore.
    DateTime on(int day) => DateTime.utc(2026, 10, day, 4);

    test('counts days to and past the due date in Singapore time', () {
      final sent = invoice(InvoiceStatus.pendingPayment);
      expect(invoicePaymentTimingLabel(sent, now: on(8)), 'Due in 2 days');
      expect(invoicePaymentTimingLabel(sent, now: on(9)), 'Due in 1 day');
      expect(invoicePaymentTimingLabel(sent, now: on(10)), 'Due today');
      expect(invoicePaymentTimingLabel(sent, now: on(11)), 'Overdue by 1 day');
      expect(
        invoicePaymentTimingLabel(
          invoice(InvoiceStatus.pendingLatePayment),
          now: on(20),
        ),
        'Overdue by 10 days',
      );
      expect(invoiceOverdueDays(sent, now: on(8)), 0);
      expect(invoiceOverdueDays(sent, now: on(20)), 10);
      // 00:30 on 11 Oct in Singapore is still 10 Oct in UTC.
      expect(
        invoicePaymentTimingLabel(
          sent,
          now: DateTime.utc(2026, 10, 10, 16, 30),
        ),
        'Overdue by 1 day',
      );
    });

    test('only sent, unpaid invoices are described as due or overdue', () {
      expect(
        invoicePaymentTimingLabel(
          invoice(InvoiceStatus.pendingBilling, due: '01-09-2026'),
          now: on(20),
        ),
        'Not sent yet',
      );
      expect(
        invoicePaymentTimingLabel(
          invoice(InvoiceStatus.paymentReceived, due: '01-09-2026'),
          now: on(20),
        ),
        'Paid',
      );
      expect(
        invoicePaymentTimingLabel(
          invoice(InvoiceStatus.archived, due: '01-09-2026'),
          now: on(20),
        ),
        'Archived',
      );
      expect(
        invoicePaymentTimingLabel(
          invoice(InvoiceStatus.pendingPayment, due: 'soon'),
          now: on(20),
        ),
        'Due date unknown',
      );
    });
  });

  group('InvoicingPageState teacher month selection', () {
    test('defaults selected teacher month to current month', () {
      final now = DateTime.now();
      final state = InvoicingPageState();

      expect(state.selectedTeacherMonthId, '${now.month}-${now.year}');
    });

    test('generateMonthIds for current year only includes elapsed months', () {
      final now = DateTime.now();
      final state = InvoicingPageState()..year = now.year;

      final monthIds = state.generateMonthIds();

      expect(monthIds.length, now.month);
      expect(monthIds.first, '1-${now.year}');
      expect(monthIds.last, '${now.month}-${now.year}');
    });

    test('generateMonthIds for past year includes all 12 months', () {
      final now = DateTime.now();
      final state = InvoicingPageState()..year = now.year - 1;

      final monthIds = state.generateMonthIds();

      expect(monthIds.length, 12);
      expect(monthIds.first, '1-${now.year - 1}');
      expect(monthIds.last, '12-${now.year - 1}');
    });

    test('selectedTeacherMonthIdForYear keeps selected month when valid', () {
      final now = DateTime.now();
      final state = InvoicingPageState()
        ..year = now.year - 1
        ..selectedTeacherMonthId = '3-${now.year - 1}';

      expect(state.selectedTeacherMonthIdForYear(), '3-${now.year - 1}');
    });

    test('selectedTeacherMonthIdForYear falls back to current month', () {
      final now = DateTime.now();
      final state = InvoicingPageState()
        ..year = now.year
        ..selectedTeacherMonthId = '12-${now.year - 1}';

      expect(state.selectedTeacherMonthIdForYear(), '${now.month}-${now.year}');
    });

    test(
      'syncSelectedTeacherMonthIdForYear aligns selection to selected year',
      () {
        final now = DateTime.now();
        final state = InvoicingPageState()
          ..year = now.year - 1
          ..selectedTeacherMonthId = '${now.month}-${now.year}';

        state.syncSelectedTeacherMonthIdForYear();

        expect(state.selectedTeacherMonthId, '12-${now.year - 1}');
      },
    );

    test('formatMonthIdLabel formats month labels consistently', () {
      final state = InvoicingPageState();

      expect(state.formatMonthIdLabel('5-2026'), 'May 2026');
      expect(state.formatMonthIdLabel('11-2025'), 'November 2025');
    });
  });
}
