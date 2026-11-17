#!/usr/bin/env node

// Sets invoices to the `archived` status instead of deleting them, so the term
// slot stays filled and reconciliation never regenerates a replacement.
// Mirrors transitionInvoiceStatus() in lib/schemas/invoice_lifecycle.dart:
// it appends to statusHistory and moves statusUpdatedAt.
//
// Manual invoices (terms: 'Custom' / isManual) are left alone by default.

const {initializeAdmin} = require('./firebase_cli_credential.cjs');

const APPLY = process.argv.includes('--apply');
const INCLUDE_MANUAL = process.argv.includes('--include-manual');
const arg = (name) =>
  process.argv.find((a) => a.startsWith(`--${name}=`))?.split('=')[1];
const projectId = arg('project') ?? 'luminary-axis-dashboard';
const month = arg('month');
const status = arg('status') ?? 'pendingBilling';
const BATCH_LIMIT = 450;
const SOURCE = 'bulk_archive_script';

if (process.argv.includes('--help') || !/^\d{2}-\d{4}$/.test(month ?? '')) {
  console.log(
    [
      'Usage:',
      '  node scripts/firestore/archive_invoices.cjs --month=MM-YYYY \\',
      '    [--status=pendingBilling] [--include-manual] [--apply] [--project=<id>]',
      '',
      'Default mode is dry-run (no writes). Add --apply to archive.',
    ].join('\n'),
  );
  process.exit(month ? 1 : 0);
}

const isManualInvoice = (data) =>
  data.isManual === true ||
  data.invoiceKind === 'manual' ||
  String(data.terms ?? '').toLowerCase() === 'custom';

async function main() {
  const admin = require('firebase-admin');
  const {FieldValue, Timestamp, getFirestore} = require('firebase-admin/firestore');
  await initializeAdmin({admin, projectId});
  const db = getFirestore();

  const snap = await db
    .collection('global')
    .doc('archives')
    .collection('invoices')
    .where('invoiceStatus', '==', status)
    .get();

  const inMonth = snap.docs.filter((doc) =>
    String(doc.get('invoiceDateFormatted') ?? '').endsWith(`-${month}`),
  );
  const manual = inMonth.filter((doc) => isManualInvoice(doc.data()));
  const targets = INCLUDE_MANUAL
    ? inMonth
    : inMonth.filter((doc) => !isManualInvoice(doc.data()));

  console.log(
    `[archive] ${snap.size} ${status} invoices; ${inMonth.length} dated ${month} ` +
      `(${manual.length} manual, ${inMonth.length - manual.length} generated). ` +
      `Archiving ${targets.length} (apply=${APPLY}).`,
  );

  const byTerms = {};
  for (const doc of targets) {
    const terms = String(doc.get('terms') ?? '');
    byTerms[terms] = (byTerms[terms] ?? 0) + 1;
  }
  console.log(`  by terms: ${JSON.stringify(byTerms)}`);
  const total = targets.reduce(
    (sum, doc) => sum + (doc.get('amtPayable') ?? doc.get('amtDue') ?? 0),
    0,
  );
  console.log(`  total value: $${total}`);

  // An issued invoice is an accounting record; archiving only hides it from
  // the working views, so it is reported but still allowed.
  const issued = targets.filter(
    (doc) => doc.get('issuedAt') != null || (doc.get('issueCount') ?? 0) > 0,
  );
  if (issued.length > 0) {
    console.log(`  note: ${issued.length} of these were already issued/sent`);
  }

  for (const doc of manual) {
    console.log(
      `  KEEPING manual ${doc.id} ${doc.get('studentName')} $${doc.get('amtPayable')}`,
    );
  }
  for (const doc of targets.slice(0, 10)) {
    console.log(
      `  archive ${doc.id} ${doc.get('studentName') ?? doc.get('teacherName')} ` +
        `${doc.get('terms')} ${doc.get('invoiceDateFormatted')} $${doc.get('amtPayable') ?? doc.get('amtDue')}`,
    );
  }
  if (targets.length > 10) console.log(`  ... and ${targets.length - 10} more`);

  if (APPLY) {
    const now = Timestamp.now();
    for (let i = 0; i < targets.length; i += BATCH_LIMIT) {
      const batch = db.batch();
      for (const doc of targets.slice(i, i + BATCH_LIMIT)) {
        batch.update(doc.ref, {
          invoiceStatus: 'archived',
          statusUpdatedAt: now,
          statusHistory: FieldValue.arrayUnion({
            status: 'archived',
            changedAt: now,
            source: SOURCE,
          }),
        });
      }
      await batch.commit();
    }
  }

  console.log(`[archive] done. archived=${targets.length} apply=${APPLY}`);
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error('[archive] failed:', error.message);
    process.exit(1);
  });
