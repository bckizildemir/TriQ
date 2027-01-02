// Runs the idle guest cleanup against the local Firestore, Storage and Auth emulators: real
// listUsers, real anonymous sign-ups and their real metadata. `now` is moved 13 months ahead in
// place of waiting. Run with `npm run test:rules`; the project id is a demo- id, so nothing reaches
// a real Firebase project.
const assert = require("node:assert/strict");
const { after, before, beforeEach, describe, test } = require("node:test");
const admin = require("firebase-admin");

const { runIdleGuestCleanup } = require("../idleGuestCleanup");

// Its own Firestore and Storage, so the other specs in the same emulator run cannot wipe them.
const DATA_PROJECT_ID = "demo-ttb-idle-guests";
// An anonymous sign-up with an API key always lands in the emulator's own project (`--project`), so
// Auth has to be that one. No other spec keeps accounts there.
const AUTH_PROJECT_ID = process.env.GCLOUD_PROJECT;

let dataApp;
let authApp;
let db;
let bucket;
let auth;

before(() => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "run inside `firebase emulators:exec`");
  assert.ok(process.env.FIREBASE_STORAGE_EMULATOR_HOST, "run inside `firebase emulators:exec`");
  assert.ok(process.env.FIREBASE_AUTH_EMULATOR_HOST, "run inside `firebase emulators:exec`");
  process.env.STORAGE_EMULATOR_HOST = `http://${process.env.FIREBASE_STORAGE_EMULATOR_HOST}`;
  dataApp = admin.initializeApp(
    { projectId: DATA_PROJECT_ID, storageBucket: `${DATA_PROJECT_ID}.appspot.com` },
    "idle-guest-data"
  );
  authApp = admin.initializeApp({ projectId: AUTH_PROJECT_ID }, "idle-guest-auth");
  db = dataApp.firestore();
  bucket = dataApp.storage().bucket();
  auth = authApp.auth();
});

after(async () => {
  await Promise.all([dataApp.delete(), authApp.delete()]);
});

beforeEach(async () => {
  await clear(
    process.env.FIREBASE_AUTH_EMULATOR_HOST,
    `emulator/v1/projects/${AUTH_PROJECT_ID}/accounts`
  );
  await clear(
    process.env.FIRESTORE_EMULATOR_HOST,
    `emulator/v1/projects/${DATA_PROJECT_ID}/databases/(default)/documents`
  );
  await bucket.deleteFiles({ force: true });
});

async function clear(host, path) {
  const response = await fetch(`http://${host}/${path}`, { method: "DELETE" });
  assert.ok(response.ok, `clearing ${path} failed: ${response.status}`);
}

// The calls the app's Auth SDK makes.
async function client(path, body) {
  const response = await fetch(
    `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}/${path}?key=demo`,
    { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) }
  );
  return response.json();
}

const refresh = (refreshToken) =>
  client("securetoken.googleapis.com/v1/token", { grant_type: "refresh_token", refresh_token: refreshToken });

async function signUpGuest() {
  return (await signUpGuestSession()).uid;
}

async function signUpGuestSession() {
  const session = await client("identitytoolkit.googleapis.com/v1/accounts:signUp", { returnSecureToken: true });
  assert.ok(session.localId, `anonymous sign-up failed: ${JSON.stringify(session.error)}`);
  await seedData(session.localId);
  return { uid: session.localId, idToken: session.idToken, refreshToken: session.refreshToken };
}

async function seedData(uid) {
  await db.doc(`users/${uid}`).set({ username: "Guest User", isAnonymous: true });
  await db.doc(`users/${uid}/notificationDevices/phone`).set({ token: "t" });
  await db.doc(`questions/q1/userAnswers/${uid}`).set({ userId: uid, answers: ["a", "b", "c"] });
  await bucket.file(`answers/${uid}/q1/slot_0.jpg`).save("jpg");
}

function monthsFromNow(months) {
  const date = new Date();
  date.setUTCMonth(date.getUTCMonth() + months);
  return date;
}

const silent = { info() {}, warn() {} };

async function run(options) {
  return runIdleGuestCleanup({ db, bucket, auth, logger: silent, ...options });
}

async function exists(uid) {
  const [user, profile, answer, files] = await Promise.all([
    auth.getUser(uid).then(() => true, (error) => {
      assert.equal(error.code, "auth/user-not-found");
      return false;
    }),
    db.doc(`users/${uid}`).get(),
    db.doc(`questions/q1/userAnswers/${uid}`).get(),
    bucket.getFiles({ prefix: `answers/${uid}/` }),
  ]);
  return { user, profile: profile.exists, answer: answer.exists, files: files[0].length };
}

const KEPT = { user: true, profile: true, answer: true, files: 1 };
const GONE = { user: false, profile: false, answer: false, files: 0 };

describe("idle guest cleanup", () => {
  test("Auth gives a new guest all three dates", async () => {
    const uid = await signUpGuest();

    const { metadata, providerData } = await auth.getUser(uid);

    assert.equal(providerData.length, 0);
    assert.ok(metadata.creationTime && metadata.lastSignInTime && metadata.lastRefreshTime);
  });

  test("keeps everyone before 12 months", async () => {
    const guest = await signUpGuest();

    const summary = await run({ mode: "delete", now: monthsFromNow(11) });

    assert.equal(summary.idleGuests, 0);
    assert.deepEqual(await exists(guest), KEPT);
  });

  test("a dry run after 12 months only counts", async () => {
    const guest = await signUpGuest();

    const summary = await run({ now: monthsFromNow(13) });

    assert.equal(summary.idleGuests, 1);
    assert.deepEqual(await exists(guest), KEPT);
  });

  test("delete mode after 12 months removes the guest and keeps the registered account", async () => {
    const guest = await signUpGuest();
    const member = await signUpGuest();
    await auth.updateUser(member, { email: "member@example.com", password: "secret123" });

    const summary = await run({ mode: "delete", now: monthsFromNow(13) });

    assert.deepEqual(summary.errorCodes, {});
    assert.equal(summary.guests, 1);
    assert.equal(summary.deleted, 1);
    assert.deepEqual(await exists(guest), GONE);
    assert.deepEqual(await exists(member), KEPT);
  });

  test("a guest cannot come back or register while the data goes", async () => {
    const guest = await signUpGuestSession();
    const attempts = [];
    const watched = {
      file: (...args) => bucket.file(...args),
      async deleteFiles(options) {
        if (attempts.length === 0) {
          const token = await refresh(guest.refreshToken);
          const link = await client("identitytoolkit.googleapis.com/v1/accounts:update", {
            idToken: guest.idToken,
            email: "late@example.com",
            password: "secret123",
          });
          attempts.push(token.error?.message ?? "REFRESHED", link.error?.message ?? "LINKED");
        }
        return bucket.deleteFiles(options);
      },
    };

    const summary = await run({ mode: "delete", now: monthsFromNow(13), bucket: watched });

    assert.deepEqual(attempts, ["USER_DISABLED", "USER_DISABLED"]);
    assert.equal(summary.deleted, 1);
    assert.equal(summary.cameBackAfterDataRemoved, 0);
    assert.deepEqual(await exists(guest.uid), GONE);
  });

  test("the next run enables a guest that a stopped run left disabled", async () => {
    const guest = await signUpGuestSession();
    let reached;
    const removing = new Promise((resolve) => {
      reached = resolve;
    });
    // The run stops here for good, as when the function is killed.
    const stops = {
      file: (...args) => bucket.file(...args),
      deleteFiles: () => {
        reached();
        return new Promise(() => {});
      },
    };
    run({ mode: "delete", now: monthsFromNow(13), bucket: stops });
    await removing;
    assert.equal((await auth.getUser(guest.uid)).disabled, true);

    const nextDay = new Date(monthsFromNow(13).getTime() + 24 * 60 * 60 * 1000);
    const summary = await run({ now: nextDay });

    const user = await auth.getUser(guest.uid);
    assert.equal(summary.restored, 1);
    assert.equal(user.disabled, false);
    assert.equal(user.displayName, undefined);
    assert.equal(user.customClaims?.idleGuestCleanup, undefined);
    assert.ok((await refresh(guest.refreshToken)).id_token, "the guest can use the app again");
  });

  test("a custom-token account whose profile says it is not a guest is kept", async () => {
    const session = await client("identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken", {
      token: await auth.createCustomToken("custom-user"),
      returnSecureToken: true,
    });
    assert.ok(session.idToken, `custom sign-in failed: ${JSON.stringify(session.error)}`);
    await seedData("custom-user");
    await db.doc("users/custom-user").set({ isAnonymous: false });
    // Auth alone cannot tell this account from a guest.
    assert.equal((await auth.getUser("custom-user")).providerData.length, 0);

    const summary = await run({ mode: "delete", now: monthsFromNow(13) });

    assert.equal(summary.keptByProfile, 1);
    assert.deepEqual(await exists("custom-user"), KEPT);
  });
});
