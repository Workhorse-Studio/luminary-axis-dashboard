import 'package:axis_dashboard/main.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(initializeArmClient);

  void useDesktopViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  group('new term confirmation', () {
    Future<List<String?>> openDialog(
      WidgetTester tester, {
      required Future<void> Function() interact,
    }) async {
      useDesktopViewport(tester);
      final results = <String?>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => results.add(
                  await showDialog<String>(
                    context: context,
                    builder: (_) => NewTermDialog(
                      existingNames: const {'2026 T4'},
                      suggestedName: '2027 T1',
                      startDate: DateTime(2027, 1, 9),
                      endDate: DateTime(2027, 4, 9),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await interact();
      await tester.pumpAndSettle();
      return results;
    }

    testWidgets('creates nothing until confirmed, and cancel creates nothing', (
      tester,
    ) async {
      final results = await openDialog(
        tester,
        interact: () => tester.tap(find.text('Cancel')),
      );
      expect(results, [null]);
    });

    testWidgets('returns the suggested name, which the admin can see', (
      tester,
    ) async {
      final results = await openDialog(
        tester,
        interact: () async {
          expect(find.text('2027 T1'), findsOneWidget);
          expect(find.textContaining('9 Jan 2027'), findsOneWidget);
          await tester.tap(find.text('Create'));
        },
      );
      expect(results, ['2027 T1']);
    });

    testWidgets('rejects a name that is already used', (tester) async {
      final results = await openDialog(
        tester,
        interact: () async {
          await tester.enterText(
            find.byKey(const ValueKey('new-term-name')),
            ' 2026 T4 ',
          );
          await tester.tap(find.text('Create'));
          await tester.pumpAndSettle();
          expect(find.textContaining('already exists'), findsOneWidget);
        },
      );
      expect(results, isEmpty);
    });
  });

  group('public signup form', () {
    late FakeFirebaseFirestore database;

    setUp(() async {
      database = FakeFirebaseFirestore();
      overrideFirestoreForTesting(database);
      overrideAuthForTesting(MockFirebaseAuth(signedIn: false));
      await database.collection('templates').doc('physics').set({
        'className': 'Physics',
      });
    });

    tearDown(() {
      resetFirestoreOverride();
      resetAuthOverride();
    });

    testWidgets('a second Submit click cannot send the same signup again', (
      tester,
    ) async {
      useDesktopViewport(tester);
      await tester.pumpWidget(const MaterialApp(home: OnboardingPage()));
      await tester.pumpAndSettle();

      const values = [
        'E2E Student',
        '81234567',
        'parent@example.test',
        'Mock School',
        'E2E Parent',
        '91234567',
        '1 Mock Street',
        '000001',
        'Physics',
      ];
      for (var i = 0; i < values.length; i++) {
        await tester.enterText(find.byType(TextField).at(i), values[i]);
      }
      await tester.ensureVisible(
        find.byKey(const Key('onboarding-student-level')),
      );
      await tester.tap(find.byKey(const Key('onboarding-student-level')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Secondary 5').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(Checkbox).first);
      await tester.tap(find.byType(Checkbox).first);
      await tester.pumpAndSettle();

      final submit = find.byKey(const Key('new-signup-submit'));
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();

      final pending = await database
          .collection('global')
          .doc('state')
          .collection('pendingOnboarding')
          .get();
      expect(pending.docs, hasLength(1));
      expect(pending.docs.single.data()['studentName'], 'E2E Student');
      // The form was cleared, so the second click only asked for details.
      expect(find.text('E2E Student'), findsNothing);
    });
  });
}
