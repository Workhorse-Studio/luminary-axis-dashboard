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
    // An admin, as Teacher Details (its own route) is for admins only.
    overrideAuthForTesting(
      MockFirebaseAuth(
        signedIn: true,
        mockUser: MockUser(uid: 'admin-1', email: 'admin@example.com'),
      ),
    );
    await seedTeacherFixtures(db);
    await db.collection('users').doc('admin-1').set({
      'role': 'admin',
      'name': 'Admin',
      'email': 'admin@example.com',
      // Admins can teach, so the Teachers page lists them too.
      'invoiceIds': <String, String>{},
      'offeredClassTemplates': <String>[],
      'classes': <String>[],
    });
    forgetUserProfile();
    dashboardCache.resetAll();
  });

  tearDown(() {
    resetFirestoreOverride();
    resetAuthOverride();
    forgetUserProfile();
    dashboardCache.resetAll();
    role = '';
    isAdmin = false;
  });

  /// The app's routes around [home], so a teacher's link opens as it does
  /// in the app.
  Widget app({Widget home = const TeachersPage(), String? initialRoute}) =>
      MaterialApp(
        home: initialRoute == null ? home : null,
        initialRoute: initialRoute,
        routes: {
          Routes.teachers.slug: (_) => ProtectedPage(
            redirectOnIncorrectRole: Routes.dashboard,
            child: const TeachersPage(),
          ),
          Routes.dashboard.slug: (_) => const Text('dashboard stub'),
        },
        onGenerateRoute: generateAppRoute,
      );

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

    await tester.pumpWidget(app());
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
    // Day headers are DD/MM.
    expect(find.text('05/10'), findsOneWidget);
    expect(find.text('12/10'), findsOneWidget);
    expect(find.byKey(const ValueKey('attendance-export')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('teacher-details-back')));
    await settle(tester);
    expect(find.byKey(const ValueKey('teachers-table')), findsOneWidget);
  });

  // The operator's report: refreshing Teacher Details went to the Dashboard.
  testWidgets('a teacher\'s link (a refresh) opens the same teacher, and '
      'back goes to the Teachers page', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // What the browser hands the app on a refresh: the page's own link.
    await tester.pumpWidget(
      app(initialRoute: teacherDetailsPath('t1', termIndex: 0)),
    );
    await settle(tester);

    expect(find.text('dashboard stub'), findsNothing);
    expect(find.byKey(const ValueKey('teacher-details-name')), findsOneWidget);
    expect(find.text('Alice Tan'), findsOneWidget);
    expect(find.text('2 students · 4 sessions taught'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('teacher-details-back')));
    await settle(tester);
    expect(find.byKey(const ValueKey('teachers-table')), findsOneWidget);
    expect(find.text('dashboard stub'), findsNothing);
  });

  testWidgets('a teacher\'s link is for admins only', (tester) async {
    await db.collection('users').doc('admin-1').update({'role': 'teacher'});
    await tester.pumpWidget(app(initialRoute: teacherDetailsPath('t1')));
    await settle(tester);
    expect(find.byKey(const ValueKey('teacher-details-name')), findsNothing);
    expect(find.text('dashboard stub'), findsOneWidget);
  });

  /// The [AxisDataTable] whose toolbar is `<tableKey>-toolbar`.
  Finder dataTable(String tableKey) => find.ancestor(
    of: find.byKey(ValueKey('$tableKey-toolbar')),
    matching: find.byType(AxisDataTable),
  );

  Finder header(String tableKey, String label) =>
      find.descendant(of: dataTable(tableKey), matching: find.text(label));

  Rect tableOf(WidgetTester tester, String tableKey, String label) =>
      tester.getRect(
        find
            .ancestor(of: header(tableKey, label), matching: find.byType(Table))
            .first,
      );

  void expectNoGapAfterFrozen(
    WidgetTester tester,
    String tableKey,
    String lastFrozen,
    String firstScrolling,
    String where,
  ) {
    // DataTable2 used to centre the scrolling columns, leaving a wide gap.
    final gap =
        tableOf(tester, tableKey, firstScrolling).left -
        tableOf(tester, tableKey, lastFrozen).right;
    expect(gap, lessThan(2), reason: '$where: gap after $lastFrozen');
  }

  void expectWholeHeaders(
    WidgetTester tester,
    String tableKey,
    List<String> labels,
    String where,
  ) {
    for (final label in labels) {
      final paragraph = tester.renderObject<RenderParagraph>(
        header(tableKey, label),
      );
      expect(paragraph.didExceedMaxLines, isFalse, reason: '$where: $label');
      expect(
        paragraph.size.width,
        greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(100) - 0.5),
        reason: '$where: $label is cut off',
      );
    }
  }

  void expectWithin(
    WidgetTester tester,
    Finder finder,
    double width,
    String what,
  ) {
    final rect = tester.getRect(finder);
    expect(rect.left, greaterThanOrEqualTo(0), reason: what);
    expect(rect.right, lessThanOrEqualTo(width), reason: '$what spills off');
  }

  for (final width in [1280.0, 1920.0, 2560.0, 2430.0]) {
    testWidgets('at ${width.toInt()} px: nothing spills, columns follow the '
        'frozen ones, headers whole, search on the left', (tester) async {
      tester.view.physicalSize = Size(width, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      // A longer term name, and lessons back to 2025 so the Teachers table
      // has more month columns than fit at 1280 px.
      await db
          .collection('global')
          .doc('state')
          .set(
            GlobalState(
              currentTermNum: 0,
              terms: [
                fixtureTerm(
                  '2026 Term 4',
                  DateTime(2026, 10, 4),
                  DateTime(2027, 1, 2),
                ),
              ],
            ).toJson(),
          );
      await db.collection('classes').doc('c1').update({
        'attendance.05-01-2025__s001': {'s1': 'presentPhysical'},
      });

      await tester.pumpWidget(app());
      await settle(tester);
      expect(tester.takeException(), isNull);

      final where = 'Teachers at $width';
      final table = find.byKey(const ValueKey('teachers-table'));
      expectWithin(tester, table, width, '$where: table card');
      expectWithin(
        tester,
        find.byKey(const ValueKey('teachers-term')),
        width,
        '$where: term selector',
      );
      // The term's name shows in full in the selector.
      final termText = tester
          .state<EditableTextState>(
            find.descendant(
              of: find.byKey(const ValueKey('teachers-term')),
              matching: find.byType(EditableText),
            ),
          )
          .renderEditable;
      expect(
        termText.size.width,
        greaterThanOrEqualTo(termText.getMaxIntrinsicWidth(100) - 0.5),
        reason: '$where: term name is cut off',
      );
      // The search sits at the table's left edge.
      expect(
        tester.getRect(find.byKey(const ValueKey('teachers-search'))).left -
            tester.getRect(table).left,
        lessThan(20),
        reason: '$where: search is not on the left',
      );
      expectNoGapAfterFrozen(
        tester,
        'teachers',
        'Teacher Name',
        'Classes Taught',
        where,
      );
      expectWholeHeaders(tester, 'teachers', [
        'Teacher Name',
        'Classes Taught',
        'Sessions All-Time',
        'Sessions 2026 Term 4',
      ], where);

      await tester.tap(find.byKey(const ValueKey('teacher-link-t1')));
      await settle(tester);
      expect(tester.takeException(), isNull);
      final details = 'Teacher Details at $width';
      expectNoGapAfterFrozen(
        tester,
        'session-counts',
        'Class',
        'Level',
        details,
      );
      expectWholeHeaders(tester, 'session-counts', [
        'Student Name',
        'Class',
        'Level',
        'Initial Count',
        'Final Count',
        'Sessions Taught',
      ], details);
      expectWithin(
        tester,
        find.byKey(const ValueKey('teacher-range-to')),
        width,
        '$details: range selector',
      );
      final counts = dataTable('session-counts');
      expectWithin(tester, counts, width, '$details: table card');
      expect(
        tester.getRect(find.byKey(const ValueKey('counts-class-filter'))).left -
            tester.getRect(counts).left,
        lessThan(20),
        reason: '$details: toolbar is not on the left',
      );

      await tester.tap(find.text('Attendance Sheets'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      final sheet = 'Attendance Sheets at $width';
      expectNoGapAfterFrozen(
        tester,
        'attendance-sheet',
        'Class',
        'Level',
        sheet,
      );
      // Dates in full, as DD/MM.
      expectWholeHeaders(tester, 'attendance-sheet', ['05/10', '12/10'], sheet);
    });
  }
}
