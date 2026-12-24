// One-off move of leftover public answer counts onto questions/{id}/serverState/answerStats.
// Dry-run is the default. Writes go through a transaction per question so a save during the
// run cannot lose the private counts. Reports hold counts only: never answer texts.
const { FieldPath } = require("firebase-admin/firestore");
const {
  MIN_PEOPLE_TO_PUBLISH_ANSWER,
  fullAnswerStatsRef,
  fullAnswerStatsValue,
  publishedAnswerStats,
} = require("./answerStats");

const PAGE_SIZE = 100;

function normalizedSlots(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    return {};
  }
  const slots = {};
  for (const [slot, slotStats] of Object.entries(value)) {
    if (!slotStats || typeof slotStats !== "object" || Array.isArray(slotStats)) {
      continue;
    }
    const counts = {};
    for (const [answer, count] of Object.entries(slotStats)) {
      const number = typeof count === "number" ? count : Number(count);
      if (Number.isFinite(number) && number > 0) {
        counts[answer] = number;
      }
    }
    if (Object.keys(counts).length > 0) {
      slots[slot] = counts;
    }
  }
  return slots;
}

function publicAnswersBelowThreshold(answerStats) {
  let count = 0;
  const slots = normalizedSlots(answerStats);
  for (const slotStats of Object.values(slots)) {
    for (const value of Object.values(slotStats)) {
      if (value < MIN_PEOPLE_TO_PUBLISH_ANSWER) {
        count += 1;
      }
    }
  }
  return count;
}

function mapsEqual(left, right) {
  return JSON.stringify(canonicalSlots(left)) === JSON.stringify(canonicalSlots(right));
}

function canonicalSlots(value) {
  const slots = normalizedSlots(value);
  const canonical = {};
  for (const slot of Object.keys(slots).sort()) {
    canonical[slot] = {};
    for (const answer of Object.keys(slots[slot]).sort()) {
      canonical[slot][answer] = slots[slot][answer];
    }
  }
  return canonical;
}

function questionIsCurrent(question, fullStatsSnapshot) {
  if (!fullStatsSnapshot.exists) {
    return false;
  }
  const fullSlots = normalizedSlots(fullStatsSnapshot.data()?.slots);
  return mapsEqual(question.answerStats || {}, publishedAnswerStats(fullSlots));
}

async function forEachQuestion(db, visit) {
  let lastId = null;
  for (;;) {
    let query = db.collection("questions").orderBy(FieldPath.documentId()).limit(PAGE_SIZE);
    if (lastId) {
      query = query.startAfter(lastId);
    }
    const snapshot = await query.get();
    if (snapshot.empty) {
      return;
    }
    for (const document of snapshot.docs) {
      await visit(document);
    }
    lastId = snapshot.docs[snapshot.docs.length - 1].id;
    if (snapshot.size < PAGE_SIZE) {
      return;
    }
  }
}

async function inspectQuestion(db, questionRef) {
  const [questionSnapshot, fullStatsSnapshot] = await Promise.all([
    questionRef.get(),
    fullAnswerStatsRef(questionRef).get(),
  ]);
  if (!questionSnapshot.exists) {
    return null;
  }
  const question = questionSnapshot.data() || {};
  return {
    current: questionIsCurrent(question, fullStatsSnapshot),
    publicAnswersBelowThreshold: publicAnswersBelowThreshold(question.answerStats),
    hasPrivateCounts: fullStatsSnapshot.exists,
  };
}

async function moveQuestion(db, questionRef) {
  return db.runTransaction(async (transaction) => {
    const fullStatsRef = fullAnswerStatsRef(questionRef);
    const [questionSnapshot, fullStatsSnapshot] = await Promise.all([
      transaction.get(questionRef),
      transaction.get(fullStatsRef),
    ]);
    if (!questionSnapshot.exists) {
      return { moved: false, alreadyCurrent: false };
    }

    const question = questionSnapshot.data() || {};
    if (questionIsCurrent(question, fullStatsSnapshot)) {
      return { moved: false, alreadyCurrent: true };
    }

    // Keep private counts that a save already wrote. An old question still holds every
    // count on the public map, which is the fallback fullAnswerStatsValue uses.
    const rawSlots = fullAnswerStatsValue(fullStatsSnapshot, question);
    const fullSlots = normalizedSlots(
      rawSlots && typeof rawSlots === "object" ? rawSlots : question.answerStats
    );
    transaction.set(fullStatsRef, { slots: fullSlots });
    transaction.update(questionRef, { answerStats: publishedAnswerStats(fullSlots) });
    return { moved: true, alreadyCurrent: false };
  });
}

async function backfillAnswerStats({ db, write = false }) {
  const report = {
    wrote: write === true,
    questionsScanned: 0,
    questionsToMove: 0,
    questionsMoved: 0,
    questionsAlreadyCurrent: 0,
    questionsWithPrivateCounts: 0,
    publicAnswersBelowThreshold: 0,
  };

  await forEachQuestion(db, async (document) => {
    report.questionsScanned += 1;
    if (write === true) {
      const result = await moveQuestion(db, document.ref);
      if (result.alreadyCurrent) {
        report.questionsAlreadyCurrent += 1;
      }
      if (result.moved) {
        report.questionsMoved += 1;
        report.questionsToMove += 1;
      }
    }

    const inspection = await inspectQuestion(db, document.ref);
    if (!inspection) {
      return;
    }
    if (inspection.hasPrivateCounts) {
      report.questionsWithPrivateCounts += 1;
    }
    if (write !== true) {
      if (inspection.current) {
        report.questionsAlreadyCurrent += 1;
      } else {
        report.questionsToMove += 1;
      }
    }
    report.publicAnswersBelowThreshold += inspection.publicAnswersBelowThreshold;
  });

  return report;
}

async function checkPublishedAnswerStats({ db }) {
  const report = {
    ok: true,
    questionsScanned: 0,
    publicAnswersBelowThreshold: 0,
    questionsMissingPrivateCounts: 0,
  };

  await forEachQuestion(db, async (document) => {
    report.questionsScanned += 1;
    const inspection = await inspectQuestion(db, document.ref);
    if (!inspection) {
      return;
    }
    report.publicAnswersBelowThreshold += inspection.publicAnswersBelowThreshold;
    if (!inspection.hasPrivateCounts) {
      report.questionsMissingPrivateCounts += 1;
    }
  });

  report.ok = report.publicAnswersBelowThreshold === 0;
  return report;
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
