// One-off move of leftover public answer counts onto questions/{id}/serverState/answerStats.
// Dry-run is the default. Writes go through a transaction per question so a save during the
// run cannot lose the private counts. Reports hold counts only: never answer texts.
const { isDeepStrictEqual } = require("node:util");
const { FieldPath } = require("firebase-admin/firestore");
const {
  MIN_PEOPLE_TO_PUBLISH_ANSWER,
  fullAnswerStatsRef,
  fullAnswerStatsValue,
  publishedAnswerStats,
} = require("./answerStats");

const PAGE_SIZE = 100;

// A Firestore map only: a Timestamp or bytes also has entries, which would read as answers.
function isMap(value) {
  return value !== null && typeof value === "object" && Object.getPrototypeOf(value) === Object.prototype;
}

function isCountMap(value) {
  return isMap(value) && Object.values(value).every((slotStats) =>
    isMap(slotStats) && Object.values(slotStats).every(Number.isFinite)
  );
}

// Compares the raw public map, so nothing left there can hide behind a clean-up of the values.
function stateOf(questionSnapshot, fullStatsSnapshot) {
  const answerStats = questionSnapshot.data()?.answerStats ?? {};
  const fullSlots = fullAnswerStatsValue(fullStatsSnapshot, { answerStats });
  if (!isCountMap(fullSlots)) {
    return { status: "unreadable" };
  }
  const published = publishedAnswerStats(fullSlots);
  const needsPrivateCounts = !fullStatsSnapshot.exists && Object.keys(fullSlots).length > 0;
  return needsPrivateCounts || !isDeepStrictEqual(answerStats, published)
    ? { status: "toMove", fullSlots, published }
    : { status: "current" };
}

function publicAnswersBelowThreshold(answerStats) {
  return Object.values(answerStats ?? {})
    .flatMap((slotStats) => Object.values(slotStats ?? {}))
    .filter((count) => !(count >= MIN_PEOPLE_TO_PUBLISH_ANSWER))
    .length;
}

async function forEachQuestion(db, visit) {
  let lastId = null;
  for (;;) {
    let query = db.collection("questions").orderBy(FieldPath.documentId()).limit(PAGE_SIZE);
    if (lastId) {
      query = query.startAfter(lastId);
    }
    const snapshot = await query.get();
    for (const document of snapshot.docs) {
      await visit(document.ref);
    }
    if (snapshot.size < PAGE_SIZE) {
      return;
    }
    lastId = snapshot.docs[snapshot.docs.length - 1].id;
  }
}

async function moveQuestion(db, questionRef) {
  return db.runTransaction(async (transaction) => {
    const fullStatsRef = fullAnswerStatsRef(questionRef);
    const [questionSnapshot, fullStatsSnapshot] = await transaction.getAll(questionRef, fullStatsRef);
    if (!questionSnapshot.exists) {
      return false;
    }
    const state = stateOf(questionSnapshot, fullStatsSnapshot);
    if (state.status !== "toMove") {
      return false;
    }
    // Private counts that a save already wrote are the truth: only the public map changes then.
    if (!fullStatsSnapshot.exists) {
      transaction.set(fullStatsRef, { slots: state.fullSlots });
    }
    transaction.update(questionRef, { answerStats: state.published });
    return true;
  });
}

async function backfillAnswerStats({ db, write = false }) {
  const report = {
    wrote: write === true,
    questionsScanned: 0,
    questionsToMove: 0,
    questionsMoved: 0,
    questionsAlreadyCurrent: 0,
    questionsUnreadable: 0,
    questionsWithPrivateCounts: 0,
    publicAnswersBelowThreshold: 0,
  };

  await forEachQuestion(db, async (questionRef) => {
    report.questionsScanned += 1;
    const moved = write === true && await moveQuestion(db, questionRef);
    const [questionSnapshot, fullStatsSnapshot] = await db.getAll(questionRef, fullAnswerStatsRef(questionRef));
    if (moved) {
      report.questionsToMove += 1;
      report.questionsMoved += 1;
    }
    if (!questionSnapshot.exists) {
      return;
    }
    const { status } = stateOf(questionSnapshot, fullStatsSnapshot);
    if (status === "unreadable") {
      report.questionsUnreadable += 1;
    } else if (!moved) {
      report[status === "toMove" ? "questionsToMove" : "questionsAlreadyCurrent"] += 1;
    }
    report.questionsWithPrivateCounts += fullStatsSnapshot.exists ? 1 : 0;
    report.publicAnswersBelowThreshold += publicAnswersBelowThreshold(questionSnapshot.data()?.answerStats);
  });

  return report;
}

async function checkPublishedAnswerStats({ db }) {
  const report = await backfillAnswerStats({ db });
  const { questionsScanned, questionsToMove, questionsUnreadable, publicAnswersBelowThreshold: belowThreshold } = report;
  return {
    ok: questionsToMove === 0 && questionsUnreadable === 0 && belowThreshold === 0,
    questionsScanned,
    questionsToMove,
    questionsUnreadable,
    publicAnswersBelowThreshold: belowThreshold,
  };
}

function formatCounts(report) {
  return Object.entries(report)
    .map(([key, value]) => `${key}: ${value}`)
    .join("\n");
}

module.exports = {
  backfillAnswerStats,
  checkPublishedAnswerStats,
  formatCounts,
};
