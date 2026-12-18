const test = require('node:test');
const assert = require('node:assert/strict');

const { USER_DATA_COLLECTIONS, parseArgs, refusalReason } = require('./stagingGuard');

test('production is refused by name or by key', () => {
  assert.match(refusalReason({ expectedProjectId: 'ttbp-9d652', serviceAccountProjectId: 'ttbp-9d652' }), /production/);
  assert.match(refusalReason({ expectedProjectId: 'triq-staging', serviceAccountProjectId: 'ttbp-9d652' }), /production/);
});

test('the project must be named and match the key', () => {
  assert.match(refusalReason({ serviceAccountProjectId: 'triq-staging' }), /--project/);
  assert.match(refusalReason({ expectedProjectId: 'triq-staging', serviceAccountProjectId: 'other' }), /not triq-staging/);
  assert.match(refusalReason({ expectedProjectId: 'triq-staging' }), /no project_id/);
});

test('a matching staging project is allowed', () => {
  assert.equal(refusalReason({ expectedProjectId: 'triq-staging', serviceAccountProjectId: 'triq-staging' }), null);
});

test('the reset is a dry run unless --commit is given', () => {
  assert.deepEqual(parseArgs(['--project', 'triq-staging']), { projectId: 'triq-staging', commit: false });
  assert.deepEqual(parseArgs(['--commit', '--project', 'triq-staging']), { projectId: 'triq-staging', commit: true });
});

test('owner-seeded content is never in the delete list', () => {
  for (const kept of ['categories', 'badges', 'contentReleases', 'aiConfig']) {
    assert.equal(USER_DATA_COLLECTIONS.includes(kept), false, kept);
  }
});
