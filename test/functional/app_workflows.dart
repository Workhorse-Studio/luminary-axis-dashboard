import 'package:axis_dashboard/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:firebase_auth_mocks/firebase_auth_mocks.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main({bool useIntegrationBinding = true}) {
  if (useIntegrationBinding) {
    IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  } else {
    TestWidgetsFlutterBinding.ensureInitialized();
  }

  late FakeFirebaseFirestore db;
  var armInitialized = false;

  setUp(() {
    db = FakeFirebaseFirestore();
    overrideFirestoreForTesting(db);
    overrideAuthForTesting(
      MockFirebaseAuth(
        mockUser: MockUser(
          uid: 'admin-1',
          email: 'admin@example.com',
          customClaim: const {'role': 'admin'},
        ),
        signedIn: true,
      ),
    );
    role = 'admin';
    isAdmin = true;
    if (!armInitialized) {
      initializeArmClient();
      armInitialized = true;
    }
    studentAttendanceStore.markStale();
  });

  tearDown(() {
    resetFirestoreOverride();
    resetAuthOverride();
  });

  group('student lifecycle workflow', () {
    testWidgets(
      'onboarding rejects incomplete input then persists every field correctly',
      (tester) async {
        void expectNoRenderingErrors(String stage) {
          final error = tester.takeException();
          if (error != null) {
            fail('$stage rendered with an exception: $error');
          }
        }

        tester.view.physicalSize = const Size(1440, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await db.collection('templates').doc('math-hl').set({
          'className': 'HL Mathematics',
        });
        await db.collection('users').doc('teacher-1').set({
          ..._teacherJson,
          'name': 'Ms Lim',
        });

        await tester.pumpWidget(
          const MaterialApp(home: OnboardingPage()),
        );
        await tester.pumpAndSettle();
        expectNoRenderingErrors('Initial onboarding form');

        await tester.ensureVisible(find.text('Submit'));
        await tester.tap(find.text('Submit'));
        await tester.pump();
        expectNoRenderingErrors('Validation feedback');
        expect(
          find.text(
            'Select the student level.',
          ),
          findsOneWidget,
        );
        expect(
          (await db
                  .collection('global')
                  .doc('state')
                  .collection('pendingOnboarding')
                  .get())
              .docs,
          isEmpty,
        );

        final fields = find.byType(TextField);
        final values = <String>[
          'Alicia Tan',
          '81234567',
          'billing@example.com',
          'Axis Secondary',
          'Grace Tan',
          '98765432',
          '1 Test Street',
          '123456',
          'Physics, Math',
          'FRIEND-42',
        ];
        expect(fields, findsNWidgets(values.length));
        for (var i = 0; i < values.length; i++) {
          await tester.enterText(fields.at(i), values[i]);
        }
        // Model the time a person needs to complete the form and let the
        // validation snackbar clear before they press Submit again.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('onboarding-student-level')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('JC1').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Checkbox).first);
        await tester.pump();
        expectNoRenderingErrors('Class selection');
        final onboardingState = tester.state<OnboardingPageState>(
          find.byType(OnboardingPage),
        );
        expect(onboardingState.selections, hasLength(1));
        await tester.ensureVisible(find.text('Submit'));
        await tester.tap(find.text('Submit'));
        await tester.pumpAndSettle();
        expectNoRenderingErrors('Successful submission feedback');
        final pending = await db
            .collection('global')
            .doc('state')
            .collection('pendingOnboarding')
            .get();
        expect(pending.docs, hasLength(1));
        expect(
          pending.docs.single.data(),
          containsPair('studentName', 'Alicia Tan'),
        );
        expect(
          pending.docs.single.data(),
          containsPair('parentName', 'Grace Tan'),
        );
        expect(
          pending.docs.single.data(),
          containsPair('parentContactNo', '98765432'),
        );
        expect(
          pending.docs.single.data(),
          containsPair('classes', ['math-hl']),
        );
        expect(pending.docs.single.data(), containsPair('level', 'JC1'));
        expect(
          pending.docs.single.data(),
          containsPair('referralCode', 'FRIEND-42'),
        );
        expect(
          OnboardingStudentData.fromJson(
            pending.docs.single.data(),
          ).validationError,
          isNull,
        );
      },
    );

    test(
      'approved onboarding is idempotent for the same person and email',
      () async {
        await _seedGlobalState(db);
        const form = OnboardingStudentData(
          level: StudentLevel.jc1,
          studentContactNo: '81234567',
          studentName: 'Alicia Tan',
          parentContactNo: '98765432',
          parentName: 'Grace Tan',
          email: 'billing@example.com',
          address: '1 Test Street',
          postalCode: '123456',
          school: 'Axis Secondary',
          subjectCombi: 'Physics, Math',
          referralCode: 'FRIEND-42',
          classes: ['math-hl'],
        );

        final onboardingTime = DateTime(2026, 5, 14, 10, 30);
        final firstId = await onboardStudent(
          form,
          onboardingTime: onboardingTime,
        );
        final secondId = await onboardStudent(
          form,
          onboardingTime: DateTime(2026, 6, 1),
        );

        expect(secondId, firstId);
        final students = await db
            .collection('users')
            .where('role', isEqualTo: 'student')
            .get();
        expect(students.docs, hasLength(1));
        final student = StudentData.fromJson(students.docs.single.data());
        expect(student.invoiceIds, [null, null]);
        expect(student.referralCode, 'FRIEND-42');
        expect(student.registrationFeeInvoiced, isFalse);
        expect(student.onboardedAt, onboardingTime.millisecondsSinceEpoch);
      },
    );

    test(
      'registration updates roster and current allocation, withdrawal preserves history',
      () async {
        await _seedGlobalState(db);
        await db.collection('users').doc('student-1').set(_studentJson());
        await db.collection('classes').doc('class-1').set(_classJson());

        await registerStudentForClass(
          studentId: 'student-1',
          classId: 'class-1',
          initialSessionsCount: 7,
          effectiveAt: DateTime(2026, 8, 10),
        );

        final registeredStudent =
            (await db.collection('users').doc('student-1').get()).data()!;
        final registeredClass =
            (await db.collection('classes').doc('class-1').get()).data()!;
        final allocation =
            (await db
                    .collection('global')
                    .doc('state')
                    .collection('allocations')
                    .doc('Term 2')
                    .get())
                .data()!;
        expect(
          registeredStudent['withdrawn'],
          containsPair('class-1', false),
        );
        expect(registeredClass['students'], ['student-1']);
        expect(allocation['class-1'], {'student-1': 7});

        final withdrawalAt = DateTime(2026, 8, 20);
        await withdrawStudentFromClass(
          studentId: 'student-1',
          classId: 'class-1',
          effectiveAt: withdrawalAt,
        );
        final withdrawnStudent =
            (await db.collection('users').doc('student-1').get()).data()!;
        expect(
          withdrawnStudent['withdrawn'],
          containsPair('class-1', true),
        );
        expect(
          (withdrawnStudent['withdrawalMetadata']['class-1']['effectiveAt']
                  as Timestamp)
              .toDate(),
          withdrawalAt,
        );
        expect(
          (await db.collection('classes').doc('class-1').get())
              .data()!['students'],
          ['student-1'],
          reason: 'historical reports require the roster entry to remain',
        );
      },
    );
  });

  group('attendance to invoice workflow', () {
    test(
      'multiple same-day sessions produce one invoice and reruns are idempotent',
      () async {
        await _seedGlobalState(db, oneTerm: true);
        await db.collection('users').doc('student-1').set(_studentJson());
        await db
            .collection('classes')
            .doc('class-1')
            .set(
              _classJson(
                students: ['student-1'],
                attendance: {
                  '14-5-2026__s001': {'student-1': 'presentPhysical'},
                  '14-5-2026__s002': {'student-1': 'presentOnline'},
                  '21-5-2026__s001': {'student-1': 'absent'},
                },
              ),
            );
        await db
            .collection('global')
            .doc('state')
            .collection('allocations')
            .doc('Term 1')
            .set({
              'class-1': {'student-1': 2},
            });

        final classes = GenericCache(
          (id) => db.collection('classes').doc(id).get(),
        );
        final students = GenericCache(
          (id) => db.collection('users').doc(id).get(),
        );
        await classes.initAll(collection: db.collection('classes'));
        await students.initAll(
          query: db.collection('users').where('role', isEqualTo: 'student'),
        );
        final state = GlobalState.fromJson(
          (await db.collection('global').doc('state').get()).data()!,
        );
        final store = StudentAttendanceStore();

        expect(
          await store.run(
            globalState: state,
            classesCache: classes,
            studentCache: students,
          ),
          1,
        );
        expect(store.sessionsPerTerm.single['student-1']!['class-1'], 2);
        expect(
          store.termReports.single['student-1']!['class-1'],
          ['14-5 S1', '14-5 S2', 'X'],
        );
        final invoice = store.invoicesData.single['student-1']!.single;
        final classEntry = invoice.entries.singleWhere(
          (entry) => entry.desc == 'HL Mathematics',
        );
        final registrationEntries = invoice.entries
            .where(
              (entry) =>
                  entry.desc ==
                  StudentAttendanceStore.registrationFeeDescription,
            )
            .toList();
        expect(classEntry.qty, 2);
        expect(classEntry.amt, 190);
        expect(registrationEntries, hasLength(1));
        expect(registrationEntries.single, (
          desc: StudentAttendanceStore.registrationFeeDescription,
          qty: 1,
          rate: 50.0,
          amt: 50.0,
        ));
        expect(invoice.amtPayable, 240);

        expect(
          await store.run(
            globalState: state,
            classesCache: classes,
            studentCache: students,
          ),
          0,
          reason: 'unchanged attendance must not create a replacement invoice',
        );
        expect(
          (await db
                  .collection('global')
                  .doc('archives')
                  .collection('invoices')
                  .get())
              .docs,
          hasLength(1),
        );
      },
    );

    test('reconciliation keeps an invoice an admin edited by hand', () async {
      await _seedGlobalState(db, oneTerm: true);
      await db.collection('users').doc('student-1').set(_studentJson());
      await db
          .collection('classes')
          .doc('class-1')
          .set(_classJson(students: ['student-1'], attendance: {}));
      final allocation = db
          .collection('global')
          .doc('state')
          .collection('allocations')
          .doc('Term 1');
      await allocation.set({
        'class-1': {'student-1': 2},
      });

      final classes = GenericCache(
        (id) => db.collection('classes').doc(id).get(),
      );
      final students = GenericCache(
        (id) => db.collection('users').doc(id).get(),
      );
      await classes.initAll(collection: db.collection('classes'));
      await students.initAll(
        query: db.collection('users').where('role', isEqualTo: 'student'),
      );
      final state = GlobalState.fromJson(
        (await db.collection('global').doc('state').get()).data()!,
      );
      final store = StudentAttendanceStore();
      await store.run(
        globalState: state,
        classesCache: classes,
        studentCache: students,
      );
      final invoiceId =
          store.invoicesData.single['student-1']!.single.invoiceId;
      final invoice = db
          .collection('global')
          .doc('archives')
          .collection('invoices')
          .doc(invoiceId);
      const editedEntries = [
        {'amt': 60.0, 'desc': 'Adjusted lessons', 'qty': 1, 'rate': 60.0},
      ];
      await updateDraftInvoice(invoice, <String, Object?>{
        'entries': editedEntries,
        'amtPayable': 60.0,
        invoiceManuallyEditedAtField: FieldValue.serverTimestamp(),
      });

      // A later allocation change would normally rewrite the draft.
      await allocation.set({
        'class-1': {'student-1': 5},
      });
      await students.initAll(
        query: db.collection('users').where('role', isEqualTo: 'student'),
        force: true,
      );

      expect(
        await store.run(
          globalState: state,
          classesCache: classes,
          studentCache: students,
        ),
        0,
      );
      final saved = (await invoice.get()).data()!;
      expect(saved['entries'], editedEntries);
      expect(saved['amtPayable'], 60.0);
      expect(invoiceWasManuallyEdited(saved), isTrue);
    });

    test(
      'an onboarded student without class allocations receives one registration invoice',
      () async {
        await _seedGlobalState(db, oneTerm: true);
        const form = OnboardingStudentData(
          level: StudentLevel.jc1,
          studentContactNo: '81234567',
          studentName: 'Alicia Tan',
          parentContactNo: '98765432',
          parentName: 'Grace Tan',
          email: 'billing@example.com',
          address: '1 Test Street',
          postalCode: '123456',
          school: 'Axis Secondary',
          subjectCombi: 'Physics, Math',
          referralCode: null,
          classes: [],
        );
        final studentId = await onboardStudent(
          form,
          onboardingTime: DateTime(2026, 5, 14),
        );
        final classes = GenericCache(
          (id) => db.collection('classes').doc(id).get(),
        );
        final students = GenericCache(
          (id) => db.collection('users').doc(id).get(),
        );
        await classes.initAll(collection: db.collection('classes'));
        await students.initAll(
          query: db.collection('users').where('role', isEqualTo: 'student'),
        );
        final state = GlobalState.fromJson(
          (await db.collection('global').doc('state').get()).data()!,
        );
        final store = StudentAttendanceStore();

        expect(
          await store.run(
            globalState: state,
            classesCache: classes,
            studentCache: students,
          ),
          1,
        );
        final invoice = store.invoicesData.single[studentId]!.single;
        expect(invoice.entries, [
          (
            desc: StudentAttendanceStore.registrationFeeDescription,
            qty: 1,
            rate: 50.0,
            amt: 50.0,
          ),
        ]);
        expect(invoice.amtPayable, 50);
        expect(
          StudentData.fromJson(
            (await db.collection('users').doc(studentId).get()).data()!,
          ).registrationFeeInvoiced,
          isTrue,
        );

        expect(
          await store.run(
            globalState: state,
            classesCache: classes,
            studentCache: students,
          ),
          0,
          reason:
              'a refresh must retain, rather than remove or duplicate, the fee',
        );
        expect(
          (await db
                  .collection('global')
                  .doc('archives')
                  .collection('invoices')
                  .get())
              .docs,
          hasLength(1),
        );
      },
    );

    test(
      'the registration fee appears only on the onboarding-term invoice',
      () async {
        await _seedGlobalState(db);
        await db
            .collection('users')
            .doc('student-1')
            .set(
              _studentJson(onboardedAt: DateTime(2026, 8, 1)),
            );
        await db
            .collection('classes')
            .doc('class-1')
            .set(_classJson(students: ['student-1']));
        for (final termName in ['Term 1', 'Term 2']) {
          await db
              .collection('global')
              .doc('state')
              .collection('allocations')
              .doc(termName)
              .set({
                'class-1': {'student-1': 1},
              });
        }
        final classes = GenericCache(
          (id) => db.collection('classes').doc(id).get(),
        );
        final students = GenericCache(
          (id) => db.collection('users').doc(id).get(),
        );
        await classes.initAll(collection: db.collection('classes'));
        await students.initAll(
          query: db.collection('users').where('role', isEqualTo: 'student'),
        );
        final state = GlobalState.fromJson(
          (await db.collection('global').doc('state').get()).data()!,
        );
        final store = StudentAttendanceStore();

        expect(
          await store.run(
            globalState: state,
            classesCache: classes,
            studentCache: students,
          ),
          2,
        );
        final firstTermInvoice = store.invoicesData[0]['student-1']!.single;
        final secondTermInvoice = store.invoicesData[1]['student-1']!.single;
        expect(
          firstTermInvoice.entries
              .where(
                (entry) =>
                    entry.desc ==
                    StudentAttendanceStore.registrationFeeDescription,
              )
              .length,
          0,
        );
        expect(firstTermInvoice.amtPayable, 95);
        expect(
          secondTermInvoice.entries.where(
            (entry) =>
                entry.desc == StudentAttendanceStore.registrationFeeDescription,
          ),
          hasLength(1),
        );
        expect(secondTermInvoice.amtPayable, 145);
        expect(
          StudentData.fromJson(
            (await db.collection('users').doc('student-1').get()).data()!,
          ).registrationFeeInvoiced,
          isTrue,
        );
      },
    );

    test(
      'refresh moves a legacy registration fee to the onboarding term',
      () async {
        await _seedGlobalState(db);
        final onboardedAt = DateTime(2026, 8, 1).millisecondsSinceEpoch;
        await db
            .collection('users')
            .doc('student-1')
            .set(
              _studentJson(
                  onboardedAt: DateTime.fromMillisecondsSinceEpoch(onboardedAt),
                )
                ..['invoiceIds'] = ['wrong-term-invoice', null]
                ..['registrationFeeInvoiced'] = true,
            );
        final wrongInvoice = StudentInvoiceData(
          invoiceDateFormatted: '01-08-2026',
          address: '1 Test Street',
          amtPayable: 50,
          dueDateFormatted: '08-08-2026',
          entries: const [
            (
              desc: StudentAttendanceStore.registrationFeeDescription,
              qty: 1,
              rate: 50,
              amt: 50,
            ),
          ],
          invoiceId: 'wrong-term-invoice',
          parentName: 'Grace Tan',
          studentName: 'Alicia Tan',
          invoiceStatus: InvoiceStatus.paymentReceived,
          terms: 'Term 1',
        );
        await db
            .collection('global')
            .doc('archives')
            .collection('invoices')
            .doc(wrongInvoice.invoiceId)
            .set(wrongInvoice.toJson());

        final classes = GenericCache(
          (id) => db.collection('classes').doc(id).get(),
        );
        final students = GenericCache(
          (id) => db.collection('users').doc(id).get(),
        );
        await classes.initAll(collection: db.collection('classes'));
        await students.initAll(
          query: db.collection('users').where('role', isEqualTo: 'student'),
        );
        final state = GlobalState.fromJson(
          (await db.collection('global').doc('state').get()).data()!,
        );
        final store = StudentAttendanceStore();

        expect(
          await store.run(
            globalState: state,
            classesCache: classes,
            studentCache: students,
          ),
          2,
        );

        final student = StudentData.fromJson(
          (await db.collection('users').doc('student-1').get()).data()!,
        );
        expect(student.invoiceIds[0], isNull);
        expect(student.invoiceIds[1], isNotNull);
        expect(store.invoicesData[0].containsKey('student-1'), isFalse);
        expect(
          store.invoicesData[1]['student-1']!.single.entries.single.desc,
          StudentAttendanceStore.registrationFeeDescription,
        );
        expect(
          (await db
                  .collection('global')
                  .doc('archives')
                  .collection('invoices')
                  .doc('wrong-term-invoice')
                  .get())
              .exists,
          isTrue,
          reason: 'Unlinked historical invoices remain archived for audit',
        );
      },
    );

    test(
      'sessions allocated on registration are billed on the term draft invoice',
      () async {
        await _seedGlobalState(db);
        final studentJson = _studentJson(onboardedAt: DateTime(2026, 8, 1))
          ..['invoiceIds'] = [null, 'registration-draft']
          ..['registrationFeeInvoiced'] = true;
        await db.collection('users').doc('student-1').set(studentJson);
        await db.collection('classes').doc('class-1').set(_classJson());
        final registrationDraft = StudentInvoiceData(
          invoiceDateFormatted: '01-08-2026',
          address: '1 Test Street',
          amtPayable: 50,
          dueDateFormatted: '08-08-2026',
          entries: const [
            (
              desc: StudentAttendanceStore.registrationFeeDescription,
              qty: 1,
              rate: 50,
              amt: 50,
            ),
          ],
          invoiceId: 'registration-draft',
          parentName: 'Grace Tan',
          studentName: 'Alicia Tan',
          invoiceStatus: InvoiceStatus.pendingBilling,
          terms: 'Term 2',
          lifecycle: InvoiceLifecycle.generated(
            status: InvoiceStatus.pendingBilling,
            isManual: false,
            generatedAt: DateTime(2026, 8, 1),
          ),
        );
        await db
            .collection('global')
            .doc('archives')
            .collection('invoices')
            .doc(registrationDraft.invoiceId)
            .set({...registrationDraft.toJson(), 'studentId': 'student-1'});

        await registerStudentForClass(
          studentId: 'student-1',
          classId: 'class-1',
          initialSessionsCount: 7,
          effectiveAt: DateTime(2026, 8, 10),
        );

        final classes = GenericCache(
          (id) => db.collection('classes').doc(id).get(),
        );
        final students = GenericCache(
          (id) => db.collection('users').doc(id).get(),
        );
        await classes.initAll(collection: db.collection('classes'));
        await students.initAll(
          query: db.collection('users').where('role', isEqualTo: 'student'),
        );
        final state = GlobalState.fromJson(
          (await db.collection('global').doc('state').get()).data()!,
        );
        final store = StudentAttendanceStore();

        expect(
          (await db
                  .collection('global')
                  .doc('state')
                  .collection('allocations')
                  .doc('Term 2')
                  .get())
              .data(),
          {
            'class-1': {'student-1': 7},
          },
        );
        expect(
          await store.run(
            globalState: state,
            classesCache: classes,
            studentCache: students,
          ),
          1,
        );
        final invoices = await db
            .collection('global')
            .doc('archives')
            .collection('invoices')
            .get();
        expect(invoices.docs, hasLength(1));
        final draft = StudentInvoiceData.fromJson(invoices.docs.single.data());
        expect(draft.invoiceId, 'registration-draft');
        expect(
          draft.entries,
          contains((desc: 'HL Mathematics', qty: 7, rate: 95.0, amt: 665.0)),
        );
        expect(
          await store.run(
            globalState: state,
            classesCache: classes,
            studentCache: students,
          ),
          0,
          reason: 'an unchanged allocation must not rewrite the draft again',
        );
      },
    );
  });

  group('destructive UI safeguards', () {
    testWidgets('confirmation cancel and continue return distinct decisions', (
      tester,
    ) async {
      Future<bool?> showConfirmation() => showDialog<bool>(
        context: tester.element(find.byType(Scaffold)),
        builder: (_) => const ConfirmationDialog(
          confirmationMsg: 'Delete this attendance session?',
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.expand())),
      );
      var result = showConfirmation();
      await tester.pumpAndSettle();
      final confirmationBuildException = tester.takeException();
      expect(confirmationBuildException, isNull);
      expect(find.text('Delete this attendance session?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await result, isFalse);

      result = showConfirmation();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(await result, isTrue);
    });
  });
}

Future<void> _seedGlobalState(
  FakeFirebaseFirestore db, {
  bool oneTerm = false,
}) async {
  final terms = [
    const TermData(
      termName: 'Term 1',
      termStartDate: 1735689600000,
      termEndDate: 1782863999000,
    ),
    if (!oneTerm)
      const TermData(
        termName: 'Term 2',
        termStartDate: 1782864000000,
        termEndDate: 1798761599000,
      ),
  ];
  await db
      .collection('global')
      .doc('state')
      .set(
        GlobalState(
          terms: terms,
          currentTermNum: terms.length - 1,
        ).toJson(),
      );
}

Map<String, Object?> _studentJson({DateTime? onboardedAt}) => StudentData(
  role: 'student',
  name: 'Alicia Tan',
  email: 'billing@example.com',
  invoiceIds: [null],
  studentContactNo: '81234567',
  parentContactNo: '98765432',
  parentName: 'Grace Tan',
  withdrawn: {},
  address: '1 Test Street',
  postalCode: '123456',
  school: 'Axis Secondary',
  subjectCombi: 'Physics, Math',
  onboardedAt: (onboardedAt ?? DateTime(2026, 5, 1)).millisecondsSinceEpoch,
).toJson();

Map<String, Object?> _classJson({
  List<String> students = const [],
  Map<String, Map<String, String>> attendance = const {},
}) => {
  'name': 'HL Mathematics',
  'students': students,
  'templateReference': 'math-hl',
  'attendance': attendance,
};

const Map<String, Object?> _teacherJson = {
  'role': 'teacher',
  'name': 'Teacher',
  'email': 'teacher@example.com',
  'classes': <String>[],
  'invoiceIds': <String, String>{},
  'offeredClassTemplates': <String>[],
};
