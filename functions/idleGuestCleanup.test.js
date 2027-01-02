const test = require("node:test");
const assert = require("node:assert/strict");

const { runIdleGuestCleanup } = require("./idleGuestCleanup");
const { isAccountDeleted, markAccountDeleted } = require("./deletedAccounts");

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
  const account = (uid) => {
    if (!accounts.has(uid)) {
      throw notFound();
    }
    return accounts.get(uid);
  };
  const changes = [];
  return {
    accounts,
    changes,
    async updateUser(uid, properties) {
      Object.assign(account(uid), properties);
      changes.push([uid, properties]);
    },
    async setCustomUserClaims(uid, claims) {
      account(uid).customClaims = claims ?? undefined;
      changes.push([uid, { claims }]);
    },
    // What opening the app does an hour or more after the last time: a new ID token, which a
    // disabled account does not get.
    openApp(uid, at = "2027-06-15T12:00:00Z") {
      if (!accounts.has(uid) || accounts.get(uid).disabled) {
        return false;
      }
      accounts.get(uid).metadata.lastRefreshTime = utc(at);
      return true;
    },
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
  // The next daily run: the failed account's marker has ended by then.
  await run({ now: new Date("2027-06-16T12:00:00Z") });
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

// --- Disabling while the data goes ---------------------------------------------------------

const OUR_NAME = "idle-guest-cleanup";
const claim = (at) => ({ idleGuestCleanup: new Date(at).getTime() });
// A guest as a run that stopped between disabling and deleting leaves them.
const leftDisabled = (uid, overrides = {}) => guest(uid, LONG_AGO, {
  disabled: true,
  displayName: OUR_NAME,
  customClaims: claim("2027-06-14T12:00:00Z"),
  ...overrides,
});

function assertRestored(auth, uid) {
  const user = auth.accounts.get(uid);
  assert.equal(Boolean(user.disabled), false, `${uid} left disabled`);
  assert.equal(user.displayName ?? null, null);
  assert.equal(user.customClaims?.idleGuestCleanup, undefined);
}

// Runs `change` just before the job's disable reaches Auth.
function beforeDisable(auth, change) {
  const updateUser = auth.updateUser.bind(auth);
  auth.updateUser = async (uid, properties) => {
    if (properties.disabled === true) {
      change(uid);
    }
    return updateUser(uid, properties);
  };
}

// Makes the read after the disable fail.
function failReadOfDisabled(auth) {
  const getUser = auth.getUser.bind(auth);
  auth.getUser = async (uid) => {
    if (auth.accounts.get(uid)?.disabled) {
      throw Object.assign(new Error("down"), { code: "auth/internal-error" });
    }
    return getUser(uid);
  };
}

test("a guest who only opens the app while the data goes is refused and goes cleanly", async () => {
  const { auth, bucket, run, remaining } = world([guest("opens")]);
  const opened = [];
  bucket.deleteFiles = async () => {
    opened.push(auth.openApp("opens"));
  };

  const summary = await run();

  assert.equal(opened.includes(true), false);
  assert.deepEqual(remaining(), []);
  assert.equal(summary.deleted, 1);
  assert.equal(summary.cameBackAfterDataRemoved, 0);
});

test("a guest already back at the first read is never disabled", async () => {
  const { auth, run } = world([guest("back")]);
  auth.afterList = () => auth.openApp("back");

  const summary = await run();

  assert.equal(summary.cameBack, 1);
  assert.deepEqual(auth.changes, []);
});

for (const [what, change] of [
  ["opens the app", (auth) => auth.openApp("late")],
  ["registers", (auth) => Object.assign(auth.accounts.get("late"), registered("late"))],
]) {
  test(`a guest who ${what} just before the disable is enabled again and kept`, async () => {
    const { auth, db, run, remaining } = world([guest("late")]);
    beforeDisable(auth, () => change(auth));

    const summary = await run();

    assert.deepEqual(remaining(), ["late"]);
    assert.equal(db.documents.has("users/late"), true);
    assertRestored(auth, "late");
    assert.equal(await isAccountDeleted({ db, uid: "late", now: NOW }), false);
    assert.equal(summary.cameBack, 1);
  });
}

test("a failed read after the disable enables the guest again", async () => {
  const { auth, db, run, remaining } = world([guest("unread")]);
  failReadOfDisabled(auth);

  const summary = await run();

  assert.deepEqual(remaining(), ["unread"]);
  assertRestored(auth, "unread");
  assert.equal(await isAccountDeleted({ db, uid: "unread", now: NOW }), false);
  assert.equal(summary.failed, 1);
});

test("a failed deletion enables the guest again and keeps the marker", async () => {
  const { auth, db, bucket, run, remaining } = world([guest("half")]);
  bucket.deleteFiles = async () => {
    throw Object.assign(new Error("down"), { code: 503 });
  };

  await run();

  assert.deepEqual(remaining(), ["half"]);
  assertRestored(auth, "half");
  // Part of the data is gone, so writes stay blocked, as after a failed Delete Account.
  assert.equal(await isAccountDeleted({ db, uid: "half", now: NOW }), true);
});

test("an account registered while its data goes is enabled again and not blocked", async () => {
  const { auth, db, bucket, run } = world([guest("mid")]);
  bucket.deleteFiles = async () => {
    Object.assign(auth.accounts.get("mid"), { email: "mid@example.com" });
  };

  await run();

  assertRestored(auth, "mid");
  assert.equal(await isAccountDeleted({ db, uid: "mid", now: NOW }), false);
});

test("the guest's other custom claims survive a disable and restore", async () => {
  const { auth, run } = world([guest("claims", LONG_AGO, { customClaims: { beta: true } })]);
  failReadOfDisabled(auth);

  await run();

  assert.deepEqual(auth.accounts.get("claims").customClaims, { beta: true });
});

test("a guest someone else disabled is deleted without being enabled", async () => {
  const { auth, run, remaining } = world([guest("banned", LONG_AGO, { disabled: true })]);

  const summary = await run();

  assert.equal(summary.deleted, 1);
  assert.deepEqual(remaining(), []);
  assert.deepEqual(auth.changes, []);
});

test("a guest someone else disabled stays disabled when the deletion fails", async () => {
  const { auth, bucket, run } = world([guest("banned", LONG_AGO, { disabled: true })]);
  bucket.deleteFiles = async () => {
    throw new Error("down");
  };

  await run();

  assert.equal(auth.accounts.get("banned").disabled, true);
  assert.deepEqual(auth.changes, []);
});

// --- A run that stopped halfway ------------------------------------------------------------

for (const mode of ["dry-run", "delete"]) {
  test(`${mode}: a guest an earlier run left disabled is enabled again`, async () => {
    const { auth, run, remaining } = world([leftDisabled("stuck")]);

    const summary = await run({ mode });

    assert.equal(summary.restored, 1);
    if (mode === "delete") {
      assert.deepEqual(remaining(), []);
    } else {
      assertRestored(auth, "stuck");
      assert.equal(summary.idleGuests, 1);
    }
  });
}

// The claim is set first and the name goes in the same call as the disable. So a claim without the
// name means this job never disabled the account.
test("a disable this job did not make is left alone", async () => {
  const { auth, run } = world([leftDisabled("theirs", { displayName: undefined })]);

  await run({ mode: "dry-run" });

  assert.equal(auth.accounts.get("theirs").disabled, true);
  assert.equal(auth.accounts.get("theirs").customClaims?.idleGuestCleanup, undefined);
});

test("the name alone, which a client can set, does not get an account enabled", async () => {
  const { auth, run } = world([leftDisabled("forged", { customClaims: undefined })]);

  await run({ mode: "dry-run" });

  assert.equal(auth.accounts.get("forged").disabled, true);
});

test("an account another run is working on is left alone", async () => {
  const { auth, run } = world([
    leftDisabled("busy", { customClaims: claim("2027-06-15T11:55:00Z") }),
  ]);

  const summary = await run();

  assert.equal(auth.accounts.get("busy").disabled, true);
  assert.deepEqual(auth.changes, []);
  assert.equal(summary.inProgress, 1);
  assert.equal(summary.idleGuests, 0);
});

test("a restore that fails is counted and the next run makes it", async () => {
  const { auth, run } = world([guest("stuck")]);
  failReadOfDisabled(auth);
  const updateUser = auth.updateUser.bind(auth);
  auth.updateUser = async (uid, properties) => {
    if (properties.disabled === false) {
      throw Object.assign(new Error("down"), { code: "auth/internal-error" });
    }
    return updateUser(uid, properties);
  };

  const summary = await run();
  assert.equal(summary.notRestored, 1);
  assert.equal(auth.accounts.get("stuck").disabled, true);

  auth.updateUser = updateUser;
  await run({ mode: "dry-run", now: new Date("2027-06-16T12:00:00Z") });
  assertRestored(auth, "stuck");
});

// --- Markers that are not this job's -------------------------------------------------------

test("an account with a live marker is skipped and the marker stays", async () => {
  const { auth, db, run, remaining } = world([guest("marked")]);
  await markAccountDeleted({ db, uid: "marked", now: new Date("2027-06-15T11:59:00Z") });

  const summary = await run();

  assert.deepEqual(remaining(), ["marked"]);
  assert.equal(await isAccountDeleted({ db, uid: "marked", now: NOW }), true);
  assert.equal(summary.skippedMarked, 1);
  assert.deepEqual(auth.changes, []);
});

test("an account that Delete Account removed meanwhile keeps its marker", async () => {
  const { auth, db, run } = world([guest("self")]);
  auth.afterList = () => auth.accounts.delete("self");

  await run();

  assert.equal(await isAccountDeleted({ db, uid: "self", now: NOW }), true);
});

test("a marker written after the job's own is not lifted", async () => {
  const { auth, db, run } = world([guest("both")]);
  const getUser = auth.getUser.bind(auth);
  auth.getUser = async (uid) => {
    // Delete Account starts now, on a token the guest just got.
    await markAccountDeleted({ db, uid, now: new Date("2027-06-15T12:00:01Z") });
    auth.openApp(uid);
    return getUser(uid);
  };

  await run();

  assert.equal(await isAccountDeleted({ db, uid: "both", now: NOW }), true);
});

// --- Time limit ----------------------------------------------------------------------------

test("a run stops taking accounts after about 7 minutes and logs what is left", async () => {
  const { bucket, run, remaining, logs } = world([guest("a"), guest("b"), guest("c"), guest("d")]);
  let time = 0;
  bucket.deleteFiles = async ({ prefix }) => {
    // Each account takes 4 minutes.
    if (prefix.startsWith("profiles/")) {
      time += 2 * 60 * 1000;
    }
  };

  const summary = await run({ clock: () => time });

  assert.equal(remaining().length, 2);
  assert.equal(summary.deleted, 2);
  assert.equal(summary.leftForLaterRuns, 2);
  assert.equal(summary.stoppedForTime, true);
  assert.deepEqual(logs, [["Idle guest cleanup finished", summary]]);
});

// --- The profile says it is not a guest ----------------------------------------------------

test("a user whose profile says isAnonymous: false is kept and counted", async () => {
  // A custom-token user has no provider, no email and no phone.
  const { db, run, remaining } = world([guest("custom"), guest("plain")]);
  db.documents.set("users/custom", { isAnonymous: false });
  db.documents.set("users/plain", { isAnonymous: true });

  const dry = await run({ mode: "dry-run" });
  assert.equal(dry.keptByProfile, 1);
  assert.equal(dry.idleGuests, 1);

  await run();
  assert.deepEqual(remaining(), ["custom"]);
});

test("a profile that stops saying guest before the deletion keeps the account", async () => {
  const { auth, db, run, remaining } = world([guest("changed")]);
  // After the selection read the profile, before the job's own last reads.
  const getUser = auth.getUser.bind(auth);
  auth.getUser = async (uid) => {
    db.documents.set("users/changed", { isAnonymous: false });
    return getUser(uid);
  };

  const summary = await run();

  assert.equal(summary.idleGuests, 1);
  assert.deepEqual(remaining(), ["changed"]);
});
