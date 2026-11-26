// Refresh Invoices bills a student's allocated sessions only. Attendance
// never adds to an invoice, and a student with no allocation is not billed.
// A student who withdraws mid-term is still billed the term's allocation
// (operator decision, 2026-11-26).
import 'package:axis_dashboard/main.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

const _term = 'Term 1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    overrideFirestoreForTesting(db);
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
    await db.collection('classes').doc('bio').set({
      'name': 'H2/HL BIOLOGY',
      'students': ['allocated', 'unallocated', 'minus-one'],
      'templateReference': 'bio',
      'attendance': {
        '5-3-2026__s001': {
          'allocated': 'presentPhysical',
          'unallocated': 'presentPhysical',
          'minus-one': 'presentOnline',
        },
        '12-3-2026__s001': {
          'allocated': 'presentPhysical',
          'unallocated': 'presentRecording',
          'minus-one': 'presentPhysical',
        },
      },
    });
    for (final id in ['allocated', 'unallocated', 'minus-one']) {
      await db
          .collection('users')
          .doc(id)
          .set(
            StudentData(
              role: 'student',
              name: id,
              email: '$id@example.com',
              invoiceIds: [null],
              studentContactNo: '1',
              parentContactNo: '1',
              parentName: 'Parent',
              withdrawn: const {},
              address: 'A',
              postalCode: '1',
              school: 'S',
              subjectCombi: 'B',
              level: StudentLevel.jc1,
            ).toJson(),
          );
    }
    await db
        .collection('global')
        .doc('state')
        .collection('allocations')
        .doc(_term)
        .set({
          'bio': {'allocated': 6, 'minus-one': -1},
        });
  });

  tearDown(resetFirestoreOverride);

  test('only allocated sessions are billed, whatever was attended', () async {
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
    await StudentAttendanceStore().run(
      globalState: state,
      classesCache: classes,
      studentCache: students,
    );

    final invoices =
        (await db
                .collection('global')
                .doc('archives')
                .collection('invoices')
                .get())
            .docs
            .map((d) => StudentInvoiceData.fromJson(d.data()))
            .toList();
    expect(invoices.map((i) => i.studentName), ['allocated']);
    expect(invoices.single.entries.single.qty, 6);
    for (final id in ['unallocated', 'minus-one']) {
      final student = StudentData.fromJson(
        (await db.collection('users').doc(id).get()).data()!,
      );
      expect(student.invoiceIds, [null], reason: id);
    }
  });
  test('a mid-term withdrawal keeps the full term allocation billed', () async {
    await ClassRosterRepository(
      database: db,
      clock: () => DateTime(2026, 3, 20),
    ).withdrawStudent(
      studentId: 'allocated',
      classId: 'bio',
      effectiveAt: DateTime(2026, 3, 19),
    );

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
    await StudentAttendanceStore().run(
      globalState: state,
      classesCache: classes,
      studentCache: students,
    );

    final student = StudentData.fromJson(
      (await db.collection('users').doc('allocated').get()).data()!,
    );
    expect(student.withdrawn['bio'], isTrue);
    final invoices =
        (await db
                .collection('global')
                .doc('archives')
                .collection('invoices')
                .get())
            .docs
            .map((d) => StudentInvoiceData.fromJson(d.data()))
            .toList();
    expect(invoices.map((i) => i.studentName), ['allocated']);
    expect(invoices.single.entries.single.qty, 6);
  });
}
