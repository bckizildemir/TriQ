#!/usr/bin/env node
// Writes TTB/Configuration/BadgeDefinitions.json to the `badges` collection of one Firebase project.
// Run it through Scripts/seed_badges.sh, which names the project.

const fs = require('fs');
const path = require('path');
const admin = require('firebase-admin');

const ROOT = path.join(__dirname, '..', '..');
const readJSON = (file) => JSON.parse(fs.readFileSync(file, 'utf8'));

async function main() {
  const alias = process.argv[2];
  const projectId = readJSON(path.join(ROOT, '.firebaserc')).projects[alias];
  if (!projectId) throw new Error('Name the Firebase project: staging or prod.');

  const options = { projectId };
  // The emulator needs no key.
  if (!process.env.FIRESTORE_EMULATOR_HOST) {
    const keyFile = process.env.TRIQ_SERVICE_ACCOUNT_FILE;
    if (!keyFile) throw new Error(`Set TRIQ_SERVICE_ACCOUNT_FILE to the key file of ${projectId}.`);
    const key = readJSON(keyFile);
    if (key.project_id !== projectId) {
      throw new Error(`Refused: the key is for ${key.project_id}, not ${projectId}.`);
    }
    options.credential = admin.credential.cert(key);
  }
  admin.initializeApp(options);

  const db = admin.firestore();
  const badges = readJSON(path.join(ROOT, 'TTB', 'Configuration', 'BadgeDefinitions.json'));
  const batch = db.batch();
  for (const { id, ...data } of badges) {
    batch.set(db.collection('badges').doc(id), data, { merge: true });
  }
  await batch.commit();
  console.log(`Uploaded ${badges.length} badges to ${projectId}.`);
}

main().catch((error) => {
  console.error(`Badge seeding failed: ${error.message}`);
  process.exit(1);
});
