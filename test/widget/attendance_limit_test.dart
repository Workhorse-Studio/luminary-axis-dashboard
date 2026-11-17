// The attendance dialog greys out students with no sessions left and never
// logs them present.
import 'package:axis_dashboard/main.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _term = '2026 T4';

Future<void> _seed(FakeFirebaseFirestore db) async {
  final now = DateTime.now();
  await db
      .collection('global')
      .doc('state')
      .set(
        GlobalState(
          terms: [
            TermData(
              termName: _term,
              termStartDate: DateTime(
                now.year,
                now.month,
                now.day - 30,
              ).millisecondsSinceEpoch,
              termEndDate: DateTime(
                now.year,
                now.month,
                now.day + 30,
              ).millisecondsSinceEpoch,
            ),
          ],
          currentTermNum: 0,
        ).toJson(),
      );
  final lastWeek = DateTime(now.year, now.month, now.day - 7);
  await db.collection('classes').doc('chem').set({
    'name': 'H2 Chemistry',
    'students': ['ann', 'ben', 'cal'],
    'templateReference': 'chem',
    'attendance': {
      buildAttendanceSessionKey(date: lastWeek, sessionNumber: 1): {
        'ann': 'presentPhysical',
        'ben': 'presentPhysical',
        'cal': 'absent',
      },
    },
  });
  for (final (id, name) in [('ann', 'Ann'), ('ben', 'Ben'), ('cal', 'Cal')]) {
    await db
        .collection('users')
        .doc(id)
        .set(
          StudentData(
            role: 'student',
            name: name,
            email: '$id@example.com',
            invoiceIds: [null],
            studentContactNo: '1',
            parentContactNo: '1',
            parentName: 'Parent',
            withdrawn: const {},
            address: 'A',
            postalCode: '1',
            school: 'S',
            subjectCombi: 'C',
            level: StudentLevel.jc1,
          ).toJson(),
        );
  }
  // Ann has 1 left, Ben used his only session, Cal is unallocated.
  await db
      .collection('global')
      .doc('state')
      .collection('allocations')
      .doc(_term)
      .set({
        'chem': {'ann': 2, 'ben': 1, 'cal': -1},
      });
}

Future<void> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(3000, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // The fixed-width buttons overflow in the test font; that is not what
  // these tests check.
  final original = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('RenderFlex overflowed')) return;
    original?.call(details);
  };
  addTearDown(() => FlutterError.onError = original);
  await tester.pumpWidget(
    const MaterialApp(home: AttendanceDialog(classId: 'chem')),
  );
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Checkbox _checkbox(WidgetTester tester, String id) => tester.widget(
  find.byKey(ValueKey('attendance-select-$id')),
);

void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    overrideFirestoreForTesting(db);
    await _seed(db);
  });

  testWidgets('students without sessions are greyed out and cannot be '
      'selected', (tester) async {
    await _open(tester);

    expect(find.text('Sessions Left'), findsOneWidget);
    expect(find.text('1 of 2'), findsOneWidget);
    expect(_checkbox(tester, 'ann').onChanged, isNotNull);
    expect(_checkbox(tester, 'ben').onChanged, isNull);
    expect(_checkbox(tester, 'cal').onChanged, isNull);
    expect(
      find.text(
        'The only session for $_term used. Ask an admin to allocate more.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'No sessions allocated for $_term. Ask an admin to allocate sessions.',
      ),
      findsOneWidget,
    );
    final benName = tester.widget<Text>(find.text('Ben'));
    expect(benName.style?.color, attendanceBlockedTextColor);
    // Greyed out means dimmer than the names of students who can attend.
    final annName = tester.widget<Text>(find.text('Ann'));
    expect(
      benName.style!.color!.a,
      lessThan(annName.style!.color!.a),
    );

    // Select all only takes students who still have sessions.
    await tester.tap(find.byType(Checkbox).first);
    await tester.pump();
    expect(find.text('Log Session (1)'), findsOneWidget);
  });

  testWidgets('logging writes present only for eligible students, everyone '
      'else absent', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const ValueKey('attendance-select-ann')));
    await tester.pump();
    await tester.tap(find.text('Log Session (1)'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final attendance = ClassData.fromJson(
      (await db.collection('classes').doc('chem').get()).data()!,
    ).attendance;
    final today = attendance.entries
        .where((e) => attendanceKeyMatchesDate(e.key, DateTime.now()))
        .single
        .value;
    expect(today, {
      'ann': AttendanceType.presentPhysical,
      'ben': AttendanceType.absent,
      'cal': AttendanceType.absent,
    });

    // Ann has now used both sessions.
    expect(_checkbox(tester, 'ann').onChanged, isNull);
    expect(
      find.text(
        'All 2 sessions for $_term used. Ask an admin to allocate more.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('the limit is re-checked when logging, so a stale dialog '
      'cannot overdraw', (tester) async {
    await _open(tester);
    await tester.tap(find.byKey(const ValueKey('attendance-select-ann')));
    await tester.pump();
    // Meanwhile Ann's last session is used from another device.
    await db.collection('classes').doc('chem').update({
      'attendance.${buildAttendanceSessionKey(date: DateTime.now(), sessionNumber: 7)}':
          {'ann': 'presentOnline', 'ben': 'absent', 'cal': 'absent'},
    });
    await tester.tap(find.text('Log Session (1)'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(
      find.textContaining('Nothing was logged. No sessions left for: Ann'),
      findsOneWidget,
    );
    final attendance = ClassData.fromJson(
      (await db.collection('classes').doc('chem').get()).data()!,
    ).attendance;
    expect(attendance.length, 2);
  });

  testWidgets('allocating more sessions unblocks the student', (tester) async {
    await db
        .collection('global')
        .doc('state')
        .collection('allocations')
        .doc(_term)
        .set({
          'chem': {'ann': 2, 'ben': 3, 'cal': -1},
        });
    await _open(tester);
    expect(_checkbox(tester, 'ben').onChanged, isNotNull);
    expect(find.text('2 of 3'), findsOneWidget);
  });
}
