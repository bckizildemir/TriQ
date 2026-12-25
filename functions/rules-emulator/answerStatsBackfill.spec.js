// Moves leftover public answer counts onto the private full-counts document (PR #352).
// Run inside `firebase emulators:exec` with a demo- project id, so nothing reaches a real
// Firebase project. Dry-run is the default: this suite never points the CLI at production.
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const path = require("node:path");
const { after, before, beforeEach, describe, test } = require("node:test");
const admin = require("firebase-admin");
const { Timestamp } = require("firebase-admin/firestore");

const PROJECT_ID = "demo-ttb-answer-stats-backfill";
const CLI = path.join(__dirname, "..", "answerStatsBackfill.cli.js");
const answeredAt = Timestamp.fromDate(new Date("2026-10-01T10:00:00Z"));
const SECRET_ANSWERS = ["Tea", "Unique", "My name is Ada", "I am Alice"];

let db;
let backfillAnswerStats;
let checkPublishedAnswerStats;
let saveQuestionAnswers;

before(() => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "run inside `firebase emulators:exec`");
  admin.initializeApp({ projectId: PROJECT_ID });
  db = admin.firestore();
  ({ backfillAnswerStats, checkPublishedAnswerStats } = require("../answerStatsBackfill"));
  ({ saveQuestionAnswers } = require("../questionMutations"));
});

after(async () => {
  await admin.app().delete();
});

beforeEach(async () => {
  await clearFirestore();
});

async function clearFirestore() {
  const host = process.env.FIRESTORE_EMULATOR_HOST;
  const response = await fetch(
    `http://${host}/emulator/v1/projects/${PROJECT_ID}/databases/(default)/documents`,
    { method: "DELETE" }
  );
  assert.ok(response.ok, `clearing the Firestore emulator failed: ${response.status}`);
}

async function data(docPath) {
  const snapshot = await db.doc(docPath).get();
  return snapshot.exists ? snapshot.data() : null;
}

async function seedOldQuestion(id, answerStats, extra = {}) {
  await db.doc(`questions/${id}`).set({
    source: "seeded",
    category: "Daily",
    answerStats,
    totalRespondents: extra.totalRespondents ?? 3,
    todayRespondents: 0,
    todayDate: "",
    ...extra,
  });
}

function publicCountsBelowThree(answerStats) {
  let count = 0;
  for (const slotStats of Object.values(answerStats || {})) {
    for (const value of Object.values(slotStats || {})) {
      if (value < 3) {
        count += 1;
      }
    }
  }
  return count;
}

function assertNoAnswerTexts(text) {
  for (const answer of SECRET_ANSWERS) {
    assert.equal(text.includes(answer), false, `output must not contain answer text`);
  }
}

function runCli(args = []) {
  const result = spawnSync(process.execPath, [CLI, ...args], {
    encoding: "utf8",
    env: {
      ...process.env,
      GCLOUD_PROJECT: PROJECT_ID,
      GOOGLE_CLOUD_PROJECT: PROJECT_ID,
    },
  });
  return result;
}

describe("answer stats backfill", () => {
  test("dry run is the default, prints counts, and leaves old public answers in place", async () => {
    await seedOldQuestion("old1", { 0: { Tea: 2, Unique: 1 } });

    const before = await data("questions/old1");
    const report = await backfillAnswerStats({ db });

    assert.equal(report.questionsScanned, 1);
    assert.equal(report.questionsToMove, 1);
    assert.equal(report.publicAnswersBelowThreshold, 2);
    assert.deepEqual(await data("questions/old1"), before);
    assert.equal(await data("questions/old1/serverState/answerStats"), null);
    assertNoAnswerTexts(JSON.stringify(report));
  });

  test("CLI dry run prints counts and never answer texts", async () => {
    await seedOldQuestion("old1", { 0: { Tea: 2, Unique: 1 } });

    const result = runCli([]);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /questionsScanned: 1/);
    assert.match(result.stdout, /wrote: false/);
    assert.match(result.stdout, /questionsToMove: 1/);
    assertNoAnswerTexts(result.stdout + result.stderr);
    assert.deepEqual((await data("questions/old1")).answerStats, { 0: { Tea: 2, Unique: 1 } });
    assert.equal(await data("questions/old1/serverState/answerStats"), null);
  });

  test("moves an unanswered old question to the new form and keeps the private counts", async () => {
    await seedOldQuestion("old1", { 0: { Tea: 2, Unique: 1 } });

    const report = await backfillAnswerStats({ db, write: true });
    assert.equal(report.questionsMoved, 1);

    const question = await data("questions/old1");
    assert.equal(publicCountsBelowThree(question.answerStats), 0);
    assert.deepEqual(question.answerStats, {});
    assert.deepEqual((await data("questions/old1/serverState/answerStats")).slots, {
      0: { Tea: 2, Unique: 1 },
    });

    const check = await checkPublishedAnswerStats({ db });
    assert.equal(check.ok, true);
    assert.equal(check.publicAnswersBelowThreshold, 0);
  });

  test("keeps private counts that already exist and republishes from them", async () => {
    await seedOldQuestion("kept1", { 0: { Tea: 2, Unique: 1 } });
    await db.doc("questions/kept1/serverState/answerStats").set({
      slots: { 0: { Tea: 4, Unique: 1, "My name is Ada": 1 } },
    });

    await backfillAnswerStats({ db, write: true });

    assert.deepEqual((await data("questions/kept1")).answerStats, { 0: { Tea: 4 } });
    assert.deepEqual((await data("questions/kept1/serverState/answerStats")).slots, {
      0: { Tea: 4, Unique: 1, "My name is Ada": 1 },
    });
  });

  test("a second write run is safe and changes nothing", async () => {
    await seedOldQuestion("old1", { 0: { Tea: 2, Unique: 1, Coffee: 3 } });
    await backfillAnswerStats({ db, write: true });
    const afterFirst = {
      question: await data("questions/old1"),
      full: await data("questions/old1/serverState/answerStats"),
    };

    const second = await backfillAnswerStats({ db, write: true });
    assert.equal(second.questionsMoved, 0);
    assert.equal(second.questionsAlreadyCurrent, 1);
    assert.deepEqual(await data("questions/old1"), afterFirst.question);
    assert.deepEqual(await data("questions/old1/serverState/answerStats"), afterFirst.full);
    assert.deepEqual(afterFirst.question.answerStats, { 0: { Coffee: 3 } });
    assert.deepEqual(afterFirst.full.slots, { 0: { Tea: 2, Unique: 1, Coffee: 3 } });
  });

  test("finishes a half-finished run without rewriting questions already moved", async () => {
    await seedOldQuestion("done1", { 0: { Coffee: 3 } });
    await db.doc("questions/done1/serverState/answerStats").set({
      slots: { 0: { Coffee: 3, Unique: 1 } },
    });
    await seedOldQuestion("old1", { 0: { Tea: 2, Unique: 1 } });

    const report = await backfillAnswerStats({ db, write: true });
    assert.equal(report.questionsScanned, 2);
    assert.equal(report.questionsAlreadyCurrent, 1);
    assert.equal(report.questionsMoved, 1);

    assert.deepEqual((await data("questions/done1")).answerStats, { 0: { Coffee: 3 } });
    assert.deepEqual((await data("questions/done1/serverState/answerStats")).slots, {
      0: { Coffee: 3, Unique: 1 },
    });
    assert.deepEqual((await data("questions/old1")).answerStats, {});
    assert.deepEqual((await data("questions/old1/serverState/answerStats")).slots, {
      0: { Tea: 2, Unique: 1 },
    });
  });

  test("a save during the run keeps the private counts and the new answer", async () => {
    for (let attempt = 0; attempt < 5; attempt += 1) {
      await clearFirestore();
      await seedOldQuestion("old1", { 0: { Tea: 2, Unique: 1 } }, { totalRespondents: 3 });

      const save = saveQuestionAnswers({
        db,
        user: { uid: "user-4", isAnonymous: true },
        data: { questionId: "old1", answers: ["Tea", "", ""] },
        createTimestampFromDate: (date) => Timestamp.fromDate(date),
      });
      const backfill = backfillAnswerStats({ db, write: true });
      await Promise.all([save, backfill]);

      const full = (await data("questions/old1/serverState/answerStats")).slots;
      assert.equal(full[0].Unique, 1, `attempt ${attempt}: private Unique count`);
      assert.equal(full[0].Tea, 3, `attempt ${attempt}: private Tea count`);
      assert.equal(publicCountsBelowThree((await data("questions/old1")).answerStats), 0);
      assert.deepEqual((await data("questions/old1")).answerStats, { 0: { Tea: 3 } });
    }

    const check = await checkPublishedAnswerStats({ db });
    assert.equal(check.ok, true);
  });

  test("counts it cannot read are reported and never replaced", async () => {
    const unreadable = [
      [{ 0: { Tea: 5 } }, { slots: [], other: 7 }],
      [{ 0: { Tea: 5 } }, { other: 7 }],
      [{ 0: { Tea: "5" } }, null],
      [{ 0: ["Tea"] }, null],
      [{ 0: { Tea: 5 } }, { slots: { 0: answeredAt } }],
    ];
    for (const [answerStats, full] of unreadable) {
      await clearFirestore();
      await seedOldQuestion("odd1", answerStats);
      if (full) await db.doc("questions/odd1/serverState/answerStats").set(full);

      const report = await backfillAnswerStats({ db, write: true });

      assert.equal(report.questionsUnreadable, 1);
      assert.equal(report.questionsMoved, 0);
      assert.deepEqual((await data("questions/odd1")).answerStats, answerStats);
      assert.deepEqual(await data("questions/odd1/serverState/answerStats"), full);
      assert.equal((await checkPublishedAnswerStats({ db })).ok, false);
    }
  });

  test("a public map that disagrees with the private counts fails the check until it is moved", async () => {
    const disagreeing = [
      [{ 0: { Tea: 0 } }, { slots: {} }, {}],
      [{ 0: { Tea: 3 } }, { slots: { 0: { Tea: 1 } } }, {}],
      [{ 0: { Tea: 3 } }, { slots: { 0: { Tea: 4 } }, other: 7 }, { 0: { Tea: 4 } }],
    ];
    for (const [answerStats, full, expected] of disagreeing) {
      await clearFirestore();
      await seedOldQuestion("old1", answerStats);
      await db.doc("questions/old1/serverState/answerStats").set(full);
      assert.equal((await checkPublishedAnswerStats({ db })).ok, false);

      await backfillAnswerStats({ db, write: true });

      assert.deepEqual((await data("questions/old1")).answerStats, expected);
      assert.deepEqual(await data("questions/old1/serverState/answerStats"), full);
      assert.equal((await checkPublishedAnswerStats({ db })).ok, true);
    }
  });

  test("a question nobody answered needs no move", async () => {
    await db.doc("questions/new1").set({ source: "seeded" });

    const report = await backfillAnswerStats({ db, write: true });

    assert.equal(report.questionsAlreadyCurrent, 1);
    assert.equal(await data("questions/new1/serverState/answerStats"), null);
    assert.equal((await checkPublishedAnswerStats({ db })).ok, true);
  });

  test("check fails while a public count below three is left", async () => {
    await seedOldQuestion("old1", { 0: { Tea: 2, Unique: 1 } });

    const check = await checkPublishedAnswerStats({ db });
    assert.equal(check.ok, false);
    assert.equal(check.publicAnswersBelowThreshold, 2);
    assertNoAnswerTexts(JSON.stringify(check));

    const cli = runCli(["--check"]);
    assert.notEqual(cli.status, 0);
    assertNoAnswerTexts(cli.stdout + cli.stderr);
  });
});

test("the suite ran against the emulator", () => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST);
});
