import 'package:axis_dashboard/main.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late FakeFirebaseFirestore database;

  setUpAll(initializeArmClient);

  setUp(() async {
    database = FakeFirebaseFirestore();
    overrideFirestoreForTesting(database);
    overrideAuthForTesting(MockFirebaseAuth(signedIn: false));
    await database.collection('templates').doc('math').set({
      'className': 'HL Mathematics',
    });
    await database.collection('templates').doc('physics').set({
      'className': 'Physics',
    });
  });

  tearDown(() {
    resetFirestoreOverride();
    resetAuthOverride();
  });

  Future<void> pumpOnboarding(
    WidgetTester tester,
    ExistingStudentOnboardingSubmitter submitter,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingPage(existingStudentSubmitter: submitter),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Existing Students'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the existing-student fields and subject list', (
    tester,
  ) async {
    await pumpOnboarding(
      tester,
      ({
        required studentName,
        required studentContactNo,
        required classes,
        studentLevel,
      }) {
        return Future.value((isDone: true, errorMessage: null));
      },
    );

    expect(find.byKey(const Key('existing-student-name')), findsOneWidget);
    expect(find.byKey(const Key('existing-student-contact')), findsOneWidget);
    expect(find.byKey(const Key('existing-student-level')), findsOneWidget);
    expect(find.text('HL Mathematics'), findsOneWidget);
    expect(find.text('Physics'), findsOneWidget);
    expect(find.text('Invoicing Email'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('submits minimal details and displays only Done on success', (
    tester,
  ) async {
    String? submittedName;
    String? submittedContact;
    String? submittedLevel;
    List<String>? submittedClasses;
    await pumpOnboarding(
      tester,
      ({
        required studentName,
        required studentContactNo,
        required classes,
        studentLevel,
      }) async {
        submittedName = studentName;
        submittedContact = studentContactNo;
        submittedLevel = studentLevel;
        submittedClasses = classes;
        return (isDone: true, errorMessage: null);
      },
    );

    await tester.enterText(
      find.byKey(const Key('existing-student-name')),
      'Alicia Tan',
    );
    await tester.enterText(
      find.byKey(const Key('existing-student-contact')),
      '81234567',
    );
    await tester.tap(
      find.byKey(const ValueKey('existing-student-subject-math')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('existing-student-level')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Secondary 3').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('existing-student-submit')));
    await tester.pumpAndSettle();

    expect(submittedName, 'Alicia Tan');
    expect(submittedContact, '81234567');
    expect(submittedLevel, 'Secondary 3');
    expect(submittedClasses, ['math']);
    expect(find.text('Done'), findsOneWidget);
    expect(find.textContaining('exists'), findsNothing);
  });

  testWidgets('shows the subject-conflict explanation from the server', (
    tester,
  ) async {
    await pumpOnboarding(
      tester,
      ({
        required studentName,
        required studentContactNo,
        required classes,
        studentLevel,
      }) async {
        return (
          isDone: false,
          errorMessage:
              'The student is already taking the selected subject: Physics.',
        );
      },
    );

    await tester.enterText(
      find.byKey(const Key('existing-student-name')),
      'Alicia Tan',
    );
    await tester.enterText(
      find.byKey(const Key('existing-student-contact')),
      '81234567',
    );
    await tester.tap(
      find.byKey(const ValueKey('existing-student-subject-physics')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('existing-student-submit')));
    await tester.pumpAndSettle();

    expect(
      find.text('The student is already taking the selected subject: Physics.'),
      findsOneWidget,
    );
    expect(find.text('Done'), findsNothing);
  });
}
