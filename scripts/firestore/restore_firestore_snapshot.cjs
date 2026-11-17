#!/usr/bin/env node

const crypto = require('node:crypto');
const fs = require('node:fs');
const {initializeAdmin} = require('./firebase_cli_credential.cjs');

const APPLY = process.argv.includes('--apply');
const manifestArg = process.argv.find(
  (arg) =>
    arg.startsWith('--snapshot-manifest=') || arg.startsWith('--manifest='),
);
const confirmArg = process.argv.find((arg) => arg.startsWith('--confirm-project='));
const deleteRolloutDocs = process.argv.includes('--delete-rollout-docs');
const BATCH_LIMIT = 400;

function decode(value, admin, db) {
  if (value == null || typeof value !== 'object') return value;
  if (Array.isArray(value)) return value.map((entry) => decode(entry, admin, db));
  if (value.$type === 'timestamp') {
    return new admin.firestore.Timestamp(value.seconds, value.nanoseconds);
  }
  if (value.$type === 'geopoint') {
    return new admin.firestore.GeoPoint(value.latitude, value.longitude);
  }
  if (value.$type === 'reference') return db.doc(value.path);
  if (value.$type === 'bytes') return Buffer.from(value.base64, 'base64');
  if (value.$type === 'number') return Number(value.value);
  return Object.fromEntries(
    Object.entries(value).map(([key, entry]) => [key, decode(entry, admin, db)]),
  );
}

function loadVerifiedSnapshot() {
  if (!manifestArg) {
    throw new Error('--snapshot-manifest=<path> is required.');
  }
  const manifest = JSON.parse(
    fs.readFileSync(manifestArg.slice(manifestArg.indexOf('=') + 1), 'utf8'),
  );
  const payload = fs.readFileSync(manifest.snapshotPath, 'utf8');
  const actual = crypto.createHash('sha256').update(payload).digest('hex');
  if (actual !== manifest.sha256) throw new Error('Snapshot SHA-256 mismatch.');
  return {manifest, snapshot: JSON.parse(payload)};
}

async function deleteCollection(db, collectionName) {
  while (true) {
    const snapshot = await db.collection(collectionName).limit(BATCH_LIMIT).get();
    if (snapshot.empty) return;
    const batch = db.batch();
    for (const document of snapshot.docs) batch.delete(document.ref);
    await batch.commit();
  }
}

async function main() {
  const {manifest, snapshot} = loadVerifiedSnapshot();
  const confirmedProject = confirmArg?.slice('--confirm-project='.length);
  if (!APPLY || confirmedProject !== manifest.projectId) {
    throw new Error(
      `Restore requires --apply --confirm-project=${manifest.projectId}.`,
    );
  }
  const admin = require('firebase-admin');
  await initializeAdmin({admin, projectId: manifest.projectId});
  const db = admin.firestore();

  if (deleteRolloutDocs) {
    for (const collection of [
      'studentAllocations',
      'studentAllocationStreams',
      'classTeacherAssignments',
      'classTeacherAssignmentStreams',
      'billingCharges',
    ]) {
      await deleteCollection(db, collection);
    }
    await db
      .collection('global')
      .doc('state')
      .collection('migrations')
      .doc('temporalBillingV1')
      .delete();
  }

  let batch = db.batch();
  let operations = 0;
  for (const document of snapshot.documents) {
    batch.set(
      db.doc(document.path),
      decode(document.data, admin, db),
      {merge: false},
    );
    operations += 1;
    if (operations >= BATCH_LIMIT) {
      await batch.commit();
      batch = db.batch();
      operations = 0;
    }
  }
  if (operations > 0) await batch.commit();
  console.log(
    `[restore] restored project=${manifest.projectId} documents=${snapshot.documents.length} deleteRolloutDocs=${deleteRolloutDocs}`,
  );
}

main().catch((error) => {
  console.error('[restore] failed:', error);
  process.exitCode = 1;
});
