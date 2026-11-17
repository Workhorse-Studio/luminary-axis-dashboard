const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

async function initializeAdmin({admin, projectId, projectRoot = process.cwd()}) {
  const firebaseToolsDirectory = process.env.FIREBASE_TOOLS_MODULE_DIR;
  if (!firebaseToolsDirectory) {
    admin.initializeApp(projectId ? {projectId} : {});
    return;
  }

  const auth = require(path.join(firebaseToolsDirectory, 'lib/auth'));
  const api = require(path.join(firebaseToolsDirectory, 'lib/api'));
  const account =
    auth.getProjectDefaultAccount(projectRoot) ?? auth.getGlobalDefaultAccount();
  if (account?.tokens?.refresh_token == null) {
    throw new Error('No Firebase CLI refresh token is available.');
  }

  const credentialDirectory = fs.mkdtempSync(
    path.join(os.tmpdir(), 'axis-firebase-cli-'),
  );
  const credentialPath = path.join(credentialDirectory, 'authorized_user.json');
  fs.writeFileSync(
    credentialPath,
    JSON.stringify({
      type: 'authorized_user',
      client_id: api.clientId(),
      client_secret: api.clientSecret(),
      refresh_token: account.tokens.refresh_token,
    }),
    {mode: 0o600},
  );
  process.env.GOOGLE_APPLICATION_CREDENTIALS = credentialPath;
  process.once('exit', () => {
    fs.rmSync(credentialDirectory, {recursive: true, force: true});
  });
  admin.initializeApp({
    projectId,
    credential: admin.credential.applicationDefault(),
  });
}

module.exports = {initializeAdmin};
