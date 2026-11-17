#!/usr/bin/env node

// Adds the registration fee and an extra-lesson line to named draft invoices,
// then recomputes amtPayable. Refuses to touch an invoice that has already been
// issued, matching updateDraftInvoice() in lib/schemas/invoice_lifecycle.dart.
// Sets users/{id}.registrationFeeInvoiced so a later Refresh Invoices does not
// charge the registration fee a second time.

const {initializeAdmin} = require('./firebase_cli_credential.cjs');

const APPLY = process.argv.includes('--apply');
const arg = (name) =>
  process.argv.find((a) => a.startsWith(`--${name}=`))?.split('=')[1];
const projectId = arg('project') ?? 'luminary-axis-dashboard';

const REGISTRATION_FEE = 'Registration Fee';
const REGISTRATION_FEE_AMOUNT = 50;
const EXTRA_LESSON = 'H2 Economics (Extra Lesson)';
const EXTRA_LESSON_SESSIONS = 2;

const TARGETS = ['f2858j', 'az365c'];

// Term invoices that carried only the registration fee now billed on the
// manual invoice above. Deleting them keeps the fee charged exactly once.
// `registrationFeeInvoiced` deliberately stays true, because the manual
// invoice still carries the fee.
const REDUNDANT_TERM_INVOICES = ['t0sese', 'fke1a8'];

async function main() {
  const admin = require('firebase-admin');
  const {FieldValue, getFirestore} = require('firebase-admin/firestore');
  await initializeAdmin({admin, projectId});
  const db = getFirestore();
  const invoicesRef = db.collection('global').doc('archives').collection('invoices');

  console.log(`[add-line-items] ${TARGETS.length} invoices (apply=${APPLY}).`);
  const writes = [];

  for (const invoiceId of TARGETS) {
    const doc = await invoicesRef.doc(invoiceId).get();
    if (!doc.exists) throw new Error(`Invoice ${invoiceId} does not exist.`);
    const data = doc.data();

    if (data.issuedAt != null || (data.issueCount ?? 0) > 0) {
      throw new Error(
        `Invoice ${invoiceId} has been issued and is immutable; ` +
          'create an adjustment invoice instead.',
      );
    }

    const entries = [...(data.entries ?? [])];
    // Reuse the session rate already billed on this invoice.
    const sessionRate = entries.find((entry) => entry.rate > 0)?.rate;
    if (sessionRate == null) {
      throw new Error(`Invoice ${invoiceId} has no rated line to copy a rate from.`);
    }

    const additions = [];
    if (!entries.some((entry) => entry.desc === REGISTRATION_FEE)) {
      additions.push({
        amt: REGISTRATION_FEE_AMOUNT,
        desc: REGISTRATION_FEE,
        qty: 1,
        rate: REGISTRATION_FEE_AMOUNT,
      });
    }
    if (!entries.some((entry) => entry.desc === EXTRA_LESSON)) {
      additions.push({
        amt: EXTRA_LESSON_SESSIONS * sessionRate,
        desc: EXTRA_LESSON,
        qty: EXTRA_LESSON_SESSIONS,
        rate: sessionRate,
      });
    }

    const merged = [...entries, ...additions];
    const amtPayable = merged.reduce((total, entry) => total + entry.amt, 0);
    console.log(
      `  ${invoiceId} ${data.studentName}: ${entries.length} -> ${merged.length} lines, ` +
        `$${data.amtPayable} -> $${amtPayable}`,
    );
    for (const entry of additions) {
      console.log(`    + ${entry.desc} ${entry.qty}x$${entry.rate} = $${entry.amt}`);
    }

    writes.push({
      ref: doc.ref,
      fields: {entries: merged, amtPayable},
    });

    const studentId = data.studentId;
    if (merged.some((entry) => entry.desc === REGISTRATION_FEE) && studentId) {
      const studentRef = db.collection('users').doc(studentId);
      const student = await studentRef.get();
      if (student.exists && student.get('registrationFeeInvoiced') !== true) {
        writes.push({ref: studentRef, fields: {registrationFeeInvoiced: true}});
        console.log(`    users/${studentId}: registrationFeeInvoiced -> true`);
      }
    }
  }

  // Remove the superseded term invoices, mirroring the dashboard's delete:
  // unlink from the student's invoiceIds and free any linked billing charges.
  const deletes = [];
  for (const invoiceId of REDUNDANT_TERM_INVOICES) {
    const doc = await invoicesRef.doc(invoiceId).get();
    if (!doc.exists) {
      console.log(`  ${invoiceId}: already gone`);
      continue;
    }
    const data = doc.data();
    if (data.issuedAt != null || (data.issueCount ?? 0) > 0) {
      throw new Error(`Invoice ${invoiceId} has been issued; not deleting.`);
    }
    const billable = (data.entries ?? []).filter(
      (entry) => entry.desc !== REGISTRATION_FEE && entry.amt > 0,
    );
    if (billable.length > 0) {
      throw new Error(
        `Invoice ${invoiceId} bills more than the registration fee; not deleting.`,
      );
    }
    console.log(
      `  delete ${invoiceId} ${data.studentName} (${data.terms}, $${data.amtPayable}) — fee moved to manual invoice`,
    );
    deletes.push(doc.ref);

    const studentRef = db.collection('users').doc(data.studentId);
    const student = await studentRef.get();
    const invoiceIds = student.get('invoiceIds');
    if (Array.isArray(invoiceIds) && invoiceIds.includes(invoiceId)) {
      writes.push({
        ref: studentRef,
        fields: {
          invoiceIds: invoiceIds.map((id) => (id === invoiceId ? null : id)),
        },
      });
      console.log(`    users/${data.studentId}: unlink ${invoiceId}`);
    }
    for (const chargeId of (data.chargeIds ?? []).filter(
      (id) => typeof id === 'string',
    )) {
      const chargeRef = db.collection('billingCharges').doc(chargeId);
      if (!(await chargeRef.get()).exists) continue;
      writes.push({
        ref: chargeRef,
        fields: {
          status: 'unbilled',
          invoiceId: FieldValue.delete(),
          invoicedAt: FieldValue.delete(),
        },
      });
      console.log(`    billingCharges/${chargeId} -> unbilled`);
    }
  }

  if (APPLY) {
    const batch = db.batch();
    for (const write of writes) batch.update(write.ref, write.fields);
    for (const ref of deletes) batch.delete(ref);
    await batch.commit();
  }

  console.log(
    `[add-line-items] done. writes=${writes.length} deletes=${deletes.length} apply=${APPLY}`,
  );
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error('[add-line-items] failed:', error.message);
    process.exit(1);
  });
