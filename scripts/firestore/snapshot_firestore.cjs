#!/usr/bin/env node

const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const {initializeAdmin} = require('./firebase_cli_credential.cjs');

const projectArg = process.argv.find((arg) => arg.startsWith('--project='));
const outputArg = process.argv.find((arg) => arg.startsWith('--output='));
const projectId = projectArg?.split('=')[1] ?? 'luminary-axis-dashboard';

function encode(value, admin) {
  if (value == null || typeof value === 'string' || typeof value === 'boolean') {
    return value;
  }
  if (typeof value === 'number') {
    return Number.isFinite(value)
      ? value
      : {$type: 'number', value: String(value)};
  }
  if (value instanceof admin.firestore.Timestamp) {
    return {
      $type: 'timestamp',
      seconds: value.seconds,
      nanoseconds: value.nanoseconds,
    };
  }
  if (value instanceof admin.firestore.GeoPoint) {
    return {$type: 'geopoint', latitude: value.latitude, longitude: value.longitude};
  }
  if (value instanceof admin.firestore.DocumentReference) {
    return {$type: 'reference', path: value.path};
  }
  if (Buffer.isBuffer(value) || value instanceof Uint8Array) {
    return {$type: 'bytes', base64: Buffer.from(value).toString('base64')};
  }
  if (Array.isArray(value)) return value.map((entry) => encode(entry, admin));
  if (typeof value === 'object') {
    return Object.fromEntries(
      Object.entries(value).map(([key, entry]) => [key, encode(entry, admin)]),
    );
  }
  throw new TypeError(`Unsupported snapshot value: ${String(value)}`);
}

async function collectCollection(collection, documents, admin, visitedCollections) {
  if (visitedCollections.has(collection.path)) return;
  visitedCollections.add(collection.path);
  const snapshot = await collection.get();
  for (const document of snapshot.docs) {
    documents.push({
      path: document.ref.path,
      createTime: document.createTime.toDate().toISOString(),
      updateTime: document.updateTime.toDate().toISOString(),
      data: encode(document.data(), admin),
    });
    const subcollections = await document.ref.listCollections();
    for (const subcollection of subcollections) {
      await collectCollection(subcollection, documents, admin, visitedCollections);
    }
  }
}

async function main() {
  const admin = require('firebase-admin');
  await initializeAdmin({admin, projectId});
  const db = admin.firestore();
  const topLevel = await db.listCollections();
  const documents = [];
  const visitedCollections = new Set();
  for (const collection of topLevel.sort((a, b) => a.id.localeCompare(b.id))) {
    await collectCollection(collection, documents, admin, visitedCollections);
  }
  // Firestore permits subcollections below a non-existent parent document.
  // Such roots cannot be discovered by recursively listing existing docs.
  for (const collectionPath of [
    'global/archives/invoices',
    'global/archives/invoiceMailIssues',
    'global/state/allocations',
    'global/state/nextTermSessionAllocations',
    'global/state/pendingOnboarding',
    'global/state/migrations',
  ]) {
    await collectCollection(
      db.collection(collectionPath),
      documents,
      admin,
      visitedCollections,
    );
  }
  documents.sort((a, b) => a.path.localeCompare(b.path));

  const createdAt = new Date().toISOString();
  const stamp = createdAt.replace(/[:.]/g, '-');
  const outputPath = path.resolve(
    outputArg?.slice('--output='.length) ??
      path.join(process.cwd(), 'tmp', `firestore-${projectId}-${stamp}.json`),
  );
  fs.mkdirSync(path.dirname(outputPath), {recursive: true});
  const payload = JSON.stringify(
    {schemaVersion: 1, projectId, createdAt, documents},
    null,
    2,
  );
  fs.writeFileSync(outputPath, payload, {mode: 0o600});
  const sha256 = crypto.createHash('sha256').update(payload).digest('hex');
  const manifestPath = `${outputPath}.manifest.json`;
  fs.writeFileSync(
    manifestPath,
    JSON.stringify(
      {
        schemaVersion: 1,
        projectId,
        createdAt,
        documentCount: documents.length,
        snapshotPath: outputPath,
        sha256,
      },
      null,
      2,
    ),
    {mode: 0o600},
  );
  console.log(
    `[snapshot] project=${projectId} documents=${documents.length} snapshot=${outputPath} manifest=${manifestPath} sha256=${sha256}`,
  );
}

main().catch((error) => {
  console.error('[snapshot] failed:', error);
  process.exitCode = 1;
});
