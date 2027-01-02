const test = require("node:test");
const assert = require("node:assert/strict");

const { runIdleGuestCleanup } = require("./idleGuestCleanup");
const { isAccountDeleted } = require("./deletedAccounts");

// The job that keeps the privacy policy's promise: a guest account not used for 12 months is
// deleted with its data. The real deleteOwnAccountData runs here, against in-memory fakes.

const NOW = new Date("2027-06-15T12:00:00Z");
const JUST_INSIDE = "2026-06-16T12:00:00Z"; // 12 months minus a day
const JUST_PAST = "2026-06-14T12:00:00Z"; // 12 months and a day
const LONG_AGO = "2024-01-01T00:00:00Z";

function utc(isoDate) {
  return new Date(isoDate).toUTCString();
}

function guest(uid, lastActive = LONG_AGO, overrides = {}) {
  return {
    uid,
    providerData: [],
    metadata: {
      creationTime: utc(LONG_AGO),
      lastSignInTime: utc(LONG_AGO),
      lastRefreshTime: utc(lastActive),
    },
    ...overrides,
  };
}

function registered(uid, lastActive = LONG_AGO) {
  return guest(uid, lastActive, {
    email: `${uid}@example.com`,
    providerData: [{ providerId: "password" }],
  });
}

function fakeAuth(users, { pageSize = 1000 } = {}) {
  const accounts = new Map(users.map((user) => [user.uid, user]));
  const notFound = () => Object.assign(new Error("no user"), { code: "auth/user-not-found" });
  return {
    accounts,
    // Runs after the listing is taken, to stand in for what happens before the job gets to an account.
    afterList: () => {},
    async listUsers(max, pageToken) {
      const all = [...accounts.values()].map((user) => structuredClone(user));
      const start = Number(pageToken ?? 0);
      const size = Math.min(max, pageSize);
      const next = start + size < all.length ? String(start + size) : undefined;
      if (!next) {
        queueMicrotask(() => this.afterList());
      }
      return { users: all.slice(start, start + size), pageToken: next };
    },
    async getUser(uid) {
      if (!accounts.has(uid)) {
        throw notFound();
      }
      return structuredClone(accounts.get(uid));
    },
    async deleteUser(uid) {
      if (!accounts.delete(uid)) {
        throw notFound();
      }
    },
  };
}

// Every account has a profile document. Queries find nothing: accountDeletion's own tests cover
// what it removes; these tests cover which accounts reach it.
function fakeDb(uids) {
  const documents = new Map(uids.map((uid) => [`users/${uid}`, { username: "Guest User" }]));
  const writes = [];
  const query = () => ({
    where() { return this; },
    orderBy() { return this; },
    async get() { return { docs: [], size: 0 }; },
  });
  const doc = (path) => ({
    id: path.split("/").at(-1),
    path,
    collection: (name) => collection(`${path}/${name}`),
    async get() {
      return { exists: documents.has(path), data: () => documents.get(path) };
    },
    async set(data) {
      writes.push(path);
      documents.set(path, data);
    },
    async delete() {
      writes.push(path);
      documents.delete(path);
    },
  });
  const collection = (name) => ({ ...query(), doc: (id) => doc(`${name}/${id}`) });
  return {
    documents,
    writes,
    collection,
    collectionGroup: query,
    async recursiveDelete(ref) {
      for (const path of [...documents.keys()]) {
        if (path === ref.path || path.startsWith(`${ref.path}/`)) {
          writes.push(path);
          documents.delete(path);
        }
      }
    },
    async runTransaction(callback) {
      return callback({
        get: (ref) => ref.get(),
        set: (ref, data) => ref.set(data),
        delete: (ref) => ref.delete(),
      });
    },
  };
}

function world(users, authOptions) {
  const auth = fakeAuth(users, authOptions);
  const db = fakeDb(users.map((user) => user.uid));
  const bucket = { deleteFiles: async () => {}, file: () => ({ delete: async () => {} }) };
  const logs = [];
  const logger = {
    info: (...args) => logs.push(args),
    warn: (...args) => logs.push(args),
  };
  const run = (options = {}) =>
    runIdleGuestCleanup({ db, bucket, auth, logger, now: NOW, mode: "delete", ...options });
  const remaining = () => [...auth.accounts.keys()].sort();
  return { auth, db, bucket, logs, run, remaining };
}

test("a guest past 12 months is deleted with its data", async () => {
  const { db, run, remaining } = world([guest("old", JUST_PAST)]);

  const summary = await run();

  assert.deepEqual(remaining(), []);
  assert.equal(db.documents.has("users/old"), false);
  assert.equal(summary.deleted, 1);
});

test("a guest used 12 months minus a day ago is kept", async () => {
  const { db, run, remaining } = world([guest("recent", JUST_INSIDE)]);

  const summary = await run();

  assert.deepEqual(remaining(), ["recent"]);
  assert.equal(db.documents.has("users/recent"), true);
  assert.equal(summary.idleGuests, 0);
});

test("12 months are calendar months: 29 February does not delete a day early", async () => {
  // A year before 29 February 2028 is 28 February 2027, not 1 March 2027.
  const { run, remaining } = world([guest("march", "2027-03-01T00:00:00Z")]);

  await run({ now: new Date("2028-02-29T12:00:00Z") });

  assert.deepEqual(remaining(), ["march"]);
});

test("a registered account is never touched, however old it is", async () => {
  const { db, run, remaining } = world([
    registered("password-user"),
    guest("apple-user", LONG_AGO, { providerData: [{ providerId: "apple.com" }] }),
    guest("email-only", LONG_AGO, { email: "someone@example.com" }),
    guest("phone-only", LONG_AGO, { phoneNumber: "+900000000000" }),
    guest("unknown-providers", LONG_AGO, { providerData: undefined }),
  ]);

  const summary = await run();

  assert.equal(remaining().length, 5);
  assert.deepEqual(db.writes, []);
  assert.equal(summary.guests, 0);
});

test("a recent token refresh keeps a guest who signed in long ago", async () => {
  // A guest signs in once. Opening the app later only refreshes the token.
  const { run, remaining } = world([guest("opens-the-app", "2027-06-01T00:00:00Z")]);

  await run();

  assert.deepEqual(remaining(), ["opens-the-app"]);
});

for (const field of ["creationTime", "lastSignInTime", "lastRefreshTime"]) {
  for (const value of [null, "not a date"]) {
    test(`a guest with ${field} = ${value} is kept and counted`, async () => {
      const user = guest("unsure");
      user.metadata[field] = value;
      const { run, remaining } = world([user]);

      const summary = await run();

      assert.deepEqual(remaining(), ["unsure"]);
      assert.equal(summary.guestsWithoutActivityDate, 1);
      assert.equal(summary.idleGuests, 0);
    });
  }
}

test("dry run counts the idle guests and changes nothing", async () => {
  const { db, run, remaining } = world([guest("a"), guest("b"), registered("c")]);

  const summary = await run({ mode: "dry-run" });

  assert.deepEqual(remaining(), ["a", "b", "c"]);
  assert.deepEqual(db.writes, []);
  assert.equal(summary.dryRun, true);
  assert.equal(summary.usersSeen, 3);
  assert.equal(summary.guests, 2);
  assert.equal(summary.idleGuests, 2);
  assert.equal(summary.deleted, 0);
});

test("only the exact word delete turns deletion on", async () => {
  for (const mode of [undefined, "", "true", "Delete", "delete ", "dry-run"]) {
    const { run, remaining } = world([guest("old")]);

    const summary = await run({ mode });

    assert.deepEqual(remaining(), ["old"], `mode ${JSON.stringify(mode)} deleted`);
    assert.equal(summary.dryRun, true);
  }
});

test("a guest who comes back between the listing and the deletion is kept", async () => {
  const { auth, db, run, remaining } = world([guest("back")]);
  auth.afterList = () => {
    auth.accounts.get("back").metadata.lastRefreshTime = utc("2027-06-15T11:59:00Z");
  };

  const summary = await run();

  assert.deepEqual(remaining(), ["back"]);
  assert.equal(db.documents.has("users/back"), true);
  assert.equal(await isAccountDeleted({ db, uid: "back", now: NOW }), false);
  assert.equal(summary.cameBack, 1);
  assert.equal(summary.deleted, 0);
});

test("a guest who upgrades between the listing and the deletion is kept", async () => {
  const { auth, db, run, remaining } = world([guest("upgraded")]);
  auth.afterList = () => {
    Object.assign(auth.accounts.get("upgraded"), registered("upgraded"));
  };

  const summary = await run();

  assert.deepEqual(remaining(), ["upgraded"]);
  assert.equal(db.documents.has("users/upgraded"), true);
  assert.equal(await isAccountDeleted({ db, uid: "upgraded", now: NOW }), false);
  assert.equal(summary.cameBack, 1);
});

// claimUsername refuses a marked uid, and the upgrade claims a name before it links. So the marker
// has to be there before the job reads the account for the last time.
test("the account is marked before it is read again", async () => {
  const { auth, db, run } = world([guest("old")]);
  const markedAtRead = [];
  const getUser = auth.getUser.bind(auth);
  auth.getUser = async (uid) => {
    markedAtRead.push(await isAccountDeleted({ db, uid, now: NOW }));
    return getUser(uid);
  };

  await run();

  assert.equal(markedAtRead[0], true);
});

test("a guest who upgrades while the data is being removed keeps the account", async () => {
  const { auth, db, bucket, run, remaining } = world([guest("mid-upgrade")]);
  bucket.deleteFiles = async () => {
    Object.assign(auth.accounts.get("mid-upgrade"), registered("mid-upgrade"));
  };

  const summary = await run();

  assert.deepEqual(remaining(), ["mid-upgrade"]);
  assert.equal(await isAccountDeleted({ db, uid: "mid-upgrade", now: NOW }), false);
  assert.equal(summary.cameBackAfterDataRemoved, 1);
  assert.equal(summary.deleted, 0);
});

test("an account that is already gone is skipped", async () => {
  const { auth, db, run } = world([guest("gone")]);
  auth.afterList = () => auth.accounts.delete("gone");

  const summary = await run();

  assert.equal(summary.alreadyGone, 1);
  assert.equal(summary.deleted, 0);
  assert.equal(summary.failed, 0);
  assert.equal(db.documents.has("users/gone"), true);
});

test("one account that fails does not stop the rest, and stays for the next run", async () => {
  const { bucket, run, remaining, logs } = world([guest("first"), guest("broken"), guest("last")]);
  const deleteFiles = bucket.deleteFiles;
  bucket.deleteFiles = async ({ prefix }) => {
    if (prefix.includes("broken")) {
      throw Object.assign(new Error("cannot delete answers/broken/"), { code: 503 });
    }
  };

  const summary = await run();

  assert.deepEqual(remaining(), ["broken"]);
  assert.equal(summary.deleted, 2);
  assert.equal(summary.failed, 1);
  assert.deepEqual(summary.errorCodes, { 503: 1 });
  assert.doesNotMatch(JSON.stringify(logs), /first|broken|last|answers\//);

  bucket.deleteFiles = deleteFiles;
  await run();
  assert.deepEqual(remaining(), []);
});

test("a run deletes at most its cap, and the next run takes the rest", async () => {
  const { run, remaining } = world([guest("a"), guest("b"), guest("c"), guest("d"), guest("e")]);

  const first = await run({ maxDeletions: 2 });

  assert.equal(remaining().length, 3);
  assert.equal(first.idleGuests, 5);
  assert.equal(first.deleted, 2);
  assert.equal(first.leftForLaterRuns, 3);

  await run({ maxDeletions: 2 });
  await run({ maxDeletions: 2 });
  assert.deepEqual(remaining(), []);
});

test("accounts that fail do not use up the cap", async () => {
  const { auth, run, remaining } = world([guest("broken"), guest("a"), guest("b")]);
  const deleteUser = auth.deleteUser.bind(auth);
  auth.deleteUser = async (uid) => {
    if (uid === "broken") {
      throw Object.assign(new Error("no"), { code: "auth/internal-error" });
    }
    return deleteUser(uid);
  };

  await run({ maxDeletions: 2 });

  assert.deepEqual(remaining(), ["broken"]);
});

test("a run stops trying after as many failures as its cap", async () => {
  const { auth, run } = world([guest("a"), guest("b"), guest("c"), guest("d"), guest("e")]);
  auth.deleteUser = async () => {
    throw Object.assign(new Error("no"), { code: "auth/internal-error" });
  };

  const summary = await run({ maxDeletions: 2 });

  assert.equal(summary.failed, 2);
  assert.equal(summary.leftForLaterRuns, 3);
});

test("every page of users is read", async () => {
  const users = [registered("r1"), guest("a"), registered("r2"), guest("b"), guest("c")];
  const { run, remaining } = world(users, { pageSize: 2 });

  const summary = await run();

  assert.deepEqual(remaining(), ["r1", "r2"]);
  assert.equal(summary.usersSeen, 5);
  assert.equal(summary.deleted, 3);
});

test("the log holds counts only, no user id or email", async () => {
  const { run, logs } = world([guest("secret-guest-uid"), registered("secret-member-uid")]);

  const summary = await run();

  assert.deepEqual(logs, [["Idle guest cleanup finished", summary]]);
  assert.doesNotMatch(JSON.stringify(logs), /secret|example\.com/);
});
