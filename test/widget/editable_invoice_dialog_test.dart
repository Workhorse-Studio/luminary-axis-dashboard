import 'package:axis_dashboard/main.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'student invoice edits across fields persist before the dialog closes',
    (tester) async {
      tester.view.physicalSize = const Size(2000, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      // The test font's wide glyphs overflow the letterhead row; anything
      // else, such as the table failing to lay out its edit fields, fails.
      final layoutErrors = <FlutterErrorDetails>[];
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (!details.exceptionAsString().contains('overflowed')) {
          layoutErrors.add(details);
        }
      };
      addTearDown(() => FlutterError.onError = previousOnError);

      final database = FakeFirebaseFirestore();
      final reference = database.collection('invoices').doc('INV-EDIT');
      final invoice = StudentInvoiceData(
        invoiceDateFormatted: '01-01-2026',
        address: '123 Test St',
        amtPayable: 190.0,
        dueDateFormatted: '08-01-2026',
        entries: [(amt: 190.0, desc: 'Math Class', qty: 2, rate: 95.0)],
        invoiceId: 'INV-EDIT',
        parentName: 'Parent Name',
        studentName: 'Student Name',
        invoiceStatus: InvoiceStatus.pendingBilling,
        terms: 'Term 1',
      );
      await tester.runAsync(() => reference.set(invoice.toJson()));

      var dialogClosed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  await showDialog<void>(
                    context: context,
                    builder: (_) => EditableInvoiceDialog(
                      studentInvoiceData: invoice,
                      invoiceReference: reference,
                    ),
                  );
                  dialogClosed = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(layoutErrors, isEmpty);

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Physics Class');
      await tester.pump();
      await tester.enterText(fields.at(1), '3');
      await tester.pump();
      await tester.enterText(fields.at(2), '100');
      await tester.pump();

      // The row keeps its fields, so typing does not drop focus.
      expect(find.byType(TextField), findsNWidgets(3));
      // Editing must not mutate the invoice the page holds.
      expect(invoice.entries.single.desc, 'Math Class');

      // Dismiss the dialog before the debounced save fires.
      await tester.runAsync(() async {
        await tester.binding.handlePopRoute();
        for (var i = 0; i < 20 && !dialogClosed; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(dialogClosed, isTrue);

      final saved = (await tester.runAsync(reference.get))!.data()!;
      expect(saved['entries'], [
        {'amt': 300.0, 'desc': 'Physics Class', 'qty': 3, 'rate': 100.0},
      ]);
      expect(saved['amtPayable'], 300.0);
      expect(layoutErrors, isEmpty);
    },
  );
}
