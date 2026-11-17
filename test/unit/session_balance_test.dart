// Session balances: allocation + rolled-over unused sessions, and the limit
// on marking a student present.
import 'package:axis_dashboard/main.dart';
import 'package:flutter_test/flutter_test.dart';

const _p = AttendanceType.presentPhysical;
const _o = AttendanceType.presentOnline;
const _a = AttendanceType.absent;

ClassData _class(Map<String, Map<String, AttendanceType>> attendance) =>
    ClassData(
      name: 'H2 Chemistry',
      studentIds: const ['s1', 's2', 's3'],
      templateReference: 't',
      attendance: attendance,
    );

TermData _term(String name, DateTime start, DateTime end) => TermData(
  termName: name,
  termStartDate: start.millisecondsSinceEpoch,
  termEndDate: end.millisecondsSinceEpoch,
);

final _gs = GlobalState(
  currentTermNum: 1,
  terms: [
    _term('2026 T3', DateTime(2026, 7, 14), DateTime(2026, 10, 4)),
    _term('2026 T4', DateTime(2026, 10, 4), DateTime(2027, 1, 2)),
    _term('2027 T1', DateTime(2027, 1, 2), DateTime(2027, 4, 1)),
  ],
);

TermAllocation _alloc(Map<String, int> students) =>
    TermAllocation(sessions: {'c': students});

void main() {
  group('sessionBalancesByTerm', () {
    test('available = allocated + carried in; used = presents only', () {
      final balances = sessionBalancesByTerm(
        classId: 'c',
        classData: _class({
          '10-10-2026__s001': {'s1': _p, 's2': _a},
          '17-10-2026__s001': {'s1': _o, 's2': _p},
          '17-10-2026__s002': {'s1': AttendanceType.presentRecording},
        }),
        globalState: _gs,
        allocationsByTerm: {
          '2026 T4': _alloc({'s1': 4, 's2': 2, 's3': -1}),
        },
      );
      final t4 = balances[1];
      expect(t4['s1']!.used, 3);
      expect(t4['s1']!.remaining, 1);
      expect(t4['s2']!.used, 1);
      expect(t4['s2']!.remaining, 1);
      // -1 (Unallocated) counts as nothing.
      expect(t4['s3']!.available, 0);
    });

    test('unused T4 sessions roll into T1 and are not allocations', () {
      final balances = sessionBalancesByTerm(
        classId: 'c',
        classData: _class({
          '10-10-2026__s001': {'s1': _p, 's2': _p},
          '8-1-2027__s001': {'s1': _p},
        }),
        globalState: _gs,
        allocationsByTerm: {
          '2026 T4': _alloc({'s1': 4, 's2': 1}),
          '2027 T1': _alloc({'s1': 2}),
        },
      );
      final t1 = balances[2];
      expect(t1['s1']!.allocated, 2);
      expect(t1['s1']!.carriedIn, 3);
      expect(t1['s1']!.available, 5);
      expect(t1['s1']!.remaining, 4);
      // Fully used in T4, nothing allocated in T1.
      expect(t1['s2'], isNull);
    });

    test('rollover chains across several terms', () {
      final gs = GlobalState(
        currentTermNum: 0,
        terms: [
          ..._gs.terms,
          _term('2027 T2', DateTime(2027, 4, 1), DateTime(2027, 7, 1)),
        ],
      );
      final balances = sessionBalancesByTerm(
        classId: 'c',
        classData: _class({
          '8-1-2027__s001': {'s1': _p},
        }),
        globalState: gs,
        allocationsByTerm: {
          '2026 T4': _alloc({'s1': 2}),
          '2027 T1': _alloc({'s1': 1}),
        },
      );
      // T4: 2 unused -> T1: 3 available, 1 used -> T2: 2 carried in.
      expect(balances[3]['s1']!.carriedIn, 2);
      expect(balances[3]['s1']!.allocated, 0);
    });

    test('terms before the rollover start carry nothing over', () {
      final balances = sessionBalancesByTerm(
        classId: 'c',
        classData: _class({}),
        globalState: _gs,
        allocationsByTerm: {
          '2026 T3': _alloc({'s1': 12}),
          '2026 T4': _alloc({'s1': 6}),
        },
      );
      expect(balances[1]['s1']!.carriedIn, 0);
      expect(balances[1]['s1']!.available, 6);
      // T4 itself does roll over.
      expect(balances[2]['s1']!.carriedIn, 6);
    });

    test('over-use in a term never carries a negative balance', () {
      final balances = sessionBalancesByTerm(
        classId: 'c',
        classData: _class({
          '10-10-2026__s001': {'s1': _p},
          '11-10-2026__s001': {'s1': _p},
        }),
        globalState: _gs,
        allocationsByTerm: {
          '2026 T4': _alloc({'s1': 1}),
          '2027 T1': _alloc({'s1': 3}),
        },
      );
      expect(balances[1]['s1']!.remaining, -1);
      expect(balances[2]['s1']!.carriedIn, 0);
      expect(balances[2]['s1']!.available, 3);
    });
  });

  group('studentsOverSessionLimit', () {
    final allocations = {
      '2026 T4': _alloc({'s1': 2, 's2': 1, 's3': -1}),
    };
    final data = _class({
      '10-10-2026__s001': {'s1': _p, 's2': _p, 's3': _a},
    });

    test('blocks students with no sessions left or none allocated', () {
      expect(
        studentsOverSessionLimit(
          classId: 'c',
          classData: data,
          lessonKey: '17-10-2026__s001',
          studentIds: const ['s1', 's2', 's3'],
          globalState: _gs,
          allocationsByTerm: allocations,
        ),
        {'s2', 's3'},
      );
    });

    test('allows up to the last session, then blocks', () {
      final afterLast = _class({
        ...data.attendance,
        '17-10-2026__s001': {'s1': _p, 's2': _a, 's3': _a},
      });
      expect(
        studentsOverSessionLimit(
          classId: 'c',
          classData: afterLast,
          lessonKey: '24-10-2026__s001',
          studentIds: const ['s1'],
          globalState: _gs,
          allocationsByTerm: allocations,
        ),
        {'s1'},
      );
    });

    test('carried-over sessions can be used in the next term', () {
      expect(
        studentsOverSessionLimit(
          classId: 'c',
          classData: _class({}),
          lessonKey: '8-1-2027__s001',
          studentIds: const ['s1'],
          globalState: _gs,
          allocationsByTerm: allocations,
        ),
        isEmpty,
      );
    });

    test('allocating more sessions unblocks the student', () {
      expect(
        studentsOverSessionLimit(
          classId: 'c',
          classData: data,
          lessonKey: '17-10-2026__s001',
          studentIds: const ['s2'],
          globalState: _gs,
          allocationsByTerm: {
            '2026 T4': _alloc({'s2': 2}),
          },
        ),
        isEmpty,
      );
    });

    test('a back-dated lesson cannot use a session a later term spent', () {
      // T4: 1 allocated, unused -> carried into T1 and used there.
      final spentLater = _class({
        '8-1-2027__s001': {'s1': _p},
      });
      expect(
        studentsOverSessionLimit(
          classId: 'c',
          classData: spentLater,
          lessonKey: '20-12-2026__s001',
          studentIds: const ['s1'],
          globalState: _gs,
          allocationsByTerm: {
            '2026 T4': _alloc({'s1': 1}),
          },
        ),
        {'s1'},
      );
    });

    test('a back-dated lesson is allowed while later terms stay covered',
        () {
      final usedLater = _class({
        '8-1-2027__s001': {'s1': _p},
        '9-1-2027__s001': {'s1': _p},
        '10-1-2027__s001': {'s1': _p},
      });
      // T4: 5 allocated. Logging one in T4 leaves 4 to carry into T1,
      // which still covers the 3 already used there.
      expect(
        studentsOverSessionLimit(
          classId: 'c',
          classData: usedLater,
          lessonKey: '20-12-2026__s001',
          studentIds: const ['s1'],
          globalState: _gs,
          allocationsByTerm: {
            '2026 T4': _alloc({'s1': 5}),
          },
        ),
        isEmpty,
      );
      // With 3 allocated, the carry-over would drop to 2 and T1 would be
      // short, so it is blocked.
      expect(
        studentsOverSessionLimit(
          classId: 'c',
          classData: usedLater,
          lessonKey: '20-12-2026__s001',
          studentIds: const ['s1'],
          globalState: _gs,
          allocationsByTerm: {
            '2026 T4': _alloc({'s1': 3}),
          },
        ),
        {'s1'},
      );
    });
  });
}
