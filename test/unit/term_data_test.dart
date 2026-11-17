import 'package:axis_dashboard/main.dart';
import 'package:flutter_test/flutter_test.dart';

TermData _term(String name) =>
    TermData(termName: name, termStartDate: 0, termEndDate: 1);

void main() {
  group('suggestNextTermName', () {
    test('continues the year and rolls over after T4', () {
      expect(suggestNextTermName([_term('2026 T2')]), '2026 T3');
      expect(
        suggestNextTermName([_term('2026 T3'), _term('2026 T4')]),
        '2027 T1',
      );
    });

    test('never repeats an existing name', () {
      expect(
        suggestNextTermName([_term('2027 T1'), _term('2026 T4')]),
        '2027 T1 (2)',
      );
    });

    test('falls back for names it cannot continue', () {
      expect(suggestNextTermName([_term('Summer')]), 'New Term');
      expect(suggestNextTermName([]), 'New Term');
    });
  });
}
