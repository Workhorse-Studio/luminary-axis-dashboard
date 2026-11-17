import 'package:axis_dashboard/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

ClassTeacherAssignment _assignment(
  String teacherId,
  DateTime from, [
  DateTime? to,
]) => ClassTeacherAssignment(
  classId: 'class-1',
  teacherId: teacherId,
  interval: EffectiveInterval(validFrom: from, validTo: to),
  active: to == null,
  recordedAt: from,
  recordedBy: null,
);

ClassData _class(Map<String, Map<String, AttendanceType>> attendance) =>
    ClassData(
      name: 'SL Mathematics',
      studentIds: const ['s1', 's2'],
      templateReference: 't',
      attendance: attendance,
    );

const _present = AttendanceType.presentPhysical;
const _absent = AttendanceType.absent;

void main() {
  group('session attribution', () {
    // Class moved from teacher A to teacher B at 14:00 on 10 Oct 2026.
    final moved = [
      _assignment('A', DateTime(2026, 3, 31), DateTime(2026, 10, 10, 14)),
      _assignment('B', DateTime(2026, 10, 10, 14)),
    ];
    final classData = _class({
      '01-03-2026__s001': {'s1': _present},
      '09-10-2026__s001': {'s1': _present, 's2': _absent},
      '10-10-2026__s001': {'s1': _present},
      '11-10-2026__s001': {'s1': _present},
      '12-10-2026__s001': {'s1': _absent, 's2': _absent},
    });

    Map<String, List<String>> keysFor(String teacherId, Set<String> current) =>
        teacherSessionKeysByClass(
          teacherId: teacherId,
          currentClassIds: current,
          classes: {'class-1': classData},
          assignmentsByClass: {'class-1': moved},
        );

    test('a move only credits later sessions to the new teacher', () {
      expect(keysFor('A', const {}), {
        'class-1': ['01-03-2026__s001', '09-10-2026__s001'],
      });
      expect(keysFor('B', const {'class-1'}), {
        'class-1': ['10-10-2026__s001', '11-10-2026__s001'],
      });
    });

    test('a teacher still listing a moved class is not credited', () {
      expect(keysFor('A', const {'class-1'})['class-1'], [
        '01-03-2026__s001',
        '09-10-2026__s001',
      ]);
    });

    test('all-absent records are not sessions', () {
      final all = [
        ...keysFor('A', const {}).values.expand((k) => k),
        ...keysFor('B', const {}).values.expand((k) => k),
      ];
      expect(all, isNot(contains('12-10-2026__s001')));
    });

    test('a class with no history goes to its current teacher', () {
      expect(
        teacherForClassOn(
          assignments: const [],
          currentTeacherId: 'C',
          day: DateTime(2026, 1, 1),
        ),
        'C',
      );
    });

    test('totals count present students up to today', () {
      final gs = GlobalState(
        currentTermNum: 0,
        terms: [
          TermData(
            termName: 'T3',
            termStartDate: DateTime(2026, 7, 1).millisecondsSinceEpoch,
            termEndDate: DateTime(2026, 10, 1).millisecondsSinceEpoch,
          ),
          TermData(
            termName: 'T4',
            termStartDate: DateTime(2026, 10, 1).millisecondsSinceEpoch,
            termEndDate: DateTime(2027, 1, 1).millisecondsSinceEpoch,
          ),
        ],
      );
      final totals = teacherSessionTotals(
        sessionKeysByClass: {
          'class-1': [
            '15-09-2026__s001',
            '09-10-2026__s001',
            '09-10-2026__s002',
            '30-10-2026__s001', // after today
          ],
          'class-2': ['20-10-2026__s001'],
        },
        classes: {
          'class-1': _class({
            '15-09-2026__s001': {'s1': _present, 's2': _present},
            '09-10-2026__s001': {'s1': _present, 's2': _absent},
            '09-10-2026__s002': {'s1': _present, 's2': _present},
            '30-10-2026__s001': {'s1': _present, 's2': _present},
          }),
          'class-2': _class({
            '20-10-2026__s001': {'s1': _present},
          }),
        },
        globalState: gs,
        termIndex: 1,
        priorSessionCount: 5,
        now: DateTime(2026, 10, 28),
      );
      expect(totals, (month: 4, term: 4, allTime: 11));
    });
  });

  group('moving a class between teachers', () {
    late FakeFirebaseFirestore database;
    late ClassRosterRepository repository;
    var now = DateTime(2026, 10, 10, 14);

    setUp(() async {
      now = DateTime(2026, 10, 10, 14);
      database = FakeFirebaseFirestore();
      repository = ClassRosterRepository(database: database, clock: () => now);
      for (final (id, classes) in [
        ('A', ['class-1']),
        ('B', <String>[]),
      ]) {
        await database.collection('users').doc(id).set({
          'role': 'teacher',
          'name': id,
          'classes': classes,
        });
      }
    });

    Future<List<ClassTeacherAssignment>> assignments() async =>
        (await repository.assignmentsByClass())['class-1'] ?? const [];

    test('dates the move and keeps the old teacher\'s history', () async {
      final released = await repository.releaseClassesFromOtherTeachers(
        teacherId: 'B',
        classIds: const {'class-1'},
      );
      await repository.syncTeacherAssignments(
        teacherId: 'B',
        previousClassIds: const {},
        nextClassIds: const {'class-1'},
      );

      expect(released, {'A'});
      expect(
        (await database.collection('users').doc('A').get())['classes'],
        [],
      );
      final history = await assignments();
      String? on(DateTime day) => teacherForClassOn(
        assignments: history,
        currentTeacherId: 'B',
        day: day,
      );
      expect(on(DateTime(2026, 9, 1)), 'A');
      expect(on(DateTime(2026, 10, 11)), 'B');
    });

    test('dropping a class that has moved on keeps the new teacher', () async {
      await repository.syncTeacherAssignments(
        teacherId: 'B',
        previousClassIds: const {},
        nextClassIds: const {'class-1'},
      );
      now = DateTime(2026, 10, 20);
      // A still lists the class from before moves released it.
      await repository.syncTeacherAssignments(
        teacherId: 'A',
        previousClassIds: const {'class-1'},
        nextClassIds: const {},
      );

      final active = (await assignments()).where((a) => a.active);
      expect(active.map((a) => a.teacherId), ['B']);
    });
  });

  group('teacher pay by lesson', () {
    final gs = GlobalState(
      currentTermNum: 0,
      terms: [
        TermData(
          termName: 'T4',
          termStartDate: DateTime(2026, 10, 3).millisecondsSinceEpoch,
          termEndDate: DateTime(2027, 1, 1).millisecondsSinceEpoch,
        ),
      ],
    );
    JSON sentInvoice(String id, DateTime issuedAt) => {
      'invoiceType': 'student',
      'invoiceId': id,
      'studentId': 'a',
      'studentName': 'A',
      'parentName': 'P',
      'invoiceStatus': 'pendingPayment',
      'invoiceDateFormatted': '01-10-2026',
      'dueDateFormatted': '08-10-2026',
      'terms': 'T4',
      'amtPayable': 950.0,
      'issuedAt': Timestamp.fromDate(issuedAt),
      'issueCount': 1,
      'entries': [
        {'desc': 'SL Mathematics', 'qty': 10, 'rate': 95.0, 'amt': 950.0},
      ],
    };

    TeacherPayCalculation run() => calculateTeacherPay(
      studentInvoices: {
        'oct': sentInvoice('oct', DateTime(2026, 10, 5)),
        'nov': sentInvoice('nov', DateTime(2026, 11, 5)),
      },
      classes: {
        'class-1': const TeacherPayClass(
          name: 'SL Mathematics',
          studentIds: {'a'},
        ),
      },
      enrolledClassIdsByStudent: const {
        'a': {'class-1'},
      },
      // Moved from A to B at 14:00 on 10 Nov.
      assignmentsByClass: {
        'class-1': [
          _assignment('A', DateTime(2026, 3, 31), DateTime(2026, 11, 10, 14)),
          _assignment('B', DateTime(2026, 11, 10, 14)),
        ],
      },
      fallbackTeacherByClass: const {'class-2': 'B'},
      startMonth: DateTime(2026, 9),
      globalState: gs,
      lessonClasses: {
        'class-1': _class({
          '30-10-2026__s001': {'s1': _present}, // before the cutover
          '3-11-2026__s001': {'s1': _present, 's2': _absent},
          '3-11-2026__s002': {'s1': _absent, 's2': _absent}, // not held
          '10-11-2026__s001': {'s2': _present}, // day of the move
        }),
        'class-2': _class({
          '4-11-2026__s001': {'s1': _present},
        }),
      },
    );

    test('earlier months keep invoice-based pay, later ones lesson pay', () {
      final pay = run();
      expect(pay.payFor('A', '10-2026')?.sessionsByClass, {'class-1': 10});
      // The November invoice no longer pays; lessons do.
      // s1 present and s2 absent: both enrolled, so both are paid.
      expect(pay.payFor('A', '11-2026')?.sessionsByClass, {'class-1': 2});
      expect(
        pay.payFor('A', '11-2026')!.sources.map((s) => s.lessonKey),
        ['3-11-2026__s001'],
      );
      expect(pay.payFor('B', '11-2026')?.sessionsByClass, {
        'class-1': 1,
        'class-2': 1,
      });
      expect(pay.unmatched, isEmpty);
    });

    test('class size is everyone in the lesson record, not allocations', () {
      final pay = calculateTeacherPay(
        studentInvoices: const {},
        classes: const {},
        enrolledClassIdsByStudent: const {},
        assignmentsByClass: const {},
        fallbackTeacherByClass: const {'c': 'T'},
        globalState: gs,
        lessonClasses: {
          'c': _class({
            '5-11-2026__s001': {
              'a': _present,
              'b': _absent,
              'c': _absent,
              'd': _absent,
              'e': _absent,
            },
          }),
        },
      );
      expect(pay.payFor('T', '11-2026')?.sessionsByClass, {'c': 5});
    });

    test('teacher session totals count class size from November', () {
      final totals = teacherSessionTotals(
        sessionKeysByClass: {
          'c': ['20-10-2026__s001', '5-11-2026__s001'],
        },
        classes: {
          'c': _class({
            '20-10-2026__s001': {'a': _present, 'b': _absent},
            '5-11-2026__s001': {'a': _present, 'b': _absent, 'c': _absent},
          }),
        },
        globalState: gs,
        termIndex: 0,
        priorSessionCount: 0,
        now: DateTime(2026, 11, 9),
      );
      expect(totals, (month: 3, term: 4, allTime: 4));
    });
  });
}
