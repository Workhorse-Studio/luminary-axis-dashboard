#!/usr/bin/env node

// Merges a duplicated student record into the record that is kept, then
// removes the duplicate and every reference to it: class rosters and
// attendance, term allocation counts, studentAllocations/studentAllocationStreams,
// billingCharges, and invoice `studentId` links.
//
// The merge refuses to run when the duplicate holds data the kept record does
// not, so it can only ever collapse genuinely redundant records.

const {initializeAdmin} = require('./firebase_cli_credential.cjs');

const APPLY = process.argv.includes('--apply');
const arg = (name) =>
  process.argv.find((a) => a.startsWith(`--${name}=`))?.split('=')[1];
const projectId = arg('project') ?? 'luminary-axis-dashboard';
const keepId = arg('keep');
const removeId = arg('remove');

if (process.argv.includes('--help') || !keepId || !removeId) {
  console.log(
    [
      'Usage:',
      '  node scripts/firestore/merge_duplicate_student_records.cjs \\',
      '    --keep=<studentId> --remove=<duplicateStudentId> [--apply] [--project=<id>]',
      '',
      'Default mode is dry-run (no writes). Add --apply to commit the merge.',
    ].join('\n'),
  );
  process.exit(keepId || removeId ? 1 : 0);
}

// Fields that may differ without blocking the merge: they record when the
// record was written rather than anything about the student.
const IGNORED_FIELDS = new Set(['onboardedAt']);

async function main() {
  const admin = require('firebase-admin');
  const {FieldValue, getFirestore} = require('firebase-admin/firestore');
  await initializeAdmin({admin, projectId});
  const db = getFirestore();

  const keepDoc = await db.collection('users').doc(keepId).get();
  const removeDoc = await db.collection('users').doc(removeId).get();
  if (!keepDoc.exists) throw new Error(`users/${keepId} does not exist.`);
  if (!removeDoc.exists) throw new Error(`users/${removeId} does not exist.`);
  const keep = keepDoc.data();
  const remove = removeDoc.data();

  console.log(
    `[merge-student] keep=${keepId} (${keep.name}) remove=${removeId} (${remove.name}) apply=${APPLY}`,
  );

  // 1. The records must describe the same student.
  const conflicts = [];
  for (const field of new Set([...Object.keys(keep), ...Object.keys(remove)])) {
    if (IGNORED_FIELDS.has(field)) continue;
    const left = JSON.stringify(keep[field] ?? null);
    const right = JSON.stringify(remove[field] ?? null);
    if (left !== right) conflicts.push(`${field}: keep=${left} remove=${right}`);
  }
  if (conflicts.length > 0) {
    throw new Error(
      `Records differ; merge by hand:\n  ${conflicts.join('\n  ')}`,
    );
  }
  console.log('  records are field-identical (ignoring onboardedAt)');

  // 2. The duplicate must not hold billing history of its own.
  const duplicateInvoices = await db
    .collection('global')
    .doc('archives')
    .collection('invoices')
    .where('studentId', '==', removeId)
    .get();
  const duplicateCharges = await db
    .collection('billingCharges')
    .where('studentId', '==', removeId)
    .get();
  const linkedInvoiceIds = (remove.invoiceIds ?? []).filter(
    (id) => typeof id === 'string',
  );
  if (
    duplicateInvoices.size > 0 ||
    duplicateCharges.size > 0 ||
    linkedInvoiceIds.length > 0
  ) {
    throw new Error(
      `Duplicate holds billing data (invoices=${duplicateInvoices.size} ` +
        `charges=${duplicateCharges.size} linked=${linkedInvoiceIds.length}); merge by hand.`,
    );
  }
  console.log('  duplicate holds no invoices or billing charges');

  const writes = [];
  const describe = (text) => console.log(`  ${text}`);

  // 3. Class rosters and attendance.
  const classesSnap = await db.collection('classes').get();
  for (const classDoc of classesSnap.docs) {
    const students = classDoc.get('students') ?? [];
    const attendance = classDoc.get('attendance') ?? {};
    const fields = {};
    if (students.includes(removeId)) {
      // The kept record stays on the roster; only the duplicate is dropped.
      const merged = students.filter((id) => id !== removeId);
      if (!merged.includes(keepId)) merged.push(keepId);
      fields.students = merged;
      describe(`classes/${classDoc.id}: drop duplicate from roster`);
    }
    if (Object.prototype.hasOwnProperty.call(attendance, removeId)) {
      const duplicateAttendance = attendance[removeId];
      const keptAttendance = attendance[keepId];
      if (
        keptAttendance !== undefined &&
        JSON.stringify(keptAttendance) !== JSON.stringify(duplicateAttendance)
      ) {
        throw new Error(
          `classes/${classDoc.id}: attendance differs between records; merge by hand.`,
        );
      }
      fields[`attendance.${removeId}`] = FieldValue.delete();
      if (keptAttendance === undefined) {
        fields[`attendance.${keepId}`] = duplicateAttendance;
      }
      describe(`classes/${classDoc.id}: move attendance to kept record`);
    }
    if (Object.keys(fields).length > 0) {
      writes.push({ref: classDoc.ref, type: 'update', fields});
    }
  }

  // 4. Term allocation counts (global/state/allocations/*).
  const allocationTerms = await db
    .collection('global')
    .doc('state')
    .collection('allocations')
    .get();
  for (const termDoc of allocationTerms.docs) {
    const data = termDoc.data();
    const fields = {};
    for (const [classId, counts] of Object.entries(data)) {
      if (counts == null || typeof counts !== 'object') continue;
      if (!Object.prototype.hasOwnProperty.call(counts, removeId)) continue;
      const duplicateCount = counts[removeId];
      const keptCount = counts[keepId];
      // Keep the larger count so no recorded allocation is lost.
      const merged = Math.max(duplicateCount ?? 0, keptCount ?? 0);
      fields[`${classId}.${removeId}`] = FieldValue.delete();
      fields[`${classId}.${keepId}`] = merged;
      describe(
        `global/state/allocations/${termDoc.id}: ${classId} ` +
          `duplicate=${duplicateCount} kept=${keptCount} -> ${merged}`,
      );
    }
    if (Object.keys(fields).length > 0) {
      writes.push({ref: termDoc.ref, type: 'update', fields});
    }
  }

  // 5. Allocation intervals and their streams. A duplicate allocation for a
  // class the kept record is already allocated to is removed rather than
  // reassigned, because a stream allows only one active interval per pair.
  const allocations = await db
    .collection('studentAllocations')
    .where('studentId', '==', removeId)
    .get();
  for (const allocation of allocations.docs) {
    const classId = allocation.get('classId');
    const keptEquivalent = await db
      .collection('studentAllocations')
      .where('studentId', '==', keepId)
      .where('classId', '==', classId)
      .get();
    const sessionCount = allocation.get('sessionCount') ?? 0;
    if (keptEquivalent.empty) {
      throw new Error(
        `studentAllocations/${allocation.id}: the kept record has no allocation ` +
          `for class ${classId}; merge by hand.`,
      );
    }
    if (sessionCount > 0) {
      throw new Error(
        `studentAllocations/${allocation.id}: duplicate has ${sessionCount} ` +
          'sessions recorded; merge by hand.',
      );
    }
    writes.push({ref: allocation.ref, type: 'delete'});
    describe(
      `studentAllocations/${allocation.id}: delete duplicate allocation (class ${classId}, 0 sessions)`,
    );
  }

  const streams = await db
    .collection('studentAllocationStreams')
    .where('studentId', '==', removeId)
    .get();
  for (const stream of streams.docs) {
    writes.push({ref: stream.ref, type: 'delete'});
    describe(`studentAllocationStreams/${stream.id}: delete duplicate stream`);
  }

  // 6. Class/teacher assignments never reference students, so nothing to do.

  // 7. The duplicate user record itself.
  writes.push({ref: removeDoc.ref, type: 'delete'});
  describe(`users/${removeId}: delete duplicate record`);

  if (APPLY) {
    const batch = db.batch();
    for (const write of writes) {
      if (write.type === 'delete') batch.delete(write.ref);
      else batch.update(write.ref, write.fields);
    }
    await batch.commit();
  }

  console.log(`[merge-student] done. writes=${writes.length} apply=${APPLY}`);
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error('[merge-student] failed:', error.message);
    process.exit(1);
  });
