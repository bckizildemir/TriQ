// remove_questions.js against the local Firestore and Storage emulators. The project id is a demo-
// id, so nothing reaches a real Firebase project. From this folder, after `npm install`:
//
//   npx firebase-tools@15.36.0 emulators:exec --config ../../firebase.json \
//     --project demo-ttb-remove-questions --only firestore,storage \
//     "node --test remove_questions.emulator.spec.js"
const assert = require('node:assert/strict');
const { after, before, beforeEach, describe, test } = require('node:test');
const admin = require('firebase-admin');
const { FieldPath, FieldValue } = require('firebase-admin/firestore');

const { removeQuestions, reportLines } = require('./remove_questions');

const PROJECT_ID = 'demo-ttb-remove-questions';
const IDS = ['health-04', 'health-05'];

let db;
let bucket;

before(() => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST, 'run inside `firebase emulators:exec`');
  assert.ok(process.env.FIREBASE_STORAGE_EMULATOR_HOST, 'run inside `firebase emulators:exec`');
  process.env.STORAGE_EMULATOR_HOST = `http://${process.env.FIREBASE_STORAGE_EMULATOR_HOST}`;
  admin.initializeApp({ projectId: PROJECT_ID, storageBucket: `${PROJECT_ID}.appspot.com` });
  db = admin.firestore();
  bucket = admin.storage().bucket();
});

after(async () => {
  await admin.app().delete();
});

beforeEach(async () => {
  const response = await fetch(
    `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${PROJECT_ID}/databases/(default)/documents`,
    { method: 'DELETE' }
  );
  assert.ok(response.ok, `clearing the Firestore emulator failed: ${response.status}`);
  await bucket.deleteFiles({ force: true });
  await seed();
});

const SECRET = 'secret-answer';

async function seed() {
  const question = (contentId, extra = {}) => ({
    contentId, source: 'seeded', category: 'Health', text: `Soru ${contentId}`,
    localizedTexts: { en: `Question ${contentId}` }, ...extra,
  });
  const documents = {
    'questions/health-04': question('health-04', { favoriteUserIds: ['alice', 'bob'] }),
    'questions/health-04/userAnswers/alice': { userId: 'alice', answers: [SECRET] },
    'questions/health-04/userAnswers/bob': { userId: 'bob', answers: [SECRET] },
    'questions/health-04/serverState/answerStats': { slots: { 0: { [SECRET]: 2 } } },
    // An older document: its id is not its contentId.
    'questions/Xy12random': question('health-05', { favoriteUserIds: ['alice'] }),
    'questions/Xy12random/userAnswers/alice': { userId: 'alice', answers: [SECRET] },
    'questions/health-06': question('health-06', { favoriteUserIds: ['alice'] }),
    'questions/health-06/userAnswers/alice': { userId: 'alice', answers: ['kept'] },
    'users/alice': { username: 'alice' },
    'users/alice/favorites/health-04': { questionId: 'health-04' },
    'users/alice/favorites/health-06': { questionId: 'health-06' },
    'questionLists/list': { ownerId: 'alice', questionIds: ['health-04', 'health-06', 'Xy12random'] },
    'questionListShares/share': {
      ownerId: 'alice',
      questionIds: ['health-04', 'health-06'],
      ownerAnswerSnapshots: { 'health-04': [SECRET], 'health-06': ['kept'] },
    },
    'questionListShares/share/recipients/bob': {
      latestReplyAnswerSnapshots: { 'health-04': [SECRET], 'health-06': ['kept'] },
    },
    'contentReleases/release': { questionIds: ['health-04', 'health-06'] },
    'contentReports/about-04': { questionId: 'health-04', reporterId: 'bob' },
    'contentReports/about-06': { questionId: 'health-06', reporterId: 'bob' },
  };
  for (const [path, data] of Object.entries(documents)) {
    await db.doc(path).set(data);
  }
  for (const path of [
    'answers/alice/health-04/slot_0.jpg',
    // Uploaded, but the answer was never saved.
    'answers/carol/health-04/slot_1.jpg',
    'answers/alice/Xy12random/slot_0.jpg',
    'answers/alice/health-06/slot_0.jpg',
    'profiles/alice/profile.jpg',
  ]) {
    await bucket.file(path).save('jpg');
  }
}

// Every document and file, to compare before and after.
async function everything() {
  const documents = {};
  async function walk(collections) {
    for (const collection of collections) {
      for (const ref of await collection.listDocuments()) {
        const snapshot = await ref.get();
        if (snapshot.exists) documents[ref.path] = snapshot.data();
        await walk(await ref.listCollections());
      }
    }
  }
  await walk(await db.listCollections());
  const [files] = await bucket.getFiles();
  return { documents, files: files.map((file) => file.name).sort() };
}

function remove(options) {
  return removeQuestions({ db, bucket, ids: IDS, FieldValue, FieldPath, ...options });
}

const KEPT_PATHS = [
  'contentReleases/release',
  'contentReports/about-06',
  'questionListShares/share',
  'questionListShares/share/recipients/bob',
  'questionLists/list',
  'questions/health-06',
  'questions/health-06/userAnswers/alice',
  'users/alice',
  'users/alice/favorites/health-06',
];
const KEPT_FILES = ['answers/alice/health-06/slot_0.jpg', 'profiles/alice/profile.jpg'];

describe('remove_questions', () => {
  test('a dry run counts and changes nothing', async () => {
    const before_ = await everything();

    const report = await remove({ commit: false });

    assert.deepEqual(await everything(), before_);
    assert.deepEqual(report, [
      {
        id: 'health-04', documentIds: ['health-04'], texts: ['Question health-04'], answers: 2, favorites: 2, favoriteCopies: 1,
        answerImages: 2, lists: 1, shares: 1, releases: 1, reports: 1,
      },
      {
        id: 'health-05', documentIds: ['Xy12random'], texts: ['Question health-05'], answers: 1, favorites: 1, favoriteCopies: 0,
        answerImages: 1, lists: 1, shares: 0, releases: 0, reports: 0,
      },
    ]);
  });

  test('the printed report has no user id and no answer text', async () => {
    const text = reportLines(await remove({ commit: false }), false).join('\n');

    assert.doesNotMatch(text, /alice|bob|carol|secret/);
    assert.match(text, /health-05: question document Xy12random/);
  });

  test('an unknown id is reported as not found and removes nothing', async () => {
    const before_ = await everything();

    const report = await remove({ ids: ['helth-04'], commit: true });

    assert.deepEqual(await everything(), before_);
    assert.deepEqual(reportLines(report, true), [
      'helth-04: not found',
      'Not found: helth-04. Nothing was removed for it.',
    ]);
  });

  test('commit removes the named questions and what points at them, and nothing else', async () => {
    await remove({ commit: true });

    const { documents, files } = await everything();
    assert.deepEqual(Object.keys(documents).sort(), KEPT_PATHS);
    assert.deepEqual(files, KEPT_FILES);
    assert.deepEqual(documents['questionLists/list'].questionIds, ['health-06']);
    assert.deepEqual(documents['questionListShares/share'].questionIds, ['health-06']);
    assert.deepEqual(documents['questionListShares/share'].ownerAnswerSnapshots, { 'health-06': ['kept'] });
    assert.deepEqual(
      documents['questionListShares/share/recipients/bob'].latestReplyAnswerSnapshots,
      { 'health-06': ['kept'] }
    );
    assert.deepEqual(documents['contentReleases/release'].questionIds, ['health-06']);
  });

  test('a second commit finds nothing and succeeds', async () => {
    await remove({ commit: true });
    const afterFirst = await everything();

    const report = await remove({ commit: true });

    assert.deepEqual(await everything(), afterFirst);
    assert.deepEqual(report.map((entry) => entry.documentIds), [[], []]);
    assert.equal(report.reduce((sum, entry) => sum + entry.answers + entry.lists, 0), 0);
  });

  test('a run that fails halfway keeps the question, and the next run finishes', async () => {
    const realBucket = bucket;
    const broken = {
      getFiles: async (options) => {
        const [files] = await realBucket.getFiles(options);
        return [files.map((file) => ({
          name: file.name,
          delete: async () => { throw new Error('storage is down'); },
        }))];
      },
    };

    await assert.rejects(() => remove({ commit: true, bucket: broken }), /storage is down/);
    assert.ok((await db.doc('questions/health-04').get()).exists);

    await remove({ commit: true });
    assert.deepEqual(Object.keys((await everything()).documents).sort(), KEPT_PATHS);
  });

  test('refuses a question a user wrote, before anything changes', async () => {
    await db.doc('questions/theirs').set({ source: 'userCreated', createdBy: 'bob' });
    const before_ = await everything();

    await assert.rejects(
      () => remove({ ids: ['health-04', 'theirs'], commit: true }),
      /a question a user wrote/
    );

    assert.deepEqual(await everything(), before_);
  });
});
