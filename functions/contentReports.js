const crypto = require("node:crypto");
const { HttpsError } = require("firebase-functions/v2/https");
const { requiredDocId } = require("./firestoreIds");
const { assertSharePreviewOpen, currentShareOwnerDisplayName, shareSnapshotForCode } = require("./questionListShares");

const REPORT_REASONS = ["hate", "harassment", "sexual", "violence", "selfHarm", "spam", "other"];

/**
 * Stores one report of content another user wrote. The text is copied from Firestore, never taken
 * from the caller, so a report cannot put words in someone's mouth. Guests may report: they see
 * the same content.
 */
async function submitContentReport({ db, user, data, createServerTimestamp }) {
  const uid = authenticatedUID(user);
  if (!REPORT_REASONS.includes(data?.reason)) {
    throw new HttpsError("invalid-argument", "reason is not supported.");
  }
  const target = await reportedContent(db, uid, data);
  const reportRef = db.collection("contentReports").doc(reportId(uid, target));

  await db.runTransaction(async (transaction) => {
    const existing = await transaction.get(reportRef);
    if (existing.exists) {
      return;
    }
    // Guests have users/{uid} too (AuthModel.ensureExists). A report that commits after
    // account deletion must not keep the deleted reporter's uid.
    const reporter = await transaction.get(db.collection("users").doc(uid));
    if (!reporter.exists) {
      throw new HttpsError("failed-precondition", "This account is no longer available.");
    }
    await assertTargetStillVisible(transaction, db, uid, data);
    const now = createServerTimestamp();
    const storedTarget = { ...target };
    delete storedTarget.hashText;
    transaction.set(reportRef, {
      ...storedTarget,
      reason: data.reason,
      reporterId: uid,
      status: "open",
      createdAt: now,
      updatedAt: now,
    });
  });

  return { success: true };
}

/**
 * Blocks the author of a question or the owner of a share. The caller names the content, not the
 * person, because the app never shows another user's uid.
 * An answer has no known author, so the app offers no block there.
 */
async function blockUser({ db, user, data, createServerTimestamp }) {
  const uid = authenticatedUID(user);
  const blockedId = data?.shareId === undefined && data?.shareCode === undefined
    ? await questionAuthor(db, data)
    : (await visibleShare(db, uid, data)).ownerId;

  if (blockedId === null) {
    throw new HttpsError("failed-precondition", "This question has no author to block.");
  }
  if (blockedId === uid) {
    throw new HttpsError("failed-precondition", "You cannot block yourself.");
  }

  const blockRef = db.collection("users").doc(uid).collection("blockedUsers").doc(blockedId);
  await db.runTransaction(async (transaction) => {
    transaction.set(blockRef, { blockedAt: createServerTimestamp() });
  });
  return { success: true };
}

async function reportedContent(db, uid, data) {
  switch (data?.kind) {
  case "question": {
    const { questionId, question } = await visibleQuestion(db, data);
    const hashText = questionReportedText(question);
    return {
      kind: "question", questionId, shareId: null,
      reportedText: textOf(hashText), contentOwnerId: authorOf(question), hashText,
    };
  }
  case "answer": {
    const { questionId } = await visibleQuestion(db, { ...data, kind: "answer" });
    // answerStats counts equal answers together, so an answer has no single author.
    return {
      kind: "answer", questionId, shareId: null,
      reportedText: data.answer, contentOwnerId: null,
    };
  }
  case "share": {
    const share = await visibleShare(db, uid, data);
    const ownerDisplayName = await currentShareOwnerDisplayName(db, share);
    return {
      kind: "share", questionId: null, shareId: share.id,
      reportedText: `${textOf(ownerDisplayName)}: ${textOf(share.listName)}`, contentOwnerId: share.ownerId,
    };
  }
  default:
    throw new HttpsError("invalid-argument", "kind is not supported.");
  }
}

async function visibleQuestion(db, data) {
  const questionId = requiredDocId(data?.questionId, "questionId");
  const snapshot = await db.collection("questions").doc(questionId).get();
  return visibleQuestionFromSnapshot(questionId, snapshot, data);
}

function visibleQuestionFromSnapshot(questionId, snapshot, data) {
  const question = snapshot.data() || {};
  const isVisible = snapshot.exists && (
    question.source !== "userCreated" || !question.moderationStatus || question.moderationStatus === "approved"
  );
  if (!isVisible) {
    throw new HttpsError("not-found", "Question not found.");
  }
  if (data?.kind === "answer") {
    const isShown = typeof data.answer === "string"
      && Object.values(question.answerStats || {}).some((slot) => Object.hasOwn(slot || {}, data.answer));
    if (!isShown) {
      throw new HttpsError("not-found", "Answer not found.");
    }
  }
  return { questionId, question };
}

async function assertTargetStillVisible(transaction, db, uid, data) {
  if (data?.kind === "question" || data?.kind === "answer") {
    const questionId = requiredDocId(data?.questionId, "questionId");
    const snapshot = await transaction.get(db.collection("questions").doc(questionId));
    visibleQuestionFromSnapshot(questionId, snapshot, data);
    return;
  }
  if (data?.kind === "share") {
    await visibleShareInTransaction(transaction, db, uid, data);
  }
}

async function questionAuthor(db, data) {
  const { question } = await visibleQuestion(db, data);
  return authorOf(question);
}

// A recipient who accepted the share, now or before, has seen its content. Anyone who can open
// the preview has seen the list name and the owner name, so a share code is enough too.
async function visibleShare(db, uid, data) {
  if (data?.shareCode !== undefined && data?.shareId === undefined) {
    return shareFromPreview(db, uid, data.shareCode);
  }
  const shareId = requiredDocId(data?.shareId, "shareId");
  const shareRef = db.collection("questionListShares").doc(shareId);
  const [share, recipient] = await Promise.all([
    shareRef.get(),
    shareRef.collection("recipients").doc(uid).get(),
  ]);
  if (!share.exists || !recipient.exists) {
    throw new HttpsError("not-found", "Share not found.");
  }
  return { ...share.data(), id: shareId };
}

async function visibleShareInTransaction(transaction, db, uid, data) {
  if (data?.shareCode !== undefined && data?.shareId === undefined) {
    return shareFromPreview(db, uid, data.shareCode);
  }
  const shareId = requiredDocId(data?.shareId, "shareId");
  const shareRef = db.collection("questionListShares").doc(shareId);
  const [share, recipient] = await Promise.all([
    transaction.get(shareRef),
    transaction.get(shareRef.collection("recipients").doc(uid)),
  ]);
  if (!share.exists || !recipient.exists) {
    throw new HttpsError("not-found", "Share not found.");
  }
}

async function shareFromPreview(db, uid, rawShareCode) {
  const shareCode = requiredDocId(rawShareCode, "shareCode");
  const shareSnapshot = await shareSnapshotForCode(db, shareCode);
  const { share } = await assertSharePreviewOpen({ db, user: { uid }, shareSnapshot });
  return { ...share, id: shareSnapshot.id };
}

// A seeded question belongs to the app, also when createdBy holds the admin who added it.
function authorOf(question) {
  return question.source === "userCreated" && typeof question.createdBy === "string" ? question.createdBy : null;
}

function textOf(value) {
  return typeof value === "string" ? value.slice(0, 1000) : "";
}

// Store every language the question holds, so a change to any of them can be reported again.
// The caller sends no language: the server copies the trusted fields.
function questionReportedText(question) {
  const parts = [];
  if (typeof question.text === "string" && question.text.length > 0) {
    parts.push(question.text);
  }
  const localized = question.localizedTexts && typeof question.localizedTexts === "object"
    && !Array.isArray(question.localizedTexts)
    ? question.localizedTexts
    : {};
  for (const language of Object.keys(localized).sort()) {
    if (typeof localized[language] === "string" && localized[language].length > 0) {
      parts.push(`${language}: ${localized[language]}`);
    }
  }
  return parts.join("\n");
}

// One caller and one version of the content always give the same id, so repeating a report of
// the same text adds nothing. Changed text hashes differently and can be reported again.
function reportId(uid, target) {
  const digest = crypto.createHash("sha256").update(target.hashText ?? target.reportedText).digest("hex");
  const key = [uid, target.kind, target.questionId, target.shareId, digest];
  return crypto.createHash("sha256").update(JSON.stringify(key)).digest("hex");
}

function authenticatedUID(user) {
  if (!user?.uid) {
    throw new HttpsError("unauthenticated", "Authentication is required.");
  }
  return user.uid;
}

module.exports = {
  REPORT_REASONS,
  blockUser,
  submitContentReport,
};
