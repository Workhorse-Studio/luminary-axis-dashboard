const test = require('node:test');
const assert = require('node:assert/strict');
const {
  collectEarliestAllocation,
  collectEarliestAttendance,
  parseAttendanceMillis,
  collectAllocationCandidates,
  selectAllocationTimestamp,
} = require('./backfill_student_onboarded_at.cjs');

test('parses legacy and multi-session attendance keys', () => {
  assert.equal(
    parseAttendanceMillis('14-5-2026__s002'),
    new Date(2026, 4, 14).getTime(),
  );
  assert.equal(parseAttendanceMillis('31-2-2026'), null);
});

test('selects the earliest dated session containing each student', () => {
  const result = collectEarliestAttendance([
    {
      attendance: {
        '20-5-2026__s001': {student1: 'presentPhysical'},
        '10-5-2026__s002': {student1: 'absent', student2: 'presentOnline'},
      },
    },
  ]);
  assert.equal(result.get('student1'), new Date(2026, 4, 10).getTime());
  assert.equal(result.get('student2'), new Date(2026, 4, 10).getTime());
});

test('falls back to the earliest allocated term and ignores -1', () => {
  const terms = [
    {termName: 'T1', termStartDate: 100, termEndDate: 199},
    {termName: 'T2', termStartDate: 200, termEndDate: 299},
  ];
  const allocations = new Map([
    ['T1', {class1: {student1: -1, student2: 2}}],
    ['T2', {class1: {student1: 0, student2: 3}}],
  ]);
  const result = collectEarliestAllocation(terms, allocations);
  assert.equal(result.get('student1'), 200);
  assert.equal(result.get('student2'), 100);
});

test('ignores contaminated allocations from before a new student existed', () => {
  const terms = [
    {termName: 'T2', termStartDate: 100, termEndDate: 199},
    {termName: 'T3', termStartDate: 200, termEndDate: 299},
  ];
  const allocations = new Map([
    ['T2', {class1: {newStudent: 1, importedStudent: 1}}],
    ['T3', {class1: {newStudent: 1}}],
  ]);
  const candidates = collectAllocationCandidates(terms, allocations);

  expectTimestamp('new student', candidates.get('newStudent'), 220, 200);
  expectTimestamp('imported student', candidates.get('importedStudent'), 220, 100);
});

function expectTimestamp(label, candidates, createdAt, expected) {
  assert.equal(
    selectAllocationTimestamp(candidates, createdAt),
    expected,
    label,
  );
}
