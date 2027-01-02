// The checks remove_questions.js makes before it opens any project. No Firebase needed:
// node --test remove_questions.test.js
const test = require('node:test');
const assert = require('node:assert/strict');

const { keyRefusal, parseArgs, reportLines } = require('./remove_questions');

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

const entry = (overrides) => ({
  id: 'health-04', documentIds: ['health-04'], texts: ['What do you notice?'], answers: 0, favorites: 0,
  favoriteCopies: 0, answerImages: 0, lists: 0, shares: 0, releases: 0, reports: 0, ...overrides,
});
const missing = entry({ id: 'helth-04', documentIds: [], texts: [] });

test('shows the text of each question, so a wrong but real id is seen', () => {
  const lines = reportLines([entry()], false);

  assert.ok(lines.includes('  "What do you notice?"'), lines.join('\n'));
  assert.equal(lines.at(-1), 'Nothing changed. Add --commit to remove.');
});

test('says an unknown id was not found, also with --commit', () => {
  for (const commit of [false, true]) {
    const lines = reportLines([missing], commit);

    assert.ok(lines.includes('helth-04: not found'), lines.join('\n'));
    assert.doesNotMatch(lines.join('\n'), /Removed/);
  }
  assert.equal(reportLines([missing], true).at(-1), 'Not found: helth-04. Nothing was removed for it.');
});

test('names what it removed and what it did not find', () => {
  const lines = reportLines([entry(), missing], true);

  assert.deepEqual(lines.slice(-2), [
    'Removed: health-04. The numbers above are what was there before.',
    'Not found: helth-04. Nothing was removed for it.',
  ]);
});

test('says so when only leftovers of a missing question were removed', () => {
  const lines = reportLines([entry({ id: 'health-05', documentIds: [], texts: [], lists: 2 })], true);

  assert.equal(lines.at(-1), 'Not found: health-05. Only what still pointed at it was removed.');
});
