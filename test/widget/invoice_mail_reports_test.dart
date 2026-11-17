import 'dart:convert';

import 'package:axis_dashboard/main.dart';
import 'package:axis_invoice_document/axis_invoice_document.dart' as doc;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<FakeFirebaseFirestore> seedJob() async {
  final database = FakeFirebaseFirestore();
  final job = database.collection('invoiceMailJobs').doc('job-report-1');
  await job.set(<String, Object?>{
    'kind': 'student',
    'period': 'October 2026',
    'status': 'completedWithIssues',
    'createdAt': Timestamp.fromDate(DateTime.utc(2026, 10, 5, 12)),
    'finishedAt': Timestamp.fromDate(DateTime.utc(2026, 10, 5, 12, 20)),
    'createdBy': <String, Object?>{'uid': 'a', 'email': 'admin@example.com'},
    'plannedCount': 3,
    'plannedTotal': 2850.0,
    'counts': <String, Object?>{'sent': 1, 'failed': 1, 'needsReview': 1},
  });
  Map<String, Object?> item(
    String id,
    int order,
    String status, [
    Map<String, Object?> extra = const {},
  ]) => <String, Object?>{
    'invoiceId': id,
    'order': order,
    'recipientName': 'Student $id',
    'recipientEmail': '$id@example.com',
    'amount': 950,
    'status': status,
    ...extra,
  };
  await job.collection('items').doc('inv0').set(item('inv0', 0, 'sent'));
  await job
      .collection('items')
      .doc('inv1')
      .set(
        item('inv1', 1, 'failed', <String, Object?>{
          'error': <String, Object?>{
            'message': 'The mail server refused this email (550): no such user',
            'retryable': false,
          },
        }),
      );
  await job
      .collection('items')
      .doc('inv2')
      .set(
        item('inv2', 2, 'needsReview', <String, Object?>{
          'error': <String, Object?>{
            'message': 'It may or may not have reached the recipient.',
          },
        }),
      );
  return database;
}

void main() {
  tearDown(resetFirestoreOverride);

  testWidgets('a report lists every invoice with its status and errors', (
    tester,
  ) async {
    overrideFirestoreForTesting(await seedJob());
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: InvoiceMailJobReport(jobId: 'job-report-1')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Student invoices · October 2026'), findsOneWidget);
    expect(find.text('Finished with issues'), findsOneWidget);
    expect(find.textContaining('1 of 3 sent'), findsOneWidget);
    expect(find.text('Sent'), findsOneWidget);
    expect(find.text('Failed'), findsOneWidget);
    expect(find.text('Needs review'), findsOneWidget);
    expect(find.textContaining('no such user'), findsOneWidget);
    // Only the uncertain invoice can be resolved, and only it and the
    // failure offer debug information.
    expect(
      find.byKey(const ValueKey('mail-item-mark-sent-inv2')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mail-item-requeue-inv2')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('mail-item-mark-sent-inv1')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('mail-item-copy-inv1')), findsOneWidget);
    expect(find.byKey(const ValueKey('mail-item-copy-inv0')), findsNothing);
    // A finished job offers neither cancel nor resume.
    expect(find.byKey(const ValueKey('mail-job-cancel')), findsNothing);
    expect(find.byKey(const ValueKey('mail-job-resume')), findsNothing);

    await tester.tap(find.text('Problems'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mail-item-inv0')), findsNothing);
    expect(find.byKey(const ValueKey('mail-item-inv1')), findsOneWidget);
  });

  testWidgets('a stalled running job offers resume and explains why', (
    tester,
  ) async {
    final database = await seedJob();
    await database.collection('invoiceMailJobs').doc('job-report-1').update(
      <String, Object?>{
        'status': 'running',
        'launch': <String, Object?>{'execution': 'e1'},
        'lease': <String, Object?>{
          'holder': 'e1#0',
          'expiresAt': Timestamp.fromDate(
            DateTime.now().subtract(const Duration(minutes: 1)),
          ),
        },
      },
    );
    overrideFirestoreForTesting(database);
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: InvoiceMailJobReport(jobId: 'job-report-1')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mail-job-resume')), findsOneWidget);
    expect(find.textContaining('stopped responding'), findsOneWidget);
  });

  test('debug info carries the job, item, trace and a logs link', () {
    final text = buildInvoiceMailDebugInfo(
      jobId: 'job-report-1',
      job: <String, Object?>{
        'status': 'running',
        'createdAt': Timestamp.fromDate(DateTime.utc(2026, 10, 5)),
        'secretUnrelated': 'x',
      },
      item: <String, Object?>{'invoiceId': 'inv1', 'status': 'failed'},
      trace: <String, Object?>{
        'events': <Object?>[
          <String, Object?>{
            'stage': 'smtp',
            'message': 'refused',
            'at': Timestamp.fromDate(DateTime.utc(2026, 10, 5)),
          },
        ],
      },
    );
    final json = jsonDecode(text) as Map<String, Object?>;
    expect(json['invoiceId'], 'inv1');
    expect((json['job']! as Map)['createdAt'], '2026-10-05T00:00:00.000Z');
    expect((json['job']! as Map).containsKey('secretUnrelated'), isFalse);
    expect((json['trace']! as List).single, containsPair('message', 'refused'));
    expect(json['logs'], contains('jsonPayload.invoiceId'));
  });

  test('browser values fingerprint the same as the server reads them', () {
    // The browser stores whole numbers as ints and dates as Timestamps;
    // the server reads doubles and DateTimes.
    Map<String, Object?> invoice({
      required Object amount,
      required Object issuedAt,
    }) => <String, Object?>{
      'invoiceId': 'inv1',
      'invoiceDateFormatted': '03-10-2026',
      'dueDateFormatted': '10-10-2026',
      'terms': '2026 T4',
      'parentName': 'P',
      'studentName': 'S',
      'amtPayable': amount,
      'invoiceStatus': 'pendingPayment',
      'issuedAt': issuedAt,
      'entries': <Object?>[
        <String, Object?>{
          'desc': 'Maths',
          'qty': 10,
          'rate': 95,
          'amt': amount,
        },
      ],
    };
    String hash(Map<String, Object?> json) => doc.invoiceContentHash(
      doc.StudentInvoiceDocument.fromJson(json),
      state: doc.InvoiceSendState.fromJson(json),
      recipientEmail: 'p@example.com',
    );
    final browser = invoice(
      amount: 950,
      issuedAt: Timestamp.fromDate(DateTime.utc(2026, 10, 5)),
    );
    final server = invoice(amount: 950.0, issuedAt: DateTime.utc(2026, 10, 5));
    expect(hash(browser), hash(server));
    expect(doc.InvoiceSendState.fromJson(browser).issued, isTrue);
  });

  test('an unsent invoice is previewed with its first-send due date', () {
    final sent = <String, Object?>{
      'dueDateFormatted': '10-10-2026',
      'issueCount': 1,
    };
    final unsent = <String, Object?>{
      'dueDateFormatted': '10-10-2026',
      'issueCount': 0,
    };
    final now = DateTime.utc(2026, 10, 6, 4); // noon in Singapore
    expect(
      invoiceAsEmailedNow(sent, now: now)['dueDateFormatted'],
      '10-10-2026',
    );
    expect(
      invoiceAsEmailedNow(unsent, now: now)['dueDateFormatted'],
      '13-10-2026',
    );
  });
}
