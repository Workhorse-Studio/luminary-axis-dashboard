import 'package:axis_dashboard/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('withdrawal dialog renders the effective date control', (
    tester,
  ) async {
    final now = DateTime(2026, 8, 26, 14, 45);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WithdrawalConfirmationDialog(
            className: 'HL Mathematics',
            clock: () => now,
          ),
        ),
      ),
    );
    await tester.pump();

    final renderException = tester.takeException();
    if (renderException != null) {
      fail('Dialog rendered with an exception: $renderException');
    }
    expect(find.text('Withdraw from "HL Mathematics"?'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('withdrawal-effective-date')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('confirm-withdrawal')), findsOneWidget);
  });

  test('today withdrawal resolves to the current time', () {
    final now = DateTime(2026, 8, 26, 14, 45);
    expect(
      resolveWithdrawalEffectiveDate(DateTime(2026, 8, 26), now),
      now,
    );
    final pastDate = DateTime(2026, 8, 20);
    expect(resolveWithdrawalEffectiveDate(pastDate, now), pastDate);
  });

  test('withdrawal errors expose safe actionable messages', () {
    expect(
      withdrawalFailureMessage(StateError('Choose a later date.')),
      'Choose a later date.',
    );
    expect(
      withdrawalFailureMessage(Exception('internal details')),
      'Failed to withdraw student from class. Please try again.',
    );
  });
}
