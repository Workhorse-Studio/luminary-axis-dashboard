import 'package:axis_dashboard/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('term boundaries', () {
    final term = TermData(
      termName: '2026 T3',
      termStartDate: DateTime(2026, 7, 14).millisecondsSinceEpoch,
      termEndDate: DateTime(2026, 10, 13).millisecondsSinceEpoch,
    );
    final next = TermData(
      termName: '2026 T4',
      termStartDate: DateTime(2026, 10, 13).millisecondsSinceEpoch,
      termEndDate: DateTime(2027, 1, 11).millisecondsSinceEpoch,
    );
    final state = GlobalState(terms: [term, next], currentTermNum: 0);

    test('a term ends at 00:00 on its end day', () {
      expect(term.containsDay(DateTime(2026, 10, 12, 23, 59)), isTrue);
      expect(term.containsDay(DateTime(2026, 10, 13)), isFalse);
      expect(next.containsDay(DateTime(2026, 10, 13, 9)), isTrue);
    });

    test(
      'attendance and timestamps on the end day belong to the next term',
      () {
        expect(monthKeyToTermIndex(state, '12-10-2026'), 0);
        expect(monthKeyToTermIndex(state, '13-10-2026__s001'), 1);
        expect(
          timestampToTermIndex(
            state,
            DateTime(2026, 10, 13, 15).millisecondsSinceEpoch,
          ),
          1,
        );
        expect(state.currentTermIndexAt(DateTime(2026, 10, 13, 8)), 1);
      },
    );

    test('moving an end date makes the next term start on that day', () {
      final rebuilt = rebuildTermsAfterEndDateChange(
        terms: [term, next],
        currentTabIndex: 0,
        newEndDateMillis: DateTime(2026, 10, 10).millisecondsSinceEpoch,
      );
      expect(rebuilt[0].endDay, DateTime(2026, 10, 10));
      expect(rebuilt[1].startDay, DateTime(2026, 10, 10));
      expect(rebuilt[1].endDay, DateTime(2027, 1, 8));
    });
  });
}
