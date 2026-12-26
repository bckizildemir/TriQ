const crypto = require("node:crypto");
const { HttpsError } = require("firebase-functions/v2/https");
const { requiredDocId } = require("./firestoreIds");
const { assertSharePreviewOpen, currentShareOwnerDisplayName, shareSnapshotForCode } = require("./questionListShares");

const REPORT_REASONS = ["hate", "harassment", "sexual", "violence", "selfHarm", "spam", "other"];

// Trimming would make a report or a block point at different content than the caller named.
function exactDocId(value, field) {
  if (typeof value === "string" && value !== value.trim()) {
    throw new HttpsError("invalid-argument", `${field} is not a valid id.`);
  }
  return requiredDocId(value, field);
}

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
    await assertCallerExists(transaction, db, uid);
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
 * The block keeps the name shown with the content: the caller cannot read another profile, so the
 * list of blocked people has no other source for it. Blocks from before this have no name.
 * An answer has no known author, so the app offers no block there.
 */
async function blockUser({ db, user, data, createServerTimestamp }) {
  const uid = authenticatedUID(user);
  const { blockedId, displayName } = data?.shareId === undefined && data?.shareCode === undefined
    ? await questionAuthor(db, data)
    : await shareOwner(db, uid, data);

  if (blockedId === null) {
    throw new HttpsError("failed-precondition", "This question has no author to block.");
  }
  if (blockedId === uid) {
    throw new HttpsError("failed-precondition", "You cannot block yourself.");
  }

  const blockRef = db.collection("users").doc(uid).collection("blockedUsers").doc(blockedId);
  await db.runTransaction(async (transaction) => {
    await assertCallerExists(transaction, db, uid);
    transaction.set(blockRef, {
      blockedAt: createServerTimestamp(),
      ...(displayName.length > 0 ? { displayName } : {}),
    });
  });
  return { success: true };
}

// Guests have users/{uid} too (AuthModel.ensureExists). A write that commits after the account
// deletion must not keep the deleted caller's uid.
async function assertCallerExists(transaction, db, uid) {
  const caller = await transaction.get(db.collection("users").doc(uid));
  if (!caller.exists) {
    throw new HttpsError("failed-precondition", "This account is no longer available.");
  }
}

async function reportedContent(db, uid, data) {
  switch (data?.kind) {
  case "question": {
    const { questionId, question } = await visibleQuestion(db, data);
    const hashText = questionHashText(question);
    return {
      kind: "question", questionId, shareId: null,
      reportedText: questionReportedText(question), contentOwnerId: authorOf(question), hashText,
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
  const questionId = exactDocId(data?.questionId, "questionId");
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
    const questionId = exactDocId(data?.questionId, "questionId");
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
  return { blockedId: authorOf(question), displayName: shownName(question.creatorUsername) };
}

async function shareOwner(db, uid, data) {
  const share = await visibleShare(db, uid, data);
  return { blockedId: share.ownerId, displayName: shownName(await currentShareOwnerDisplayName(db, share)) };
}

function shownName(value) {
  return typeof value === "string" ? value.trim().slice(0, 80) : "";
}

// A recipient who accepted the share, now or before, has seen its content. Anyone who can open
// the preview has seen the list name and the owner name, so a share code is enough too.
async function visibleShare(db, uid, data) {
  if (data?.shareCode !== undefined && data?.shareId === undefined) {
    return shareFromPreview(db, uid, data.shareCode);
  }
  const shareId = exactDocId(data?.shareId, "shareId");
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
    return shareFromPreviewInTransaction(transaction, db, uid, data.shareCode);
  }
  const shareId = exactDocId(data?.shareId, "shareId");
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
  const shareCode = exactDocId(rawShareCode, "shareCode");
  const shareSnapshot = await shareSnapshotForCode(db, shareCode);
  const { share } = await assertSharePreviewOpen({ db, user: { uid }, shareSnapshot });
  return { ...share, id: shareSnapshot.id };
}

async function shareFromPreviewInTransaction(transaction, db, uid, rawShareCode) {
  const shareCode = exactDocId(rawShareCode, "shareCode");
  const found = await shareSnapshotForCode(db, shareCode);
  const shareRef = db.collection("questionListShares").doc(found.id);
  const shareSnapshot = await transaction.get(shareRef);
  if (!shareSnapshot.exists || shareSnapshot.data()?.shareCode !== shareCode) {
    throw new HttpsError("not-found", "Share link not found.");
  }
  const { share } = await assertSharePreviewOpen({
    db,
    user: { uid },
    shareSnapshot,
    get: (ref) => transaction.get(ref),
  });
  return { ...share, id: shareSnapshot.id };
}

// A seeded question belongs to the app, also when createdBy holds the admin who added it.
function authorOf(question) {
  return question.source === "userCreated" && typeof question.createdBy === "string" ? question.createdBy : null;
}

function textOf(value) {
  return typeof value === "string" ? value.slice(0, 1000) : "";
}

function localizedQuestionTexts(question) {
  return question.localizedTexts && typeof question.localizedTexts === "object"
    && !Array.isArray(question.localizedTexts)
    ? question.localizedTexts
    : {};
}

function questionLanguagePairs(question) {
  const localized = localizedQuestionTexts(question);
  return Object.keys(localized).sort()
    .filter((language) => typeof localized[language] === "string" && localized[language].length > 0)
    .map((language) => [language, localized[language]]);
}

// Hash the original text and each language on its own, so moving a field boundary cannot
// reuse a dismissed report.
function questionHashText(question) {
  const text = typeof question.text === "string" ? question.text : "";
  return JSON.stringify([text, ...questionLanguagePairs(question)]);
}

// Store every language the question holds, so a change to any of them can be reported again.
// The caller sends no language: the server copies the trusted fields. Each language keeps a
// share of the 1000-character store, so a long original cannot hide the translations.
function questionReportedText(question) {
  const parts = [];
  if (typeof question.text === "string" && question.text.length > 0) {
    parts.push(question.text);
  }
  for (const [language, text] of questionLanguagePairs(question)) {
    parts.push(`${language}: ${text}`);
  }
  if (parts.length === 0) {
    return "";
  }
  const separators = parts.length - 1;
  const available = Math.max(parts.length, 1000 - separators);
  const base = Math.floor(available / parts.length);
  let extra = available % parts.length;
  return parts.map((part) => {
    const room = base + (extra > 0 ? 1 : 0);
    if (extra > 0) {
      extra -= 1;
    }
    return part.slice(0, room);
  }).join("\n");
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
