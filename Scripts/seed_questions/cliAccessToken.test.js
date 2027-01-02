const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const { readdirSync, readFileSync } = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const { getAccessToken } = require('./cliAccessToken');

test('returns the CLI token without its newline', () => {
  assert.equal(getAccessToken(() => Buffer.from('made-up-token\n')), 'made-up-token');
});

test('says how to sign in when the CLI fails or prints nothing', () => {
  const failing = () => {
    throw new Error('someone@example.com is signed out');
  };
  assert.throws(() => getAccessToken(failing), (error) => {
    assert.match(error.message, /gcloud auth login/);
    assert.doesNotMatch(error.message, /example\.com/);
    return true;
  });
  assert.throws(() => getAccessToken(() => ''), /gcloud auth login/);
});

const credential = /client_secret|refresh_token|configstore/;
const scriptsWithCredentials = (dir) =>
  readdirSync(dir)
    .filter((name) => name.endsWith('.js') && !name.endsWith('.test.js'))
    .filter((name) => credential.test(readFileSync(path.join(dir, name), 'utf8')));

// File names only: this runs in a public CI log, so a failure must not print the source.
test('no seed script carries an OAuth client or reads the Firebase CLI login', () => {
  assert.deepEqual(scriptsWithCredentials(__dirname), []);
});

test('a dry run never deletes: --clean --dry-run is refused before anything is read', () => {
  const result = spawnSync(
    process.execPath,
    [path.join(__dirname, 'seed_with_cli_token.js'), '--clean', '--dry-run'],
    { encoding: 'utf8', env: { PATH: '/nonexistent' } } // no gcloud, so this can never reach production
  );
  assert.equal(result.status, 1);
  assert.match(result.stderr, /--clean and --dry-run/);
});
