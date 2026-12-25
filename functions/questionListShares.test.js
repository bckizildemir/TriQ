const test = require("node:test");
const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { createRequire } = require("node:module");
const { compileFunction } = require("node:vm");
const { HttpsError } = require("firebase-functions/v2/https");

const { deleteQuestionList } = require("./questionLists");
const {
  acceptQuestionListShare,
  createQuestionListShare,
  disableQuestionListShare,
  leaveQuestionListShare,
  markQuestionListShareReplySeen,
  previewQuestionListShare,
  regenerateQuestionListShareLink,
  revokeQuestionListShare,
  revokeSharesForSourceList,
  sendQuestionListShareReply,
} = require("./questionListShares");

test("question list shares require permanent accounts for create and accept", async () => {
  const db = createFakeDb({
    "questionLists/list-1": {
      ownerId: "owner",
      name: "Private",
      questionIds: ["q1"],
    },
  });

  await assert.rejects(
    () => createQuestionListShare({
      db,
      user: { uid: "guest", isAnonymous: true },
      data: { listId: "list-1" },
      createServerTimestamp: () => "now",
    }),
    (error) => error.code === "permission-denied"
  );

  await assert.rejects(
    () => acceptQuestionListShare({
      db,
      user: { uid: "guest", isAnonymous: true },
      data: { shareCode: "code" },
      createServerTimestamp: () => "now",
    }),
    (error) => error.code === "permission-denied"
  );
});

test("preview returns only summary metadata while create snapshots text answers", async () => {
  const db = createFakeDb({
    "users/owner": { username: "Berke" },
    "questionLists/list-1": {
      ownerId: "owner",
      name: "Friends",
      questionIds: ["q1"],
    },
    "questions/q1/userAnswers/owner": {
      userId: "owner",
      answers: [" One ", "", "Three"],
    },
  });

  const created = await createQuestionListShare({
    db,
    user: { uid: "owner", isAnonymous: false },
    data: { listId: "list-1", includeOwnerAnswers: true },
    createServerTimestamp: () => "now",
    createShareCode: () => "share-code",
  });

  assert.equal(created.shareCode, "share-code");
  const share = db.getDocument(`questionListShares/${created.shareId}`);
  assert.deepEqual(share.ownerAnswerSnapshots, { q1: ["One", "", "Three"] });

  const preview = await previewQuestionListShare({
    db,
    user: {},
    data: { shareCode: "share-code" },
  });

  assert.deepEqual(preview, {
    shareId: created.shareId,
    shareCode: "share-code",
    listName: "Friends",
    ownerDisplayName: "Berke",
    questionCount: 1,
    includeOwnerAnswers: true,
    recipientCap: 25,
    acceptedRecipientCount: 0,
    isAccepted: false,
    previewQuestions: [],
    previewOverflowCount: 1,
    isOwner: false,
  });
  assert.equal(Object.hasOwn(preview, "ownerAnswerSnapshots"), false);
  assert.equal(Object.hasOwn(preview, "questionIds"), false);
});

test("preview returns the owner's current name without writing the share document", async () => {
  const db = createFakeDb({
    "users/owner": { username: "NewName" },
    "questionListShares/share-1": {
      ownerId: "owner",
      ownerDisplayName: "OldName",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      recipientCap: 25,
      acceptedRecipientCount: 0,
      status: "active",
      isLinkEnabled: true,
    },
  });
  const before = structuredClone(db.getDocument("questionListShares/share-1"));

  const preview = await previewQuestionListShare({
    db,
    user: {},
    data: { shareCode: "code-1" },
  });

  assert.equal(preview.ownerDisplayName, "NewName");
  assert.deepEqual(db.getDocument("questionListShares/share-1"), before);
  assert.equal(db.getDocument("questionListShares/share-1").ownerDisplayName, "OldName");
});

test("accept refreshes the stored owner display name on the share document", async () => {
  const db = createFakeDb({
    "users/owner": { username: "NewName" },
    "users/recipient": { username: "Friend" },
    "questionListShares/share-1": {
      ownerId: "owner",
      ownerDisplayName: "OldName",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      recipientCap: 25,
      acceptedRecipientCount: 0,
      status: "active",
      isLinkEnabled: true,
    },
  });

  await acceptQuestionListShare({
    db,
    user: { uid: "recipient", isAnonymous: false },
    data: { shareCode: "code-1" },
    createServerTimestamp: () => "now",
  });

  assert.equal(db.getDocument("questionListShares/share-1").ownerDisplayName, "NewName");
});

function previewShareDocuments(extra = {}) {
  const documents = {
    "users/owner": { username: "Berke" },
    "questionListShares/share-1": {
      ownerId: "owner",
      ownerDisplayName: "Berke",
      listName: "Friends",
      questionIds: ["q1", "q2", "q3", "q4", "q5", "q6", "q7", "q8"],
      shareCode: "code-1",
      includeOwnerAnswers: true,
      ownerAnswerSnapshots: { q1: ["secret owner answer", "", ""] },
      recipientCap: 25,
      acceptedRecipientCount: 0,
      status: "active",
      isLinkEnabled: true,
    },
    "questions/q1": { source: "seeded", localizedTexts: { tr: "Birinci?" }, category: "Daily" },
    "questions/q2": { source: "userCreated", moderationStatus: "rejected", text: "Hidden?" },
    "questions/q3": { source: "seeded", text: "Third?", category: "Work" },
    "questions/q4": { source: "seeded", text: "Fourth?", category: "Life" },
    "questions/q5": { source: "seeded", text: "Fifth?", category: "Life" },
    "questions/q6": { source: "seeded", text: "Sixth?", category: "Life" },
    "questions/q7": { source: "seeded", text: "Seventh?", category: "Life" },
    "questions/q8": { source: "seeded", text: "Eighth?", category: "Life" },
  };
  return { ...documents, ...extra };
}

test("preview returns up to five shareable question texts, the overflow count and no answers", async () => {
  const db = createFakeDb(previewShareDocuments());

  const preview = await previewQuestionListShare({
    db,
    user: { uid: "stranger" },
    data: { shareCode: "code-1" },
  });

  assert.deepEqual(preview.previewQuestions, [
    { text: "Birinci?", category: "Daily" },
    { text: "Third?", category: "Work" },
    { text: "Fourth?", category: "Life" },
    { text: "Fifth?", category: "Life" },
    { text: "Sixth?", category: "Life" },
  ]);
  assert.equal(preview.questionCount, 8);
  assert.equal(preview.previewOverflowCount, 3);
  assert.equal(preview.isOwner, false);
  // includeOwnerAnswers is reported, but no answer text or question id reaches a previewer.
  assert.equal(preview.includeOwnerAnswers, true);
  assert.doesNotMatch(JSON.stringify(preview), /secret owner answer|ownerAnswerSnapshots|"id"/);
});

test("preview flags the owner and never flags guests or other accounts", async () => {
  const db = createFakeDb(previewShareDocuments());
  const data = { shareCode: "code-1" };

  assert.equal((await previewQuestionListShare({ db, user: { uid: "owner" }, data })).isOwner, true);
  assert.equal((await previewQuestionListShare({ db, user: {}, data })).isOwner, false);
  assert.equal((await previewQuestionListShare({ db, user: { uid: "other" }, data })).isOwner, false);
});

test("preview shows no questions for a link that is not claimable", async () => {
  const db = createFakeDb(previewShareDocuments({
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      status: "revoked",
      isLinkEnabled: false,
    },
  }));

  await assert.rejects(
    () => previewQuestionListShare({ db, user: { uid: "stranger" }, data: { shareCode: "code-1" } }),
    (error) => error.code === "failed-precondition"
  );
});

test("owner can mark a recipient reply as seen", async () => {
  const db = createFakeDb({
    "questionListShares/share-1": { ownerId: "owner", status: "active" },
    "questionListShares/share-1/recipients/r1": {
      recipientId: "r1",
      status: "accepted",
      unreadByOwner: true,
      latestReplyAnswerSnapshots: { q1: ["a", "", ""] },
    },
    "questionListShares/share-1/recipients/r2": { recipientId: "r2", unreadByOwner: true },
  });

  const result = await markQuestionListShareReplySeen({
    db,
    user: { uid: "owner", isAnonymous: false },
    data: { shareId: "share-1", recipientId: "r1" },
    createServerTimestamp: () => "seen-time",
  });

  assert.deepEqual(result, { success: true });
  const recipient = db.getDocument("questionListShares/share-1/recipients/r1");
  assert.equal(recipient.unreadByOwner, false);
  assert.equal(recipient.seenByOwnerAt, "seen-time");
  assert.equal(recipient.updatedAt, "seen-time");
  assert.deepEqual(recipient.latestReplyAnswerSnapshots, { q1: ["a", "", ""] });
  // Only the named recipient is cleared.
  assert.equal(db.getDocument("questionListShares/share-1/recipients/r2").unreadByOwner, true);
});

test("an owner marking a missing recipient reply seen gets a typed not-found without a write", async () => {
  const sharePath = "questionListShares/share-1";
  const existingPath = `${sharePath}/recipients/r1`;
  const missingPath = `${sharePath}/recipients/missing`;
  const share = { ownerId: "owner", status: "active" };
  const existing = { recipientId: "r1", unreadByOwner: true };
  const db = createFakeDb({ [sharePath]: share, [existingPath]: existing });

  await assert.rejects(
    () => markQuestionListShareReplySeen({
      db,
      user: { uid: "owner", isAnonymous: false },
      data: { shareId: "share-1", recipientId: "missing" },
      createServerTimestamp: () => "now",
    }),
    (error) => error instanceof HttpsError && error.code === "not-found"
  );

  assert.equal(db.getDocument(missingPath), undefined);
  assert.deepEqual(db.getDocument(existingPath), existing);
  assert.deepEqual(db.getDocument(sharePath), share);
});

test("marking a reply seen is refused for non-owners, guests, missing shares and bad ids", async () => {
  const db = createFakeDb({
    "questionListShares/share-1": { ownerId: "owner", status: "active" },
    "questionListShares/share-1/recipients/r1": { recipientId: "r1", unreadByOwner: true },
  });
  const call = (user, data) => markQuestionListShareReplySeen({
    db,
    user,
    data,
    createServerTimestamp: () => "now",
  });

  for (const recipientId of ["r1", "missing"]) {
    await assert.rejects(
      () => call({ uid: "r1", isAnonymous: false }, { shareId: "share-1", recipientId }),
      (error) => error instanceof HttpsError
        && error.code === "permission-denied"
        && error.message === "Shared question list is not available."
    );
  }
  assert.equal(db.getDocument("questionListShares/share-1/recipients/missing"), undefined);
  await assert.rejects(
    () => call({ uid: "owner", isAnonymous: true }, { shareId: "share-1", recipientId: "r1" }),
    (error) => error.code === "permission-denied"
  );
  await assert.rejects(
    () => call({ uid: "owner", isAnonymous: false }, { shareId: "missing", recipientId: "r1" }),
    (error) => error.code === "not-found"
  );
  await assert.rejects(
    () => call({ uid: "owner", isAnonymous: false }, { shareId: "share-1" }),
    (error) => error.code === "invalid-argument"
  );
  assert.equal(db.getDocument("questionListShares/share-1/recipients/r1").unreadByOwner, true);
});

test("create allows sharing an empty question list", async () => {
  const db = createFakeDb({
    "users/owner": { username: "Berke" },
    "questionLists/list-empty": {
      ownerId: "owner",
      name: "Empty plan",
      questionIds: [],
    },
  });

  const created = await createQuestionListShare({
    db,
    user: { uid: "owner", isAnonymous: false },
    data: { listId: "list-empty", includeOwnerAnswers: true },
    createServerTimestamp: () => "now",
    createShareCode: () => "empty code",
  });

  assert.equal(created.shareCode, "empty code");
  assert.equal(created.shareURL, "https://triq.web.app/share/lists/empty%20code");
  const share = db.getDocument(`questionListShares/${created.shareId}`);
  assert.deepEqual(share.questionIds, []);
  assert.deepEqual(share.ownerAnswerSnapshots, {});
});

test("accept is idempotent and enforces recipient cap", async () => {
  const db = createFakeDb({
    "users/recipient": { username: "Ada" },
    "users/blocked": { username: "Grace" },
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      recipientCap: 1,
      acceptedRecipientCount: 0,
      status: "active",
      isLinkEnabled: true,
    },
  });

  await acceptQuestionListShare({
    db,
    user: { uid: "recipient", isAnonymous: false },
    data: { shareCode: "code-1" },
    createServerTimestamp: () => "accepted",
  });
  await acceptQuestionListShare({
    db,
    user: { uid: "recipient", isAnonymous: false },
    data: { shareCode: "code-1" },
    createServerTimestamp: () => "again",
  });

  assert.equal(db.getDocument("questionListShares/share-1").acceptedRecipientCount, 1);
  assert.deepEqual(db.getDocument("questionListShares/share-1/recipients/recipient"), {
    recipientId: "recipient",
    recipientDisplayName: "Ada",
    status: "accepted",
    acceptedAt: "accepted",
    latestReplyAnswerSnapshots: {},
    repliedAt: null,
    unreadByOwner: false,
    updatedAt: "accepted",
  });

  const acceptedPreview = await previewQuestionListShare({
    db,
    user: { uid: "recipient" },
    data: { shareCode: "code-1" },
  });
  assert.equal(acceptedPreview.isAccepted, true);

  await assert.rejects(
    () => acceptQuestionListShare({
      db,
      user: { uid: "blocked", isAnonymous: false },
      data: { shareCode: "code-1" },
      createServerTimestamp: () => "blocked",
    }),
    (error) => error.code === "resource-exhausted"
  );
});

test("share documents never carry recipient identities", async () => {
  const db = createFakeDb({
    "users/owner": { username: "Berke" },
    "users/first": { username: "Ada" },
    "users/second": { username: "Grace" },
    "questionLists/list-1": {
      ownerId: "owner",
      name: "Friends",
      questionIds: ["q1"],
    },
  });

  const created = await createQuestionListShare({
    db,
    user: { uid: "owner", isAnonymous: false },
    data: { listId: "list-1" },
    createServerTimestamp: () => "now",
    createShareCode: () => "code-1",
  });

  assert.equal(Object.hasOwn(db.getDocument(`questionListShares/${created.shareId}`), "recipientIds"), false);

  for (const uid of ["first", "second"]) {
    await acceptQuestionListShare({
      db,
      user: { uid, isAnonymous: false },
      data: { shareCode: "code-1" },
      createServerTimestamp: () => "accepted",
    });
  }

  // An accepted recipient can read the whole share document, so it must not name anyone.
  const share = db.getDocument(`questionListShares/${created.shareId}`);
  assert.equal(Object.hasOwn(share, "recipientIds"), false);
  assert.equal(JSON.stringify(share).includes("first"), false);
  assert.equal(JSON.stringify(share).includes("second"), false);
  assert.equal(share.acceptedRecipientCount, 2);

  // Identities live only in the recipients subcollection, which recipients cannot read.
  assert.equal(db.getDocument(`questionListShares/${created.shareId}/recipients/first`).recipientId, "first");
  assert.equal(db.getDocument(`questionListShares/${created.shareId}/recipients/second`).recipientId, "second");
});

test("recipient cap counts accepted recipient documents rather than a stored counter", async () => {
  const db = createFakeDb({
    "users/blocked": { username: "Grace" },
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      recipientCap: 2,
      // Understates reality, as a share written before the count was derived would.
      acceptedRecipientCount: 0,
      status: "active",
      isLinkEnabled: true,
    },
    "questionListShares/share-1/recipients/first": { recipientId: "first", status: "accepted" },
    "questionListShares/share-1/recipients/second": { recipientId: "second", status: "accepted" },
  });

  await assert.rejects(
    () => acceptQuestionListShare({
      db,
      user: { uid: "blocked", isAnonymous: false },
      data: { shareCode: "code-1" },
      createServerTimestamp: () => "blocked",
    }),
    (error) => error.code === "resource-exhausted"
  );
});

test("recipients who left do not consume cap slots", async () => {
  const db = createFakeDb({
    "users/joining": { username: "Ada" },
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      recipientCap: 2,
      acceptedRecipientCount: 2,
      status: "active",
      isLinkEnabled: true,
    },
    "questionListShares/share-1/recipients/staying": { recipientId: "staying", status: "accepted" },
    "questionListShares/share-1/recipients/departed": { recipientId: "departed", status: "left" },
  });

  await acceptQuestionListShare({
    db,
    user: { uid: "joining", isAnonymous: false },
    data: { shareCode: "code-1" },
    createServerTimestamp: () => "accepted",
  });

  assert.equal(db.getDocument("questionListShares/share-1").acceptedRecipientCount, 2);
});

test("leaving recomputes the accepted recipient count from recipient documents", async () => {
  const db = createFakeDb({
    "questionListShares/share-1": {
      ownerId: "owner",
      shareCode: "code-1",
      recipientCap: 25,
      // Stale counter: the recipient documents are the source of truth.
      acceptedRecipientCount: 7,
      status: "active",
      isLinkEnabled: true,
    },
    "questionListShares/share-1/recipients/leaving": { recipientId: "leaving", status: "accepted" },
    "questionListShares/share-1/recipients/staying": { recipientId: "staying", status: "accepted" },
  });

  await leaveQuestionListShare({
    db,
    user: { uid: "leaving", isAnonymous: false },
    data: { shareId: "share-1" },
    createServerTimestamp: () => "left",
  });

  const share = db.getDocument("questionListShares/share-1");
  assert.equal(share.acceptedRecipientCount, 1);
  assert.equal(Object.hasOwn(share, "recipientIds"), false);
  assert.equal(db.getDocument("questionListShares/share-1/recipients/leaving").status, "left");
  assert.equal(db.getDocument("questionListShares/share-1/recipients/staying").status, "accepted");
});

test("recipient send replaces the latest reply snapshot", async () => {
  const db = createFakeDb({
    "users/recipient": { username: "Ada" },
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      status: "active",
      isLinkEnabled: true,
    },
    "questionListShares/share-1/recipients/recipient": {
      recipientId: "recipient",
      status: "accepted",
    },
    "questions/q1/userAnswers/recipient": {
      userId: "recipient",
      answers: ["Old", "", ""],
    },
  });

  await sendQuestionListShareReply({
    db,
    user: { uid: "recipient", isAnonymous: false },
    data: { shareId: "share-1" },
    createServerTimestamp: () => "first",
  });
  db.setDocument("questions/q1/userAnswers/recipient", {
    userId: "recipient",
    answers: ["New", "Two", ""],
  });
  await sendQuestionListShareReply({
    db,
    user: { uid: "recipient", isAnonymous: false },
    data: { shareId: "share-1" },
    createServerTimestamp: () => "second",
  });

  const recipient = db.getDocument("questionListShares/share-1/recipients/recipient");
  assert.deepEqual(recipient.latestReplyAnswerSnapshots, { q1: ["New", "Two", ""] });
  assert.equal(recipient.repliedAt, "second");
  assert.equal(recipient.unreadByOwner, true);
});

test("owner can revoke a share and accepted recipients lose reply access", async () => {
  const db = createFakeDb({
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      status: "active",
      isLinkEnabled: true,
    },
    "questionListShares/share-1/recipients/recipient": {
      recipientId: "recipient",
      status: "accepted",
    },
  });

  await revokeQuestionListShare({
    db,
    user: { uid: "owner", isAnonymous: false },
    data: { shareId: "share-1" },
    createServerTimestamp: () => "revoked",
  });

  assert.equal(db.getDocument("questionListShares/share-1").status, "revoked");
  assert.equal(db.getDocument("questionListShares/share-1").isLinkEnabled, false);
  assert.equal(db.getDocument("questionListShares/share-1/recipients/recipient").status, "revoked");

  await assert.rejects(
    () => sendQuestionListShareReply({
      db,
      user: { uid: "recipient", isAnonymous: false },
      data: { shareId: "share-1" },
      createServerTimestamp: () => "after",
    }),
    (error) => error.code === "not-found"
  );
});

test("owner can disable and regenerate a share link", async () => {
  const db = createFakeDb({
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "old-code",
      status: "active",
      isLinkEnabled: true,
    },
  });

  await disableQuestionListShare({
    db,
    user: { uid: "owner", isAnonymous: false },
    data: { shareId: "share-1" },
    createServerTimestamp: () => "disabled",
  });
  await assert.rejects(
    () => previewQuestionListShare({ db, user: {}, data: { shareCode: "old-code" } }),
    (error) => error.code === "failed-precondition"
  );

  const regenerated = await regenerateQuestionListShareLink({
    db,
    user: { uid: "owner", isAnonymous: false },
    data: { shareId: "share-1" },
    createServerTimestamp: () => "regenerated",
    createShareCode: () => "new code",
  });

  assert.equal(regenerated.shareCode, "new code");
  assert.equal(regenerated.shareURL, "https://triq.web.app/share/lists/new%20code");
  assert.equal(db.getDocument("questionListShares/share-1").ownerDisplayName, "TriQ user");
  await assert.rejects(
    () => previewQuestionListShare({ db, user: {}, data: { shareCode: "old-code" } }),
    (error) => error.code === "not-found"
  );
  const preview = await previewQuestionListShare({ db, user: {}, data: { shareCode: "new code" } });
  assert.equal(preview.shareId, "share-1");
});

test("disabling a link keeps existing recipients able to re-enter", async () => {
  const db = createFakeDb({
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code",
      status: "active",
      isLinkEnabled: true,
      recipientCap: 25,
    },
    "questionListShares/share-1/recipients/recipient": {
      recipientId: "recipient",
      status: "accepted",
      acceptedAt: "accepted",
    },
  });

  await disableQuestionListShare({
    db,
    user: { uid: "owner", isAnonymous: false },
    data: { shareId: "share-1" },
    createServerTimestamp: () => "disabled",
  });

  const preview = await previewQuestionListShare({
    db,
    user: { uid: "recipient", isAnonymous: false },
    data: { shareCode: "code" },
  });
  assert.equal(preview.isAccepted, true);
  assert.equal(preview.shareId, "share-1");

  await acceptQuestionListShare({
    db,
    user: { uid: "recipient", isAnonymous: false },
    data: { shareCode: "code" },
    createServerTimestamp: () => "re-accepted",
  });
  assert.equal(
    db.getDocument("questionListShares/share-1/recipients/recipient").acceptedAt,
    "accepted"
  );

  // A disabled link still refuses new claims.
  await assert.rejects(
    () => previewQuestionListShare({
      db,
      user: { uid: "stranger", isAnonymous: false },
      data: { shareCode: "code" },
    }),
    (error) => error.code === "failed-precondition"
  );
  await assert.rejects(
    () => acceptQuestionListShare({
      db,
      user: { uid: "stranger", isAnonymous: false },
      data: { shareCode: "code" },
      createServerTimestamp: () => "now",
    }),
    (error) => error.code === "failed-precondition"
  );
});

test("revocation withdraws access even from accepted recipients", async () => {
  const db = createFakeDb({
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code",
      status: "active",
      isLinkEnabled: true,
    },
    "questionListShares/share-1/recipients/recipient": {
      recipientId: "recipient",
      status: "accepted",
    },
  });

  await revokeQuestionListShare({
    db,
    user: { uid: "owner", isAnonymous: false },
    data: { shareId: "share-1" },
    createServerTimestamp: () => "revoked",
  });

  await assert.rejects(
    () => previewQuestionListShare({
      db,
      user: { uid: "recipient", isAnonymous: false },
      data: { shareCode: "code" },
    }),
    (error) => error.code === "failed-precondition"
  );
  await assert.rejects(
    () => acceptQuestionListShare({
      db,
      user: { uid: "recipient", isAnonymous: false },
      data: { shareCode: "code" },
      createServerTimestamp: () => "now",
    }),
    (error) => error.code === "failed-precondition"
  );
});

test("a revoked share blocks re-entry even when a recipient document was left accepted", async () => {
  // revokeShareRef updates the share, then batches recipient statuses in a separate write.
  // A failed batch leaves exactly this state, and it must not read as valid re-entry.
  const db = createFakeDb({
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code",
      recipientCap: 25,
      acceptedRecipientCount: 1,
      status: "revoked",
      isLinkEnabled: false,
    },
    "questionListShares/share-1/recipients/recipient": {
      recipientId: "recipient",
      status: "accepted",
    },
  });

  await assert.rejects(
    () => previewQuestionListShare({
      db,
      user: { uid: "recipient", isAnonymous: false },
      data: { shareCode: "code" },
    }),
    (error) => error.code === "failed-precondition"
  );

  await assert.rejects(
    () => acceptQuestionListShare({
      db,
      user: { uid: "recipient", isAnonymous: false },
      data: { shareCode: "code" },
      createServerTimestamp: () => "now",
    }),
    (error) => error.code === "failed-precondition"
  );
});

test("retrying a list delete after a failed share revoke still revokes the caller's shares", async () => {
  const db = createFakeDb({
    "questionLists/list-1": {
      ownerId: "owner",
      name: "Private",
      questionIds: [],
    },
    "questionListShares/share-1": {
      ownerId: "owner",
      sourceListId: "list-1",
      status: "active",
      isLinkEnabled: true,
      shareCode: "code-1",
    },
    "questionListShares/share-1/recipients/recipient": {
      recipientId: "recipient",
      status: "accepted",
    },
    "questionListShares/share-other": {
      ownerId: "other",
      sourceListId: "list-1",
      status: "active",
      isLinkEnabled: true,
      shareCode: "code-other",
    },
  });
  const owner = { uid: "owner", isAnonymous: false };
  const deleteAndRevoke = async () => {
    const result = await deleteQuestionList({ db, user: owner, data: { listId: "list-1" } });
    await revokeSharesForSourceList({
      db,
      ownerId: owner.uid,
      sourceListId: "list-1",
      createServerTimestamp: () => "revoked",
    });
    return result;
  };

  await deleteQuestionList({ db, user: owner, data: { listId: "list-1" } });
  assert.equal(db.getDocument("questionLists/list-1"), undefined);
  assert.equal(db.getDocument("questionListShares/share-1").status, "active");

  await deleteAndRevoke();

  assert.equal(db.getDocument("questionListShares/share-1").status, "revoked");
  assert.equal(db.getDocument("questionListShares/share-1/recipients/recipient").status, "revoked");
  assert.equal(db.getDocument("questionListShares/share-other").status, "active");
});

test("list deletion repairs a failed recipient batch without revoking another owner's recipients", async () => {
  const share = { ownerId: "owner", sourceListId: "list", status: "active", isLinkEnabled: true };
  const path = "questionListShares/share";
  const recipient = { recipientId: "reader", status: "accepted" };
  const db = createFakeDb({
    [path]: share,
    [`${path}/recipients/reader`]: recipient,
    [`${path}/recipients/left`]: { recipientId: "left", status: "left" },
    "questionListShares/other": { ...share, ownerId: "other", status: "revoked" },
    "questionListShares/other/recipients/reader": recipient,
  });
  const revoke = (time) => revokeSharesForSourceList({
    db, ownerId: "owner", sourceListId: "list", createServerTimestamp: () => time,
  });
  const batch = db.batch;
  db.batch = () => ({ ...batch(), async commit() { throw new Error("batch unavailable"); } });
  await assert.rejects(revoke("first"), /batch unavailable/);
  assert.equal(db.getDocument(path).status, "revoked");
  db.batch = batch;

  const retry = await revoke("retry");
  assert.equal(db.getDocument(`${path}/recipients/reader`).status, "revoked");
  assert.equal(db.getDocument(`${path}/recipients/left`).status, "left");
  assert.equal(db.getDocument("questionListShares/other/recipients/reader").status, "accepted");
  assert.equal(db.getDocument(path).revokedAt, "first");
  assert.equal(retry.revokedCount, 0);
});

test("source list deletion revokes active shares from that list", async () => {
  const db = createFakeDb({
    "questionListShares/share-1": {
      ownerId: "owner",
      sourceListId: "list-1",
      status: "active",
      isLinkEnabled: true,
      shareCode: "code-1",
    },
    "questionListShares/share-1/recipients/recipient": {
      recipientId: "recipient",
      status: "accepted",
    },
    "questionListShares/share-2": {
      ownerId: "owner",
      sourceListId: "list-2",
      status: "active",
      isLinkEnabled: true,
      shareCode: "code-2",
    },
  });

  const result = await revokeSharesForSourceList({
    db,
    ownerId: "owner",
    sourceListId: "list-1",
    createServerTimestamp: () => "revoked",
  });

  assert.deepEqual(result, { revokedCount: 1 });
  assert.equal(db.getDocument("questionListShares/share-1").status, "revoked");
  assert.equal(db.getDocument("questionListShares/share-1/recipients/recipient").status, "revoked");
  assert.equal(db.getDocument("questionListShares/share-2").status, "active");
});

test("accept refuses a link the owner regenerated between the code lookup and the transaction", async () => {
  const db = createRaceDb();
  const owner = { uid: "owner" };
  const created = await createQuestionListShare({ db, user: owner, data: { listId: "list-1" }, createServerTimestamp: () => "now", createShareCode: () => "code1" });
  const shareId = created.shareId;
  const realRun = db.runTransaction.bind(db);
  let once = true;
  db.runTransaction = async (callback) => {
    if (once) {
      once = false;
      await regenerateQuestionListShareLink({ db, user: owner, data: { shareId }, createServerTimestamp: () => "now", createShareCode: () => "code2" });
    }
    return realRun(callback);
  };

  await assert.rejects(
    () => acceptQuestionListShare({ db, user: { uid: "r1" }, data: { shareCode: "code1" }, createServerTimestamp: () => "now" }),
    (error) => error.code === "failed-precondition"
  );
  assert.equal(db.getDocument(`questionListShares/${shareId}/recipients/r1`), undefined);
});

for (const exit of ["leave", "revoke"]) {
  test(`send answers saves no reply when ${exit} lands while it is in flight`, async () => {
    const db = createRaceDb();
    const owner = { uid: "owner" };
    const recipient = { uid: "r1" };
    const created = await createQuestionListShare({ db, user: owner, data: { listId: "list-1" }, createServerTimestamp: () => "now", createShareCode: () => "code1" });
    const shareId = created.shareId;
    await acceptQuestionListShare({ db, user: recipient, data: { shareCode: "code1" }, createServerTimestamp: () => "now" });
    const realCollection = db.collection.bind(db);
    let once = true;
    db.collection = (name) => {
      const collection = realCollection(name);
      if (name !== "questions" || !once) return collection;
      once = false;
      return { doc: (id) => ({ collection: (n) => ({ doc: (u) => ({ get: async () => {
        if (exit === "leave") await leaveQuestionListShare({ db, user: recipient, data: { shareId }, createServerTimestamp: () => "now" });
        else await revokeQuestionListShare({ db, user: owner, data: { shareId }, createServerTimestamp: () => "now" });
        return collection.doc(id).collection(n).doc(u).get();
      } }) }) }) };
    };

    await assert.rejects(
      () => sendQuestionListShareReply({ db, user: recipient, data: { shareId }, createServerTimestamp: () => "now" }),
      (error) => error.code === "permission-denied" || error.code === "not-found"
    );
    const record = db.getDocument(`questionListShares/${shareId}/recipients/r1`);
    assert.equal(record.status, exit === "leave" ? "left" : "revoked");
    assert.notEqual(record.unreadByOwner, true);
    assert.deepEqual(record.latestReplyAnswerSnapshots, {});
  });
}

const liveMarker = () => ({ expiresAt: new Date(Date.now() + 60 * 60 * 1000) });

test("acceptQuestionListShare refuses a leftover token and stores no recipient", async () => {
  const db = createFakeDb({
    "deletedAccounts/recipient": liveMarker(),
    "users/owner": { username: "Berke" },
    "users/recipient": { username: "Ada" },
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      recipientCap: 25,
      acceptedRecipientCount: 0,
      status: "active",
      isLinkEnabled: true,
    },
  });

  await assert.rejects(
    () => acceptQuestionListShare({
      db,
      user: { uid: "recipient", isAnonymous: false },
      data: { shareCode: "code-1" },
      createServerTimestamp: () => "now",
    }),
    (error) => error.code === "unauthenticated"
  );
  assert.equal(db.getDocument("questionListShares/share-1/recipients/recipient"), undefined);
  assert.equal(db.getDocument("questionListShares/share-1").acceptedRecipientCount, 0);
});

test("sendQuestionListShareReply refuses a leftover token and stores no reply", async () => {
  const db = createFakeDb({
    "deletedAccounts/recipient": liveMarker(),
    "users/recipient": { username: "Ada" },
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      status: "active",
      isLinkEnabled: true,
    },
    "questionListShares/share-1/recipients/recipient": {
      recipientId: "recipient",
      status: "accepted",
    },
    "questions/q1/userAnswers/recipient": {
      userId: "recipient",
      answers: ["Tea", "", ""],
    },
  });

  await assert.rejects(
    () => sendQuestionListShareReply({
      db,
      user: { uid: "recipient", isAnonymous: false },
      data: { shareId: "share-1" },
      createServerTimestamp: () => "now",
    }),
    (error) => error.code === "unauthenticated"
  );
  assert.equal(
    db.getDocument("questionListShares/share-1/recipients/recipient").latestReplyAnswerSnapshots,
    undefined
  );
});

test("the other share writes refuse a leftover token and leave the share unchanged", async () => {
  const db = createFakeDb({
    "deletedAccounts/owner": liveMarker(),
    "deletedAccounts/recipient": liveMarker(),
    "users/owner": { username: "Berke" },
    "questionLists/list-1": {
      ownerId: "owner",
      name: "Friends",
      questionIds: ["q1"],
    },
    "questionListShares/share-1": {
      ownerId: "owner",
      listName: "Friends",
      questionIds: ["q1"],
      shareCode: "code-1",
      recipientCap: 25,
      acceptedRecipientCount: 1,
      status: "active",
      isLinkEnabled: true,
    },
    "questionListShares/share-1/recipients/recipient": {
      recipientId: "recipient",
      status: "accepted",
      unreadByOwner: true,
    },
  });
  const owner = { uid: "owner", isAnonymous: false };
  const recipient = { uid: "recipient", isAnonymous: false };
  const stamp = () => "now";

  await assert.rejects(
    () => createQuestionListShare({
      db,
      user: owner,
      data: { listId: "list-1" },
      createServerTimestamp: stamp,
      createShareCode: () => "new-code",
    }),
    (error) => error.code === "unauthenticated"
  );
  await assert.rejects(
    () => disableQuestionListShare({
      db, user: owner, data: { shareId: "share-1" }, createServerTimestamp: stamp,
    }),
    (error) => error.code === "unauthenticated"
  );
  await assert.rejects(
    () => regenerateQuestionListShareLink({
      db, user: owner, data: { shareId: "share-1" }, createServerTimestamp: stamp,
      createShareCode: () => "regen-code",
    }),
    (error) => error.code === "unauthenticated"
  );
  await assert.rejects(
    () => revokeQuestionListShare({
      db, user: owner, data: { shareId: "share-1" }, createServerTimestamp: stamp,
    }),
    (error) => error.code === "unauthenticated"
  );
  await assert.rejects(
    () => leaveQuestionListShare({
      db, user: recipient, data: { shareId: "share-1" }, createServerTimestamp: stamp,
    }),
    (error) => error.code === "unauthenticated"
  );
  await assert.rejects(
    () => markQuestionListShareReplySeen({
      db,
      user: owner,
      data: { shareId: "share-1", recipientId: "recipient" },
      createServerTimestamp: stamp,
    }),
    (error) => error.code === "unauthenticated"
  );

  assert.equal(db.getDocument("questionListShares/share-1").shareCode, "code-1");
  assert.equal(db.getDocument("questionListShares/share-1").isLinkEnabled, true);
  assert.equal(db.getDocument("questionListShares/share-1").status, "active");
  assert.equal(db.getDocument("questionListShares/share-1/recipients/recipient").status, "accepted");
  assert.equal(db.getDocument("questionListShares/share-1/recipients/recipient").unreadByOwner, true);
});

function createRaceDb() {
  return createFakeDb({
    "questionLists/list-1": { ownerId: "owner", name: "Trip", questionIds: ["q1"] },
    "users/owner": { username: "owner" },
    "users/r1": { username: "r1" },
    "questions/q1/userAnswers/r1": { answers: ["a", "", ""] },
  });
}

for (const [who, path] of [
  ["the reader blocked the owner", "users/recipient-1/blockedUsers/owner-1"],
  ["the owner blocked the reader", "users/owner-1/blockedUsers/recipient-1"],
]) {
  test(`preview answers a blocked pair like a closed link when ${who}`, async () => {
    const share = {
      ownerId: "owner-1", ownerDisplayName: "Owner", listName: "List", questionIds: [], shareCode: "code-1",
      status: "active", isLinkEnabled: true, recipientCap: 25, acceptedRecipientCount: 0,
    };
    const preview = (db) => previewQuestionListShare({
      db, user: { uid: "recipient-1", isAnonymous: false }, data: { shareCode: "code-1" },
    });

    assert.equal((await preview(createFakeDb({ "questionListShares/share-1": share }))).shareId, "share-1");

    const db = createFakeDb({ "questionListShares/share-1": share, [path]: { blockedAt: "before" } });
    await assert.rejects(() => preview(db), {
      code: "failed-precondition", message: "This share link is not accepting recipients.",
    });
  });
}

for (const [who, path] of [
  ["the reader blocked the owner", "users/recipient-1/blockedUsers/owner-1"],
  ["the owner blocked the reader", "users/owner-1/blockedUsers/recipient-1"],
]) {
  test(`a share cannot be accepted when ${who}, and the answer does not say why`, async () => {
    const share = {
      ownerId: "owner-1", ownerDisplayName: "Owner", listName: "List", questionIds: [], shareCode: "code-1",
      status: "active", isLinkEnabled: true, recipientCap: 25, acceptedRecipientCount: 0,
    };
    const accept = (db) => acceptQuestionListShare({
      db, user: { uid: "recipient-1", isAnonymous: false }, data: { shareCode: "code-1" }, createServerTimestamp: () => "now",
    });

    assert.equal((await accept(createFakeDb({ "questionListShares/share-1": share }))).success, true);

    const db = createFakeDb({ "questionListShares/share-1": share, [path]: { blockedAt: "before" } });
    await assert.rejects(() => accept(db), {
      code: "failed-precondition", message: "This share link is not accepting recipients.",
    });
    assert.equal(db.getDocument("questionListShares/share-1/recipients/recipient-1"), undefined);
  });
}

for (const [action, mutateShare] of [
  ["disable the link", disableQuestionListShare],
  ["regenerate the link", regenerateQuestionListShareLink],
  ["revoke the share", revokeQuestionListShare],
]) {
  test(`an accepted nonowner cannot ${action} or change stored share data`, async () => {
    const db = createFakeDb({
      "questionListShares/share-1": {
        ownerId: "owner",
        ownerDisplayName: "List Owner",
        listName: "Friends",
        questionIds: ["q1"],
        shareCode: "original-code",
        shareCodePrefix: "origin",
        status: "active",
        isLinkEnabled: true,
        acceptedRecipientCount: 2,
        updatedAt: "before",
      },
      "questionListShares/share-1/recipients/recipient": {
        recipientId: "recipient",
        status: "accepted",
        acceptedAt: "before",
      },
      "questionListShares/share-1/recipients/other-recipient": {
        recipientId: "other-recipient",
        status: "accepted",
        acceptedAt: "before",
      },
      "users/recipient": { username: "List Recipient" },
    });
    const before = db.snapshotDocuments();

    await assert.rejects(
      () => mutateShare({
        db,
        user: { uid: "recipient", isAnonymous: false },
        data: { shareId: "share-1" },
        createServerTimestamp: () => "after",
        createShareCode: () => "replacement-code",
      }),
      (error) => error instanceof HttpsError && error.code === "permission-denied"
    );
    assert.deepEqual(db.snapshotDocuments(), before);
  });
}

test("deleting a list with a padded ID revokes only its shares through the callable", async () => {
  const targetList = "questionLists/list-1";
  const targetShare = "questionListShares/target";
  const targetRecipient = `${targetShare}/recipients/recipient`;
  const otherListShare = "questionListShares/other-list";
  const otherOwnerShare = "questionListShares/other-owner";
  const db = createFakeDb({
    [targetList]: { ownerId: "owner" },
    "questionLists/list-2": { ownerId: "owner" },
    "questionLists/list-3": { ownerId: "other-owner" },
    [targetShare]: { ownerId: "owner", sourceListId: "list-1", status: "active", isLinkEnabled: true },
    [targetRecipient]: { recipientId: "recipient", status: "accepted" },
    [otherListShare]: { ownerId: "owner", sourceListId: "list-2", status: "active", isLinkEnabled: true },
    [`${otherListShare}/recipients/recipient`]: { recipientId: "recipient", status: "accepted" },
    [otherOwnerShare]: { ownerId: "other-owner", sourceListId: "list-1", status: "active", isLinkEnabled: true },
    [`${otherOwnerShare}/recipients/recipient`]: { recipientId: "recipient", status: "accepted" },
  });

  const expected = db.snapshotDocuments();
  expected.delete(targetList);
  Object.assign(expected.get(targetShare), {
    status: "revoked",
    isLinkEnabled: false,
    revokedAt: "now",
    updatedAt: "now",
  });
  Object.assign(expected.get(targetRecipient), { status: "revoked", updatedAt: "now" });

  const { deleteQuestionList } = loadCallablesWithFakeAdmin(db);
  const result = await deleteQuestionList.run({
    auth: { uid: "owner", token: { firebase: { sign_in_provider: "password" } } },
    data: { listId: " list-1 " },
  });

  assert.deepEqual(result, { success: true });
  assert.equal(db.getDocument(targetList), undefined, "the trimmed list must be deleted");
  assert.equal(db.getDocument(targetShare)?.status, "revoked", "the deleted list's active share must be revoked");
  assert.deepEqual(db.snapshotDocuments(), expected);
});

function loadCallablesWithFakeAdmin(db) {
  const filename = require.resolve("./index");
  const requireFromIndex = createRequire(filename);
  const callableExports = {};
  const admin = {
    initializeApp() {},
    firestore: Object.assign(() => db, {
      FieldValue: { serverTimestamp: () => "now" },
    }),
    messaging: () => ({}),
    storage: () => ({}),
  };

  // Keep the startup substitution local to index.js. The callable and both domain
  // helpers remain real, without changing the Node require cache or starting Firebase.
  compileFunction(readFileSync(filename, "utf8"), ["require", "exports"], { filename })(
    (specifier) => {
      if (specifier === "firebase-admin") return admin;
      if (specifier === "firebase-functions/v2") return { setGlobalOptions() {} };
      return requireFromIndex(specifier);
    },
    callableExports
  );
  return callableExports;
}

function createFakeDb(initialDocuments) {
  const documents = new Map(
    Object.entries(initialDocuments).map(([path, data]) => [path, structuredClone(data)])
  );
  let nextGeneratedId = 1;

  return {
    collection(path) {
      return createCollectionReference(path);
    },
    batch() {
      const operations = [];
      return {
        update(ref, data) {
          operations.push({ type: "update", ref, data: structuredClone(data) });
        },
        async commit() {
          applyOperations(operations);
        },
      };
    },
    snapshotDocuments() {
      return structuredClone(documents);
    },
    getDocument(path) {
      const document = documents.get(path);
      return document === undefined ? undefined : structuredClone(document);
    },
    setDocument(path, data) {
      documents.set(path, structuredClone(data));
    },
    async runTransaction(callback) {
      const operations = [];
      const transaction = {
        async get(refOrQuery) {
          // Document references carry a path; queries do not. Buffered writes are applied
          // after the callback, so both read the pre-transaction state either way.
          if (typeof refOrQuery.path !== "string") {
            return refOrQuery.get();
          }
          return createSnapshot(refOrQuery.id, refOrQuery.path, documents.get(refOrQuery.path), refOrQuery);
        },
        update(ref, data) {
          operations.push({ type: "update", ref, data: structuredClone(data) });
        },
        delete(ref) {
          operations.push({ type: "delete", ref });
        },
        set(ref, data, options = {}) {
          operations.push({
            type: "set",
            ref,
            data: structuredClone(data),
            merge: options.merge === true,
          });
        },
        delete(ref) {
          operations.push({ type: "delete", ref });
        },
      };

      const result = await callback(transaction);
      applyOperations(operations);
      return result;
    },
  };

  function createCollectionReference(path) {
    return createQuery(path, []);
  }

  function createQuery(path, filters, queryLimit) {
    return {
      doc(id = `generated-${nextGeneratedId++}`) {
        return createDocumentReference(`${path}/${id}`, id);
      },
      where(field, op, value) {
        return createQuery(path, [...filters, { field, op, value }], queryLimit);
      },
      limit(limitValue) {
        return createQuery(path, filters, limitValue);
      },
      async get() {
        let docs = directChildren(path)
          .filter((snapshot) => filters.every((filter) => matchesFilter(snapshot.data(), filter)));
        if (queryLimit !== undefined) {
          docs = docs.slice(0, queryLimit);
        }
        return { docs, size: docs.length };
      },
    };
  }

  function createDocumentReference(path, id) {
    return {
      id,
      path,
      async get() {
        return createSnapshot(id, path, documents.get(path), this);
      },
      async set(data, options = {}) {
        applyOperations([{ type: "set", ref: this, data: structuredClone(data), merge: options.merge === true }]);
      },
      async update(data) {
        applyOperations([{ type: "update", ref: this, data: structuredClone(data) }]);
      },
      collection(name) {
        return createCollectionReference(`${path}/${name}`);
      },
    };
  }

  function directChildren(collectionPath) {
    const prefix = `${collectionPath}/`;
    return [...documents.entries()]
      .filter(([documentPath]) => {
        const remainder = documentPath.slice(prefix.length);
        return documentPath.startsWith(prefix) && remainder.length > 0 && !remainder.includes("/");
      })
      .map(([documentPath, data]) => {
        const id = documentPath.split("/").at(-1);
        return createSnapshot(id, documentPath, data, createDocumentReference(documentPath, id));
      });
  }

  function matchesFilter(data, filter) {
    switch (filter.op) {
      case "==":
        return data?.[filter.field] === filter.value;
      default:
        throw new Error(`Unsupported fake filter operator: ${filter.op}`);
    }
  }

  function applyOperations(operations) {
    for (const operation of operations) {
      if (operation.type === "delete") {
        documents.delete(operation.ref.path);
      } else if (operation.type === "update") {
        const current = documents.get(operation.ref.path);
        if (current === undefined) {
          // Firestore update fails on a missing document; it does not upsert.
          throw Object.assign(new Error("NOT_FOUND: No document to update."), { code: 5 });
        }
        documents.set(operation.ref.path, { ...current, ...operation.data });
      } else if (operation.merge) {
        const current = documents.get(operation.ref.path) || {};
        documents.set(operation.ref.path, { ...current, ...operation.data });
      } else {
        documents.set(operation.ref.path, operation.data);
      }
    }
  }
}

function createSnapshot(id, path, data, ref) {
  return {
    id,
    ref,
    exists: data !== undefined,
    data() {
      return data === undefined ? undefined : structuredClone(data);
    },
  };
}
