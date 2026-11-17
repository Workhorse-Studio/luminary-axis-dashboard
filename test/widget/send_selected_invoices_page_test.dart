// The Billings page sends the ticked students' unsent invoices together:
// one confirmation listing every invoice, any month, then one mail job.
import 'package:axis_dashboard/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _students = <(String, String, String, Map<String, int>)>[
  ('ann', 'Ann Lim', 'ann@example.test', {'2026 T3': 2, '2026 T4': 3}),
  ('ben', 'Ben Ong', 'ben@example.test', {'2026 T4': 2}),
  ('cal', 'Cal Tan', 'not-an-email', {'2026 T4': 1}),
  ('dee', 'Dee Wong', 'dee@example.test', {'2026 T4': 2}),
];

CollectionReference<Map<String, dynamic>> _invoices(FirebaseFirestore db) =>
    db.collection('global').doc('archives').collection('invoices');

Future<void> _seed(FakeFirebaseFirestore db) async {
  await db
      .collection('global')
      .doc('state')
      .set(
        GlobalState(
          currentTermNum: 1,
          terms: [
            TermData(
              termName: '2026 T3',
              termStartDate: DateTime(2026, 7, 14).millisecondsSinceEpoch,
              termEndDate: DateTime(2026, 10, 4).millisecondsSinceEpoch,
            ),
            TermData(
              termName: '2026 T4',
              termStartDate: DateTime(2026, 10, 4).millisecondsSinceEpoch,
              termEndDate: DateTime(2027, 1, 2).millisecondsSinceEpoch,
            ),
          ],
        ).toJson(),
      );
  await db.collection('templates').doc('chem').set({'className': 'Chemistry'});
  await db.collection('classes').doc('chem').set({
    'name': 'H2 Chemistry',
    'students': [for (final s in _students) s.$1],
    'templateReference': 'chem',
    'attendance': <String, Object?>{},
  });
  for (final (id, name, email, _) in _students) {
    await db
        .collection('users')
        .doc(id)
        .set(
          StudentData(
            role: 'student',
            name: name,
            email: email,
            invoiceIds: [null, null],
            studentContactNo: '1',
            parentContactNo: '1',
            parentName: 'Parent',
            withdrawn: const {'chem': false},
            address: 'A',
            postalCode: '1',
            school: 'S',
            subjectCombi: 'C',
            level: StudentLevel.jc1,
          ).toJson(),
        );
  }
  for (final term in ['2026 T3', '2026 T4']) {
    await db
        .collection('global')
        .doc('state')
        .collection('allocations')
        .doc(term)
        .set({
          'chem': {
            for (final (id, _, _, allocation) in _students)
              if (allocation[term] != null) id: allocation[term],
          },
        });
  }

  // Generate the invoices the way Refresh Invoices does.
  final page = InvoicingPageState();
  final globalState = GlobalState.fromJson(
    (await db.collection('global').doc('state').get()).data()!,
  );
  await page.studentCache.initAll(
    query: db.collection('users').where('role', isEqualTo: 'student'),
    force: true,
  );
  await page.classesCache.initAll(
    collection: db.collection('classes'),
    force: true,
  );
  studentAttendanceStore.markStale();
  await studentAttendanceStore.run(
    globalState: globalState,
    classesCache: page.classesCache,
    studentCache: page.studentCache,
  );
}

Future<String> _invoiceOf(
  FakeFirebaseFirestore db,
  String id,
  String term,
) async {
  final snapshot = await _invoices(
    db,
  ).where('studentId', isEqualTo: id).where('terms', isEqualTo: term).get();
  return snapshot.docs.single.id;
}

void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    overrideFirestoreForTesting(db);
    // Signed out: the mail job call is refused before any request is made.
    overrideAuthForTesting(MockFirebaseAuth());
    await _seed(db);
  });

  testWidgets('Send Selected lists the ticked students\' unsent invoices, '
      'older months included, and hands them over as one job', (tester) async {
    final annT3 = await _invoiceOf(db, 'ann', '2026 T3');
    final annT4 = await _invoiceOf(db, 'ann', '2026 T4');
    final benT4 = await _invoiceOf(db, 'ben', '2026 T4');
    final calT4 = await _invoiceOf(db, 'cal', '2026 T4');
    final deeT4 = await _invoiceOf(db, 'dee', '2026 T4');
    // Ann's T3 invoice is from September, which Send All leaves out; Ben's
    // was already sent.
    await _invoices(db).doc(annT3).update({
      'invoiceDateFormatted': '15-09-2026 10:00:00',
    });
    await _invoices(db).doc(benT4).update({
      'invoiceStatus': InvoiceStatus.pendingPayment.name,
      'issuedAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
      'lastIssuedAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
      'issueCount': 1,
    });

    tester.view.physicalSize = const Size(2400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains('RenderFlex overflowed')) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);

    await tester.pumpWidget(const MaterialApp(home: InvoicingPage()));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final sendSelected = find.byKey(const ValueKey('send-selected-invoices'));
    expect(sendSelected, findsOneWidget);
    expect(find.text('Send Selected'), findsOneWidget);
    // Nothing ticked yet: disabled.
    expect(
      tester.widget<AxisButton>(sendSelected).onPressed,
      isNull,
    );

    for (final id in ['ann', 'ben', 'cal']) {
      await tester.tap(find.byKey(ValueKey('invoice-select-$id')));
      await tester.pump();
    }
    expect(find.text('Send Selected (3)'), findsOneWidget);

    await tester.tap(sendSelected);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final dialog = find.byKey(const ValueKey('invoice-send-confirmation'));
    expect(dialog, findsOneWidget);
    expect(find.text('Send 3 invoices to 2 students'), findsOneWidget);
    for (final id in [annT3, annT4, calT4]) {
      expect(find.byKey(ValueKey('invoice-send-item-$id')), findsOneWidget);
    }
    // Already sent, and not selected.
    expect(find.byKey(ValueKey('invoice-send-item-$benT4')), findsNothing);
    expect(find.byKey(ValueKey('invoice-send-item-$deeT4')), findsNothing);
    expect(
      find.textContaining('the student has no valid email address'),
      findsOneWidget,
    );
    expect(find.textContaining('Already sent (1)'), findsOneWidget);
    expect(
      find.textContaining('Nothing to send for: Ben Ong.'),
      findsOneWidget,
    );

    // Confirm. With no sign-in in the test the server call is refused
    // before any request is made, after the invoices were re-checked.
    await tester.tap(find.byKey(const ValueKey('invoice-send-confirm')));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Nothing was sent'), findsOneWidget);
    expect(find.text('Please sign in again.'), findsOneWidget);
    // A refused job keeps the selection so the admin can retry.
    await tester.tap(find.text('OK').last);
    await tester.pump();
    expect(find.text('Send Selected (3)'), findsOneWidget);
  });

  testWidgets('a selection with nothing to send says so', (tester) async {
    tester.view.physicalSize = const Size(2400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains('RenderFlex overflowed')) return;
      original?.call(details);
    };
    addTearDown(() => FlutterError.onError = original);
    final benT4 = await _invoiceOf(db, 'ben', '2026 T4');
    await _invoices(db).doc(benT4).update({
      'invoiceStatus': InvoiceStatus.pendingPayment.name,
      'issuedAt': Timestamp.fromDate(DateTime(2026, 11, 2)),
      'issueCount': 1,
    });

    await tester.pumpWidget(const MaterialApp(home: InvoicingPage()));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const ValueKey('invoice-select-ben')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('send-selected-invoices')));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(
      find.textContaining('The selected student has no unsent invoices'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('invoice-send-confirmation')),
      findsNothing,
    );
  });
}
