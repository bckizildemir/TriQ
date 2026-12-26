const test = require("node:test");
const assert = require("node:assert/strict");

const { claimUsername, releaseUsername } = require("./usernameRegistry");
const { usernameIdentityFromAuth } = require("./usernameIdentity");

test("username identity comes from Auth, including a guest with no email", async () => {
  const guest = await usernameIdentityFromAuth({
    uid: "guest",
    token: { firebase: { sign_in_provider: "anonymous" } },
    getAuthUser: async () => ({ email: undefined, providerData: [] }),
  });
  assert.deepEqual(guest, { email: "", isAnonymous: true });

  const member = await usernameIdentityFromAuth({
    uid: "member",
    token: { email: "old@example.test", firebase: { sign_in_provider: "anonymous" } },
    getAuthUser: async () => ({
      email: "member@example.test",
      providerData: [{ providerId: "password" }],
    }),
  });
  assert.deepEqual(member, { email: "member@example.test", isAnonymous: false });
});

test("a missing Auth user cannot claim or restore names with a cached token", async () => {
  await assert.rejects(usernameIdentityFromAuth({
    uid: "deleted",
    token: { email: "former@example.test", firebase: { sign_in_provider: "password" } },
    getAuthUser: async () => {
      throw Object.assign(new Error("Deleted"), { code: "auth/user-not-found" });
    },
  }), { code: "unauthenticated" });
});

const outage = async () => { throw new Error("auth unavailable"); };

test("a new account keeps its sign-up when Auth cannot be read, because its signed token names it", async () => {
  const records = [outage, ...[undefined, {}, { providerData: [] }, { providerData: [{ providerId: "password" }] }]
    .map((record) => async () => record)];
  for (const getAuthUser of records) {
    assert.deepEqual(await usernameIdentityFromAuth({
      uid: "member",
      token: { email: "new@example.test", firebase: { sign_in_provider: "password" } },
      getAuthUser,
    }), { email: "new@example.test", isAnonymous: false, emailIsFromToken: true });
  }
});

test("an old token cannot put the former e-mail back while Auth cannot be read", async () => {
  const identity = await usernameIdentityFromAuth({
    uid: "member",
    token: { email: "old@example.test", firebase: { sign_in_provider: "password" } },
    getAuthUser: outage,
  });
  const profile = (email) => createFakeDb({
    users: { member: { username: "Ada", usernameNormalized: "ada", email, isAnonymous: false } },
    usernames: { ada: { uid: "member", username: "Ada", usernameNormalized: "ada", email } },
  });
  const claim = (db) => claimUsername({
    db, user: { uid: "member" }, username: "Bob", ...identity, createServerTimestamp: () => "now",
  });
  const release = (db) => releaseUsername({
    db,
    user: { uid: "member" },
    username: "Bob",
    restoreUsername: "Ada",
    restoreEmail: identity.email,
    restoreIsAnonymous: identity.isAnonymous,
    emailIsFromToken: identity.emailIsFromToken,
    createServerTimestamp: () => "now",
  });

  for (const write of [claim, release]) {
    const changed = profile("new@example.test");
    await assert.rejects(write(changed), { code: "unavailable" });
    assert.equal(changed.getDocument("users", "member").email, "new@example.test");
    assert.equal(changed.getDocument("usernames", "ada").email, "new@example.test");
    assert.equal(changed.getDocument("usernames", "bob"), undefined);
    for (const email of ["Old@example.test", ""]) {
      const same = profile(email);
      await write(same);
      assert.equal(same.getDocument("users", "member").email, "old@example.test");
    }
  }
});

test("a guest token proves nothing while Auth cannot be read: the guest may have upgraded since", async () => {
  await assert.rejects(usernameIdentityFromAuth({
    uid: "guest",
    token: { firebase: { sign_in_provider: "anonymous" } },
    getAuthUser: outage,
  }), { code: "unavailable" });
});

test("Auth wins over an older token when both name an e-mail", async () => {
  assert.deepEqual(await usernameIdentityFromAuth({
    uid: "member",
    token: { email: "old@example.test", firebase: { sign_in_provider: "password" } },
    getAuthUser: async () => ({ email: "new@example.test", providerData: [{ providerId: "password" }] }),
  }), { email: "new@example.test", isAnonymous: false });
});

test("a guest record cannot override a permanent sign-in provider without an email claim", async () => {
  await assert.rejects(usernameIdentityFromAuth({
    uid: "linked",
    token: { firebase: { sign_in_provider: "password" } },
    getAuthUser: async () => ({ providerData: [] }),
  }), { code: "unavailable" });
});

test("guest upgrade, email change, rename and rollback keep the Auth identity", async () => {
  const db = createFakeDb({
    users: {
      guest: { username: "Guest User", usernameNormalized: "guest user", email: "", isAnonymous: true },
    },
    usernames: {},
  });
  const guestAuth = async () => ({ email: undefined, providerData: [] });
  const memberAuth = async () => ({
    email: "guest@example.test",
    providerData: [{ providerId: "password" }],
  });
  const changedAuth = async () => ({
    email: "new@example.test",
    providerData: [{ providerId: "password" }],
  });

  const beforeLink = await usernameIdentityFromAuth({
    uid: "guest",
    token: {},
    getAuthUser: guestAuth,
  });
  await claimUsername({
    db,
    user: { uid: "guest" },
    username: "Reader",
    email: beforeLink.email,
    isAnonymous: beforeLink.isAnonymous,
    createServerTimestamp: () => "claim-1",
  });
  assert.equal(db.getDocument("usernames", "reader").isAnonymous, true);
  assert.equal(db.getDocument("users", "guest").isAnonymous, true);

  const afterLink = await usernameIdentityFromAuth({
    uid: "guest",
    token: { firebase: { sign_in_provider: "anonymous" } },
    getAuthUser: memberAuth,
  });
  await claimUsername({
    db,
    user: { uid: "guest" },
    username: "Reader",
    email: afterLink.email,
    isAnonymous: afterLink.isAnonymous,
    createServerTimestamp: () => "claim-2",
  });
  assert.equal(db.getDocument("usernames", "reader").email, "guest@example.test");
  assert.equal(db.getDocument("usernames", "reader").isAnonymous, false);

  const afterEmailChange = await usernameIdentityFromAuth({
    uid: "guest",
    token: { email: "guest@example.test" },
    getAuthUser: changedAuth,
  });
  await claimUsername({
    db,
    user: { uid: "guest" },
    username: "Reader",
    email: afterEmailChange.email,
    isAnonymous: afterEmailChange.isAnonymous,
    createServerTimestamp: () => "claim-3",
  });
  assert.equal(db.getDocument("usernames", "reader").email, "new@example.test");
  assert.equal(db.getDocument("users", "guest").email, "new@example.test");

  await claimUsername({
    db,
    user: { uid: "guest" },
    username: "Writer",
    email: afterEmailChange.email,
    isAnonymous: afterEmailChange.isAnonymous,
    createServerTimestamp: () => "rename",
  });
  assert.equal(db.getDocument("usernames", "writer").uid, "guest");
  assert.equal(db.getDocument("usernames", "reader"), undefined);

  await releaseUsername({
    db,
    user: { uid: "guest" },
    username: "writer",
    restoreUsername: "Reader",
    restoreEmail: afterEmailChange.email,
    restoreIsAnonymous: afterEmailChange.isAnonymous,
    createServerTimestamp: () => "rollback",
  });
  assert.equal(db.getDocument("usernames", "reader").email, "new@example.test");
  assert.equal(db.getDocument("usernames", "reader").isAnonymous, false);
  assert.equal(db.getDocument("users", "guest").username, "Reader");
});

function createFakeDb(initial) {
  const users = new Map(Object.entries(initial.users || {}));
  const usernames = new Map(Object.entries(initial.usernames || {}));
  const collectionMap = (name) => (name === "users" ? users : usernames);

  return {
    collection(name) {
      const store = collectionMap(name);
      return {
        doc(id) {
          return {
            id,
            path: `${name}/${id}`,
            async get() {
              return snapshot(store, id);
            },
          };
        },
      };
    },
    async runTransaction(callback) {
      const pending = [];
      const result = await callback({
        async get(ref) {
          return snapshot(collectionMap(ref.path.split("/")[0]), ref.id);
        },
        set(ref, data, options = {}) {
          pending.push({ type: "set", ref, data, merge: options.merge === true });
        },
        delete(ref) {
          pending.push({ type: "delete", ref });
        },
      });
      for (const operation of pending) {
        const store = collectionMap(operation.ref.path.split("/")[0]);
        if (operation.type === "delete") {
          store.delete(operation.ref.id);
          continue;
        }
        const current = store.get(operation.ref.id) || {};
        store.set(operation.ref.id, operation.merge ? { ...current, ...operation.data } : operation.data);
      }
      return result;
    },
    getDocument(collection, id) {
      return collectionMap(collection).get(id);
    },
  };
}

function snapshot(store, id) {
  const data = store.get(id);
  return {
    exists: data !== undefined,
    data: () => data,
  };
}
