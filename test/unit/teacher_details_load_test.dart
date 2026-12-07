// Teacher Details reads only what other pages have not just read.
import 'package:axis_dashboard/main.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import '../teacher_fixtures.dart';

void main() {
  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    overrideFirestoreForTesting(db);
    dashboardCache.resetAll();
    await seedTeacherFixtures(db);
  });

  tearDown(() {
    resetFirestoreOverride();
    dashboardCache.resetAll();
  });

  void expectAlice(TeacherDetailsData data) {
    expect(data.classes.keys, ['c1']);
    expect(data.sessionKeysByClass['c1'], hasLength(3));
    expect(data.students.keys.toSet(), {'s1', 's2'});
    expect(data.allocations.keys, ['2026 T4']);
  }

  test('with nothing cached (a refresh), it reads from Firestore', () async {
    final data = await TeacherDetailsData.load('t1');
    expect(data.teacher.name, 'Alice Tan');
    expect(data.students['s1']!.name, 'Sam Ng');
    expectAlice(data);
  });

  test('uses the staff, classes, assignments and students other pages '
      'loaded', () async {
    // What the Dashboard and Teachers page leave in the shared cache. The
    // names differ from Firestore, to show which was used.
    final staff = await dashboardCache.staff.get();
    final students = await dashboardCache.students.get();
    await dashboardCache.classes.get();
    await dashboardCache.assignmentsByClass.get();
    dashboardCache.staff.prime({
      ...staff,
      't1': {...staff['t1']!, 'name': 'Alice (cached)'},
    });
    dashboardCache.students.prime({
      ...students,
      's1': {...students['s1']!, 'name': 'Sam (cached)'},
    });
    // Allocations are always read afresh: Term Details changes them.
    await db
        .collection('global')
        .doc('state')
        .collection('allocations')
        .doc('2026 T4')
        .set({
          'c1': {'s1': 12, 's2': 5},
        });

    final data = await TeacherDetailsData.load('t1');
    expect(data.teacher.name, 'Alice (cached)');
    expect(data.students['s1']!.name, 'Sam (cached)');
    expect(data.allocations['2026 T4']!.sessions['c1']!['s1'], 12);
    expectAlice(data);
  });

  test('a stale cache is not used', () async {
    final staff = await dashboardCache.staff.get();
    dashboardCache.staff.prime({
      ...staff,
      't1': {...staff['t1']!, 'name': 'Alice (stale)'},
    });
    dashboardCache.staff.invalidate();
    final data = await TeacherDetailsData.load('t1');
    expect(data.teacher.name, 'Alice Tan');
  });
}
