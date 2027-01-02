#!/usr/bin/env node

/**
 * Removes seed questions from Firestore, with everything that hangs on them. Deleting a question
 * from questions.json does not do this: the seed scripts never delete a document.
 *
 * Only the ids given on the command line are touched. An id matches a question's document id or
 * its `contentId`. It is a dry run unless --commit is given. It prints counts, question ids and the
 * text of each seed question, never a user id or anything a user wrote. A question a user wrote is
 * refused.
 *
 * Prerequisites:
 *   1. npm install
 *   2. The service account key of the project, here (gitignored):
 *      serviceAccountKey.staging.json for staging, serviceAccountKey.json for production.
 *
 * Usage:
 *   node remove_questions.js --project triq-staging-20261217 health-04            # dry run
 *   node remove_questions.js --project triq-staging-20261217 health-04 --commit   # delete
 */

const fs = require('fs');
const path = require('path');

// The key file each project uses, as the other scripts name them. A project not listed here is
// refused.
const PROJECT_KEY_FILES = {
  'triq-staging-20261217': 'serviceAccountKey.staging.json',
  'ttbp-9d652': 'serviceAccountKey.json',
};
// Firestore allows 500 writes in one batch. Stay under it.
const BATCH_WRITE_LIMIT = 400;

// ─── Command line ────────────────────────────────────────────────────────────

function parseArgs(argv) {
  const args = { projectId: undefined, commit: false, ids: [] };
  for (let index = 0; index < argv.length; index += 1) {
    const value = argv[index];
    if (value === '--project') {
      args.projectId = argv[index + 1];
      index += 1;
    } else if (value === '--commit') {
      args.commit = true;
    } else if (/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(value)) {
      args.ids.push(value);
    } else {
      return { ...args, error: `Not an option or a question id: ${value}` };
    }
  }
  const allowed = Object.keys(PROJECT_KEY_FILES).join(' or ');
  if (!args.projectId) {
    return { ...args, error: `Name the project: --project ${allowed}.` };
  }
  if (!Object.hasOwn(PROJECT_KEY_FILES, args.projectId)) {
    return { ...args, error: `Refused: ${args.projectId} is not ${allowed}.` };
  }
  if (args.ids.length === 0) {
    return { ...args, error: 'Name at least one question id.' };
  }
  args.ids = [...new Set(args.ids)];
  return args;
}

/** Returns the reason the key must not be used, or null. */
function keyRefusal(projectId, keyProjectId) {
  return keyProjectId === projectId
    ? null
    : `Refused: the service account is for ${keyProjectId}, not ${projectId}.`;
}

// ─── Find ────────────────────────────────────────────────────────────────────

// The documents one command-line id stands for. The id itself is always swept, also when no
// document has it, so a run that stopped halfway can be finished.
async function questionTargets(db, id) {
  const questions = db.collection('questions');
  const [byId, byContentId] = await Promise.all([
    questions.doc(id).get(),
    questions.where('contentId', '==', id).get(),
  ]);
  const found = new Map(byContentId.docs.map((document) => [document.id, document.data()]));
  if (byId.exists) {
    found.set(id, byId.data());
  }
  return { found, sweepIds: [...new Set([id, ...found.keys()])] };
}

// Answer images are at answers/{uid}/{questionId}/{file}. One listing by the middle part also
// finds an image whose answer was never saved.
async function answerImages(bucket, questionId) {
  const [files] = await bucket.getFiles({ prefix: 'answers/' });
  return files.filter((file) => file.name.split('/')[2] === questionId);
}

function queries(db, questionId) {
  return {
    favoriteCopies: db.collectionGroup('favorites').where('questionId', '==', questionId),
    lists: db.collection('questionLists').where('questionIds', 'array-contains', questionId),
    shares: db.collection('questionListShares').where('questionIds', 'array-contains', questionId),
    releases: db.collection('contentReleases').where('questionIds', 'array-contains', questionId),
    reports: db.collection('contentReports').where('questionId', '==', questionId),
  };
}

/** What removing this id would touch. Reads only. */
async function countQuestion({ db, bucket, id, targets }) {
  const counts = {
    id,
    documentIds: [...targets.found.keys()],
    // Seed text, so the reader sees which question an id stands for.
    texts: [...targets.found.values()].map((data) => data.localizedTexts?.en ?? data.text ?? ''),
    answers: 0,
    favorites: 0,
    favoriteCopies: 0,
    answerImages: 0,
    lists: 0,
    shares: 0,
    releases: 0,
    reports: 0,
  };
  for (const data of targets.found.values()) {
    counts.favorites += Array.isArray(data.favoriteUserIds) ? data.favoriteUserIds.length : 0;
  }
  for (const questionId of targets.sweepIds) {
    const answers = await db.collection('questions').doc(questionId).collection('userAnswers').get();
    counts.answers += answers.size;
    counts.answerImages += (await answerImages(bucket, questionId)).length;
    for (const [name, query] of Object.entries(queries(db, questionId))) {
      counts[name] += (await query.get()).size;
    }
  }
  return counts;
}

// ─── Remove ──────────────────────────────────────────────────────────────────

async function writeInBatches(db, documents, write) {
  for (let start = 0; start < documents.length; start += BATCH_WRITE_LIMIT) {
    const batch = db.batch();
    for (const document of documents.slice(start, start + BATCH_WRITE_LIMIT)) {
      write(batch, document);
    }
    await batch.commit();
  }
}

async function deleteQueryResults(db, query) {
  const snapshot = await query.get();
  await writeInBatches(db, snapshot.docs, (batch, document) => batch.delete(document.ref));
}

// A share copies the list's question ids, the owner's answers per question and each recipient's
// reply per question. One transaction, because a reply reads the share before it writes a
// recipient: a reply that overlaps this either loses the question or is cleaned here.
async function removeFromShares({ db, query, questionId, FieldValue, FieldPath }) {
  const snapshot = await query.get();
  for (const share of snapshot.docs) {
    await db.runTransaction(async (transaction) => {
      const recipients = await transaction.get(share.ref.collection('recipients'));
      const reply = new FieldPath('latestReplyAnswerSnapshots', questionId);
      for (const recipient of recipients.docs) {
        if (Object.hasOwn(recipient.data()?.latestReplyAnswerSnapshots || {}, questionId)) {
          transaction.update(recipient.ref, reply, FieldValue.delete());
        }
      }
      transaction.update(
        share.ref,
        'questionIds', FieldValue.arrayRemove(questionId),
        new FieldPath('ownerAnswerSnapshots', questionId), FieldValue.delete(),
        'updatedAt', FieldValue.serverTimestamp()
      );
    });
  }
}

// The order of functions/accountDeletion.js (deleteOwnQuestion). The question document goes after
// everything that points at it, so a run that fails still finds it by its contentId next time.
async function removeQuestionId({ db, bucket, questionId, FieldValue, FieldPath }) {
  const question = db.collection('questions').doc(questionId);
  const found = queries(db, questionId);

  await deleteQueryResults(db, found.reports);
  const lists = await found.lists.get();
  await writeInBatches(db, lists.docs, (batch, document) => {
    batch.update(document.ref, {
      questionIds: FieldValue.arrayRemove(questionId),
      updatedAt: FieldValue.serverTimestamp(),
    });
  });
  await removeFromShares({ db, query: found.shares, questionId, FieldValue, FieldPath });
  const releases = await found.releases.get();
  await writeInBatches(db, releases.docs, (batch, document) => {
    batch.update(document.ref, { questionIds: FieldValue.arrayRemove(questionId) });
  });
  for (const file of await answerImages(bucket, questionId)) {
    await file.delete({ ignoreNotFound: true });
  }

  // Deleting a document does not delete its subcollections; recursiveDelete does. Answers and the
  // full answer counts first, then the question with anything else under it.
  await db.recursiveDelete(question.collection('userAnswers'));
  await db.recursiveDelete(question.collection('serverState'));
  await db.recursiveDelete(question);

  // Swept after the question is gone, so a copy or a report that landed during the delete is
  // included.
  await deleteQueryResults(db, found.favoriteCopies);
  await deleteQueryResults(db, found.reports);
}

/**
 * Counts what each id touches and, with `commit`, removes it. Every id is checked before the first
 * write, so a refused id leaves the database as it was.
 */
async function removeQuestions({ db, bucket, ids, commit, FieldValue, FieldPath }) {
  const plan = [];
  for (const id of ids) {
    const targets = await questionTargets(db, id);
    const userWritten = [...targets.found.values()].some((data) => data.source === 'userCreated');
    if (userWritten) {
      throw new Error(`Refused: ${id} is a question a user wrote, not a seed question. Nothing changed.`);
    }
    plan.push({ id, targets });
  }

  const report = [];
  for (const { id, targets } of plan) {
    report.push(await countQuestion({ db, bucket, id, targets }));
  }
  if (commit) {
    for (const { targets } of plan) {
      for (const questionId of targets.sweepIds) {
        await removeQuestionId({ db, bucket, questionId, FieldValue, FieldPath });
      }
    }
  }
  return report;
}

const LEFTOVER_COUNTS = [
  'answers', 'answerImages', 'favoriteCopies', 'lists', 'shares', 'releases', 'reports',
];

function countLines(entry) {
  return [
    `  answers ${entry.answers}, answer images ${entry.answerImages}`,
    `  favorites ${entry.favorites}, old favorite copies ${entry.favoriteCopies}`,
    `  lists ${entry.lists}, shares ${entry.shares}, releases ${entry.releases}, reports ${entry.reports}`,
  ];
}

const hasLeftovers = (entry) => LEFTOVER_COUNTS.some((name) => entry[name] > 0);
const ids = (entries) => entries.map((entry) => entry.id).join(', ');

// The closing lines say what happened, so a mistyped id never reads as removed.
function closingLines(report, commit) {
  if (!commit) {
    return ['Nothing changed. Add --commit to remove.'];
  }
  const found = report.filter((entry) => entry.documentIds.length > 0);
  const missing = report.filter((entry) => entry.documentIds.length === 0);
  const swept = missing.filter(hasLeftovers);
  const untouched = missing.filter((entry) => !hasLeftovers(entry));
  return [
    found.length > 0 && `Removed: ${ids(found)}. The numbers above are what was there before.`,
    swept.length > 0 && `Not found: ${ids(swept)}. Only what still pointed at it was removed.`,
    untouched.length > 0 && `Not found: ${ids(untouched)}. Nothing was removed for it.`,
  ].filter(Boolean);
}

function reportLines(report, commit) {
  const questions = report.flatMap((entry) => {
    if (entry.documentIds.length === 0) {
      return [`${entry.id}: not found`, ...(hasLeftovers(entry) ? countLines(entry) : [])];
    }
    return [
      `${entry.id}: question document ${entry.documentIds.join(', ')}`,
      ...entry.texts.map((text) => `  "${text}"`),
      ...countLines(entry),
    ];
  });
  return [...questions, ...closingLines(report, commit)];
}

// ─── Main ────────────────────────────────────────────────────────────────────

// Firebase names a default bucket in one of two ways, by the age of the project.
async function defaultBucket(storage, projectId) {
  for (const name of [`${projectId}.firebasestorage.app`, `${projectId}.appspot.com`]) {
    const [exists] = await storage.bucket(name).exists();
    if (exists) {
      return storage.bucket(name);
    }
  }
  throw new Error(`No default Storage bucket found for ${projectId}.`);
}

function fail(message) {
  console.error(message);
  process.exit(1);
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.error) fail(args.error);

  const keyFile = path.join(__dirname, PROJECT_KEY_FILES[args.projectId]);
  if (!fs.existsSync(keyFile)) {
    fail(`Service account key not found. Save it as ${keyFile}`);
  }
  const serviceAccount = JSON.parse(fs.readFileSync(keyFile, 'utf8'));
  const refusal = keyRefusal(args.projectId, serviceAccount.project_id);
  if (refusal) fail(refusal);

  const admin = require('firebase-admin');
  const { FieldValue, FieldPath } = require('firebase-admin/firestore');
  admin.initializeApp({ credential: admin.credential.cert(serviceAccount), projectId: args.projectId });
  const bucket = await defaultBucket(admin.storage(), args.projectId);

  console.log(`${args.commit ? 'REMOVING from' : 'DRY RUN on'} project ${args.projectId}`);
  const report = await removeQuestions({
    db: admin.firestore(),
    bucket,
    ids: args.ids,
    commit: args.commit,
    FieldValue,
    FieldPath,
  });
  reportLines(report, args.commit).forEach((line) => console.log(line));
}

if (require.main === module) {
  main().catch((error) => fail(error.message || String(error)));
}

module.exports = { keyRefusal, parseArgs, removeQuestions, reportLines };
