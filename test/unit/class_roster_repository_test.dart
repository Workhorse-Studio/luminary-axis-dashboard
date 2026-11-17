import 'package:axis_dashboard/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('discountedClassIdsForInvoice', () {
    test('discounts Ian\'s only subject with non-zero sessions', () {
      expect(
        discountedClassIdsForInvoice(
          sessionCounts: const {
            'physics': 8,
            'mathematics': 0,
            'chemistry': 0,
          },
        ),
        const {'physics'},
      );
    });

    test('discounts Chen\'s only subject with non-zero sessions', () {
      expect(
        discountedClassIdsForInvoice(
          sessionCounts: const {
            'chemistry': 0,
            'economics': 0,
            'mathematics': 10,
          },
        ),
        const {'mathematics'},
      );
    });

    test('uses the lowest positive quantities for every discount slot', () {
      expect(
        discountedClassIdsForInvoice(
          sessionCounts: const {
            'mathematics': 10,
            'chemistry': 8,
            'physics': 6,
            'economics': 4,
          },
        ),
        const {'economics', 'physics'},
      );
    });

    test('does not let zero-session subjects consume discount slots', () {
      expect(
        discountedClassIdsForInvoice(
          sessionCounts: const {
            'mathematics': 10,
            'chemistry': 0,
            'physics': 0,
            'economics': 0,
          },
        ),
        const {'mathematics'},
      );
    });
  });

  group('EffectiveInterval', () {
    test('uses half-open boundaries', () {
      final start = DateTime.utc(2026, 8, 1);
      final end = DateTime.utc(2026, 8, 10);
      final interval = EffectiveInterval(validFrom: start, validTo: end);

      expect(interval.contains(start), isTrue);
      expect(
        interval.contains(end.subtract(const Duration(milliseconds: 1))),
        isTrue,
      );
      expect(interval.contains(end), isFalse);
    });

    test('rejects an end before its start', () {
      expect(
        () => EffectiveInterval(
          validFrom: DateTime.utc(2026, 8, 10),
          validTo: DateTime.utc(2026, 8, 9),
        ),
        throwsA(isA<AssertionError>()),
      );
    });
  });

  group('ClassRosterRepository', () {
    late FakeFirebaseFirestore database;
    late ClassRosterRepository repository;
    final clock = DateTime.utc(2026, 8, 24, 2);

    setUp(() async {
      database = FakeFirebaseFirestore();
      repository = ClassRosterRepository(
        database: database,
        clock: () => clock,
      );
      await database.collection('global').doc('state').set({
        'currentTermNum': 0,
        'terms': [
          {
            'termName': '2026 T2',
            'termStartDate': DateTime.utc(2026, 4, 1).millisecondsSinceEpoch,
            'termEndDate': DateTime.utc(2026, 7, 5).millisecondsSinceEpoch,
          },
          {
            'termName': '2026 T3',
            'termStartDate': DateTime.utc(2026, 7, 13).millisecondsSinceEpoch,
            'termEndDate': DateTime(2026, 10, 13).millisecondsSinceEpoch,
          },
          {
            'termName': '2026 T4',
            'termStartDate': DateTime(2026, 10, 13).millisecondsSinceEpoch,
            'termEndDate': DateTime(2027, 1, 11).millisecondsSinceEpoch,
          },
        ],
      });
      await database.collection('classes').doc('class-1').set({
        'name': 'SL Mathematics',
        'students': <String>[],
        'templateReference': 'template-1',
        'attendance': <String, Object?>{},
      });
      await database.collection('users').doc('admin-teacher').set({
        'role': 'admin',
        'name': 'Admin Teacher',
        'classes': ['class-1'],
      });
      await database.collection('users').doc('student-1').set({
        'role': 'student',
        'name': 'Student One',
        'email': 'student@example.com',
        'invoiceIds': <String?>[null, null],
        'studentContactNo': '',
        'parentName': 'Parent One',
        'parentContactNo': '',
        'withdrawn': <String, bool>{},
        'address': 'Address',
        'postalCode': '',
        'school': '',
        'subjectCombi': '',
      });
      await repository.syncTeacherAssignments(
        teacherId: 'admin-teacher',
        previousClassIds: const <String>{},
        nextClassIds: const <String>{'class-1'},
        effectiveAt: DateTime.utc(2026, 7, 13),
      );
    });

    Future<Map<String, Object?>?> allocation(String term) async =>
        (await database
                .collection('global')
                .doc('state')
                .collection('allocations')
                .doc(term)
                .get())
            .data();

    test(
      'registers into the current term and keeps an allocated count',
      () async {
        await database
            .collection('global')
            .doc('state')
            .collection('allocations')
            .doc('2026 T3')
            .set({
              'class-1': {'student-1': 12},
            });

        await repository.registerStudent(
          studentId: 'student-1',
          classId: 'class-1',
        );

        expect(await allocation('2026 T3'), {
          'class-1': {'student-1': 12},
        });
        final classData = (await database.doc('classes/class-1').get()).data()!;
        expect(classData['students'], ['student-1']);
        final student = (await database.doc('users/student-1').get()).data()!;
        expect((student['withdrawn'] as Map)['class-1'], isFalse);
        expect(
          await repository.activeClassIdsForStudent('student-1'),
          {'class-1'},
        );
      },
    );

    test('a new registration starts at the given session count', () async {
      await repository.registerStudent(
        studentId: 'student-1',
        classId: 'class-1',
        sessionCount: 4,
      );
      expect(await allocation('2026 T3'), {
        'class-1': {'student-1': 4},
      });
    });

    test('a registration on a term end day belongs to the next term', () async {
      await repository.registerStudent(
        studentId: 'student-1',
        classId: 'class-1',
        effectiveAt: DateTime(2026, 10, 13, 9),
        sessionCount: 3,
      );
      expect(await allocation('2026 T3'), isNull);
      expect(await allocation('2026 T4'), {
        'class-1': {'student-1': 3},
      });
    });

    test(
      'withdrawal keeps the term billed and records when it happened',
      () async {
        await repository.registerStudent(
          studentId: 'student-1',
          classId: 'class-1',
          sessionCount: 10,
        );
        await repository.withdrawStudent(
          studentId: 'student-1',
          classId: 'class-1',
          effectiveAt: DateTime.utc(2026, 8, 25),
        );

        expect(await allocation('2026 T3'), {
          'class-1': {'student-1': 10},
        });
        final student = (await database.doc('users/student-1').get()).data()!;
        expect((student['withdrawn'] as Map)['class-1'], isTrue);
        expect((student['withdrawalMetadata'] as Map)['class-1'], isA<Map>());
        expect(await repository.activeClassIdsForStudent('student-1'), isEmpty);
      },
    );

    test('withdrawal before recorded attendance is refused', () async {
      await repository.registerStudent(
        studentId: 'student-1',
        classId: 'class-1',
      );
      await database.doc('classes/class-1').update({
        'attendance': {
          '26-8-2026__s001': {'student-1': 'presentPhysical'},
        },
      });
      await expectLater(
        repository.withdrawStudent(
          studentId: 'student-1',
          classId: 'class-1',
          effectiveAt: DateTime(2026, 8, 25),
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('moving classes carries the allocated sessions over', () async {
      await database.collection('classes').doc('class-2').set({
        'name': 'SL Mathematics',
        'students': <String>[],
        'templateReference': 'template-1',
        'attendance': <String, Object?>{},
      });
      await repository.registerStudent(
        studentId: 'student-1',
        classId: 'class-1',
        sessionCount: 8,
      );

      await repository.updateStudentInformation(
        studentId: 'student-1',
        profile: const StudentProfileUpdate(
          name: 'Student One',
          email: 'student@example.com',
          studentContactNo: '81234567',
          parentName: 'Parent One',
          parentContactNo: '91234567',
          address: 'Address',
          postalCode: '123456',
          school: 'School',
          subjectCombi: 'Math',
          level: StudentLevel.jc1,
        ),
        moves: const [
          StudentClassMove(fromClassId: 'class-1', toClassId: 'class-2'),
        ],
      );

      expect(await allocation('2026 T3'), {
        'class-1': <String, Object?>{},
        'class-2': {'student-1': 8},
      });
      expect(
        await repository.activeClassIdsForStudent('student-1'),
        {'class-2'},
      );
      final student = (await database.doc('users/student-1').get()).data()!;
      expect(student['school'], 'School');
    });
  });

  test('issued invoice content cannot be changed', () async {
    final database = FakeFirebaseFirestore();
    final reference = database.collection('invoices').doc('issued');
    await reference.set({
      'issuedAt': Timestamp.fromDate(DateTime.utc(2026, 8, 21)),
      'issueCount': 1,
      'amtPayable': 100,
    });

    await expectLater(
      updateDraftInvoice(reference, {'amtPayable': 200}),
      throwsA(isA<StateError>()),
    );
    expect((await reference.get()).data()!['amtPayable'], 100);
  });
}
