const test = require("node:test");
const assert = require("node:assert/strict");

const { blockUser, submitContentReport } = require("./contentReports");

const reader = { uid: "reader", isAnonymous: false };
const now = () => "now";
const code = (expected) => (error) => error.code === expected;

const seed = () => ({
  "questions/q1": {
    source: "userCreated",
    moderationStatus: "approved",
    createdBy: "author",
    text: "A rude question?",
    answerStats: { 0: { "rude answer": 2 } },
  },
  "questions/hidden": { source: "userCreated", moderationStatus: "pending", createdBy: "author" },
  "questions/seeded": { source: "seeded", createdBy: "admin", text: "Three fruits?" },
  "questionListShares/s1": { ownerId: "author", listName: "Rude list", ownerDisplayName: "Rude name", status: "active" },
  "questionListShares/s1/recipients/reader": { recipientId: "reader", status: "accepted" },
});

test("a reader reports a question, and the report keeps what was seen", async () => {
  const db = createFakeDb(seed());
  const result = await submitContentReport({
    db, user: reader, data: { kind: "question", questionId: "q1", reason: "hate" }, createServerTimestamp: now,
  });

  assert.deepEqual(result, { success: true });
  const [report] = db.documentsIn("contentReports");
  assert.deepEqual(report, {
    kind: "question", questionId: "q1", shareId: null, reportedText: "A rude question?", contentOwnerId: "author",
    reason: "hate", reporterId: "reader", status: "open", createdAt: "now", updatedAt: "now",
  });
});

test("a guest can report too, and the same report twice stays one", async () => {
  const db = createFakeDb(seed());
  const report = () => submitContentReport({
    db, user: { uid: "guest", isAnonymous: true },
    data: { kind: "answer", questionId: "q1", answer: "rude answer", reason: "harassment" }, createServerTimestamp: now,
  });

  await report();
  await report();

  const reports = db.documentsIn("contentReports");
  assert.equal(reports.length, 1);
  assert.equal(reports[0].reportedText, "rude answer");
  assert.equal(reports[0].contentOwnerId, null);
});

test("a second report does not reopen one that was handled", async () => {
  const db = createFakeDb(seed());
  const send = (reason) => submitContentReport({
    db, user: reader, data: { kind: "question", questionId: "q1", reason }, createServerTimestamp: now,
  });

  await send("spam");
  db.documentsIn("contentReports")[0].status = "dismissed";
  await send("hate");

  assert.equal(db.documentsIn("contentReports")[0].status, "dismissed");
});

test("a recipient reports a shared list, a stranger cannot", async () => {
  const db = createFakeDb(seed());
  const data = { kind: "share", shareId: "s1", reason: "sexual" };

  await submitContentReport({ db, user: reader, data, createServerTimestamp: now });
  await assert.rejects(
    () => submitContentReport({ db, user: { uid: "stranger" }, data, createServerTimestamp: now }),
    code("not-found")
  );

  const [report] = db.documentsIn("contentReports");
  assert.equal(report.reportedText, "Rude name: Rude list");
  assert.equal(report.contentOwnerId, "author");
});

test("a report needs a login, a known reason and content the caller can see", async () => {
  const db = createFakeDb(seed());
  const send = (data, user = reader) => () => submitContentReport({ db, user, data, createServerTimestamp: now });

  await assert.rejects(send({ kind: "question", questionId: "q1", reason: "hate" }, {}), code("unauthenticated"));
  await assert.rejects(send({ kind: "question", questionId: "q1", reason: "because" }), code("invalid-argument"));
  await assert.rejects(send({ kind: "toString", questionId: "q1", reason: "hate" }), code("invalid-argument"));
  await assert.rejects(send({ kind: "question", questionId: "a/b", reason: "hate" }), code("invalid-argument"));
  await assert.rejects(send({ kind: "question", questionId: "hidden", reason: "hate" }), code("not-found"));
  await assert.rejects(send({ kind: "question", questionId: "gone", reason: "hate" }), code("not-found"));
  await assert.rejects(send({ kind: "answer", questionId: "q1", answer: "not there", reason: "hate" }), code("not-found"));
  await assert.rejects(send({ kind: "answer", questionId: "q1", answer: "toString", reason: "hate" }), code("not-found"));
  assert.equal(db.documentsIn("contentReports").length, 0);
});

test("blocking works from a question or a share and never names the person to the caller", async () => {
  const db = createFakeDb(seed());

  const fromQuestion = await blockUser({ db, user: reader, data: { questionId: "q1" }, createServerTimestamp: now });
  assert.deepEqual(fromQuestion, { success: true });
  assert.deepEqual(db.getDocument("users/reader/blockedUsers/author"), { blockedAt: "now" });

  const other = createFakeDb(seed());
  await blockUser({ db: other, user: reader, data: { shareId: "s1" }, createServerTimestamp: now });
  assert.deepEqual(other.getDocument("users/reader/blockedUsers/author"), { blockedAt: "now" });
});

test("nobody blocks themselves, the app's own questions, or a stranger's share", async () => {
  const db = createFakeDb(seed());
  const block = (data, uid = "reader") => () => blockUser({ db, user: { uid }, data, createServerTimestamp: now });

  await assert.rejects(block({ questionId: "q1" }, "author"), code("failed-precondition"));
  await assert.rejects(block({ questionId: "seeded" }), code("failed-precondition"));
  await assert.rejects(block({ shareId: "s1" }, "stranger"), code("not-found"));
  await assert.rejects(block({}), code("invalid-argument"));
  assert.equal(db.documentsIn("users/reader/blockedUsers").length, 0);
});

function createFakeDb(initial) {
  const documents = new Map(Object.entries(initial));
  const reference = (path) => ({
    path,
    id: path.split("/").pop(),
    collection: (name) => collection(`${path}/${name}`),
    get: async () => snapshot(path),
  });
  const collection = (path) => ({ doc: (id) => reference(`${path}/${id}`) });
  const snapshot = (path) => ({ exists: documents.has(path), id: path.split("/").pop(), data: () => documents.get(path) });
  return {
    collection,
    runTransaction: (work) => work({
      get: async (ref) => snapshot(ref.path),
      set: (ref, value) => documents.set(ref.path, value),
    }),
    getDocument: (path) => documents.get(path),
    documentsIn: (path) => [...documents]
      .filter(([key]) => key.startsWith(`${path}/`) && !key.slice(path.length + 1).includes("/"))
      .map(([, value]) => value),
  };
}
