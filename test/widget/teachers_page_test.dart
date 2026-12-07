import 'package:axis_dashboard/main.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import '../teacher_fixtures.dart';

void main() {
  setUpAll(initializeArmClient);

  late FakeFirebaseFirestore db;

  setUp(() async {
    db = FakeFirebaseFirestore();
    overrideFirestoreForTesting(db);
    overrideAuthForTesting(MockFirebaseAuth(signedIn: true));
    await seedTeacherFixtures(db);
  });

  tearDown(() {
    resetFirestoreOverride();
    resetAuthOverride();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('teachers table, then a teacher\'s details and back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: TeachersPage()));
    // A skeleton shows while loading.
    expect(find.byKey(const ValueKey('table-skeleton')), findsOneWidget);
    await settle(tester);

    expect(find.text('Teacher Name'), findsOneWidget);
    expect(find.text('Classes Taught'), findsOneWidget);
    expect(find.text('Sessions All-Time'), findsOneWidget);
    expect(find.text('Sessions 2026 T4'), findsOneWidget);
    expect(find.text('Oct 2026'), findsOneWidget);
    expect(find.byKey(const ValueKey('teacher-link-t1')), findsOneWidget);
    expect(find.byKey(const ValueKey('teacher-link-t2')), findsOneWidget);

    // Search narrows the rows.
    await tester.enterText(
      find.byKey(const ValueKey('teachers-search')),
      'bob',
    );
    await settle(tester);
    expect(find.byKey(const ValueKey('teacher-link-t1')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('teachers-search')), '');
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('teacher-link-t1')));
    await settle(tester);

    expect(find.byKey(const ValueKey('teacher-details-name')), findsOneWidget);
    expect(find.text('Session Counts'), findsOneWidget);
    expect(find.text('Attendance Sheets'), findsOneWidget);
    expect(find.text('Initial Count'), findsOneWidget);
    expect(find.text('Sam Ng'), findsOneWidget);
    expect(find.text('Pat Ho'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('session-counts-summary')),
      findsOneWidget,
    );
    expect(find.text('2 students · 4 sessions taught'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('session-counts-search')),
      'sam',
    );
    await settle(tester);
    expect(find.text('Pat Ho'), findsNothing);

    await tester.tap(find.text('Attendance Sheets'));
    await settle(tester);
    expect(find.text('Mon 5 Oct'), findsOneWidget);
    expect(find.text('Mon 12 Oct'), findsOneWidget);
    expect(find.byKey(const ValueKey('attendance-export')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('teacher-details-back')));
    await settle(tester);
    expect(find.byKey(const ValueKey('teachers-table')), findsOneWidget);
  });

  testWidgets('data columns start at the frozen name column, headers whole', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: TeachersPage()));
    await settle(tester);

    // The frozen column's header cell, and the first scrolling header.
    final frozenRight = tester
        .getRect(
          find
              .ancestor(
                of: find.text('Teacher Name'),
                matching: find.byType(Table),
              )
              .first,
        )
        .right;
    final firstDataLeft = tester
        .getRect(
          find
              .ancestor(
                of: find.text('Classes Taught'),
                matching: find.byType(Table),
              )
              .first,
        )
        .left;
    // DataTable2 used to centre the scrolling columns, leaving a wide gap.
    expect(firstDataLeft - frozenRight, lessThan(2));

    for (final label in [
      'Teacher Name',
      'Classes Taught',
      'Sessions All-Time',
      'Sessions 2026 T4',
    ]) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(paragraph.didExceedMaxLines, isFalse, reason: label);
      expect(
        paragraph.size.width,
        greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(100) - 0.5),
        reason: '$label is cut off',
      );
    }
  });
}
