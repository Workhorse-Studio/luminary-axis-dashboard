#!/usr/bin/env node

// Removes the retired temporal allocation store: `studentAllocations`,
// `studentAllocationStreams` and `billingCharges`. Session counts now live
// only in `global/state/allocations/{term}` (Term Details), which this script
// never touches.
//
// Run it only after the dashboard build that no longer reads these
// collections is deployed. Take a snapshot first:
//   node scripts/firestore/snapshot_firestore.cjs --output=../tmp/<date>/before_store_removal.json
//
// Charges marked `reviewRequired` were never invoiced; they are written to
// --report so an admin can check them before the data is gone.

const fs = require('node:fs');
const path = require('node:path');
const {initializeAdmin} = require('./firebase_cli_credential.cjs');

const APPLY = process.argv.includes('--apply');
const arg = (name) =>
  process.argv.find((a) => a.startsWith(`--${name}=`))?.slice(name.length + 3);
const projectId = arg('project') ?? 'luminary-axis-dashboard';
const snapshotPath = arg('snapshot');
const reportPath =
  arg('report') ?? '../tmp/temporal_store_review_required_charges.json';
const COLLECTIONS = [
  'studentAllocations',
  'studentAllocationStreams',
  'billingCharges',
];
const BATCH_LIMIT = 450;

if (process.argv.includes('--help')) {
  console.log(
    [
      'Usage:',
      '  node scripts/firestore/remove_temporal_allocation_store.cjs [--report=<json>]',
      '  node scripts/firestore/remove_temporal_allocation_store.cjs --apply --snapshot=<snapshot.json>',
      '',
      'Default mode is dry-run (no writes). --apply requires a snapshot taken',
      'beforehand with snapshot_firestore.cjs.',
    ].join('\n'),
  );
  process.exit(0);
}

if (APPLY && (!snapshotPath || !fs.existsSync(snapshotPath))) {
  console.error('Refusing to apply: pass --snapshot=<file> of a snapshot taken first.');
  process.exit(1);
}

async function main() {
  const admin = require('firebase-admin');
  const {getFirestore} = require('firebase-admin/firestore');
  await initializeAdmin({admin, projectId});
  const db = getFirestore();

  const snapshots = {};
  for (const name of COLLECTIONS) {
    snapshots[name] = await db.collection(name).get();
    console.log(`[remove-temporal-store] ${name}: ${snapshots[name].size} documents`);
  }

  const reviewRequired = snapshots.billingCharges.docs
    .filter((doc) => doc.get('status') === 'reviewRequired')
    .map((doc) => ({id: doc.id, ...doc.data()}));
  fs.mkdirSync(path.dirname(reportPath), {recursive: true});
  fs.writeFileSync(reportPath, JSON.stringify(reviewRequired, null, 2), {mode: 0o600});
  console.log(
    `[remove-temporal-store] ${reviewRequired.length} review-required charges written to ${reportPath}`,
  );

  if (!APPLY) {
    console.log('[remove-temporal-store] Dry run: nothing deleted. Re-run with --apply --snapshot=<file>.');
    return;
  }

  let deleted = 0;
  for (const name of COLLECTIONS) {
    const docs = snapshots[name].docs;
    for (let start = 0; start < docs.length; start += BATCH_LIMIT) {
      const batch = db.batch();
      for (const doc of docs.slice(start, start + BATCH_LIMIT)) batch.delete(doc.ref);
      await batch.commit();
      deleted += Math.min(BATCH_LIMIT, docs.length - start);
    }
  }
  console.log(`[remove-temporal-store] Deleted ${deleted} documents.`);
}

main().catch((error) => {
  console.error('[remove-temporal-store] failed:', error);
  process.exit(1);
});
