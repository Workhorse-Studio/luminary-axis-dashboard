import 'package:axis_dashboard/main.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../teacher_fixtures.dart';

/// Production's rules in short: nothing is readable signed out.
const _signedInOnly = '''
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /{document=**} {
      allow read: if request.auth != null;
      allow write: if true;
    }
  }
}
''';

/// Nothing is readable, as when the connection stalls.
const _nothingReadable = '''
rules_version = '2';
service cloud.firestore {
  match /databases/{database}/documents {
    match /{document=**} {
      allow read: if false;
      allow write: if true;
    }
  }
}
''';

void main() {
  setUpAll(initializeArmClient);

  late MockFirebaseAuth mockAuth;

  setUp(() async {
    mockAuth = MockFirebaseAuth(
      mockUser: MockUser(uid: 'admin-1', email: 'admin@example.com'),
    );
    final db = FakeFirebaseFirestore(
      securityRules: _signedInOnly,
      authObject: mockAuth.authForFakeFirestore,
    );
    overrideFirestoreForTesting(db);
    overrideAuthForTesting(mockAuth);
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
    role = '';
    isAdmin = false;
  });

  tearDown(() {
    resetFirestoreOverride();
    resetAuthOverride();
    role = '';
    isAdmin = false;
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  // The operator's "it only loads after a refresh": a page opened before
  // Firebase Auth has a user read Firestore at once, was denied, and kept
  // showing that until the browser reloaded the app.
  testWidgets('a page opened signed out loads once the user signs in', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        onGenerateInitialRoutes: (_) => [
          MaterialPageRoute<void>(
            settings: RouteSettings(name: Routes.teachers.slug),
            builder: (_) => const ProtectedPage(
              redirectOnIncorrectRole: Routes.dashboard,
              child: TeachersPage(),
            ),
          ),
        ],
        routes: {
          Routes.login.slug: (context) => Scaffold(
            body: TextButton(
              key: const ValueKey('stub-sign-in'),
              // What the login page does once Firebase UI signs in.
              onPressed: () async {
                await mockAuth.signInWithEmailAndPassword(
                  email: 'admin@example.com',
                  password: 'secret',
                );
                await loadUser();
                // Like the login page: back past every login route.
                if (context.mounted) {
                  Navigator.of(context).popUntil(
                    (route) => route.settings.name != Routes.login.slug,
                  );
                }
              },
              child: const Text('Sign in'),
            ),
          ),
        },
      ),
    );
    await settle(tester);

    // Signed out, the page sends the user to sign in.
    expect(find.byKey(const ValueKey('stub-sign-in')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('stub-sign-in')));
    await settle(tester);

    // Back on the page it has loaded, with no refresh.
    expect(find.byKey(const ValueKey('stub-sign-in')), findsNothing);
    expect(find.byKey(const ValueKey('teachers-error')), findsNothing);
    expect(find.byKey(const ValueKey('teachers-table')), findsOneWidget);
    expect(find.byKey(const ValueKey('teacher-link-t1')), findsOneWidget);
  });

  testWidgets('a signed-in admin sees the page without reading the profile '
      'again', (tester) async {
    await mockAuth.signInWithEmailAndPassword(
      email: 'admin@example.com',
      password: 'secret',
    );
    await tester.runAsync(loadUser);
    expect(cachedUserProfile?['name'], 'Admin');

    await tester.pumpWidget(
      MaterialApp(
        onGenerateInitialRoutes: (_) => [
          MaterialPageRoute<void>(
            settings: RouteSettings(name: Routes.teachers.slug),
            builder: (_) => const ProtectedPage(
              redirectOnIncorrectRole: Routes.dashboard,
              child: Text('page body'),
            ),
          ),
        ],
        onGenerateRoute: (settings) => MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => Text('redirected to ${settings.name}'),
        ),
      ),
    );
    // Shown in the first frame: the profile is already loaded.
    expect(find.text('page body'), findsOneWidget);
  });

  // The operator's "skeleton until I refresh": the profile read failed (a
  // stalled connection reports the client offline) and the page showed the
  // skeleton for ever.
  testWidgets('a profile that cannot be read offers Retry, and Retry loads', (
    tester,
  ) async {
    final denying = FakeFirebaseFirestore(
      securityRules: _nothingReadable,
      authObject: mockAuth.authForFakeFirestore,
    );
    final reachable = FakeFirebaseFirestore(
      authObject: mockAuth.authForFakeFirestore,
    );
    await reachable.collection('users').doc('admin-1').set({
      'role': 'admin',
      'name': 'Admin',
    });
    overrideFirestoreForTesting(denying);
    await mockAuth.signInWithEmailAndPassword(
      email: 'admin@example.com',
      password: 'secret',
    );

    await tester.pumpWidget(
      MaterialApp(
        onGenerateInitialRoutes: (_) => [
          MaterialPageRoute<void>(
            settings: RouteSettings(name: Routes.teachers.slug),
            builder: (_) => const ProtectedPage(
              redirectOnIncorrectRole: Routes.dashboard,
              child: Text('page body'),
            ),
          ),
        ],
        onGenerateRoute: (settings) => MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => Text('redirected to ${settings.name}'),
        ),
      ),
    );
    await settle(tester);

    expect(find.byType(AxisContentSkeleton), findsNothing);
    expect(find.text('Your account could not be loaded.'), findsOneWidget);
    expect(find.text('page body'), findsNothing);

    // The connection comes back.
    overrideFirestoreForTesting(reachable);
    await tester.tap(find.byKey(const ValueKey('load-error-retry')));
    await settle(tester);

    expect(find.text('page body'), findsOneWidget);
    expect(find.byKey(const ValueKey('load-error')), findsNothing);
  });
}
