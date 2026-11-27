// Term Details leaves out students who joined after a term ended, unless
// they already have an allocation for it.
import 'package:axis_dashboard/main.dart';
import 'package:flutter_test/flutter_test.dart';

StudentData _student(int? onboardedAt) => StudentData(
  role: 'student',
  name: 's',
  email: 's@example.com',
  invoiceIds: const [null],
  studentContactNo: '1',
  parentContactNo: '1',
  parentName: 'P',
  withdrawn: const {},
  address: 'A',
  postalCode: '1',
  school: 'S',
  subjectCombi: 'B',
  level: StudentLevel.jc1,
  onboardedAt: onboardedAt,
);

void main() {
  const term = TermData(termName: 'T1', termStartDate: 1000, termEndDate: 2000);
  const openTerm = TermData(
    termName: 'T2',
    termStartDate: 2000,
    termEndDate: 0,
  );

  test('joined before the term ended: listed', () {
    expect(
      studentBelongsToTerm(
        student: _student(1500),
        term: term,
        hasAllocation: false,
      ),
      isTrue,
    );
    expect(
      studentBelongsToTerm(
        student: _student(500),
        term: term,
        hasAllocation: false,
      ),
      isTrue,
    );
  });
  test('joined after the term ended: left out', () {
    expect(
      studentBelongsToTerm(
        student: _student(2000),
        term: term,
        hasAllocation: false,
      ),
      isFalse,
    );
    expect(
      studentBelongsToTerm(
        student: _student(9000),
        term: term,
        hasAllocation: false,
      ),
      isFalse,
    );
  });
  test('an existing allocation is always listed', () {
    expect(
      studentBelongsToTerm(
        student: _student(9000),
        term: term,
        hasAllocation: true,
      ),
      isTrue,
    );
  });
  test('unknown join date or open-ended term: listed', () {
    expect(
      studentBelongsToTerm(
        student: _student(null),
        term: term,
        hasAllocation: false,
      ),
      isTrue,
    );
    expect(
      studentBelongsToTerm(
        student: _student(9000),
        term: openTerm,
        hasAllocation: false,
      ),
      isTrue,
    );
  });
}
