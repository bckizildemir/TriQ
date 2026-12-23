const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const { STAGING_PROJECT_ID, USER_DATA_COLLECTIONS, parseArgs, refusalReason } = require('./stagingGuard');

const STAGING = 'triq-staging-20261217';
const PRODUCTION = 'ttbp-9d652';

test('the one allowed project is the staging project .firebaserc names', () => {
  const aliases = JSON.parse(fs.readFileSync(path.join(__dirname, '../../.firebaserc'), 'utf8')).projects;
  assert.equal(STAGING_PROJECT_ID, STAGING);
  assert.equal(aliases.staging, STAGING);
});

test('every other project is refused, by name or by key', () => {
  for (const other of [PRODUCTION, 'triq-staging', 'triq-staging-placeholder', `${STAGING}-2`, 'someone-elses-app']) {
    const matching = refusalReason({ expectedProjectId: other, serviceAccountProjectId: other });
    assert.match(matching ?? 'allowed', /Refused/, `${other} with its own key`);
    const wrongName = refusalReason({ expectedProjectId: other, serviceAccountProjectId: STAGING });
    assert.match(wrongName ?? 'allowed', /Refused/, `${other} with the staging key`);
    const wrongKey = refusalReason({ expectedProjectId: STAGING, serviceAccountProjectId: other });
    assert.match(wrongKey ?? 'allowed', /Refused/, `staging with the key of ${other}`);
  }
});

test('the project must be named and the key must say which project it is for', () => {
  assert.match(refusalReason({ serviceAccountProjectId: STAGING }), /--project/);
  assert.match(refusalReason({ expectedProjectId: STAGING }), /no project_id/);
});

test('the staging project with its own key is allowed', () => {
  assert.equal(refusalReason({ expectedProjectId: STAGING, serviceAccountProjectId: STAGING }), null);
});

test('the reset is a dry run unless --commit is given', () => {
  assert.deepEqual(parseArgs(['--project', STAGING]), { projectId: STAGING, commit: false });
  assert.deepEqual(parseArgs(['--commit', '--project', STAGING]), { projectId: STAGING, commit: true });
});

test('owner-seeded content is never in the delete list', () => {
  for (const kept of ['categories', 'badges', 'contentReleases', 'aiConfig']) {
    assert.equal(USER_DATA_COLLECTIONS.includes(kept), false, kept);
  }
});

// The real reset_staging.js, run in a temp folder with a made-up key and a stand-in for firebase-admin
// that only writes down that it was called. No network, no real project, no real key.
function runReset(t, { keyProjectId, args }) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'reset-staging-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  for (const file of ['reset_staging.js', 'stagingGuard.js']) {
    fs.copyFileSync(path.join(__dirname, file), path.join(dir, file));
  }
  fs.writeFileSync(path.join(dir, 'serviceAccountKey.staging.json'), JSON.stringify({ project_id: keyProjectId }));
  const calls = path.join(dir, 'calls.log');
  const stub = path.join(dir, 'node_modules/firebase-admin');
  fs.mkdirSync(stub, { recursive: true });
  fs.writeFileSync(path.join(stub, 'index.js'), `
    const log = (line) => require('fs').appendFileSync(${JSON.stringify(calls)}, line + '\\n');
    module.exports = {
      credential: { cert: () => ({}) },
      initializeApp: (options) => log('initializeApp ' + options.projectId),
      firestore: () => ({
        collection: (name) => ({ count: () => ({ get: async () => ({ data: () => ({ count: 0 }) }) }), name }),
        recursiveDelete: async (ref) => log('recursiveDelete ' + ref.name),
      }),
      auth: () => ({ listUsers: async () => ({ users: [] }), deleteUsers: async () => log('deleteUsers') }),
    };`);
  // No NODE_PATH, so the copy can only find the stand-in.
  const { NODE_PATH, ...env } = process.env;
  const result = spawnSync(process.execPath, [path.join(dir, 'reset_staging.js'), ...args], { encoding: 'utf8', env });
  return { ...result, calls: fs.existsSync(calls) ? fs.readFileSync(calls, 'utf8') : '' };
}

test('reset_staging.js stops before it touches Firebase when the project or the key is not staging', (t) => {
  for (const [keyProjectId, named] of [
    [PRODUCTION, PRODUCTION],
    ['someone-elses-app', 'someone-elses-app'],
    ['someone-elses-app', STAGING],
    [STAGING, 'someone-elses-app'],
  ]) {
    const run = runReset(t, { keyProjectId, args: ['--project', named, '--commit'] });
    const label = `--project ${named} with the key of ${keyProjectId}`;
    assert.equal(run.calls, '', `${label}: Firebase was called`);
    assert.equal(run.status, 1, label);
    assert.match(run.stderr, /Refused/, label);
  }
});

test('reset_staging.js without --project stops before it touches Firebase', (t) => {
  const run = runReset(t, { keyProjectId: STAGING, args: ['--commit'] });
  assert.equal(run.calls, '');
  assert.equal(run.status, 1);
  assert.match(run.stderr, /--project/);
});

test('reset_staging.js on staging without --commit only counts', (t) => {
  const run = runReset(t, { keyProjectId: STAGING, args: ['--project', STAGING] });
  assert.equal(run.status, 0, run.stderr);
  assert.equal(run.calls, `initializeApp ${STAGING}\n`);
  assert.match(run.stdout, /Nothing changed/);
});
