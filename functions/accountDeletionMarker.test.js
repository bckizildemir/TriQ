const test = require("node:test");
const assert = require("node:assert/strict");

const { deleteOwnAccountData } = require("./accountDeletion");
const { isAccountDeleted, withLiveAccount } = require("./deletedAccounts");

function dbWithFailingProfileRead() {
  const documents = new Map();
  return {
    documents,
    collection(name) {
      return {
        doc(id) {
          const path = `${name}/${id}`;
          return {
            id,
            path,
            set: async (data) => documents.set(path, data),
            get: async () => {
              if (name === "users") {
                throw new Error("profile read failed");
              }
              return {
                exists: documents.has(path),
                data: () => documents.get(path),
              };
            },
            delete: async () => documents.delete(path),
          };
        },
      };
    },
    async runTransaction(callback) {
      return callback({
        get: (ref) => ref.get(),
        set: (ref, data) => documents.set(ref.path, data),
      });
    },
  };
}

test("a failed first profile read leaves a still-live account unblocked", async () => {
  const db = dbWithFailingProfileRead();

  await assert.rejects(
    () => deleteOwnAccountData({ db, bucket: {}, auth: {}, uid: "u1" }),
    /profile read failed/
  );
  assert.equal(await isAccountDeleted({ db, uid: "u1" }), false);
  assert.equal(db.documents.has("deletedAccounts/u1"), false);
});

test("a failed profile read on a deletion retry keeps the leftover-token block", async () => {
  const db = dbWithFailingProfileRead();
  db.documents.set("deletedAccounts/u1", { expiresAt: new Date(Date.now() + 60 * 60 * 1000) });

  await assert.rejects(
    () => deleteOwnAccountData({ db, bucket: {}, auth: {}, uid: "u1" }),
    /profile read failed/
  );
  assert.equal(await isAccountDeleted({ db, uid: "u1" }), true);
});

test("a failed profile read cannot remove the marker another deletion already published", async () => {
  const documents = new Map([["users/u1", { username: "User" }]]);
  let releaseFirstRead;
  let firstReadStarted;
  const firstRead = new Promise((resolve) => {
    firstReadStarted = resolve;
  });
  let stallFirstProfileRead = true;

  const db = {
    documents,
    collection(name) {
      return {
        where() { return this; },
        orderBy() { return this; },
        async get() { return { docs: [], size: 0 }; },
        doc(id) {
          const path = `${name}/${id}`;
          return {
            id,
            path,
            collection() { return db.collection(`${path}/nested`); },
            async get() {
              if (path === "users/u1" && stallFirstProfileRead) {
                stallFirstProfileRead = false;
                firstReadStarted();
                await new Promise((_, reject) => {
                  releaseFirstRead = reject;
                });
              }
              return {
                exists: documents.has(path),
                data: () => documents.get(path),
              };
            },
            async set(data) { documents.set(path, data); },
            async delete() { documents.delete(path); },
          };
        },
      };
    },
    collectionGroup() {
      return {
        where() { return this; },
        orderBy() { return this; },
        async get() { return { docs: [], size: 0 }; },
      };
    },
    async recursiveDelete(ref) { documents.delete(ref.path); },
    async runTransaction(callback) {
      return callback({
        get: (ref) => ref.get(),
        set: (ref, data) => documents.set(ref.path, data),
        update: (ref, data) => documents.set(ref.path, { ...(documents.get(ref.path) || {}), ...data }),
        delete: (ref) => documents.delete(ref.path),
      });
    },
  };
  const bucket = { deleteFiles: async () => {}, file: () => ({ delete: async () => {} }) };
  const auth = { deleteUser: async () => {} };
  const deletion = () => deleteOwnAccountData({ db, bucket, auth, uid: "u1" });

  const first = deletion().catch((error) => error);
  await firstRead;
  assert.equal((await deletion()).success, true);
  assert.equal(await isAccountDeleted({ db, uid: "u1" }), true);

  releaseFirstRead(new Error("offline"));
  await first;
  assert.equal(await isAccountDeleted({ db, uid: "u1" }), true);
});

test("an upload that lands during the purge is removed before deletion finishes", async () => {
  const documents = new Map([["users/u1", { username: "User" }]]);
  const files = new Set(["answers/u1/q1/slot_0.jpg", "profiles/u1/profile.jpg"]);
  const db = {
    collection(name) {
      return {
        where() { return this; },
        orderBy() { return this; },
        async get() { return { docs: [], size: 0 }; },
        doc(id) {
          const path = `${name}/${id}`;
          return {
            id,
            path,
            collection() { return db.collection(`${path}/nested`); },
            async get() {
              return { exists: documents.has(path), data: () => documents.get(path) };
            },
            async set(data) { documents.set(path, data); },
            async delete() { documents.delete(path); },
          };
        },
      };
    },
    collectionGroup() {
      return {
        where() { return this; },
        orderBy() { return this; },
        async get() { return { docs: [], size: 0 }; },
      };
    },
    async recursiveDelete(ref) { documents.delete(ref.path); },
    async runTransaction(callback) {
      return callback({
        get: (ref) => ref.get(),
        set: (ref, data) => documents.set(ref.path, data),
        update: (ref, data) => documents.set(ref.path, { ...(documents.get(ref.path) || {}), ...data }),
        delete: (ref) => documents.delete(ref.path),
      });
    },
  };
  let answerSweeps = 0;
  const bucket = {
    async deleteFiles({ prefix }) {
      for (const path of [...files]) {
        if (path.startsWith(prefix)) {
          files.delete(path);
        }
      }
      if (prefix === "answers/u1/") {
        answerSweeps += 1;
        // A save that was already running writes the file back after the first sweep.
        if (answerSweeps === 1) {
          files.add("answers/u1/q1/slot_0.jpg");
          files.add("profiles/u1/profile.jpg");
        }
      }
    },
    file: () => ({ delete: async () => {} }),
  };

  await deleteOwnAccountData({ db, bucket, auth: { deleteUser: async () => {} }, uid: "u1" });
  assert.deepEqual([...files], []);
});

// The marker is written first, so a failure right after it leaves a live account that is blocked.
// What the block says must not claim the account is gone (codex-46).
test("a deletion that fails right after marking does not call the account deleted", async () => {
  const db = dbWithFailingProfileRead();
  db.runTransaction = async (callback) => callback({
    get: async () => ({ data: () => ({ username: "User" }) }),
    set: (ref, data) => db.documents.set(ref.path, data),
  });
  let authDeleted = false;

  await assert.rejects(() => deleteOwnAccountData({
    db,
    bucket: {},
    auth: { deleteUser: async () => { authDeleted = true; } },
    uid: "u1",
  }));
  const guarded = withLiveAccount({ db }, async () => "ran");

  await assert.rejects(() => guarded({ auth: { uid: "u1" } }), (error) => {
    assert.equal(error.code, "unauthenticated");
    assert.deepEqual(error.details, { reason: "account-deletion" });
    assert.doesNotMatch(error.message, /was deleted/i);
    return true;
  });
  assert.equal(authDeleted, false);
});
