// Refresh Invoices when sessions are allocated after a term's invoice was
// sent: the sent invoice stays as it is and the new sessions go on a
// supplemental invoice for the same term.
import 'package:axis_dashboard/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

const _term = 'Term 1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeFirebaseFirestore db;
  late CollectionReference<JSON> invoices;
  late DocumentReference<JSON> allocations;

  setUp(() async {
    db = FakeFirebaseFirestore();
    overrideFirestoreForTesting(db);
    invoices = db.collection('global').doc('archives').collection('invoices');
    allocations = db
        .collection('global')
        .doc('state')
        .collection('allocations')
        .doc(_term);
    await db
        .collection('global')
        .doc('state')
        .set(
          const GlobalState(
            terms: [
              TermData(
                termName: _term,
                termStartDate: 1735689600000,
                termEndDate: 1782863999000,
              ),
            ],
            currentTermNum: 0,
          ).toJson(),
        );
    for (final (id, name) in [
      ('bio', 'H2/HL BIOLOGY'),
      ('math', 'H2/HL MATHEMATICS'),
      ('chem', 'H2/HL CHEMISTRY'),
    ]) {
      await db.collection('classes').doc(id).set({
        'name': name,
        'students': ['student-1'],
        'templateReference': id,
        'attendance': <String, Object?>{},
      });
    }
  });

  tearDown(resetFirestoreOverride);

  Future<StudentAttendanceStore> refresh({int? expectUpdated}) async {
    final classes = GenericCache(
      (id) => db.collection('classes').doc(id).get(),
    );
    final students = GenericCache(
      (id) => db.collection('users').doc(id).get(),
    );
    await classes.initAll(collection: db.collection('classes'));
    await students.initAll(
      query: db.collection('users').where('role', isEqualTo: 'student'),
    );
    final state = GlobalState.fromJson(
      (await db.collection('global').doc('state').get()).data()!,
    );
    final store = StudentAttendanceStore();
    final updated = await store.run(
      globalState: state,
      classesCache: classes,
      studentCache: students,
    );
    if (expectUpdated != null) expect(updated, expectUpdated);
    return store;
  }

  Future<StudentData> student() async => StudentData.fromJson(
    (await db.collection('users').doc('student-1').get()).data()!,
  );

  Future<JSON> invoice(String id) async =>
      (await invoices.doc(id).get()).data()!;

  /// Writes [data] as an invoice the mail worker has sent.
  Future<void> markSent(JSON data) =>
      invoices.doc(data['invoiceId'] as String).set({
        ...data,
        'studentId': 'student-1',
        'issuedAt': Timestamp.fromDate(DateTime(2026, 10, 3)),
        'lastIssuedAt': Timestamp.fromDate(DateTime(2026, 10, 3)),
        'issueCount': 1,
      });

  /// Seeds the student with a sent (and paid) Biology + Mathematics invoice.
  Future<void> seedSentPrimary({bool withRegistrationFee = true}) async {
    await db
        .collection('users')
        .doc('student-1')
        .set(
          StudentData(
            role: 'student',
            name: 'Claire Tan',
            email: 'parent@example.com',
            invoiceIds: ['sent-1'],
            studentContactNo: '81234567',
            parentContactNo: '98765432',
            parentName: 'Grace Tan',
            withdrawn: const {},
            address: '1 Test Street',
            postalCode: '123456',
            school: 'Axis JC',
            subjectCombi: 'BCM',
            level: StudentLevel.jc1,
            registrationFeeInvoiced: withRegistrationFee,
            onboardedAt: DateTime(2026, 5, 1).millisecondsSinceEpoch,
          ).toJson(),
        );
    final entries = <InvoiceEntry>[
      (desc: 'H2/HL BIOLOGY', qty: 10, rate: 95, amt: 950),
      (desc: 'H2/HL MATHEMATICS', qty: 10, rate: 95, amt: 950),
      if (withRegistrationFee)
        (
          desc: StudentAttendanceStore.registrationFeeDescription,
          qty: 1,
          rate: 50,
          amt: 50,
        ),
    ];
    await markSent(
      StudentInvoiceData(
        invoiceDateFormatted: '03-10-2026',
        address: '1 Test Street',
        amtPayable: entries.fold(0, (sum, entry) => sum + entry.amt),
        dueDateFormatted: '10-10-2026',
        entries: entries,
        invoiceId: 'sent-1',
        parentName: 'Grace Tan',
        studentName: 'Claire Tan',
        invoiceStatus: InvoiceStatus.paymentReceived,
        terms: _term,
      ).toJson(),
    );
    await allocations.set({
      'bio': {'student-1': 10},
      'math': {'student-1': 10},
    });
  }

  test('a fully billed term needs no new invoice', () async {
    await seedSentPrimary();
    await refresh(expectUpdated: 0);
    expect((await invoices.get()).docs, hasLength(1));
  });

  test('a third subject is billed alone at half rate on a supplemental '
      'invoice', () async {
    await seedSentPrimary();
    final sentBefore = await invoice('sent-1');
    await allocations.set({
      'chem': {'student-1': 9},
    }, SetOptions(merge: true));

    final store = await refresh(expectUpdated: 1);

    final linked = await student();
    expect(linked.invoiceIds, ['sent-1']);
    final supplementalIds = linked.supplementalInvoiceIds[_term]!;
    expect(supplementalIds, hasLength(1));
    final supplemental = await invoice(supplementalIds.single);
    expect(supplemental['studentId'], 'student-1');
    expect(supplemental['terms'], _term);
    expect(supplemental['invoiceStatus'], InvoiceStatus.pendingBilling.name);
    expect(supplemental['entries'], [
      {'desc': 'H2/HL CHEMISTRY', 'qty': 9, 'rate': 47.5, 'amt': 427.5},
    ]);
    expect(supplemental['amtPayable'], 427.5);
    expect(invoiceIsIssued(supplemental), isFalse);

    expect(
      await invoice('sent-1'),
      sentBefore,
      reason: 'the sent invoice is an accounting record',
    );
    expect(
      store.invoicesData.single['student-1']!.map((i) => i.invoiceId),
      ['sent-1', supplementalIds.single],
    );

    await refresh(expectUpdated: 0);
    expect((await invoices.get()).docs, hasLength(2));
    expect((await student()).supplementalInvoiceIds[_term], supplementalIds);
  });

  test('the unsent supplemental invoice is updated in place', () async {
    await seedSentPrimary();
    await allocations.set({
      'chem': {'student-1': 9},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 1);
    final supplementalId =
        (await student()).supplementalInvoiceIds[_term]!.single;

    await allocations.set({
      'chem': {'student-1': 12},
      'bio': {'student-1': 11},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 1);

    expect((await student()).supplementalInvoiceIds[_term], [supplementalId]);
    expect((await invoice(supplementalId))['entries'], [
      {'desc': 'H2/HL BIOLOGY', 'qty': 1, 'rate': 95.0, 'amt': 95.0},
      {'desc': 'H2/HL CHEMISTRY', 'qty': 12, 'rate': 47.5, 'amt': 570.0},
    ]);
    expect((await invoices.get()).docs, hasLength(2));
  });

  test('sessions added after the supplemental invoice is sent go on another '
      'one', () async {
    await seedSentPrimary();
    await allocations.set({
      'chem': {'student-1': 9},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 1);
    final firstSupplementalId =
        (await student()).supplementalInvoiceIds[_term]!.single;
    await markSent(await invoice(firstSupplementalId));

    await allocations.set({
      'chem': {'student-1': 11},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 1);

    final supplementalIds = (await student()).supplementalInvoiceIds[_term]!;
    expect(supplementalIds, hasLength(2));
    expect(supplementalIds.first, firstSupplementalId);
    expect((await invoice(supplementalIds.last))['entries'], [
      {'desc': 'H2/HL CHEMISTRY', 'qty': 2, 'rate': 47.5, 'amt': 95.0},
    ]);

    await refresh(expectUpdated: 0);
    expect((await invoices.get()).docs, hasLength(3));
  });

  test('a supplemental draft with nothing left to bill is removed', () async {
    await seedSentPrimary();
    await allocations.set({
      'chem': {'student-1': 9},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 1);
    final supplementalId =
        (await student()).supplementalInvoiceIds[_term]!.single;

    await allocations.set({
      'chem': {'student-1': 0},
    }, SetOptions(merge: true));
    final store = await refresh(expectUpdated: 1);

    expect((await student()).supplementalInvoiceIds, isEmpty);
    expect((await student()).invoiceIds, ['sent-1']);
    expect((await invoices.doc(supplementalId).get()).exists, isFalse);
    expect(
      store.invoicesData.single['student-1']!.map((i) => i.invoiceId),
      ['sent-1'],
    );
  });

  test('a sent supplemental invoice is kept when allocations drop', () async {
    await seedSentPrimary();
    await allocations.set({
      'chem': {'student-1': 9},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 1);
    final supplementalId =
        (await student()).supplementalInvoiceIds[_term]!.single;
    await markSent(await invoice(supplementalId));

    await allocations.set({
      'chem': {'student-1': 0},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 0);

    expect((await student()).supplementalInvoiceIds[_term], [supplementalId]);
    expect((await invoices.doc(supplementalId).get()).exists, isTrue);
  });

  test('the registration fee is not charged again on the supplemental '
      'invoice', () async {
    await seedSentPrimary(withRegistrationFee: true);
    await allocations.set({
      'chem': {'student-1': 9},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 1);
    final supplemental = await invoice(
      (await student()).supplementalInvoiceIds[_term]!.single,
    );
    expect(
      (supplemental['entries'] as List).map((entry) => (entry as Map)['desc']),
      ['H2/HL CHEMISTRY'],
    );
  });

  test('a registration fee missing from the sent invoice goes on the '
      'supplemental one', () async {
    await seedSentPrimary(withRegistrationFee: false);
    await refresh(expectUpdated: 1);
    final supplemental = await invoice(
      (await student()).supplementalInvoiceIds[_term]!.single,
    );
    expect(supplemental['entries'], [
      {
        'desc': StudentAttendanceStore.registrationFeeDescription,
        'qty': 1,
        'rate': 50.0,
        'amt': 50.0,
      },
    ]);
    expect((await student()).registrationFeeInvoiced, isTrue);
  });

  test('a second unsent supplemental invoice is removed so sessions are not '
      'billed twice', () async {
    await seedSentPrimary();
    await allocations.set({
      'chem': {'student-1': 9},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 1);
    final keptId = (await student()).supplementalInvoiceIds[_term]!.single;
    await invoices.doc('duplicate').set({
      ...await invoice(keptId),
      'invoiceId': 'duplicate',
    });
    await db.collection('users').doc('student-1').update({
      'supplementalInvoiceIds': {
        _term: [keptId, 'duplicate'],
      },
    });

    await refresh(expectUpdated: 1);

    expect((await student()).supplementalInvoiceIds[_term], [keptId]);
    expect((await invoices.doc('duplicate').get()).exists, isFalse);
  });

  test('a supplemental invoice edited by hand freezes the term', () async {
    await seedSentPrimary();
    await allocations.set({
      'chem': {'student-1': 9},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 1);
    final supplementalId =
        (await student()).supplementalInvoiceIds[_term]!.single;
    await updateDraftInvoice(invoices.doc(supplementalId), {
      'entries': [
        {'desc': 'H2/HL CHEMISTRY', 'qty': 9, 'rate': 40.0, 'amt': 360.0},
      ],
      'amtPayable': 360.0,
      invoiceManuallyEditedAtField: FieldValue.serverTimestamp(),
    });

    await allocations.set({
      'chem': {'student-1': 12},
    }, SetOptions(merge: true));
    await refresh(expectUpdated: 0);

    expect((await invoice(supplementalId))['amtPayable'], 360.0);
    expect((await invoices.get()).docs, hasLength(2));
  });

  test(
    'loading the dashboard lists every invoice linked to the term',
    () async {
      await seedSentPrimary();
      await allocations.set({
        'chem': {'student-1': 9},
      }, SetOptions(merge: true));
      await refresh();
      final supplementalId =
          (await student()).supplementalInvoiceIds[_term]!.single;

      final students = GenericCache(
        (id) => db.collection('users').doc(id).get(),
      );
      await students.initAll(
        query: db.collection('users').where('role', isEqualTo: 'student'),
      );
      final store = StudentAttendanceStore();
      await store.loadExistingInvoices(
        globalState: GlobalState.fromJson(
          (await db.collection('global').doc('state').get()).data()!,
        ),
        studentCache: students,
      );
      expect(
        store.invoicesData.single['student-1']!.map((i) => i.invoiceId),
        ['sent-1', supplementalId],
      );
    },
  );

  test('student documents without supplemental invoices still parse and '
      'serialise unchanged', () async {
    await seedSentPrimary();
    final json = (await db.collection('users').doc('student-1').get()).data()!;
    expect(json.containsKey('supplementalInvoiceIds'), isFalse);
    final parsed = StudentData.fromJson(json);
    expect(parsed.supplementalInvoiceIds, isEmpty);
    expect(parsed.invoiceIdsForTerm(0, _term), ['sent-1']);
    expect(parsed.toJson().containsKey('supplementalInvoiceIds'), isFalse);
  });
}
