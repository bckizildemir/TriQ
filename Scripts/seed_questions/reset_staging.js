#!/usr/bin/env node

/**
 * Resets the STAGING Firebase project to a known state (docs/adr/0014): deletes every user, every Auth
 * account and all user data, then re-seeds the questions. Owner-seeded content (categories, badges,
 * contentReleases, aiConfig) stays. It runs only on the staging project named in stagingGuard.js.
 *
 * Prerequisites:
 *   1. npm install
 *   2. A service account key for the STAGING project, saved as serviceAccountKey.staging.json here
 *      (gitignored). Never use the production key.
 *
 * Usage:
 *   node reset_staging.js --project triq-staging-20261217            # dry run: counts only
 *   node reset_staging.js --project triq-staging-20261217 --commit   # delete and re-seed
 */

const admin = require('firebase-admin');
const { spawnSync } = require('child_process');
const fs = require('fs');
const path = require('path');

const { USER_DATA_COLLECTIONS, parseArgs, refusalReason } = require('./stagingGuard');

const SERVICE_ACCOUNT_FILE = path.join(__dirname, 'serviceAccountKey.staging.json');

function fail(message) {
  console.error(message);
  process.exit(1);
}

async function deleteAllAuthUsers(auth, commit) {
  let count = 0;
  let pageToken;
  do {
    const page = await auth.listUsers(1000, pageToken);
    const uids = page.users.map((user) => user.uid);
    count += uids.length;
    if (commit && uids.length > 0) {
      await auth.deleteUsers(uids);
    }
    pageToken = page.pageToken;
  } while (pageToken);
  return count;
}

async function main() {
  const { projectId, commit } = parseArgs(process.argv.slice(2));
  if (!fs.existsSync(SERVICE_ACCOUNT_FILE)) {
    fail(`Staging service account key not found. Save it as ${SERVICE_ACCOUNT_FILE}`);
  }
  const serviceAccount = JSON.parse(fs.readFileSync(SERVICE_ACCOUNT_FILE, 'utf8'));
  const refusal = refusalReason({ expectedProjectId: projectId, serviceAccountProjectId: serviceAccount.project_id });
  if (refusal) fail(refusal);

  admin.initializeApp({ credential: admin.credential.cert(serviceAccount), projectId });
  const db = admin.firestore();
  console.log(`${commit ? 'RESET' : 'DRY RUN'} of staging project ${projectId}`);

  for (const name of USER_DATA_COLLECTIONS) {
    const count = (await db.collection(name).count().get()).data().count;
    console.log(`  ${name}: ${count} top-level document(s)${commit ? ', deleting with subcollections' : ''}`);
    if (commit) await db.recursiveDelete(db.collection(name));
  }

  const authCount = await deleteAllAuthUsers(admin.auth(), commit);
  console.log(`  Auth accounts: ${authCount}${commit ? ' deleted' : ''}`);

  if (!commit) {
    console.log('Nothing changed. Add --commit to delete and re-seed.');
    return;
  }

  const seeded = spawnSync(process.execPath, [path.join(__dirname, 'seed.js')], {
    stdio: 'inherit',
    env: { ...process.env, TRIQ_SERVICE_ACCOUNT_FILE: SERVICE_ACCOUNT_FILE },
  });
  if (seeded.status !== 0) fail('Re-seeding the questions failed; staging has no questions now.');
  console.log('Staging reset done.');
}

main().catch((error) => fail(error.stack || String(error)));
