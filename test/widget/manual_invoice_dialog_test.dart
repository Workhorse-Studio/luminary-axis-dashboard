import 'dart:async';

import 'package:axis_dashboard/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _classNames = [
  'H2 Chemistry',
  'H2 Mathematics',
  'H1 Chemistry',
  'IB Chemistry HL',
  'Additional Mathematics',
];

StudentData _student(String name, {String email = 'student@example.com'}) =>
    StudentData(
      role: 'student',
      name: name,
      email: email,
      invoiceIds: const [],
      studentContactNo: '',
      parentContactNo: '',
      parentName: 'Parent',
      withdrawn: const {},
      address: '',
      postalCode: '',
      school: '',
      subjectCombi: '',
    );

/// Ignores the test font's overflows; returns the other errors raised.
List<FlutterErrorDetails> _collectErrors() {
  final errors = <FlutterErrorDetails>[];
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    if (!details.exceptionAsString().contains('overflowed')) {
      errors.add(details);
    }
  };
  addTearDown(() => FlutterError.onError = previousOnError);
  return errors;
}

void main() {
  group('manualInvoiceDescriptionSuggestions', () {
    test('matches every typed word, case-insensitively', () {
      expect(
        manualInvoiceDescriptionSuggestions(
          query: 'chem h2',
          classNames: _classNames,
        ),
        ['H2 Chemistry'],
      );
      expect(
        manualInvoiceDescriptionSuggestions(
          query: 'CHEM',
          classNames: _classNames,
        ),
        ['H1 Chemistry', 'H2 Chemistry', 'IB Chemistry HL'],
      );
    });

    test('ranks the student\'s classes, then prefix matches, first', () {
      expect(
        manualInvoiceDescriptionSuggestions(
          query: 'h',
          classNames: _classNames,
          enrolledClassNames: {'IB Chemistry HL'},
        ),
        [
          'IB Chemistry HL',
          'H1 Chemistry',
          'H2 Chemistry',
          'H2 Mathematics',
          'Additional Mathematics',
        ],
      );
    });

    test('suggests nothing for an empty query or a complete class name', () {
      expect(
        manualInvoiceDescriptionSuggestions(
          query: '  ',
          classNames: _classNames,
        ),
        isEmpty,
      );
      expect(
        manualInvoiceDescriptionSuggestions(
          query: 'h2 chemistry',
          classNames: _classNames,
        ),
        isEmpty,
      );
    });

    test('suggests nothing when no class matches', () {
      expect(
        manualInvoiceDescriptionSuggestions(
          query: 'Extra lesson',
          classNames: _classNames,
        ),
        isEmpty,
      );
    });
  });

  testWidgets('Enter accepts the highlighted class name suggestion', (
    tester,
  ) async {
    final errors = _collectErrors();
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final student = _student('Test Student');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ManualInvoiceDialog(
            students: [student],
            classNames: _classNames,
            enrolledClassNamesOf: (_) => {'IB Chemistry HL'},
            onSend: (_) async => false,
          ),
        ),
      ),
    );

    await tester.tap(
      find.byKey(const ValueKey('manual-invoice-student-dropdown')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Test Student').last);
    await tester.pumpAndSettle();

    final description = find.byKey(
      const ValueKey('manual-invoice-entry-0-description'),
    );
    await tester.enterText(description, 'chem');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('manual-invoice-entry-0-suggestions')),
      findsOneWidget,
    );

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextFormField>(description).controller!.text,
      'IB Chemistry HL',
    );
    expect(
      find.byKey(const ValueKey('manual-invoice-entry-0-suggestions')),
      findsNothing,
    );

    // Text matching no class is left as typed.
    await tester.enterText(description, 'Extra lesson');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextFormField>(description).controller!.text,
      'Extra lesson',
    );
    expect(errors, isEmpty);
  });

  testWidgets(
    'selected students are invoiced together with only shared classes',
    (tester) async {
      final errors = _collectErrors();
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final amy = _student('Amy');
      final ben = _student('Ben');
      final enrolled = {
        amy: {'H2 Chemistry', 'H2 Mathematics'},
        ben: {'H2 Chemistry', 'IB Chemistry HL'},
      };
      List<({StudentData student, StudentInvoiceData invoice})>? sent;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ManualInvoiceDialog(
              students: [amy, ben, _student('Cat')],
              bulkStudents: [amy, ben],
              classNames: _classNames,
              enrolledClassNamesOf: (student) => enrolled[student] ?? {},
              onSend: (drafts) async {
                sent = drafts;
                return true;
              },
            ),
          ),
        ),
      );

      // No student is asked for; the entry lines are shown straight away.
      expect(
        find.byKey(const ValueKey('manual-invoice-student-dropdown')),
        findsNothing,
      );
      expect(find.text('Students (2)'), findsOneWidget);
      final description = find.byKey(
        const ValueKey('manual-invoice-entry-0-description'),
      );
      expect(description, findsOneWidget);

      // Only classes both students take are suggested.
      await tester.enterText(description, 'math');
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('manual-invoice-entry-0-suggestions')),
        findsNothing,
      );
      await tester.enterText(description, 'chem');
      await tester.pumpAndSettle();
      final suggestions = find.byKey(
        const ValueKey('manual-invoice-entry-0-suggestions'),
      );
      expect(
        find.descendant(of: suggestions, matching: find.byType(Text)),
        findsOneWidget,
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(description).controller!.text,
        'H2 Chemistry',
      );

      await tester.enterText(
        find.byKey(const ValueKey('manual-invoice-entry-0-quantity')),
        '2',
      );
      await tester.enterText(
        find.byKey(const ValueKey('manual-invoice-entry-0-rate')),
        '80',
      );
      await tester.tap(find.byKey(const ValueKey('manual-invoice-preview')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('manual-invoice-bulk-summary')),
        findsOneWidget,
      );
      expect(find.text('Send 2'), findsOneWidget);

      // Editing and previewing again keeps each student's invoice ID, so a
      // retried send replaces its unsent drafts rather than adding more.
      final firstPreview = find
          .byType(StudentInvoiceWidget)
          .evaluate()
          .map((e) => (e.widget as StudentInvoiceWidget).studentInvoiceData)
          .single
          .invoiceId;
      final editDraft = find.byKey(const ValueKey('manual-invoice-edit-draft'));
      await tester.ensureVisible(editDraft);
      await tester.pumpAndSettle();
      await tester.tap(editDraft);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('manual-invoice-preview')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<StudentInvoiceWidget>(find.byType(StudentInvoiceWidget))
            .studentInvoiceData
            .invoiceId,
        firstPreview,
      );

      final send = find.byKey(const ValueKey('manual-invoice-send'));
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();

      expect(sent, hasLength(2));
      expect([for (final draft in sent!) draft.student], [amy, ben]);
      expect(
        [for (final draft in sent!) draft.invoice.studentName],
        ['Amy', 'Ben'],
      );
      expect(sent![0].invoice.invoiceId, firstPreview);
      expect(sent![0].invoice.invoiceId, isNot(sent![1].invoice.invoiceId));
      for (final draft in sent!) {
        expect(draft.invoice.entries, [
          (desc: 'H2 Chemistry', qty: 2, rate: 80.0, amt: 160.0),
        ]);
        expect(draft.invoice.amtPayable, 160.0);
        expect(draft.invoice.lifecycle.isManual, isTrue);
      }
      expect(errors, isEmpty);
    },
  );

  testWidgets('students sharing no class are told nothing is suggested', (
    tester,
  ) async {
    final errors = _collectErrors();
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final amy = _student('Amy');
    final ben = _student('Ben');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ManualInvoiceDialog(
            students: [amy, ben],
            bulkStudents: [amy, ben],
            classNames: _classNames,
            enrolledClassNamesOf: (student) =>
                identical(student, amy) ? {'H2 Chemistry'} : {'H2 Mathematics'},
            onSend: (_) async => false,
          ),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey('manual-invoice-no-shared-classes')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('manual-invoice-entry-0-description')),
      'h2',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('manual-invoice-entry-0-suggestions')),
      findsNothing,
    );
    expect(errors, isEmpty);
  });

  testWidgets('a student without an email blocks Send until left out', (
    tester,
  ) async {
    final errors = _collectErrors();
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final amy = _student('Amy');
    final dan = _student('Dan', email: 'not-an-email');
    final cat = _student('Cat');
    List<({StudentData student, StudentInvoiceData invoice})>? sent;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ManualInvoiceDialog(
            students: [amy, cat, dan],
            bulkStudents: [amy, cat, dan],
            classNames: _classNames,
            enrolledClassNamesOf: (_) => {'H2 Chemistry'},
            onSend: (drafts) async {
              sent = drafts;
              return false;
            },
          ),
        ),
      ),
    );

    Future<void> fillAndPreview() async {
      await tester.enterText(
        find.byKey(const ValueKey('manual-invoice-entry-0-description')),
        'H2 Chemistry',
      );
      await tester.enterText(
        find.byKey(const ValueKey('manual-invoice-entry-0-rate')),
        '60',
      );
      await tester.tap(find.byKey(const ValueKey('manual-invoice-preview')));
      await tester.pumpAndSettle();
    }

    AxisButton sendButton() => tester.widget<AxisButton>(
      find.byKey(const ValueKey('manual-invoice-send')),
    );

    await fillAndPreview();
    expect(
      find.byKey(const ValueKey('manual-invoice-invalid-email')),
      findsOneWidget,
    );
    expect(sendButton().onPressed, isNull);

    final editDraft = find.byKey(const ValueKey('manual-invoice-edit-draft'));
    await tester.ensureVisible(editDraft);
    await tester.pumpAndSettle();
    await tester.tap(editDraft);
    await tester.pumpAndSettle();
    expect(find.text('Students (3)'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('manual-invoice-bulk-student-2')),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Students (2)'), findsOneWidget);
    expect(find.text('Dan'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('manual-invoice-preview')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('manual-invoice-invalid-email')),
      findsNothing,
    );
    final send = find.byKey(const ValueKey('manual-invoice-send'));
    await tester.ensureVisible(send);
    await tester.pumpAndSettle();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect([for (final draft in sent!) draft.student], [amy, cat]);

    // After a send was attempted, drafts may exist, so nobody can be left out.
    await tester.ensureVisible(editDraft);
    await tester.pumpAndSettle();
    await tester.tap(editDraft);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Chip>(
            find.byKey(const ValueKey('manual-invoice-bulk-student-0')),
          )
          .onDeleted,
      isNull,
    );
    expect(errors, isEmpty);
  });

  testWidgets(
    'a sent bulk invoice closes only its own dialog, not Mail Reports above it',
    (tester) async {
      final errors = _collectErrors();
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final amy = _student('Amy');
      final ben = _student('Ben');
      Future<void>? manualDialogClosed;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                key: const ValueKey('open'),
                onPressed: () => manualDialogClosed = showDialog<void>(
                  context: context,
                  builder: (_) => ManualInvoiceDialog(
                    students: [amy, ben],
                    bulkStudents: [amy, ben],
                    onSend: (_) async {
                      // As the page does for several invoices.
                      unawaited(
                        showDialog<void>(
                          context: context,
                          builder: (_) => const AlertDialog(
                            content: Text('Mail Reports stand-in'),
                          ),
                        ),
                      );
                      return true;
                    },
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('manual-invoice-entry-0-description')),
        'E2E TEST LINE',
      );
      await tester.enterText(
        find.byKey(const ValueKey('manual-invoice-entry-0-rate')),
        '1',
      );
      await tester.tap(find.byKey(const ValueKey('manual-invoice-preview')));
      await tester.pumpAndSettle();
      final send = find.byKey(const ValueKey('manual-invoice-send'));
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      await tester.tap(send);
      // A dialog left behind keeps its spinner turning; fail fast, not hang.
      await tester.pumpAndSettle(
        const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 5),
      );

      expect(find.byType(ManualInvoiceDialog), findsNothing);
      expect(find.text('Mail Reports stand-in'), findsOneWidget);
      await expectLater(manualDialogClosed, completes);
      expect(errors, isEmpty);
    },
  );
}
