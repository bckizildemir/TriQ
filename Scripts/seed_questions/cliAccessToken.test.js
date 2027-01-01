const assert = require('node:assert/strict');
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

test('no seed script carries an OAuth client or reads the Firebase CLI login', () => {
  for (const name of readdirSync(__dirname).filter((n) => n.endsWith('.js') && !n.endsWith('.test.js'))) {
    assert.doesNotMatch(readFileSync(path.join(__dirname, name), 'utf8'), /client_secret|refresh_token|configstore/, name);
  }
});
