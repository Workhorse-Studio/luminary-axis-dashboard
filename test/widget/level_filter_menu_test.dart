import 'package:axis_dashboard/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The menu option for [label]. The key is matched on the checkbox button
/// itself, since it hands the key on to the button it builds.
Finder levelOption(String label) => find.byWidgetPredicate(
  (widget) =>
      widget is CheckboxMenuButton &&
      widget.key == ValueKey('term-level-option-$label'),
);

void main() {
  group('level filter helpers', () {
    test('prompts until a level is chosen', () {
      expect(termLevelFilterLabel(<StudentLevel?>{}), 'Select Levels');
    });

    test('lists the chosen levels in menu order', () {
      expect(
        termLevelFilterLabel(<StudentLevel?>{
          StudentLevel.jc1,
          StudentLevel.ib6,
          StudentLevel.ib5,
        }),
        'IB5, IB6, JC1',
      );
      expect(
        termLevelFilterLabel(<StudentLevel?>{null, StudentLevel.jc2}),
        'JC2, No level',
      );
    });

    test('offers every level once, with no level last', () {
      expect(termLevelFilterOptions, hasLength(StudentLevel.values.length + 1));
      expect(
        termLevelFilterOptions.toSet(),
        hasLength(
          termLevelFilterOptions.length,
        ),
      );
      expect(termLevelFilterOptions.first, StudentLevel.ib5);
      expect(termLevelFilterOptions.last, isNull);
    });

    test('shows everyone until a level is chosen', () {
      for (final level in termLevelFilterOptions) {
        expect(termLevelFilterMatches(level, <StudentLevel?>{}), isTrue);
      }
    });

    test('shows only students at a chosen level', () {
      final selected = <StudentLevel?>{StudentLevel.ib5, StudentLevel.jc1};
      expect(termLevelFilterMatches(StudentLevel.ib5, selected), isTrue);
      expect(termLevelFilterMatches(StudentLevel.jc1, selected), isTrue);
      expect(termLevelFilterMatches(StudentLevel.jc2, selected), isFalse);
      // A student with no level is hidden unless "No level" is chosen.
      expect(termLevelFilterMatches(null, selected), isFalse);
      expect(termLevelFilterMatches(null, {...selected, null}), isTrue);
    });
  });

  testWidgets('ticking several levels keeps the menu open and labels them', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var selected = <StudentLevel?>{};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Align(
              alignment: Alignment.topLeft,
              child: LevelFilterMenu(
                selected: selected,
                onChanged: (levels) => setState(() => selected = levels),
              ),
            ),
          ),
        ),
      ),
    );

    final button = find.byKey(const ValueKey('term-level-filter'));
    expect(
      find.descendant(of: button, matching: find.text('Select Levels')),
      findsOneWidget,
    );

    await tester.tap(button);
    await tester.pumpAndSettle();
    for (final label in <String>['JC1', 'IB6', 'IB5']) {
      await tester.tap(levelOption(label));
      await tester.pumpAndSettle();
      // The menu stays open between ticks.
      expect(levelOption('JC2'), findsOneWidget);
    }
    expect(selected, <StudentLevel?>{
      StudentLevel.jc1,
      StudentLevel.ib6,
      StudentLevel.ib5,
    });
    expect(
      find.descendant(of: button, matching: find.text('IB5, IB6, JC1')),
      findsOneWidget,
    );

    // Unticking removes just that level.
    await tester.tap(levelOption('IB6'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: button, matching: find.text('IB5, JC1')),
      findsOneWidget,
    );

    // Clear resets to the prompt.
    await tester.tap(find.byKey(const ValueKey('term-level-clear')));
    await tester.pumpAndSettle();
    expect(selected, isEmpty);
    expect(
      find.descendant(of: button, matching: find.text('Select Levels')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ticks accumulate when the page rebuilds through a future', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var selected = <StudentLevel?>{};
    // Term Details hands every rebuild a new future, as this does.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => FutureBuilderTemplate(
              future: Future<int>.value(1),
              builder: (context, _) => Align(
                alignment: Alignment.topLeft,
                child: LevelFilterMenu(
                  selected: selected,
                  onChanged: (levels) => setState(() => selected = levels),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('term-level-filter')));
    await tester.pumpAndSettle();
    for (final label in <String>['JC1', 'IB6', 'IB5']) {
      await tester.tap(levelOption(label));
      await tester.pumpAndSettle();
    }
    expect(selected, <StudentLevel?>{
      StudentLevel.jc1,
      StudentLevel.ib6,
      StudentLevel.ib5,
    });
    for (final label in <String>['JC1', 'IB6', 'IB5']) {
      expect(
        tester.widget<CheckboxMenuButton>(levelOption(label)).value,
        isTrue,
      );
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('term-level-filter')),
        matching: find.text('IB5, IB6, JC1'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a long selection stays inside the button', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: LevelFilterMenu(
              selected: termLevelFilterOptions.toSet(),
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byKey(const ValueKey('term-level-filter'))).width,
      lessThanOrEqualTo(320),
    );
  });
}
