#!/usr/bin/env node
// Seeds the local Firebase emulators with mock data for the admin E2E
// workflows in docs/e2e/ADMIN_E2E_WORKFLOWS.md. It refuses to run unless both
// emulator hosts are set, so it can never write to production.
//
//   FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 \
//   FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 \
//   node scripts/e2e/seed_emulator.cjs [--reset]

const admin = require('firebase-admin');

const projectId = 'luminary-axis-dashboard';
const firestoreHost = process.env.FIRESTORE_EMULATOR_HOST;
const authHost = process.env.FIREBASE_AUTH_EMULATOR_HOST;
if (!firestoreHost || !authHost) {
  console.error(
    'Refusing to seed: FIRESTORE_EMULATOR_HOST and FIREBASE_AUTH_EMULATOR_HOST must both be set.',
  );
  process.exit(1);
}
if (!/^(127\.0\.0\.1|localhost):/.test(firestoreHost) || !/^(127\.0\.0\.1|localhost):/.test(authHost)) {
  console.error('Refusing to seed: emulator hosts must be local.');
  process.exit(1);
}

admin.initializeApp({projectId});
const db = admin.firestore();
const auth = admin.auth();

// The same term calendar as production, so term maths matches what admins see.
const terms = [
  {termName: '2026 T2', termStartDate: 1774972800000, termEndDate: 1783180800000},
  {termName: '2026 T3', termStartDate: 1783958401000, termEndDate: 1791820801000},
  {termName: '2026 T4', termStartDate: 1791820802000, termEndDate: 1799596802000},
];

const templates = {
  e2e_tpl_physics: 'E2E PHYSICS',
  e2e_tpl_chemistry: 'E2E CHEMISTRY',
  e2e_tpl_maths: 'E2E MATHEMATICS',
};

const staff = [
  {email: 'admin@gmail.com', password: 'admin123', name: 'E2E Admin', role: 'admin'},
  {email: 'e2e.alpha@example.test', password: 'e2e-teacher', name: 'E2E Teacher Alpha', role: 'teacher'},
  {email: 'e2e.beta@example.test', password: 'e2e-teacher', name: 'E2E Teacher Beta', role: 'teacher'},
];

async function resetEmulators() {
  const firestoreUrl = `http://${firestoreHost}/emulator/v1/projects/${projectId}/databases/(default)/documents`;
  const authUrl = `http://${authHost}/emulator/v1/projects/${projectId}/accounts`;
  for (const url of [firestoreUrl, authUrl]) {
    const response = await fetch(url, {method: 'DELETE'});
    if (!response.ok) throw new Error(`Reset failed for ${url}: ${response.status}`);
  }
}

async function ensureUser({email, password, name, role}) {
  let user;
  try {
    user = await auth.getUserByEmail(email);
  } catch (error) {
    if (error.code !== 'auth/user-not-found') throw error;
    user = await auth.createUser({email, password, displayName: name});
  }
  await auth.setCustomUserClaims(user.uid, {role});
  await db.collection('users').doc(user.uid).set({
    name,
    role,
    email,
    invoiceIds: {},
    classes: [],
    offeredClassTemplates: [],
    agencyName: name,
    agencyContact: '+65 6000 0000',
    agencyEmail: email,
    agencyAddress: '1 Mock Street, Singapore 000001',
  });
  return user.uid;
}

async function main() {
  if (process.argv.includes('--reset')) await resetEmulators();
  await db.collection('global').doc('state').set({
    terms,
    currentTermNum: 1,
    temporalSchemaVersion: 1,
    temporalMigratedAt: admin.firestore.Timestamp.fromDate(new Date('2026-08-01T00:00:00Z')),
  });
  for (const [id, className] of Object.entries(templates)) {
    await db.collection('templates').doc(id).set({className});
  }
  for (const member of staff) {
    const uid = await ensureUser(member);
    console.log(`${member.role.padEnd(7)} ${member.email} -> ${uid}`);
  }
  console.log('Seeded mock terms, templates and staff.');
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
