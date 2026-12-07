// Shared data for the Teachers page and Teacher Details tests.
import 'package:axis_dashboard/main.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

const presentPhysical = AttendanceType.presentPhysical;
const presentOnline = AttendanceType.presentOnline;
const presentRecording = AttendanceType.presentRecording;
const absent = AttendanceType.absent;

TermData fixtureTerm(String name, DateTime start, DateTime end) => TermData(
  termName: name,
  termStartDate: start.millisecondsSinceEpoch,
  termEndDate: end.millisecondsSinceEpoch,
);

final fixtureState = GlobalState(
  currentTermNum: 0,
  terms: [fixtureTerm('2026 T4', DateTime(2026, 10, 4), DateTime(2027, 1, 2))],
);

/// Alice teaches H2 Maths: on 5 Oct two lessons (Sam in person then online,
/// Pat absent), on 12 Oct one (Sam by recording, Pat online).
final Map<String, Map<String, AttendanceType>> fixtureAttendance = {
  '05-10-2026__s001': {'s1': presentPhysical, 's2': absent},
  '05-10-2026__s002': {'s1': presentOnline},
  '12-10-2026__s001': {'s1': presentRecording, 's2': presentOnline},
};

final fixtureClass = ClassData(
  name: 'H2 Maths',
  studentIds: const ['s1', 's2'],
  templateReference: 't',
  attendance: fixtureAttendance,
);

JSON fixtureStudent(String name, String level) => {
  'role': 'student',
  'name': name,
  'email': '${name.toLowerCase().replaceAll(' ', '.')}@example.test',
  'invoiceIds': <String>[],
  'studentContactNo': '81234567',
  'parentName': 'Parent',
  'parentContactNo': '91234567',
  'withdrawn': <String, bool>{},
  'address': '1 Street',
  'postalCode': '000001',
  'school': 'School',
  'subjectCombi': 'Maths',
  'level': level,
};

Future<void> seedTeacherFixtures(FirebaseFirestore db) async {
  await db.collection('global').doc('state').set(fixtureState.toJson());
  await db
      .collection('global')
      .doc('state')
      .collection('allocations')
      .doc('2026 T4')
      .set({
        'c1': {'s1': 10, 's2': 5},
      });
  await db.collection('classes').doc('c1').set(fixtureClass.toJson());
  await db.collection('users').doc('t1').set({
    'name': 'Alice Tan',
    'role': 'teacher',
    'email': 'alice@example.test',
    'invoiceIds': <String, String>{},
    'offeredClassTemplates': <String>[],
    'classes': ['c1'],
  });
  await db.collection('users').doc('t2').set({
    'name': 'Bob Lee',
    'role': 'teacher',
    'email': 'bob@example.test',
    'invoiceIds': <String, String>{},
    'offeredClassTemplates': <String>[],
    'classes': <String>[],
  });
  await db.collection('users').doc('s1').set(fixtureStudent('Sam Ng', 'JC1'));
  await db.collection('users').doc('s2').set(fixtureStudent('Pat Ho', 'JC2'));
}
