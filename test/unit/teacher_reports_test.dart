import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:axis_dashboard/main.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart' as pdf;
import 'package:pdf/widgets.dart' as pw;

import '../teacher_fixtures.dart';

void main() {
  final classes = {'c1': fixtureClass};
  final keys = {
    'c1': fixtureAttendance.keys.toList()..sort(compareAttendanceKeys),
  };
  StudentData student(String name, String level) =>
      StudentData.fromJson(fixtureStudent(name, level));
  final students = {
    's1': student('Sam Ng', 'JC1'),
    's2': student('Pat Ho', 'JC2'),
  };
  final allocations = {
    '2026 T4': TermAllocation(
      sessions: {
        'c1': {'s1': 10, 's2': 5},
      },
    ),
  };

  group('MonthKey', () {
    test('steps across a year and labels months', () {
      expect(monthsBetween(const MonthKey(2026, 11), const MonthKey(2027, 2)), [
        const MonthKey(2026, 11),
        const MonthKey(2026, 12),
        const MonthKey(2027, 1),
        const MonthKey(2027, 2),
      ]);
      expect(const MonthKey(2026, 10).label, 'Oct 2026');
      expect(const MonthKey(2026, 12).end, DateTime(2027, 1));
    });
  });

  group('teacher sessions by month', () {
    test('match the totals: presents before Nov 2026, the register after', () {
      final withNovember = ClassData(
        name: 'H2 Maths',
        studentIds: const ['s1', 's2'],
        templateReference: 't',
        attendance: {
          ...fixtureAttendance,
          '02-11-2026__s001': {'s1': presentPhysical, 's2': absent},
        },
      );
      final byMonth = teacherSessionsByMonth(
        sessionKeysByClass: {
          'c1': withNovember.attendance.keys.toList(),
        },
        classes: {'c1': withNovember},
        now: DateTime(2026, 12, 6),
      );
      expect(byMonth, {
        const MonthKey(2026, 10): 4,
        const MonthKey(2026, 11): 2,
      });
      final totals = teacherSessionTotals(
        sessionKeysByClass: {'c1': withNovember.attendance.keys.toList()},
        classes: {'c1': withNovember},
        globalState: fixtureState,
        termIndex: 0,
        priorSessionCount: 0,
        now: DateTime(2026, 12, 6),
      );
      expect(totals.allTime, byMonth.values.reduce((a, b) => a + b));
    });

    test('the overview lists every teacher, sorted, with a column per month '
        'to this month', () {
      final overview = buildTeacherOverview(
        staff: {
          't2': {
            'name': 'Bob Lee',
            'role': 'teacher',
            'email': 'b@x',
            'invoiceIds': <String, String>{},
            'offeredClassTemplates': <String>[],
            'classes': <String>[],
          },
          't1': {
            'name': 'Alice Tan',
            'role': 'teacher',
            'email': 'a@x',
            'invoiceIds': <String, String>{},
            'offeredClassTemplates': <String>[],
            'classes': ['c1'],
            'priorSessionCount': 3,
          },
        },
        classes: classes,
        assignmentsByClass: const {},
        globalState: fixtureState,
        termIndex: 0,
        now: DateTime(2026, 12, 6),
      );
      expect(overview.rows.map((r) => r.name), ['Alice Tan', 'Bob Lee']);
      final alice = overview.rows.first;
      expect(alice.classesTaught, 1);
      expect(alice.term, 4);
      expect(alice.allTime, 7);
      expect(alice.byMonth[const MonthKey(2026, 10)], 4);
      expect(overview.months, [
        const MonthKey(2026, 10),
        const MonthKey(2026, 11),
        const MonthKey(2026, 12),
      ]);
    });
  });

  group('session counts', () {
    test('initial and final counts bracket the range; taught counts '
        'presents', () {
      final rows = buildStudentSessionCounts(
        sessionKeysByClass: keys,
        classes: classes,
        students: students,
        globalState: fixtureState,
        allocationsByTerm: allocations,
        from: DateTime(2026, 10),
        toExclusive: DateTime(2027, 1),
      );
      expect(rows.map((r) => r.studentName), ['Pat Ho', 'Sam Ng']);
      final pat = rows.first, sam = rows.last;
      expect(
        (sam.initialCount, sam.finalCount, sam.sessionsTaught),
        (10, 7, 3),
      );
      expect((pat.initialCount, pat.finalCount, pat.sessionsTaught), (5, 4, 1));
      expect(sam.level, StudentLevel.jc1);
    });

    test('counts match the per-student functions across ranges and terms', () {
      // Two terms, so lessons in the other term must not count.
      final state = GlobalState(
        currentTermNum: 0,
        terms: [
          fixtureTerm('2026 T4', DateTime(2026, 10, 4), DateTime(2026, 10, 10)),
          fixtureTerm('2027 T1', DateTime(2026, 10, 10), DateTime(2027, 3, 1)),
        ],
      );
      final twoTerms = {
        ...allocations,
        '2027 T1': TermAllocation(
          sessions: {
            'c1': {'s1': 8, 's2': 6},
          },
        ),
      };
      final balances = sessionBalancesByTerm(
        classId: 'c1',
        classData: fixtureClass,
        globalState: state,
        allocationsByTerm: twoTerms,
      );
      for (final (from, to) in [
        (DateTime(2026, 10), DateTime(2026, 11)),
        (DateTime(2026, 10, 6), DateTime(2026, 10, 13)),
        (DateTime(2026, 10, 12), DateTime(2027, 1)),
      ]) {
        final rows = buildStudentSessionCounts(
          sessionKeysByClass: keys,
          classes: classes,
          students: students,
          globalState: state,
          allocationsByTerm: twoTerms,
          from: from,
          toExclusive: to,
        );
        for (final row in rows) {
          expect(
            row.initialCount,
            sessionsRemainingBefore(
              balances: balances,
              classData: fixtureClass,
              globalState: state,
              studentId: row.studentId,
              day: from,
            ),
            reason: '${row.studentId} from $from',
          );
          expect(
            row.finalCount,
            sessionsRemainingAfter(
              balances: balances,
              classData: fixtureClass,
              globalState: state,
              studentId: row.studentId,
              lastDay: to.subtract(const Duration(days: 1)),
            ),
            reason: '${row.studentId} to $to',
          );
        }
      }
    });

    test('a range starting mid-term starts from what was left', () {
      final rows = buildStudentSessionCounts(
        sessionKeysByClass: keys,
        classes: classes,
        students: students,
        globalState: fixtureState,
        allocationsByTerm: allocations,
        from: DateTime(2026, 10, 10),
        toExclusive: DateTime(2026, 11),
      );
      final sam = rows.firstWhere((r) => r.studentId == 's1');
      expect((sam.initialCount, sam.finalCount, sam.sessionsTaught), (8, 7, 1));
    });

    test('withdrawn students show only with records in the range', () {
      final withdrawn = {
        ...students,
        's2': StudentData.fromJson({
          ...fixtureStudent('Pat Ho', 'JC2'),
          'withdrawn': {'c1': true},
        }),
      };
      List<String> idsFor(DateTime from, DateTime to) => [
        for (final row in buildStudentSessionCounts(
          sessionKeysByClass: keys,
          classes: classes,
          students: withdrawn,
          globalState: fixtureState,
          allocationsByTerm: allocations,
          from: from,
          toExclusive: to,
        ))
          row.studentId,
      ];
      expect(idsFor(DateTime(2026, 10), DateTime(2026, 11)), ['s2', 's1']);
      expect(idsFor(DateTime(2026, 11), DateTime(2026, 12)), ['s1']);
    });
  });

  group('attendance sheet', () {
    final sheet = buildAttendanceSheet(
      sessionKeysByClass: keys,
      classes: classes,
      students: students,
      from: DateTime(2026, 10),
      toExclusive: DateTime(2026, 11),
    );

    test('merges a day\'s lessons into one column', () {
      expect(sheet.days, [DateTime(2026, 10, 5), DateTime(2026, 10, 12)]);
      final sam = sheet.rows.firstWhere((r) => r.studentId == 's1');
      final day = sam.cells[DateTime(2026, 10, 5)]!;
      expect(day.attended, 2);
      expect(day.text, '2');
      expect(day.status, presentPhysical);
      expect(sam.cells[DateTime(2026, 10, 12)]!.status, presentRecording);
    });

    test('absent is blank and red; online is yellow', () {
      final pat = sheet.rows.firstWhere((r) => r.studentId == 's2');
      final absentDay = pat.cells[DateTime(2026, 10, 5)]!;
      expect(absentDay.text, '');
      expect(absentDay.status, absent);
      expect(attendanceColorValue(absent), 0xFFF8D2D2);
      expect(pat.cells[DateTime(2026, 10, 12)]!.status, presentOnline);
    });

    test('filtering keeps only days the kept rows have', () {
      final filtered = sheet.where((row) => row.studentId == 's1');
      expect(filtered.rows, hasLength(1));
      expect(filtered.days, hasLength(2));
      expect(sheet.where((_) => false).days, isEmpty);
    });

    final info = AttendanceSheetExportInfo(
      teacherName: 'Alice Tan',
      firstMonth: const MonthKey(2026, 10),
      lastMonth: const MonthKey(2026, 10),
      exportedAt: DateTime(2026, 12, 6, 10),
    );

    test('xlsx export keeps the values, colours and frozen columns', () {
      final archive = ZipDecoder().decodeBytes(
        attendanceSheetToXlsx(sheet, info),
      );
      String file(String name) =>
          utf8.decode(archive.findFile(name)!.content as List<int>);
      final worksheet = file('xl/worksheets/sheet1.xml');
      final styles = file('xl/styles.xml');
      expect(info.fileStem, 'attendance_Alice_Tan_2026-10_2026-10');
      expect(worksheet, contains('xSplit="3"'));
      expect(worksheet, contains('Sam Ng'));
      expect(worksheet, contains('<v>2</v>'));
      for (final type in AttendanceType.values) {
        final rgb = (attendanceColorValue(type) & 0xFFFFFF)
            .toRadixString(16)
            .toUpperCase();
        expect(styles, contains('FF$rgb'));
      }
      // Day headers as DD/MM, in columns wide enough for them.
      expect(worksheet, contains('>05/10<'));
      expect(worksheet, contains('>12/10<'));
      expect(worksheet, isNot(contains('Mon 5 Oct')));
      final dayColumn = RegExp(
        r'<col min="4" max="5" width="([0-9.]+)"',
      ).firstMatch(worksheet);
      expect(dayColumn, isNotNull);
      expect(double.parse(dayColumn!.group(1)!), greaterThanOrEqualTo(8));
      expect(xlsxColumnName(0), 'A');
      expect(xlsxColumnName(25), 'Z');
      expect(xlsxColumnName(26), 'AA');
    });

    test('day headers are DD/MM', () {
      expect(attendanceSheetDayLabel(DateTime(2026, 12, 7)), '07/12');
      expect(attendanceSheetDayLabel(DateTime(2027, 1, 15)), '15/01');
    });

    test('pdf day columns fit their DD/MM header on one line', () {
      final font = pw.Font.helveticaBold();
      final width = attendancePdfDayWidth(sheet, font);
      final measured = font
          .getFont(pw.Context(document: pdf.PdfDocument()))
          .stringMetrics('05/10');
      // 7 pt text, 3 pt padding each side.
      expect(width, greaterThanOrEqualTo(measured.advanceWidth * 7 + 6));
    });

    testWidgets('png day columns fit their DD/MM header', (tester) async {
      final painter = TextPainter(
        text: const TextSpan(text: '05/10', style: attendancePngHeaderStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      // The header is laid out 8 px narrower than its column.
      expect(attendancePngDayWidth(sheet) - 8, greaterThan(painter.width));
      painter.dispose();
    });

    testWidgets('pdf export renders', (tester) async {
      final bytes = await tester.runAsync(
        // No asset bundle under test: the built-in font is used.
        () => attendanceSheetToPdf(
          sheet,
          info,
          loadAsset: (_) => Future<ByteData>.error('no assets under test'),
        ),
      );
      expect(String.fromCharCodes(bytes!.take(4)), '%PDF');
    });

    testWidgets('png export draws the whole sheet', (tester) async {
      final bytes = await tester.runAsync(
        () => attendanceSheetToPng(sheet, info),
      );
      expect(bytes!.sublist(1, 4), utf8.encode('PNG'));
    });
  });
}
