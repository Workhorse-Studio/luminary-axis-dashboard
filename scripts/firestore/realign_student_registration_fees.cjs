#!/usr/bin/env node

const APPLY = process.argv.includes('--apply');
const projectArg = process.argv.find((arg) => arg.startsWith('--project='));
const projectId = projectArg ? projectArg.split('=')[1] : undefined;
const BATCH_LIMIT = 400;
const REGISTRATION_DESCRIPTION = 'Registration Fee';
const REGISTRATION_AMOUNT = 50;

function usage() {
  console.log(
    [
      'Usage:',
      '  node scripts/firestore/realign_student_registration_fees.cjs [--apply] [--project=<gcp-project-id>]',
      '',
      'Default mode is dry-run (no writes). Add --apply to commit updates.',
      'Run backfill_student_onboarded_at.cjs first.',
    ].join('\n'),
  );
}

function calendarDate(timestamp) {
  const value = new Date(timestamp);
  return new Date(value.getFullYear(), value.getMonth(), value.getDate());
}

function termIndexForTimestamp(terms, timestamp) {
  if (!Number.isFinite(timestamp)) return null;
  const date = calendarDate(timestamp);
  for (let index = 0; index < terms.length; index += 1) {
    const start = calendarDate(Number(terms[index].termStartDate));
    const end = calendarDate(Number(terms[index].termEndDate));
    if (date >= start && date <= end) return index;
  }
  return null;
}

function registrationEntry() {
  return {
    desc: REGISTRATION_DESCRIPTION,
    qty: 1,
    rate: REGISTRATION_AMOUNT,
    amt: REGISTRATION_AMOUNT,
  };
}

function withoutRegistrationFee(entries) {
  return Array.isArray(entries)
    ? entries.filter((entry) => entry?.desc !== REGISTRATION_DESCRIPTION)
    : [];
}

function amountOf(entries) {
  return entries.reduce((total, entry) => total + Number(entry.amt || 0), 0);
}

function formatDate(timestamp) {
  const value = new Date(timestamp);
  const day = String(value.getDate()).padStart(2, '0');
  const month = String(value.getMonth() + 1).padStart(2, '0');
  return `${day}-${month}-${value.getFullYear()}`;
}

function buildStudentPlan({studentId, student, terms, invoicesById}) {
  const targetIndex = termIndexForTimestamp(terms, Number(student.onboardedAt));
  if (targetIndex == null) return {status: 'unresolved-term'};

  const invoiceIds = Array.isArray(student.invoiceIds)
    ? student.invoiceIds.map((value) => (typeof value === 'string' ? value : null))
    : [];
  while (invoiceIds.length < terms.length) invoiceIds.push(null);
  const originalInvoiceIds = [...invoiceIds];
  const invoiceWrites = [];
  const previousFeeTerms = [];

  for (let index = 0; index < terms.length; index += 1) {
    const invoiceId = invoiceIds[index];
    const invoice = invoiceId == null ? null : invoicesById.get(invoiceId);
    if (invoice == null) continue;
    const entries = Array.isArray(invoice.entries) ? invoice.entries : [];
    if (entries.some((entry) => entry?.desc === REGISTRATION_DESCRIPTION)) {
      previousFeeTerms.push(index);
    }
    if (index === targetIndex) continue;

    const nextEntries = withoutRegistrationFee(entries);
    if (nextEntries.length === entries.length) continue;
    if (nextEntries.length === 0) {
      invoiceIds[index] = null;
    } else {
      invoiceWrites.push({
        id: invoiceId,
        create: false,
        data: {entries: nextEntries, amtPayable: amountOf(nextEntries)},
      });
    }
  }

  if (
    previousFeeTerms.length === 0 &&
    student.registrationFeeInvoiced === true
  ) {
    return {
      status: 'unchanged',
      targetIndex,
      previousFeeTerms,
      invoiceWrites: [],
      userWrite: null,
    };
  }

  const deterministicId = `${studentId}_term_${targetIndex}`;
  const linkedTargetId = invoiceIds[targetIndex];
  const targetId = linkedTargetId ?? deterministicId;
  const targetInvoice =
    (linkedTargetId == null ? null : invoicesById.get(linkedTargetId)) ??
    invoicesById.get(deterministicId);
  const targetEntries = [
    ...withoutRegistrationFee(targetInvoice?.entries),
    registrationEntry(),
  ];
  if (targetInvoice == null) {
    const dueAt = Number(student.onboardedAt) + 7 * 24 * 60 * 60 * 1000;
    invoiceWrites.push({
      id: targetId,
      create: true,
      data: {
        invoiceType: 'student',
        invoiceId: targetId,
        amtPayable: amountOf(targetEntries),
        remarks: '',
        parentName: student.parentName || '',
        studentName: student.name || '',
        address: student.address || '',
        invoiceDateFormatted: formatDate(Number(student.onboardedAt)),
        terms: terms[targetIndex].termName,
        dueDateFormatted: formatDate(dueAt),
        invoiceStatus: 'pendingPayment',
        entries: targetEntries,
      },
    });
  } else {
    const oldEntries = Array.isArray(targetInvoice.entries)
      ? targetInvoice.entries
      : [];
    const targetAlreadyCorrect =
      oldEntries.filter((entry) => entry?.desc === REGISTRATION_DESCRIPTION)
        .length === 1 &&
      Number(targetInvoice.amtPayable) === amountOf(targetEntries);
    if (!targetAlreadyCorrect) {
      invoiceWrites.push({
        id: targetId,
        create: false,
        data: {
          entries: targetEntries,
          amtPayable: amountOf(targetEntries),
          terms: terms[targetIndex].termName,
        },
      });
    }
  }
  invoiceIds[targetIndex] = targetId;

  const referencesChanged =
    JSON.stringify(invoiceIds) !== JSON.stringify(originalInvoiceIds);
  const userWrite =
    referencesChanged || student.registrationFeeInvoiced !== true
      ? {invoiceIds, registrationFeeInvoiced: true}
      : null;
  const changed = invoiceWrites.length > 0 || userWrite != null;
  return {
    status: changed ? 'update' : 'unchanged',
    targetIndex,
    previousFeeTerms,
    invoiceWrites,
    userWrite,
  };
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
  const invoiceCollection = db
    .collection('global')
    .doc('archives')
    .collection('invoices');
  const [stateDocument, studentsSnapshot, invoicesSnapshot] = await Promise.all([
    stateReference.get(),
    db.collection('users').where('role', '==', 'student').get(),
    invoiceCollection.where('invoiceType', '==', 'student').get(),
  ]);
  if (!stateDocument.exists) throw new Error('global/state does not exist.');
  const terms = Array.isArray(stateDocument.data().terms)
    ? stateDocument.data().terms
    : [];
  const invoicesById = new Map(
    invoicesSnapshot.docs.map((document) => [document.id, document.data()]),
  );

  let updated = 0;
  let unchanged = 0;
  const unresolved = [];
  let batch = db.batch();
  let batchOperations = 0;

  async function enqueue(reference, data, create) {
    if (!APPLY) return;
    if (create) batch.set(reference, data);
    else batch.update(reference, data);
    batchOperations += 1;
    if (batchOperations >= BATCH_LIMIT) {
      await batch.commit();
      batch = db.batch();
      batchOperations = 0;
    }
  }

  for (const studentDocument of studentsSnapshot.docs) {
    const plan = buildStudentPlan({
      studentId: studentDocument.id,
      student: studentDocument.data() || {},
      terms,
      invoicesById,
    });
    if (plan.status === 'unresolved-term') {
      unresolved.push(studentDocument.id);
      continue;
    }
    if (plan.status === 'unchanged') {
      unchanged += 1;
      continue;
    }

    updated += 1;
    const previousNames = plan.previousFeeTerms
      .map((index) => terms[index]?.termName ?? `index ${index}`)
      .join(', ');
    console.log(
      `[registration-fee-realign] ${studentDocument.id}: ${previousNames || 'none'} -> ${terms[plan.targetIndex].termName}`,
    );
    for (const write of plan.invoiceWrites) {
      await enqueue(invoiceCollection.doc(write.id), write.data, write.create);
    }
    if (plan.userWrite != null) {
      await enqueue(studentDocument.ref, plan.userWrite, false);
    }
  }

  if (APPLY && batchOperations > 0) await batch.commit();
  console.log(
    `[registration-fee-realign] done. students=${studentsSnapshot.size} updated=${updated} unchanged=${unchanged} unresolved=${unresolved.length} apply=${APPLY}`,
  );
  if (unresolved.length > 0) {
    console.log(
      `[registration-fee-realign] unresolved student IDs: ${unresolved.join(', ')}`,
    );
  }
}

if (require.main === module) {
  main().catch((error) => {
    console.error('[registration-fee-realign] failed:', error);
    process.exitCode = 1;
  });
}

module.exports = {buildStudentPlan, termIndexForTimestamp};
