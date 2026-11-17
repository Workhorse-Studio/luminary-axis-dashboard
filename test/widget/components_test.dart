import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:axis_dashboard/main.dart';

void main() {
  group('AxisButton Widget Tests', () {
    testWidgets('AxisButton.text renders correctly', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AxisButton.text(
              label: 'Test Button',
              onPressed: () {},
            ),
          ),
        ),
      );

      expect(find.text('Test Button'), findsOneWidget);
    });

    testWidgets('AxisButton triggers onPressed', (WidgetTester tester) async {
      bool pressed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AxisButton.text(
              label: 'Test Button',
              onPressed: () {
                pressed = true;
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('Test Button'));
      await tester.pump();

      expect(pressed, isTrue);
    });

    testWidgets('AxisButton is disabled when onPressed is null', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AxisButton.text(
              label: 'Disabled Button',
              onPressed: null,
            ),
          ),
        ),
      );

      final AxisButtonState state = tester.state(find.byType(AxisButton));
      expect(state.enabled, isFalse);
    });

    testWidgets('AxisButton shows complete labels at intrinsic width', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1200, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AxisButton.text(
              label: '1 Jan 2026, 00:00:00 – 31 Dec 2026, 23:59:59',
              icon: Icons.calendar_month_outlined,
              onPressed: () {},
            ),
          ),
        ),
      );

      final label = tester.widget<Text>(
        find.text('1 Jan 2026, 00:00:00 – 31 Dec 2026, 23:59:59'),
      );
      expect(label.overflow, isNull);
      final renderException = tester.takeException();
      if (renderException != null) {
        fail('Button rendered with an exception: $renderException');
      }
    });

    testWidgets('StudentInvoiceWidget renders student invoice data', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(2000, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final data = StudentInvoiceData(
        invoiceDateFormatted: '01-01-2023',
        address: '123 Test St',
        amtPayable: 190.0,
        dueDateFormatted: '08-01-2023',
        entries: [
          (amt: 190.0, desc: 'Math Class', qty: 2, rate: 95.0),
        ],
        invoiceId: 'INV-001',
        parentName: 'Parent Name',
        studentName: 'Student Name',
        invoiceStatus: InvoiceStatus.pendingPayment,
        terms: 'Term 1',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StudentInvoiceWidget(
                studentInvoiceData: data,
                total: 190.0,
              ),
            ),
          ),
        ),
      );

      final layoutException = tester.takeException();
      if (layoutException != null) {
        fail('Student invoice rendered with an exception: $layoutException');
      }

      expect(find.text('TAX INVOICE'), findsOneWidget);
      expect(find.text('# INV-001'), findsOneWidget);
      expect(find.text('Math Class (Term 1)'), findsOneWidget);
      expect(find.text('SGD 190.00'), findsOneWidget);
    });
  });

  group('Axis responsive controls', () {
    testWidgets('control theme applies the Axis chip and input type system', (
      tester,
    ) async {
      late ChipThemeData chipTheme;
      late InputDecorationThemeData inputTheme;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AxisControlTheme(
              child: Builder(
                builder: (context) {
                  chipTheme = ChipTheme.of(context);
                  inputTheme = Theme.of(context).inputDecorationTheme;
                  return const Column(
                    children: [
                      FilterChip(
                        label: Text('JC1'),
                        selected: true,
                        onSelected: null,
                      ),
                      TextField(decoration: InputDecoration(hintText: 'Name')),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );

      expect(chipTheme.labelStyle?.fontFamily, 'Urbanist');
      expect(chipTheme.labelStyle?.fontSize, buttonLabel.fontSize);
      expect(chipTheme.labelStyle?.color, buttonLabel.color);
      expect(chipTheme.backgroundColor, axisControlSurfaceColor);
      expect(chipTheme.selectedColor, axisChipTheme.selectedColor);
      expect(chipTheme.side, axisControlBorderSide);
      expect(inputTheme.hintStyle?.fontFamily, 'Urbanist');
      expect(inputTheme.enabledBorder, isA<OutlineInputBorder>());
      expect(tester.takeException(), isNull);
    });

    testWidgets('billing actions stay in one horizontally scrollable row', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.binding.setSurfaceSize(const Size(420, 180));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InvoicingActionBar(
              controller: controller,
              actions: const [
                SizedBox(key: ValueKey('action-one'), width: 180, height: 48),
                SizedBox(key: ValueKey('action-two'), width: 180, height: 48),
                SizedBox(
                  key: ValueKey('action-three'),
                  width: 180,
                  height: 48,
                ),
              ],
            ),
          ),
        ),
      );

      final firstTop = tester.getTopLeft(
        find.byKey(const ValueKey('action-one')),
      );
      final secondTop = tester.getTopLeft(
        find.byKey(const ValueKey('action-two')),
      );
      final thirdTop = tester.getTopLeft(
        find.byKey(const ValueKey('action-three')),
      );
      expect(firstTop.dy, secondTop.dy);
      expect(secondTop.dy, thirdTop.dy);
      expect(controller.position.maxScrollExtent, greaterThan(0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('billing view dropdown selects teacher data without tabs', (
      tester,
    ) async {
      var selectedView = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AxisControlTheme(
              child: InvoicingViewSelector(
                value: selectedView,
                onChanged: (value) => selectedView = value,
              ),
            ),
          ),
        ),
      );

      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(AxisDropdownButton<int>), findsOneWidget);
      final dropdown = tester.widget<DropdownMenu<int>>(
        find.byType(DropdownMenu<int>),
      );
      expect(dropdown.textStyle, buttonLabel);
      await tester.tap(
        find.byKey(const ValueKey('billing-view-selector')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Teachers').last);
      await tester.pumpAndSettle();

      expect(selectedView, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('billing table fills all space below its header', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(700, 320));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InvoicingScrollableViewport(
              header: const SizedBox(height: 120),
              table: const ColoredBox(color: Colors.purple),
            ),
          ),
        ),
      );

      final tableFinder = find.byKey(
        const ValueKey('invoicing-table-viewport'),
      );
      expect(tester.getTopLeft(tableFinder).dy, 120);
      expect(tester.getSize(tableFinder).height, 200);
      expect(tester.takeException(), isNull);
    });

    testWidgets('billing option controls remain on one horizontal row', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(420, 140));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: InvoicingControlRow(
              children: [
                SizedBox(key: ValueKey('grouping'), width: 180, height: 48),
                SizedBox(key: ValueKey('date-range'), width: 240, height: 48),
                SizedBox(key: ValueKey('manual'), width: 220, height: 48),
              ],
            ),
          ),
        ),
      );

      final grouping = tester.getTopLeft(
        find.byKey(const ValueKey('grouping')),
      );
      final dateRange = tester.getTopLeft(
        find.byKey(const ValueKey('date-range')),
      );
      final manual = tester.getTopLeft(find.byKey(const ValueKey('manual')));
      expect(grouping.dy, dateRange.dy);
      expect(dateRange.dy, manual.dy);
      expect(tester.takeException(), isNull);
    });
  });
}
