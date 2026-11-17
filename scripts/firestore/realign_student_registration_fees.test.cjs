const test = require('node:test');
const assert = require('node:assert/strict');
const {
  buildStudentPlan,
  termIndexForTimestamp,
} = require('./realign_student_registration_fees.cjs');

const terms = [
  {
    termName: '2026 T2',
    termStartDate: new Date(2026, 3, 1).getTime(),
    termEndDate: new Date(2026, 6, 31).getTime(),
  },
  {
    termName: '2026 T3',
    termStartDate: new Date(2026, 7, 1).getTime(),
    termEndDate: new Date(2026, 9, 31).getTime(),
  },
];

test('maps onboarding timestamps using inclusive calendar dates', () => {
  assert.equal(termIndexForTimestamp(terms, new Date(2026, 6, 31, 23).getTime()), 0);
  assert.equal(termIndexForTimestamp(terms, new Date(2026, 7, 1).getTime()), 1);
});

test('moves a fee-only invoice reference and retains the archive', () => {
  const plan = buildStudentPlan({
    studentId: 'student1',
    student: {
      onboardedAt: new Date(2026, 7, 5).getTime(),
      invoiceIds: ['wrong', null],
      registrationFeeInvoiced: true,
      name: 'Student',
      parentName: 'Parent',
    },
    terms,
    invoicesById: new Map([
      [
        'wrong',
        {
          terms: '2026 T2',
          amtPayable: 50,
          entries: [{desc: 'Registration Fee', qty: 1, rate: 50, amt: 50}],
        },
      ],
    ]),
  });

  assert.equal(plan.status, 'update');
  assert.deepEqual(plan.userWrite.invoiceIds, [null, 'student1_term_1']);
  assert.equal(plan.invoiceWrites.length, 1);
  assert.equal(plan.invoiceWrites[0].create, true);
  assert.equal(plan.invoiceWrites[0].data.entries[0].desc, 'Registration Fee');
});

test('adds the fee to an existing target invoice and removes it elsewhere', () => {
  const plan = buildStudentPlan({
    studentId: 'student1',
    student: {
      onboardedAt: new Date(2026, 7, 5).getTime(),
      invoiceIds: ['wrong', 'target'],
      registrationFeeInvoiced: true,
    },
    terms,
    invoicesById: new Map([
      [
        'wrong',
        {
          entries: [
            {desc: 'Class A', qty: 1, rate: 95, amt: 95},
            {desc: 'Registration Fee', qty: 1, rate: 50, amt: 50},
          ],
        },
      ],
      [
        'target',
        {
          terms: '2026 T3',
          amtPayable: 95,
          entries: [{desc: 'Class A', qty: 1, rate: 95, amt: 95}],
        },
      ],
    ]),
  });

  assert.equal(plan.invoiceWrites.length, 2);
  assert.deepEqual(plan.invoiceWrites.find((write) => write.id === 'wrong').data, {
    entries: [{desc: 'Class A', qty: 1, rate: 95, amt: 95}],
    amtPayable: 95,
  });
  assert.equal(
    plan.invoiceWrites
      .find((write) => write.id === 'target')
      .data.entries.at(-1).desc,
    'Registration Fee',
  );
});

test('does not recreate a fee already marked invoiced but no longer linked', () => {
  const plan = buildStudentPlan({
    studentId: 'historicalStudent',
    student: {
      onboardedAt: new Date(2026, 4, 5).getTime(),
      invoiceIds: ['class-invoice', null],
      registrationFeeInvoiced: true,
    },
    terms,
    invoicesById: new Map([
      [
        'class-invoice',
        {
          terms: '2026 T2',
          amtPayable: 95,
          entries: [{desc: 'Class A', qty: 1, rate: 95, amt: 95}],
        },
      ],
    ]),
  });

  assert.equal(plan.status, 'unchanged');
  assert.deepEqual(plan.invoiceWrites, []);
  assert.equal(plan.userWrite, null);
});
