const test = require("node:test");
const assert = require("node:assert/strict");

const { deleteOwnAccountData } = require("./accountDeletion");

test("deleting a question also deletes the reports about it, including answers", async () => {
  const db = createFakeDb({
    "users/author": { username: "Author" },
    "questions/q1": {
      source: "userCreated",
      moderationStatus: "approved",
      createdBy: "author",
      text: "A rude question?",
    },
    "contentReports/question-report": {
      kind: "question", questionId: "q1", shareId: null, reportedText: "A rude question?",
      contentOwnerId: "author", reporterId: "reader", status: "open",
    },
    "contentReports/answer-report": {
      kind: "answer", questionId: "q1", shareId: null, reportedText: "rude answer",
      contentOwnerId: null, reporterId: "reader", status: "open",
    },
    "contentReports/other-question": {
      kind: "question", questionId: "q2", shareId: null, reportedText: "Keep me",
      contentOwnerId: "other", reporterId: "reader", status: "open",
    },
  });

  await deleteOwnAccountData({
    db,
    bucket: fakeBucket(),
    auth: { deleteUser: async () => {} },
    uid: "author",
  });

  assert.equal(db.getDocument("questions/q1"), undefined);
  assert.equal(db.getDocument("contentReports/question-report"), undefined);
  assert.equal(db.getDocument("contentReports/answer-report"), undefined);
  assert.equal(db.getDocument("contentReports/other-question").reportedText, "Keep me");
});

test("deleting one account leaves another author's answer reports, even when that question is already gone", async () => {
  const db = createFakeDb({
    "users/alice": { username: "Alice" },
    "users/bob": { username: "Bob" },
    "questions/live": {
      source: "userCreated",
      moderationStatus: "approved",
      createdBy: "bob",
      text: "Bob still here?",
    },
    "contentReports/gone-answer": {
      kind: "answer", questionId: "gone", shareId: null, reportedText: "gone answer",
      contentOwnerId: null, reporterId: "reader", status: "open",
    },
    "contentReports/live-answer": {
      kind: "answer", questionId: "live", shareId: null, reportedText: "live answer",
      contentOwnerId: null, reporterId: "reader", status: "open",
    },
  });

  await deleteOwnAccountData({
    db,
    bucket: fakeBucket(),
    auth: { deleteUser: async () => {} },
    uid: "alice",
  });

  assert.equal(db.getDocument("contentReports/gone-answer").reportedText, "gone answer");
  assert.equal(db.getDocument("contentReports/live-answer").reportedText, "live answer");
});

test("a pending question id that now belongs to someone else leaves that question's reports", async () => {
  const db = createFakeDb({
    "users/alice": { username: "Alice" },
    "users/alice/pendingQuestionDeletions/bob-q": {},
    "questions/bob-q": {
      source: "userCreated",
      moderationStatus: "approved",
      createdBy: "bob",
      text: "Bob question",
    },
    "contentReports/bob-answer": {
      kind: "answer", questionId: "bob-q", shareId: null, reportedText: "bob answer",
      contentOwnerId: null, reporterId: "reader", status: "open",
    },
  });

  await deleteOwnAccountData({
    db,
    bucket: fakeBucket(),
    auth: { deleteUser: async () => {} },
    uid: "alice",
  });

  assert.equal(db.getDocument("questions/bob-q").createdBy, "bob");
  assert.equal(db.getDocument("contentReports/bob-answer").reportedText, "bob answer");
});

test("a retry finishes leftover answer reports after the author's question was already deleted", async () => {
  const db = createFakeDb({
    "users/author": { username: "Author" },
    "questions/q1": {
      source: "userCreated",
      moderationStatus: "approved",
      createdBy: "author",
      text: "A rude question?",
    },
    "contentReports/answer-report": {
      kind: "answer", questionId: "q1", shareId: null, reportedText: "rude answer",
      contentOwnerId: null, reporterId: "reader", status: "open",
    },
  });
  const realDelete = db.recursiveDelete.bind(db);
  let crashed = false;
  db.recursiveDelete = async (ref) => {
    await realDelete(ref);
    if (!crashed && ref.path === "questions/q1") {
      crashed = true;
      db.setDocument("contentReports/late-answer", {
        kind: "answer", questionId: "q1", shareId: null, reportedText: "late answer",
        contentOwnerId: null, reporterId: "reader", status: "open",
      });
      throw new Error("crash after question delete");
    }
  };

  await assert.rejects(
    () => deleteOwnAccountData({
      db,
      bucket: fakeBucket(),
      auth: { deleteUser: async () => {} },
      uid: "author",
    }),
    /crash after question delete/
  );
  assert.equal(db.getDocument("questions/q1"), undefined);
  assert.equal(db.getDocument("contentReports/late-answer").status, "open");

  db.recursiveDelete = realDelete;
  await deleteOwnAccountData({
    db,
    bucket: fakeBucket(),
    auth: { deleteUser: async () => {} },
    uid: "author",
  });

  assert.equal(db.getDocument("contentReports/answer-report"), undefined);
  assert.equal(db.getDocument("contentReports/late-answer"), undefined);
});

test("an interrupted deletion leaves work for the unfinished question only", async () => {
  const question = { source: "userCreated", moderationStatus: "approved", createdBy: "author", text: "Q" };
  const db = createFakeDb({
    "users/author": { username: "Author" },
    "questions/q1": question,
    "questions/q2": question,
    "questions/q3": question,
  });
  const pending = () => ["q1", "q2", "q3"]
    .filter((id) => db.getDocument(`users/author/pendingQuestionDeletions/${id}`));
  const deleteAccount = () => deleteOwnAccountData({
    db,
    bucket: fakeBucket(),
    auth: { deleteUser: async () => {} },
    uid: "author",
  });
  const realDelete = db.recursiveDelete.bind(db);
  db.recursiveDelete = async (ref) => {
    await realDelete(ref);
    if (ref.path === "questions/q2") {
      throw new Error("timeout");
    }
  };

  await assert.rejects(deleteAccount, /timeout/);
  assert.deepEqual(pending(), ["q2"]);

  db.recursiveDelete = realDelete;
  await deleteAccount();
  assert.deepEqual(pending(), []);
  assert.equal(db.getDocument("questions/q3"), undefined);
});

test("a report that lands while the user document is deleted is swept", async () => {
  const db = createFakeDb({ "users/author": { username: "Author" } });
  const realDelete = db.recursiveDelete.bind(db);
  db.recursiveDelete = async (ref) => {
    if (ref.path === "users/author") {
      db.setDocument("contentReports/late-report", {
        kind: "question", questionId: "q1", shareId: null, reportedText: "A rude question?",
        contentOwnerId: "author", reporterId: "reader", status: "open",
      });
    }
    return realDelete(ref);
  };

  await deleteOwnAccountData({
    db,
    bucket: fakeBucket(),
    auth: { deleteUser: async () => {} },
    uid: "author",
  });

  assert.equal(db.getDocument("contentReports/late-report"), undefined);
});

test("a block that lands while the user document is deleted is swept", async () => {
  const db = createFakeDb({ "users/author": { username: "Author" } });
  const realDelete = db.recursiveDelete.bind(db);
  db.recursiveDelete = async (ref) => {
    await realDelete(ref);
    if (ref.path === "users/author") {
      db.setDocument("users/author/blockedUsers/reader", { blockedAt: "now" });
    }
  };

  await deleteOwnAccountData({
    db,
    bucket: fakeBucket(),
    auth: { deleteUser: async () => {} },
    uid: "author",
  });

  assert.equal(db.getDocument("users/author/blockedUsers/reader"), undefined);
});

test("a retry after the user document is gone still deletes leftover reports", async () => {
  const db = createFakeDb({
    "contentReports/late-report": {
      kind: "question", questionId: "q1", shareId: null, reportedText: "A rude question?",
      contentOwnerId: "author", reporterId: "reader", status: "open",
    },
  });

  const result = await deleteOwnAccountData({
    db,
    bucket: fakeBucket(),
    auth: { deleteUser: async () => {} },
    uid: "author",
  });

  assert.equal(result.success, true);
  assert.equal(db.getDocument("contentReports/late-report"), undefined);
});

function fakeBucket() {
  return {
    deleteFiles: async () => {},
    file: () => ({ delete: async () => {} }),
  };
}

function createFakeDb(initialDocuments) {
  const documents = new Map(
    Object.entries(initialDocuments).map(([path, data]) => [path, structuredClone(data)])
  );

  return {
    collection(path) {
      return createQuery(path, []);
    },
    collectionGroup(name) {
      return createQuery(name, [], undefined, true);
    },
    batch() {
      const operations = [];
      return {
        delete(ref) {
          operations.push({ type: "delete", ref });
        },
        update(ref, data) {
          operations.push({ type: "update", ref, data });
        },
        async commit() {
          applyOperations(operations);
        },
      };
    },
    async recursiveDelete(ref) {
      const prefix = `${ref.path}/`;
      for (const path of [...documents.keys()]) {
        if (path === ref.path || path.startsWith(prefix)) {
          documents.delete(path);
        }
      }
    },
    async runTransaction(callback) {
      const operations = [];
      const result = await callback({
        async get(ref) {
          return snapshot(ref.path);
        },
        delete(ref) {
          operations.push({ type: "delete", ref });
        },
        update(ref, data) {
          operations.push({ type: "update", ref, data });
        },
        set(ref, data) {
          operations.push({ type: "set", ref, data });
        },
      });
      applyOperations(operations);
      return result;
    },
    getDocument(path) {
      const document = documents.get(path);
      return document === undefined ? undefined : structuredClone(document);
    },
    setDocument(path, data) {
      documents.set(path, structuredClone(data));
    },
  };

  function createQuery(path, filters, queryLimit, group = false) {
    return {
      doc(id) {
        return createDocumentReference(`${path}/${id}`, id);
      },
      where(field, op, value) {
        return createQuery(path, [...filters, { field, op, value }], queryLimit, group);
      },
      orderBy() {
        return createQuery(path, filters, queryLimit, group);
      },
      limit(limitValue) {
        return createQuery(path, filters, limitValue, group);
      },
      async get() {
        let docs = matchingDocuments(path, group)
          .filter((entry) => filters.every((filter) => matchesFilter(entry.data, filter)));
        if (queryLimit !== undefined) {
          docs = docs.slice(0, queryLimit);
        }
        return {
          docs: docs.map((entry) => snapshot(entry.path)),
          size: docs.length,
        };
      },
    };
  }

  function matchingDocuments(path, group) {
    return [...documents.entries()]
      .filter(([documentPath]) => {
        if (group) {
          const parts = documentPath.split("/");
          return parts.length >= 2 && parts.at(-2) === path;
        }
        const remainder = documentPath.slice(path.length + 1);
        return documentPath.startsWith(`${path}/`) && remainder.length > 0 && !remainder.includes("/");
      })
      .map(([documentPath, data]) => ({ path: documentPath, data }));
  }

  function createDocumentReference(path, id) {
    return {
      id,
      path,
      async get() {
        return snapshot(path);
      },
      collection(name) {
        return createQuery(`${path}/${name}`, []);
      },
      async set(data) {
        documents.set(path, structuredClone(data));
      },
      async delete() {
        documents.delete(path);
      },
    };
  }

  function snapshot(path) {
    const data = documents.get(path);
    const id = path.split("/").pop();
    return {
      id,
      exists: data !== undefined,
      data: () => (data === undefined ? undefined : structuredClone(data)),
      ref: createDocumentReference(path, id),
    };
  }

  function matchesFilter(data, filter) {
    switch (filter.op) {
      case "==":
        return data?.[filter.field] === filter.value;
      case "array-contains":
        return Array.isArray(data?.[filter.field]) && data[filter.field].includes(filter.value);
      case "in":
        return Array.isArray(filter.value) && filter.value.includes(data?.[filter.field]);
      default:
        throw new Error(`Unsupported fake filter operator: ${filter.op}`);
    }
  }

  function applyOperations(operations) {
    for (const operation of operations) {
      if (operation.type === "delete") {
        documents.delete(operation.ref.path);
      } else if (operation.type === "update") {
        const current = documents.get(operation.ref.path) || {};
        documents.set(operation.ref.path, { ...current, ...operation.data });
      } else {
        documents.set(operation.ref.path, operation.data);
      }
    }
  }
}
