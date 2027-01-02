// The checks remove_questions.js makes before it opens any project. No Firebase needed:
// node --test remove_questions.test.js
const test = require('node:test');
const assert = require('node:assert/strict');

const { keyRefusal, parseArgs } = require('./remove_questions');

const STAGING = 'triq-staging-20261217';
const PRODUCTION = 'ttbp-9d652';

test('reads the project, the ids and stays a dry run', () => {
  assert.deepEqual(parseArgs(['--project', STAGING, 'health-04', 'health-05', 'health-04']), {
    projectId: STAGING,
    commit: false,
    ids: ['health-04', 'health-05'],
  });
});

test('only --commit turns deletion on', () => {
  assert.equal(parseArgs(['--project', PRODUCTION, 'health-04', '--commit']).commit, true);
  assert.match(parseArgs(['--project', PRODUCTION, 'health-04', '--comit']).error, /--comit/);
});

test('refuses a run without a known project', () => {
  assert.match(parseArgs(['health-04']).error, /--project/);
  assert.match(parseArgs(['--project']).error, /--project/);
  assert.match(parseArgs(['--project', 'prod', 'health-04']).error, /Refused: prod/);
  assert.match(parseArgs(['--project', 'toString', 'health-04']).error, /Refused/);
});

test('refuses no ids and a path in place of an id', () => {
  assert.match(parseArgs(['--project', STAGING]).error, /at least one/);
  assert.match(parseArgs(['--project', STAGING, 'questions/health-04']).error, /Not an option/);
});

test('refuses a key of another project', () => {
  assert.equal(keyRefusal(STAGING, STAGING), null);
  assert.match(keyRefusal(STAGING, PRODUCTION), /Refused/);
  assert.match(keyRefusal(PRODUCTION, undefined), /Refused/);
});
