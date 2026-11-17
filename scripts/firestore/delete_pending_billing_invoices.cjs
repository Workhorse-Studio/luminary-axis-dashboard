#!/usr/bin/env node

// Deletes `global/archives/invoices/*` documents whose invoiceStatus is
// `pendingBilling` and whose invoiceDateFormatted (DD-MM-YYYY) falls in the
// given month. Mirrors the dashboard's delete: unlinks the invoice from
// users/{id}.invoiceIds and returns linked billingCharges to `unbilled`.

const {initializeAdmin} = require('./firebase_cli_credential.cjs');

const APPLY = process.argv.includes('--apply');
const arg = (name) =>
  process.argv.find((a) => a.startsWith(`--${name}=`))?.split('=')[1];
const projectId = arg('project') ?? 'luminary-axis-dashboard';
const month = arg('month'); // MM-YYYY, e.g. 09-2026
const BATCH_LIMIT = 450;
const REGISTRATION_FEE = 'Registration Fee';

if (process.argv.includes('--help') || !/^\d{2}-\d{4}$/.test(month ?? '')) {
  console.log(
    [
      'Usage:',
      '  node scripts/firestore/delete_pending_billing_invoices.cjs --month=MM-YYYY [--apply] [--project=<id>]',
      '',
      'Default mode is dry-run (no writes). Add --apply to delete.',
    ].join('\n'),
  );
  process.exit(month ? 1 : 0);
}

async function main() {
  const admin = require('firebase-admin');
  const {FieldValue, getFirestore} = require('firebase-admin/firestore');
  await initializeAdmin({admin, projectId});
  const db = getFirestore();

  const invoicesSnap = await db
    .collection('global')
    .doc('archives')
    .collection('invoices')
    .where('invoiceStatus', '==', 'pendingBilling')
    .get();
  const targets = invoicesSnap.docs.filter((doc) =>
    String(doc.get('invoiceDateFormatted') ?? '').endsWith(`-${month}`),
  );
  const targetIds = new Set(targets.map((doc) => doc.id));
  console.log(
    `[delete-pending-billing] ${invoicesSnap.size} pendingBilling invoices, ${targets.length} dated ${month} (apply=${APPLY}).`,
  );

  // Updates keyed by document path so each document is written once.
  const updates = new Map();
  const addUpdate = (ref, fields) => {
    const current = updates.get(ref.path) ?? {ref, fields: {}};
    Object.assign(current.fields, fields);
    updates.set(ref.path, current);
  };

  const invoiceById = new Map(targets.map((doc) => [doc.id, doc.data()]));
  const usersSnap = await db.collection('users').get();
  const referenced = new Set();
  for (const user of usersSnap.docs) {
    const invoiceIds = user.get('invoiceIds');
    if (Array.isArray(invoiceIds)) {
      if (!invoiceIds.some((id) => targetIds.has(id))) continue;
      const removed = invoiceIds.filter((id) => targetIds.has(id));
      removed.forEach((id) => referenced.add(id));
      const fields = {
        invoiceIds: invoiceIds.map((id) => (targetIds.has(id) ? null : id)),
      };
      if (
        removed.some((id) =>
          (invoiceById.get(id).entries ?? []).some(
            (entry) => entry?.desc === REGISTRATION_FEE,
          ),
        )
      ) {
        fields.registrationFeeInvoiced = false;
      }
      addUpdate(user.ref, fields);
      console.log(`  unlink users/${user.id}: ${removed.join(', ')}`);
    } else if (invoiceIds && typeof invoiceIds === 'object') {
      for (const [key, id] of Object.entries(invoiceIds)) {
        if (!targetIds.has(id)) continue;
        referenced.add(id);
        addUpdate(user.ref, {[`invoiceIds.${key}`]: FieldValue.delete()});
        console.log(`  unlink users/${user.id}.invoiceIds.${key}: ${id}`);
      }
    }
  }

  let chargesReset = 0;
  for (const doc of targets) {
    const data = doc.data();
    console.log(
      `  delete ${doc.id} type=${data.invoiceType} date=${data.invoiceDateFormatted} ` +
        `name=${data.studentName ?? data.teacherName ?? data.teacherId ?? ''} ` +
        `amt=${data.amtPayable ?? data.amtDue ?? ''}${referenced.has(doc.id) ? '' : ' (unreferenced)'}`,
    );
    for (const chargeId of (data.chargeIds ?? []).filter(
      (id) => typeof id === 'string',
    )) {
      const charge = await db.collection('billingCharges').doc(chargeId).get();
      if (!charge.exists) continue;
      const chargeInvoiceId = charge.get('invoiceId');
      if (chargeInvoiceId != null && chargeInvoiceId !== doc.id) continue;
      addUpdate(charge.ref, {
        status: 'unbilled',
        invoiceId: FieldValue.delete(),
        invoicedAt: FieldValue.delete(),
      });
      chargesReset += 1;
      console.log(`    reset billingCharges/${chargeId} -> unbilled`);
    }
  }

  if (APPLY) {
    const ops = [
      ...[...updates.values()].map(({ref, fields}) => (b) =>
        b.update(ref, fields),
      ),
      ...targets.map((doc) => (b) => b.delete(doc.ref)),
    ];
    for (let i = 0; i < ops.length; i += BATCH_LIMIT) {
      const batch = db.batch();
      ops.slice(i, i + BATCH_LIMIT).forEach((op) => op(batch));
      await batch.commit();
    }
  }

  console.log(
    `[delete-pending-billing] done. invoices=${targets.length} userUpdates=${
      [...updates.keys()].filter((p) => p.startsWith('users/')).length
    } chargesReset=${chargesReset} apply=${APPLY}`,
  );
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error('[delete-pending-billing] failed:', error);
    process.exit(1);
  });
