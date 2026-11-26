#!/usr/bin/env node

// Temporary admin sign-in for verifying production behind the login.
//
// The account (uid `prod-verifier`) exists only while a verification runs:
//
//   node scripts/e2e/prod_verifier.cjs run [--max-minutes=30] -- <command...>
//
// `run` enables the Firebase Auth user with a new random password and the
// `role=admin` claim, writes its users/{uid} profile (so Firestore rules treat
// it as an admin), runs <command> with VERIFIER_EMAIL and VERIFIER_PASSWORD in
// its environment, then always tears it down: deletes the profile, removes the
// claim, revokes its sessions, disables the user and scrambles the password.
// The password is never written anywhere or printed.
//
//   node scripts/e2e/prod_verifier.cjs status   # is a session open?
//   node scripts/e2e/prod_verifier.cjs stop     # tear down after a crash
//
// While a session is open the account is listed among staff as
// "ZZ Prod Verifier (automated)". It teaches no classes, so it is never paid
// or billed. Verification should be read-only unless the operator approved
// a specific write.

const crypto = require('node:crypto');
const {spawn} = require('node:child_process');
const admin = require('firebase-admin');
const {initializeAdmin} = require('../firestore/firebase_cli_credential.cjs');

const UID = 'prod-verifier';
const EMAIL = 'prod-verifier@axis-dashboard.invalid';
const NAME = 'ZZ Prod Verifier (automated)';

const args = process.argv.slice(2);
const command = args[0];
const arg = (name) =>
  args.find((a) => a.startsWith(`--${name}=`))?.slice(name.length + 3);
const projectId = arg('project') ?? 'luminary-axis-dashboard';
const maxMinutes = Number(arg('max-minutes') ?? 30);

async function getUser() {
  try {
    return await admin.auth().getUser(UID);
  } catch (error) {
    if (error.code === 'auth/user-not-found') return null;
    throw error;
  }
}

async function open() {
  const password = crypto.randomBytes(24).toString('base64url');
  const existing = await getUser();
  if (existing && !existing.disabled) {
    throw new Error(
      'A verifier session is already open. Run `stop` first if it is stale.',
    );
  }
  if (existing) {
    await admin.auth().updateUser(UID, {password, disabled: false});
  } else {
    await admin.auth().createUser({
      uid: UID,
      email: EMAIL,
      emailVerified: true,
      password,
      displayName: NAME,
    });
  }
  await admin.auth().setCustomUserClaims(UID, {role: 'admin', verifier: true});
  await admin.firestore().collection('users').doc(UID).set({
    name: NAME,
    role: 'admin',
    email: EMAIL,
    agencyName: NAME,
    agencyContact: '',
    agencyEmail: '',
    agencyAddress: '',
    invoiceIds: {},
    offeredClassTemplates: [],
    classes: [],
    verifier: true,
    sessionOpenedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  console.error(`[verifier] session open: ${EMAIL} (uid ${UID}), ${projectId}`);
  return password;
}

async function close() {
  await admin.firestore().collection('users').doc(UID).delete();
  if (await getUser()) {
    await admin.auth().setCustomUserClaims(UID, null);
    await admin.auth().updateUser(UID, {
      disabled: true,
      password: crypto.randomBytes(24).toString('base64url'),
    });
    await admin.auth().revokeRefreshTokens(UID);
  }
  console.error('[verifier] session closed: profile deleted, user disabled');
}

async function status() {
  const user = await getUser();
  const profile = await admin.firestore().collection('users').doc(UID).get();
  console.log(
    JSON.stringify({
      authUser: user ? (user.disabled ? 'disabled' : 'ENABLED') : 'absent',
      claims: user?.customClaims ?? null,
      profile: profile.exists ? 'PRESENT' : 'absent',
    }),
  );
}

async function run() {
  const separator = args.indexOf('--');
  const child = separator < 0 ? [] : args.slice(separator + 1);
  if (child.length === 0) throw new Error('Usage: run [--max-minutes=N] -- <command...>');
  const password = await open();
  let exitCode = 1;
  try {
    exitCode = await new Promise((resolve) => {
      const proc = spawn(child[0], child.slice(1), {
        stdio: 'inherit',
        env: {...process.env, VERIFIER_EMAIL: EMAIL, VERIFIER_PASSWORD: password},
      });
      const timer = setTimeout(() => {
        console.error(`[verifier] ${maxMinutes} min limit reached; stopping`);
        proc.kill('SIGTERM');
      }, maxMinutes * 60 * 1000);
      const forward = (signal) => proc.kill(signal);
      process.on('SIGINT', forward);
      process.on('SIGTERM', forward);
      proc.on('exit', (code) => {
        clearTimeout(timer);
        resolve(code ?? 1);
      });
    });
  } finally {
    await close();
  }
  return exitCode;
}

(async () => {
  await initializeAdmin({admin, projectId});
  switch (command) {
    case 'run':
      process.exitCode = await run();
      break;
    case 'stop':
      await close();
      break;
    case 'status':
      await status();
      break;
    default:
      console.error('Usage: prod_verifier.cjs run|status|stop [--project=ID]');
      process.exitCode = 2;
  }
})().catch((error) => {
  console.error(`[verifier] ${error.message}`);
  process.exitCode = 1;
});
