// A stalled Firestore connection must end in a retry or an error, never in a
// page that loads for ever (the operator's "skeleton until I refresh").
import 'dart:async';

import 'package:axis_dashboard/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Duration savedTimeout;

  setUp(() {
    overrideFirestoreForTesting(FakeFirebaseFirestore());
    savedTimeout = firestoreReadTimeout;
    firestoreReadTimeout = const Duration(milliseconds: 40);
  });

  tearDown(() {
    firestoreReadTimeout = savedTimeout;
    resetFirestoreOverride();
  });

  test('a read that answers is returned as it is', () async {
    var calls = 0;
    expect(await firestoreRead(() async => ++calls), 1);
    expect(calls, 1);
  });

  test(
    'a read that stalls once is tried again and its answer returned',
    () async {
      var calls = 0;
      final value = await firestoreRead(() {
        calls++;
        // The first request is never answered, as on a stalled connection.
        return calls == 1 ? Completer<String>().future : Future.value('rows');
      });
      expect(value, 'rows');
      expect(calls, 2);
    },
  );

  test(
    'a read that never answers fails with a timeout, not for ever',
    () async {
      var calls = 0;
      await expectLater(
        firestoreRead(() {
          calls++;
          return Completer<String>().future;
        }),
        throwsA(isA<TimeoutException>()),
      );
      expect(calls, firestoreReadAttempts);
    },
  );

  test('an offline client is a connection failure and is retried', () async {
    var calls = 0;
    final value = await firestoreRead(() async {
      if (++calls == 1) {
        throw FirebaseException(
          plugin: 'cloud_firestore',
          code: 'unavailable',
          message: 'Failed to get document because the client is offline.',
        );
      }
      return 'profile';
    });
    expect(value, 'profile');
    expect(calls, 2);
  });

  test('a refused read fails at once without retrying', () async {
    var calls = 0;
    await expectLater(
      firestoreRead<String>(() async {
        calls++;
        throw FirebaseException(
          plugin: 'cloud_firestore',
          code: 'permission-denied',
        );
      }),
      throwsA(isA<FirebaseException>()),
    );
    expect(calls, 1);
  });

  test(
    'a shared value that stalls is retried, and a failure is not kept',
    () async {
      var calls = 0;
      final value = CachedValue<int>(() {
        calls++;
        return calls <= firestoreReadAttempts
            ? Completer<int>().future
            : Future.value(7);
      });
      await expectLater(value.get(), throwsA(isA<TimeoutException>()));
      expect(value.peek, isNull);
      // The next load (a Retry) reads again and keeps what it read.
      expect(await value.get(), 7);
      expect(value.fresh, 7);
    },
  );
}
