// Copies questions/{id}.favoriteUserIds onto each user's private favorites. Run with
// `npm run test:rules`; the demo- project id never reaches a real Firebase project.
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const path = require("node:path");
const { after, before, beforeEach, test } = require("node:test");
const admin = require("firebase-admin");
const { addQuestionFavorites, toggleQuestionFavorite } = require("../questionMutations");
const { backfillFavorites, checkFavorites } = require("../favoritesBackfill");

const PROJECT_ID = "demo-ttb-favorites-backfill";
const CLI = path.join(__dirname, "..", "favoritesBackfill.cli.js");

let db;

before(() => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "run inside `firebase emulators:exec`");
  admin.initializeApp({ projectId: PROJECT_ID });
  db = admin.firestore();
});

after(() => admin.app().delete());

beforeEach(async () => {
  const response = await fetch(
    `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${PROJECT_ID}/databases/(default)/documents`,
    { method: "DELETE" }
  );
  assert.ok(response.ok, `clearing the Firestore emulator failed: ${response.status}`);
});

const seedQuestion = (id, favoriteUserIds) =>
  db.doc(`questions/${id}`).set({ source: "seeded", ...(favoriteUserIds && { favoriteUserIds }) });

async function favoritesOf(uid) {
  const snapshot = await db.collection(`users/${uid}/favorites`).get();
  return snapshot.docs.map((document) => document.id);
}

function runCli(args, env = process.env) {
  return spawnSync(process.execPath, [CLI, ...args], { encoding: "utf8", env });
}

test("a dry run counts and writes nothing", async () => {
  await seedQuestion("q1", ["alice", "bob"]);

  const report = await backfillFavorites({ db });

  assert.deepEqual(report, {
    wrote: false, questionsScanned: 1, copiesMissing: 2, copiesWithoutFavorite: 0, copiesWritten: 0, copiesRemoved: 0,
  });
  assert.deepEqual(await favoritesOf("alice"), []);
});

test("a write copies every favorite once, and a second run finds nothing to do", async () => {
  await seedQuestion("q1", ["alice", "bob", "alice"]);
  await seedQuestion("q2", ["alice"]);
  await seedQuestion("q3");

  const first = await backfillFavorites({ db, write: true });
  const second = await backfillFavorites({ db, write: true });

  assert.equal(first.copiesWritten, 3);
  assert.equal(second.copiesMissing, 0);
  assert.deepEqual(await favoritesOf("alice"), ["q1", "q2"]);
  assert.deepEqual(await favoritesOf("bob"), ["q1"]);
  assert.equal((await checkFavorites({ db })).ok, true);
});

test("more questions than a page and more users than a transaction holds are all copied", async () => {
  const uids = Array.from({ length: 450 }, (_, index) => `user-${index}`);
  await seedQuestion("popular", uids);
  await Promise.all(Array.from({ length: 205 }, (_, index) => seedQuestion(`q${index}`, ["alice"])));

  const report = await backfillFavorites({ db, write: true });

  assert.deepEqual(report, {
    wrote: true, questionsScanned: 206, copiesMissing: 655, copiesWithoutFavorite: 0, copiesWritten: 655, copiesRemoved: 0,
  });
  assert.equal((await favoritesOf("alice")).length, 205);
});

test("copies without a favorite fail the check, and a write removes them", async () => {
  await seedQuestion("q1", ["alice"]);
  await db.doc("users/bob/favorites/q1").set({ questionId: "q1" });
  await db.doc("users/bob/favorites/deleted").set({ questionId: "deleted" });

  assert.deepEqual(await checkFavorites({ db }), {
    ok: false, questionsScanned: 1, copiesMissing: 1, copiesWithoutFavorite: 2,
  });
  assert.equal((await backfillFavorites({ db })).copiesWithoutFavorite, 2);
  assert.deepEqual(await favoritesOf("bob"), ["deleted", "q1"]);

  assert.equal((await backfillFavorites({ db, write: true })).copiesRemoved, 2);
  assert.deepEqual(await favoritesOf("bob"), []);
  assert.equal((await checkFavorites({ db })).ok, true);
});

test("the callables keep both places in agreement, also for a favorite older than the copies", async () => {
  await seedQuestion("q1", ["alice"]);
  await seedQuestion("q2", []);
  const user = { uid: "alice", isAnonymous: false };

  await addQuestionFavorites({ db, user, data: { questionIds: ["q1", "q2"] } });
  assert.equal((await checkFavorites({ db })).ok, true);

  await toggleQuestionFavorite({ db, user, data: { questionId: "q1" } });
  assert.equal((await checkFavorites({ db })).ok, true);
  assert.deepEqual(await favoritesOf("alice"), ["q2"]);
});

test("a backfill that races with the user's own taps ends in agreement", async () => {
  const user = { uid: "alice", isAnonymous: false };
  await Promise.all(Array.from({ length: 12 }, (_, index) => seedQuestion(`q${index}`, ["alice", "bob"])));

  await Promise.all([
    backfillFavorites({ db, write: true }),
    ...Array.from({ length: 12 }, (_, index) =>
      toggleQuestionFavorite({ db, user, data: { questionId: `q${index}` } })),
  ]);

  assert.deepEqual(await favoritesOf("alice"), []);
  assert.equal((await checkFavorites({ db })).ok, true);
});

test("the command needs a named target and prints counts, never user ids", async () => {
  await seedQuestion("q1", ["alice"]);
  const { FIRESTORE_EMULATOR_HOST: _, ...withoutEmulator } = process.env;

  assert.match(runCli([], withoutEmulator).stderr, /Refusing to start/);
  assert.equal(runCli(["--write", "--check"]).status, 1);
  assert.equal(runCli(["--wriet"]).status, 1);
  assert.equal(runCli(["--check", "--project", PROJECT_ID]).status, 1);

  const written = runCli(["--write", "--project", PROJECT_ID]);
  assert.match(written.stdout, /copiesWritten: 1/);
  assert.doesNotMatch(written.stdout + written.stderr, /alice/);
  assert.equal(runCli(["--check", "--project", PROJECT_ID]).status, 0);
});
