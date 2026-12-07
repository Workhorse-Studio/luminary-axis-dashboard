// A load that stalls ends in an error with Retry, not an endless skeleton.
import 'dart:async';

import 'package:axis_dashboard/main.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Loader extends StatefulWidget {
  const _Loader({required this.read});
  final Future<String> Function() read;

  @override
  State<_Loader> createState() => _LoaderState();
}

class _LoaderState extends State<_Loader> {
  late Future<String> _future = firestoreRead(widget.read);

  @override
  Widget build(BuildContext context) => FutureBuilderTemplate<String>(
    future: _future,
    errorMsg: (_) => 'The rows could not be loaded.',
    onRetry: () => setState(() {
      _future = firestoreRead(widget.read);
    }),
    builder: (_, snapshot) => Text('loaded ${snapshot.data}'),
  );
}

void main() {
  late Duration savedTimeout;

  setUp(() {
    overrideFirestoreForTesting(FakeFirebaseFirestore());
    savedTimeout = firestoreReadTimeout;
    firestoreReadTimeout = const Duration(seconds: 1);
  });

  tearDown(() {
    firestoreReadTimeout = savedTimeout;
    resetFirestoreOverride();
  });

  testWidgets('a stalled load offers Retry, and Retry loads', (tester) async {
    var stalled = true;
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: _Loader(
            read: () {
              calls++;
              return stalled ? Completer<String>().future : Future.value('3');
            },
          ),
        ),
      ),
    );
    expect(find.byType(AxisContentSkeleton), findsOneWidget);

    // Both attempts time out (1 s, then 2 s), with a reconnect between.
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(calls, firestoreReadAttempts);
    expect(find.byType(AxisContentSkeleton), findsNothing);
    expect(find.text('The rows could not be loaded.'), findsOneWidget);
    expect(
      find.text(
        'The database could not be reached. Check the connection and retry.',
      ),
      findsOneWidget,
    );

    stalled = false;
    await tester.tap(find.byKey(const ValueKey('load-error-retry')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('loaded 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('load-error')), findsNothing);
  });
}
