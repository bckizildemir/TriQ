const test = require("node:test");
const assert = require("node:assert/strict");

const { requiredDocId } = require("./firestoreIds");
const { blockUser, submitContentReport } = require("./contentReports");

const reader = { uid: "reader", isAnonymous: false };
const now = () => "now";
const code = (expected) => (error) => error.code === expected;

const seed = () => ({
  "users/reader": { username: "Reader", isAnonymous: false },
  "users/guest": { username: "Guest", isAnonymous: true },
  "users/preview-reader": { username: "Preview", isAnonymous: false },
  "users/author": { username: "Rude name", isAnonymous: false },
  "questions/q1": {
    source: "userCreated",
    moderationStatus: "approved",
    createdBy: "author",
    text: "A rude question?",
    answerStats: { 0: { "rude answer": 2 } },
  },
  "questions/hidden": { source: "userCreated", moderationStatus: "pending", createdBy: "author" },
  "questions/seeded": { source: "seeded", createdBy: "admin", text: "Three fruits?" },
  "questionListShares/s1": {
    ownerId: "author", listName: "Rude list", ownerDisplayName: "Rude name",
    status: "active", isLinkEnabled: true, shareCode: "code-1",
  },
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

test("changing only a translation can be reported again", async () => {
  const documents = seed();
  documents["questions/q1"].localizedTexts = { tr: "Önceki soru" };
  const db = createFakeDb(documents);
  const send = () => submitContentReport({
    db, user: reader, data: { kind: "question", questionId: "q1", reason: "hate" }, createServerTimestamp: now,
  });

  await send();
  db.documentsIn("contentReports")[0].status = "dismissed";
  documents["questions/q1"].localizedTexts = { tr: "Yeni soru" };
  await send();

  const reports = db.documentsIn("contentReports");
  assert.equal(reports.length, 2);
  assert.equal(reports.some((report) => report.status === "open" && String(report.reportedText).includes("Yeni soru")), true);
  assert.equal(reports.some((report) => report.status === "dismissed"), true);
});

test("moving text across the translation boundary can be reported again", async () => {
  const documents = seed();
  documents["questions/q1"].text = "Question";
  documents["questions/q1"].localizedTexts = { tr: "Old\ntr: New" };
  const db = createFakeDb(documents);
  const send = () => submitContentReport({
    db, user: reader, data: { kind: "question", questionId: "q1", reason: "hate" }, createServerTimestamp: now,
  });

  await send();
  db.documentsIn("contentReports")[0].status = "dismissed";
  documents["questions/q1"].text = "Question\ntr: Old";
  documents["questions/q1"].localizedTexts = { tr: "New" };
  await send();

  const reports = db.documentsIn("contentReports");
  assert.equal(reports.length, 2);
  assert.equal(reports.some((report) => report.status === "open"), true);
  assert.equal(reports.some((report) => report.status === "dismissed"), true);
});

test("a long original still leaves the translation in the stored report", async () => {
  const documents = seed();
  documents["questions/q1"].text = "A".repeat(1000);
  documents["questions/q1"].localizedTexts = { tr: "Yeni soru" };
  const db = createFakeDb(documents);

  await submitContentReport({
    db, user: reader, data: { kind: "question", questionId: "q1", reason: "hate" }, createServerTimestamp: now,
  });

  const [report] = db.documentsIn("contentReports");
  assert.equal(String(report.reportedText).includes("Yeni soru"), true);
  assert.equal(report.reportedText.length <= 1000, true);
});

test("changing only a translation can be reported again when the main text is already 1000 characters", async () => {
  const documents = seed();
  documents["questions/q1"].text = "A".repeat(1000);
  documents["questions/q1"].localizedTexts = { tr: "Önceki soru" };
  const db = createFakeDb(documents);
  const send = () => submitContentReport({
    db, user: reader, data: { kind: "question", questionId: "q1", reason: "hate" }, createServerTimestamp: now,
  });

  await send();
  db.documentsIn("contentReports")[0].status = "dismissed";
  documents["questions/q1"].localizedTexts = { tr: "Yeni soru" };
  await send();

  const reports = db.documentsIn("contentReports");
  assert.equal(reports.length, 2);
  assert.equal(reports.some((report) => report.status === "open"), true);
  assert.equal(reports.some((report) => report.status === "dismissed"), true);
});

test("changed content can be reported again", async () => {
  const documents = seed();
  const db = createFakeDb(documents);
  const send = () => submitContentReport({
    db, user: reader, data: { kind: "question", questionId: "q1", reason: "hate" }, createServerTimestamp: now,
  });

  await send();
  db.documentsIn("contentReports")[0].status = "dismissed";
  documents["questions/q1"].text = "A worse question?";
  await send();

  const reports = db.documentsIn("contentReports");
  assert.equal(reports.length, 2);
  assert.equal(reports.some((report) => report.reportedText === "A worse question?" && report.status === "open"), true);
  assert.equal(reports.some((report) => report.reportedText === "A rude question?" && report.status === "dismissed"), true);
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

test("a share report stores the owner name that the preview shows", async () => {
  const db = createFakeDb({
    ...seed(),
    "users/author": { username: "Current" },
    "questionListShares/s1": {
      ownerId: "author", listName: "Rude list", ownerDisplayName: "Old",
      status: "active", isLinkEnabled: true, shareCode: "code-1",
    },
  });

  await submitContentReport({
    db, user: reader, data: { kind: "share", shareId: "s1", reason: "spam" }, createServerTimestamp: now,
  });

  const [report] = db.documentsIn("contentReports");
  assert.equal(report.reportedText, "Current: Rude list");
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

test("a closed share preview refuses report and block with the closed-link error", async () => {
  const db = createFakeDb({
    ...seed(),
    "questionListShares/s1": {
      ownerId: "author", listName: "Rude list", ownerDisplayName: "Rude name",
      status: "active", isLinkEnabled: false, shareCode: "code-1",
    },
  });
  const previewReader = { uid: "preview-reader", isAnonymous: false };
  const closed = (error) => error.code === "failed-precondition"
    && error.message === "This share link is not accepting recipients.";

  await assert.rejects(
    () => submitContentReport({
      db, user: previewReader, data: { kind: "share", shareCode: "code-1", reason: "hate" }, createServerTimestamp: now,
    }),
    closed
  );
  await assert.rejects(
    () => blockUser({ db, user: previewReader, data: { shareCode: "code-1" }, createServerTimestamp: now }),
    closed
  );
});

test("a blocked reader reporting or blocking from a live preview gets the closed-link error", async () => {
  const db = createFakeDb({
    ...seed(),
    "users/preview-reader": { username: "Preview", isAnonymous: false },
    "users/author/blockedUsers/preview-reader": { blockedAt: "before" },
  });
  const previewReader = { uid: "preview-reader", isAnonymous: false };
  const closed = (error) => error.code === "failed-precondition"
    && error.message === "This share link is not accepting recipients.";

  await assert.rejects(
    () => submitContentReport({
      db, user: previewReader, data: { kind: "share", shareCode: "code-1", reason: "hate" }, createServerTimestamp: now,
    }),
    closed
  );
  await assert.rejects(
    () => blockUser({ db, user: previewReader, data: { shareCode: "code-1" }, createServerTimestamp: now }),
    closed
  );
  assert.equal(db.documentsIn("contentReports").length, 0);
});

test("a share-code report fails when the link closes or a block lands before the write", async () => {
  const previewReader = { uid: "preview-reader", isAnonymous: false };
  const closed = (error) => error.code === "failed-precondition"
    && error.message === "This share link is not accepting recipients.";

  const closedDb = createFakeDb(seed());
  const closeDuringWrite = closedDb.runTransaction.bind(closedDb);
  closedDb.runTransaction = async (work) => {
    closedDb.afterNextBlockRead(() => {
      closedDb.getDocument("questionListShares/s1").isLinkEnabled = false;
    });
    return closeDuringWrite(work);
  };
  await assert.rejects(
    () => submitContentReport({
      db: closedDb, user: previewReader, data: { kind: "share", shareCode: "code-1", reason: "hate" },
      createServerTimestamp: now,
    }),
    closed
  );
  assert.equal(closedDb.documentsIn("contentReports").length, 0);

  const blockedDb = createFakeDb(seed());
  const blockDuringWrite = blockedDb.runTransaction.bind(blockedDb);
  blockedDb.runTransaction = async (work) => {
    blockedDb.afterNextBlockRead(() => {
      blockedDb.writeDocument("users/author/blockedUsers/preview-reader", { blockedAt: "during" });
    });
    return blockDuringWrite(work);
  };
  await assert.rejects(
    () => submitContentReport({
      db: blockedDb, user: previewReader, data: { kind: "share", shareCode: "code-1", reason: "hate" },
      createServerTimestamp: now,
    }),
    closed
  );
  assert.equal(blockedDb.documentsIn("contentReports").length, 0);
});

test("a guest reports and blocks a shared list from its preview with the share code", async () => {
  const db = createFakeDb(seed());
  const guest = { uid: "guest", isAnonymous: true };

  await submitContentReport({
    db, user: guest, data: { kind: "share", shareCode: "code-1", reason: "spam" }, createServerTimestamp: now,
  });
  await blockUser({ db, user: guest, data: { shareCode: "code-1" }, createServerTimestamp: now });

  const [report] = db.documentsIn("contentReports");
  assert.equal(report.shareId, "s1");
  assert.equal(report.contentOwnerId, "author");
  assert.deepEqual(db.getDocument("users/guest/blockedUsers/author"), { blockedAt: "now", displayName: "Rude name" });
});

test("a signed-in reader reports and blocks a shared list from its preview with the share code", async () => {
  const db = createFakeDb(seed());
  const previewReader = { uid: "preview-reader", isAnonymous: false };

  await submitContentReport({
    db, user: previewReader, data: { kind: "share", shareCode: "code-1", reason: "hate" }, createServerTimestamp: now,
  });
  await blockUser({ db, user: previewReader, data: { shareCode: "code-1" }, createServerTimestamp: now });

  const [report] = db.documentsIn("contentReports");
  assert.equal(report.shareId, "s1");
  assert.deepEqual(db.getDocument("users/preview-reader/blockedUsers/author"), { blockedAt: "now", displayName: "Rude name" });
});

test("a report refuses content that disappeared before it was stored", async () => {
  const db = createFakeDb(seed());
  const realRun = db.runTransaction.bind(db);
  db.runTransaction = async (work) => {
    db.deleteDocument("questions/q1");
    return realRun(work);
  };

  await assert.rejects(
    () => submitContentReport({
      db, user: reader, data: { kind: "question", questionId: "q1", reason: "hate" }, createServerTimestamp: now,
    }),
    code("not-found")
  );
  assert.equal(db.documentsIn("contentReports").length, 0);
});

test("a report that finishes after its reporter was deleted does not stay", async () => {
  const db = createFakeDb({ ...seed(), "users/reader": { username: "Reader", isAnonymous: false } });
  const realRun = db.runTransaction.bind(db);
  db.runTransaction = async (work) => {
    db.deleteDocument("users/reader");
    return realRun(work);
  };

  await assert.rejects(
    () => submitContentReport({
      db, user: reader, data: { kind: "question", questionId: "q1", reason: "hate" }, createServerTimestamp: now,
    })
  );
  assert.equal(db.documentsIn("contentReports").length, 0);
});

test("an id with spaces around it is refused, never trimmed", async () => {
  const documents = seed();
  documents["questions/ q1 "] = {
    source: "userCreated", moderationStatus: "approved", createdBy: "other", text: "Padded id question?",
  };
  const db = createFakeDb(documents);

  await assert.rejects(
    () => submitContentReport({
      db, user: reader, data: { kind: "question", questionId: " q1 ", reason: "hate" }, createServerTimestamp: now,
    }),
    code("invalid-argument")
  );
  await assert.rejects(
    () => blockUser({ db, user: reader, data: { questionId: " q1 " }, createServerTimestamp: now }),
    code("invalid-argument")
  );
  assert.equal(db.documentsIn("contentReports").length, 0);
  assert.equal(db.getDocument("users/reader/blockedUsers/author"), undefined);
  assert.equal(db.getDocument("users/reader/blockedUsers/other"), undefined);
});

test("the shared id check still trims for every other callable", () => {
  assert.equal(requiredDocId(" list-1 ", "listId"), "list-1");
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
  assert.deepEqual(other.getDocument("users/reader/blockedUsers/author"), { blockedAt: "now", displayName: "Rude name" });
});

test("a block keeps the name that was shown with the question", async () => {
  const documents = seed();
  documents["questions/q1"].creatorUsername = " Rude name ";
  const db = createFakeDb(documents);

  const result = await blockUser({ db, user: reader, data: { questionId: "q1" }, createServerTimestamp: now });

  assert.deepEqual(result, { success: true });
  assert.deepEqual(db.getDocument("users/reader/blockedUsers/author"), { blockedAt: "now", displayName: "Rude name" });
});

// The preview shows the owner's current name, not the copy the share was created with.
test("a block from a share keeps the owner's current name", async () => {
  for (const data of [{ shareId: "s1" }, { shareCode: "code-1" }]) {
    const documents = seed();
    documents["users/author"].username = "New name";
    const db = createFakeDb(documents);

    await blockUser({ db, user: reader, data, createServerTimestamp: now });

    assert.deepEqual(db.getDocument("users/reader/blockedUsers/author"), { blockedAt: "now", displayName: "New name" });
  }
});

test("a question that shows no name is blocked without one", async () => {
  for (const creatorUsername of [undefined, null, "   ", 7]) {
    const documents = seed();
    documents["questions/q1"].creatorUsername = creatorUsername;
    const db = createFakeDb(documents);

    await blockUser({ db, user: reader, data: { questionId: "q1" }, createServerTimestamp: now });

    assert.deepEqual(db.getDocument("users/reader/blockedUsers/author"), { blockedAt: "now" });
  }
});

test("a very long name is cut to 80 characters", async () => {
  const documents = seed();
  documents["questions/q1"].creatorUsername = "x".repeat(200);
  const db = createFakeDb(documents);

  await blockUser({ db, user: reader, data: { questionId: "q1" }, createServerTimestamp: now });

  assert.equal(db.getDocument("users/reader/blockedUsers/author").displayName, "x".repeat(80));
});

test("a block that lands after the caller's account was deleted writes nothing", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "userCreated", moderationStatus: "approved", createdBy: "author", text: "Q" },
  });

  await assert.rejects(
    () => blockUser({ db, user: reader, data: { questionId: "q1" }, createServerTimestamp: now }),
    (error) => error.code === "failed-precondition"
  );
  assert.equal(db.getDocument("users/reader/blockedUsers/author"), undefined);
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
  let afterBlockRead = null;
  const maybeAfterBlockRead = (path) => {
    if (afterBlockRead && path.includes("/blockedUsers/")) {
      const hook = afterBlockRead;
      afterBlockRead = null;
      hook();
    }
  };
  const reference = (path) => ({
    path,
    id: path.split("/").pop(),
    collection: (name) => collection(`${path}/${name}`),
    get: async () => {
      const result = snapshot(path);
      maybeAfterBlockRead(path);
      return result;
    },
  });
  const collection = (path) => query(path, []);
  const query = (path, filters, queryLimit) => ({
    doc: (id) => reference(`${path}/${id}`),
    where: (field, op, value) => query(path, [...filters, { field, op, value }], queryLimit),
    limit: (limitValue) => query(path, filters, limitValue),
    get: async () => {
      let docs = [...documents.entries()]
        .filter(([key]) => key.startsWith(`${path}/`) && !key.slice(path.length + 1).includes("/"))
        .filter(([, data]) => filters.every((filter) => filter.op === "==" && data?.[filter.field] === filter.value))
        .map(([key, data]) => ({
          id: key.split("/").pop(),
          exists: true,
          data: () => data,
          ref: reference(key),
        }));
      if (queryLimit !== undefined) {
        docs = docs.slice(0, queryLimit);
      }
      return { docs, size: docs.length };
    },
  });
  const snapshot = (path) => ({
    exists: documents.has(path),
    id: path.split("/").pop(),
    data: () => documents.get(path),
    ref: reference(path),
  });
  return {
    collection,
    runTransaction: async (work) => {
      for (let attempt = 0; attempt < 3; attempt += 1) {
        const reads = new Map();
        const writes = [];
        const result = await work({
          get: async (ref) => {
            const snap = snapshot(ref.path);
            reads.set(ref.path, JSON.stringify(documents.get(ref.path) ?? null));
            maybeAfterBlockRead(ref.path);
            return snap;
          },
          set: (ref, value) => writes.push({ path: ref.path, value }),
        });
        const conflicted = [...reads.entries()].some(([path, before]) =>
          JSON.stringify(documents.get(path) ?? null) !== before
        );
        if (conflicted) {
          continue;
        }
        for (const write of writes) {
          documents.set(write.path, write.value);
        }
        return result;
      }
      throw new Error("transaction retries exhausted");
    },
    afterNextBlockRead: (hook) => {
      afterBlockRead = hook;
    },
    getDocument: (path) => documents.get(path),
    writeDocument: (path, data) => documents.set(path, data),
    deleteDocument: (path) => documents.delete(path),
    documentsIn: (path) => [...documents]
      .filter(([key]) => key.startsWith(`${path}/`) && !key.slice(path.length + 1).includes("/"))
      .map(([, value]) => value),
  };
}
