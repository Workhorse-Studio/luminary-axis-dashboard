import 'package:flutter_test/flutter_test.dart';
import 'package:axis_dashboard/main.dart';

void main() {
  group('Schemas Tests', () {
    test('InvoiceStatus round-trips the archived status', () {
      expect(InvoiceStatus.fromJson('archived'), InvoiceStatus.archived);
      expect(InvoiceStatus.archived.name, 'archived');
      expect(InvoiceStatus.archived.label, 'Archived');
      expect(InvoiceStatus.archived.isArchived, isTrue);
      for (final status in InvoiceStatus.values) {
        if (status == InvoiceStatus.archived) continue;
        expect(status.isArchived, isFalse, reason: '${status.name}');
      }
    });

    test('an archived invoice survives a JSON round trip', () {
      final invoice = StudentInvoiceData(
        invoiceDateFormatted: '01-09-2026',
        address: '1 Test Street',
        amtPayable: 190,
        dueDateFormatted: '08-09-2026',
        entries: const <InvoiceEntry>[],
        invoiceId: 'ARCH01',
        parentName: 'Parent Tan',
        studentName: 'Alice Tan',
        invoiceStatus: InvoiceStatus.archived,
        terms: '2026 T3',
      );

      final restored = StudentInvoiceData.fromJson(
        invoice.toJson()..['invoiceStatus'] = 'archived',
      );
      expect(restored.invoiceStatus, InvoiceStatus.archived);
      expect(restored.invoiceStatus.isArchived, isTrue);
    });

    test('StudentInvoiceData fromJson/toJson', () {
      final json = {
        'invoiceType': 'student',
        'invoiceId': 'INV123',
        'amtPayable': 190.0,
        'remarks': 'Needs invoice split by class',
        'parentName': 'John Doe',
        'studentName': 'Jane Doe',
        'address': '123 Street',
        'invoiceDateFormatted': '01-01-2023',
        'terms': 'Term 1',
        'dueDateFormatted': '08-01-2023',
        'invoiceStatus': 'pendingPayment',
        'entries': [
          {
            'amt': 190.0,
            'desc': 'Class A',
            'qty': 2,
            'rate': 95.0,
          },
        ],
      };

      final data = StudentInvoiceData.fromJson(json);
      expect(data.invoiceId, 'INV123');
      expect(data.amtPayable, 190.0);
      expect(data.remarks, 'Needs invoice split by class');
      expect(data.invoiceStatus, InvoiceStatus.pendingPayment);
      expect(data.entries.length, 1);
      expect(data.entries[0].desc, 'Class A');

      final backToJson = data.toJson();
      expect(backToJson['invoiceId'], 'INV123');
      expect(backToJson['remarks'], 'Needs invoice split by class');
      expect(backToJson['invoiceStatus'], 'pendingPayment');
      expect(((backToJson['entries'] as List)[0] as Map)['rate'], 95.0);
    });

    test('StudentInvoiceData defaults remarks when missing', () {
      final json = {
        'invoiceType': 'student',
        'invoiceId': 'INV123',
        'amtPayable': 190.0,
        'parentName': 'John Doe',
        'studentName': 'Jane Doe',
        'address': '123 Street',
        'invoiceDateFormatted': '01-01-2023',
        'terms': 'Term 1',
        'dueDateFormatted': '08-01-2023',
        'invoiceStatus': 'pendingPayment',
        'entries': [
          {
            'amt': 190.0,
            'desc': 'Class A',
            'qty': 2,
            'rate': 95.0,
          },
        ],
      };

      final data = StudentInvoiceData.fromJson(json);
      expect(data.remarks, '');
    });

    test('TeacherInvoiceData fromJson/toJson', () {
      final json = {
        'invoiceType': 'teacher',
        'invoiceId': 'T-INV456',
        'amtDue': 500.0,
        'teacherName': 'Teacher Smith',
        'adminName': 'Admin User',
        'address': '456 Avenue',
        'invoiceDateFormatted': '01-02-2023',
        'invoiceStatus': 'paymentReceived',
        'terms': 'Term 2',
        'paidDateFormatted': '05-02-2023',
        'entries': [
          {
            'amt': 500.0,
            'desc': 'Teaching Hours',
            'qty': 20,
            'rate': 25.0,
          },
        ],
      };

      final data = TeacherInvoiceData.fromJson(json);
      expect(data.invoiceId, 'T-INV456');
      expect(data.amtDue, 500.0);
      expect(data.invoiceStatus, InvoiceStatus.paymentReceived);
      expect(data.entries.length, 1);

      final backToJson = data.toJson();
      expect(backToJson['invoiceId'], 'T-INV456');
      expect(backToJson['invoiceStatus'], 'paymentReceived');
    });

    test('TermData fromJson/toJson', () {
      final json = {
        'termName': 'Spring 2023',
        'termStartDate': 1672531200000,
        'termEndDate': 1680220800000,
      };

      final data = TermData.fromJson(json);
      expect(data.termName, 'Spring 2023');
      expect(data.hasEndDateSet, isTrue);

      final backToJson = data.toJson();
      expect(backToJson['termName'], 'Spring 2023');
    });

    test('StudentData fromJson/toJson', () {
      final json = {
        'role': 'student',
        'name': 'Jane Doe',
        'email': 'jane@example.com',
        'invoiceIds': ['INV001', null],
        'studentContactNo': '12345678',
        'parentName': 'John Doe',
        'parentContactNo': '87654321',
        'address': 'Test Address',
        'postalCode': '123456',
        'school': 'Test School',
        'subjectCombi': 'Science',
        'level': 'JC1',
        'withdrawn': {'ClassA': false},
        'onboardedAt': 1785542400000,
      };

      final data = StudentData.fromJson(json);
      expect(data.name, 'Jane Doe');
      expect(data.invoiceIds.length, 2);
      expect(data.withdrawn['ClassA'], isFalse);
      expect(data.onboardedAt, 1785542400000);
      expect(data.level, StudentLevel.jc1);

      final backToJson = data.toJson();
      expect(backToJson['name'], 'Jane Doe');
      expect((backToJson['invoiceIds'] as List).length, 2);
      expect(backToJson['onboardedAt'], 1785542400000);
      expect(backToJson['level'], 'JC1');
    });

    test('StudentLevel accepts canonical values and legacy aliases', () {
      expect(StudentLevel.parse('Secondary 4'), StudentLevel.secondary4);
      expect(StudentLevel.parse('sec 3'), StudentLevel.secondary3);
      expect(StudentLevel.parse('JC1'), StudentLevel.jc1);
      expect(StudentLevel.parse('j2'), StudentLevel.jc2);
      expect(StudentLevel.parse('IB5'), StudentLevel.ib5);
      expect(StudentLevel.parse('IB6'), StudentLevel.ib6);
      expect(() => StudentLevel.parse('Primary 6'), throwsFormatException);
    });

    test('StudentLevel applies secondary and multi-subject session rates', () {
      expect(StudentLevel.secondary2.sessionRateForClassIndex(0), 80.0);
      expect(StudentLevel.secondary2.sessionRateForClassIndex(1), 80.0);
      expect(StudentLevel.secondary2.sessionRateForClassIndex(2), 40.0);
      expect(StudentLevel.jc1.sessionRateForClassIndex(0), 95.0);
      expect(StudentLevel.jc1.sessionRateForClassIndex(2), 47.5);
    });

    test('pending onboarding data validates and normalizes current fields', () {
      const submission = OnboardingStudentData(
        studentContactNo: ' 81234567 ',
        studentName: ' Alicia Tan ',
        parentContactNo: ' 98765432 ',
        parentName: ' Grace Tan ',
        email: ' billing@example.com ',
        address: ' 1 Test Street ',
        postalCode: ' 123456 ',
        school: ' Axis Secondary ',
        subjectCombi: ' PCME ',
        level: StudentLevel.jc1,
        referralCode: ' FRIEND-42 ',
        classes: ['math', 'math'],
      );

      expect(submission.validationError, isNull);
      expect(submission.toJson(), {
        'studentName': 'Alicia Tan',
        'studentContactNo': '81234567',
        'parentName': 'Grace Tan',
        'email': 'billing@example.com',
        'parentContactNo': '98765432',
        'address': '1 Test Street',
        'school': 'Axis Secondary',
        'postalCode': '123456',
        'subjectCombi': 'PCME',
        'level': 'JC1',
        'referralCode': 'FRIEND-42',
        'classes': ['math'],
      });
    });

    test('pending onboarding data rejects missing current profile fields', () {
      const submission = OnboardingStudentData(
        studentContactNo: '81234567',
        studentName: 'Alicia Tan',
        parentContactNo: '98765432',
        parentName: 'Grace Tan',
        email: '',
        address: '1 Test Street',
        postalCode: '123456',
        school: 'Axis Secondary',
        subjectCombi: 'PCME',
        level: StudentLevel.jc1,
        classes: ['math'],
      );

      expect(
        submission.validationError,
        "Enter the student's invoicing email.",
      );
    });

    test('pending onboarding filters match both class and level', () {
      const student = OnboardingStudentData(
        studentContactNo: '81234567',
        studentName: 'Student',
        parentContactNo: '87654321',
        parentName: 'Parent',
        email: 'student@example.com',
        address: 'Address',
        postalCode: '123456',
        school: 'School',
        subjectCombi: 'PCME',
        level: StudentLevel.jc1,
        classes: ['math', 'physics'],
      );

      expect(
        pendingOnboardingEntryMatchesFilters(
          student: student,
          classTemplateId: 'math',
          classFilters: {'math'},
          levelFilters: {StudentLevel.jc1},
        ),
        isTrue,
      );
      expect(
        pendingOnboardingEntryMatchesFilters(
          student: student,
          classTemplateId: 'physics',
          classFilters: {'math'},
          levelFilters: const {},
        ),
        isFalse,
      );
      expect(
        pendingOnboardingEntryMatchesFilters(
          student: student,
          classTemplateId: 'math',
          classFilters: const {},
          levelFilters: {StudentLevel.ib5},
        ),
        isFalse,
      );
    });

    test('ClassData supports multi-session attendance keys', () {
      final json = {
        'name': 'Class 101',
        'students': ['s1', 's2'],
        'templateReference': 'tpl-1',
        'attendance': {
          '14-5-2026': {
            's1': 'presentOnline',
            's2': 'absent',
          },
          '14-5-2026__s002': {
            's1': 'presentPhysical',
            's2': 'presentRecording',
          },
        },
      };

      final data = ClassData.fromJson(json);
      expect(
        data.attendance['14-5-2026']!['s1'],
        AttendanceType.presentOnline,
      );
      expect(
        data.attendance['14-5-2026__s002']!['s2'],
        AttendanceType.presentRecording,
      );

      final backToJson = data.toJson();
      final attendance = backToJson['attendance'] as Map;
      expect(attendance.containsKey('14-5-2026__s002'), isTrue);
      expect(
        (attendance['14-5-2026__s002'] as Map)['s1'],
        'presentPhysical',
      );
    });

    test('ArchivedAttendanceSheet preserves session-key attendance', () {
      final sheet = ArchivedAttendanceSheet(
        timestamp: '14-5-2026 09:00:00',
        attendance: {
          '14-5-2026__s001': {
            's1': AttendanceType.presentPhysical,
          },
          '14-5-2026__s002': {
            's1': AttendanceType.absent,
          },
        },
      );

      final json = sheet.toJson();
      final reparsed = ArchivedAttendanceSheet.fromJson({
        'timestamp': json['timestamp'],
        'attendance': {
          '14-5-2026__s001': {'s1': 'presentPhysical'},
          '14-5-2026__s002': {'s1': 'absent'},
        },
      });
      expect(
        reparsed.attendance['14-5-2026__s001']!['s1'],
        AttendanceType.presentPhysical,
      );
      expect(
        reparsed.attendance['14-5-2026__s002']!['s1'],
        AttendanceType.absent,
      );
    });
  });
}
