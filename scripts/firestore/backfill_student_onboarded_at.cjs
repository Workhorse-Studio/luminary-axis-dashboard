#!/usr/bin/env node

const APPLY = process.argv.includes('--apply');
const projectArg = process.argv.find((arg) => arg.startsWith('--project='));
const projectId = projectArg ? projectArg.split('=')[1] : undefined;
const BATCH_LIMIT = 450;

function usage() {
  console.log(
    [
      'Usage:',
      '  node scripts/firestore/backfill_student_onboarded_at.cjs [--apply] [--project=<gcp-project-id>]',
      '',
      'Default mode is dry-run (no writes). Add --apply to commit updates.',
    ].join('\n'),
  );
}

function parseAttendanceMillis(attendanceKey) {
  const baseKey = String(attendanceKey).split('__s')[0];
  const match = /^(\d{1,2})-(\d{1,2})-(\d{4})$/.exec(baseKey);
  if (!match) return null;
  const day = Number(match[1]);
  const month = Number(match[2]);
  const year = Number(match[3]);
  const date = new Date(year, month - 1, day);
  if (
    date.getFullYear() !== year ||
    date.getMonth() !== month - 1 ||
    date.getDate() !== day
  ) {
    return null;
  }
  return date.getTime();
}

function collectEarliestAttendance(classDocuments) {
  const result = new Map();
  for (const classData of classDocuments) {
    const attendance = classData.attendance;
    if (attendance == null || typeof attendance !== 'object') continue;
    for (const [attendanceKey, students] of Object.entries(attendance)) {
      const timestamp = parseAttendanceMillis(attendanceKey);
      if (timestamp == null || students == null || typeof students !== 'object') {
        continue;
      }
      for (const studentId of Object.keys(students)) {
        const current = result.get(studentId);
        if (current == null || timestamp < current) result.set(studentId, timestamp);
      }
    }
  }
  return result;
}

function collectEarliestAllocation(terms, allocationsByTerm) {
  const candidates = collectAllocationCandidates(terms, allocationsByTerm);
  const result = new Map();
  for (const [studentId, values] of candidates) {
    result.set(studentId, values[0].start);
  }
  return result;
}

function collectAllocationCandidates(terms, allocationsByTerm) {
  const result = new Map();
  for (const term of terms) {
    const start = Number(term.termStartDate);
    const end = Number(term.termEndDate);
    if (!Number.isFinite(start) || !Number.isFinite(end)) continue;
    const allocation = allocationsByTerm.get(term.termName);
    if (allocation == null || typeof allocation !== 'object') continue;
    for (const studentAllocations of Object.values(allocation)) {
      if (studentAllocations == null || typeof studentAllocations !== 'object') {
        continue;
      }
      for (const [studentId, sessionCount] of Object.entries(studentAllocations)) {
        if (!Number.isFinite(sessionCount) || sessionCount < 0) continue;
        const values = result.get(studentId) ?? [];
        if (!values.some((value) => value.termName === term.termName)) {
          values.push({termName: term.termName, start, end});
          values.sort((left, right) => left.start - right.start);
          result.set(studentId, values);
        }
      }
    }
  }
  return result;
}

function selectAllocationTimestamp(candidates, studentCreatedAt) {
  if (candidates == null || candidates.length === 0) return null;
  if (Number.isFinite(studentCreatedAt)) {
    const contemporary = candidates.find(
      (candidate) => candidate.end >= studentCreatedAt,
    );
    if (contemporary != null) return contemporary.start;
  }
  return candidates[0].start;
}

async function main() {
  if (process.argv.includes('--help')) {
    usage();
    return;
  }

  const admin = require('firebase-admin');
  const {initializeAdmin} = require('./firebase_cli_credential.cjs');
  await initializeAdmin({admin, projectId});
  const db = admin.firestore();
  const stateReference = db.collection('global').doc('state');
  const [stateDocument, studentsSnapshot, classesSnapshot] = await Promise.all([
    stateReference.get(),
    db.collection('users').where('role', '==', 'student').get(),
    db.collection('classes').get(),
  ]);
  if (!stateDocument.exists) throw new Error('global/state does not exist.');

  const terms = Array.isArray(stateDocument.data().terms)
    ? stateDocument.data().terms
    : [];
  const allocationEntries = await Promise.all(
    terms.map(async (term) => {
      const document = await stateReference
        .collection('allocations')
        .doc(term.termName)
        .get();
      return [term.termName, document.exists ? document.data() : {}];
    }),
  );
  const allocationsByTerm = new Map(allocationEntries);
  const earliestAttendance = collectEarliestAttendance(
    classesSnapshot.docs.map((document) => document.data()),
  );
  const allocationCandidates = collectAllocationCandidates(
    terms,
    allocationsByTerm,
  );

  let updated = 0;
  let alreadySet = 0;
  const unresolved = [];
  let batch = db.batch();
  let batchOperations = 0;

  for (const studentDocument of studentsSnapshot.docs) {
    const data = studentDocument.data() || {};
    if (Number.isFinite(data.onboardedAt)) {
      alreadySet += 1;
      continue;
    }
    const fromAttendance = earliestAttendance.get(studentDocument.id);
    const fromAllocation = selectAllocationTimestamp(
      allocationCandidates.get(studentDocument.id),
      studentDocument.createTime.toMillis(),
    );
    const onboardedAt = fromAttendance ?? fromAllocation;
    if (onboardedAt == null) {
      unresolved.push(studentDocument.id);
      continue;
    }

    const source = fromAttendance == null ? 'term-allocation' : 'attendance';
    console.log(
      `[student-onboarding-backfill] ${studentDocument.id}: ${new Date(onboardedAt).toISOString()} (${source})`,
    );
    updated += 1;
    if (APPLY) {
      batch.update(studentDocument.ref, {onboardedAt});
      batchOperations += 1;
      if (batchOperations >= BATCH_LIMIT) {
        await batch.commit();
        batch = db.batch();
        batchOperations = 0;
      }
    }
  }

  if (APPLY && batchOperations > 0) await batch.commit();

  console.log(
    `[student-onboarding-backfill] done. students=${studentsSnapshot.size} updated=${updated} alreadySet=${alreadySet} unresolved=${unresolved.length} apply=${APPLY}`,
  );
  if (unresolved.length > 0) {
    console.log(
      `[student-onboarding-backfill] unresolved student IDs: ${unresolved.join(', ')}`,
    );
  }
}

if (require.main === module) {
  main().catch((error) => {
    console.error('[student-onboarding-backfill] failed:', error);
    process.exitCode = 1;
  });
}

module.exports = {
  collectAllocationCandidates,
  collectEarliestAllocation,
  collectEarliestAttendance,
  parseAttendanceMillis,
  selectAllocationTimestamp,
};
