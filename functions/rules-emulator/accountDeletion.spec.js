// Runs deleteOwnAccountData (TriQ#88) against the local Firestore, Storage and Auth emulators with
// the admin SDK. Run with `npm run test:rules`; the project id is a demo- id, so nothing reaches a real
// Firebase project. It uses its own project id, so the rules spec's clearFirestore() in the same
// emulator run cannot wipe this suite's data.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { after, before, beforeEach, describe, test } = require("node:test");
const admin = require("firebase-admin");
const { Timestamp } = require("firebase-admin/firestore");
const {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} = require("@firebase/rules-unit-testing");

require("firebase/compat/firestore");
const serverTimestamp = () => require("firebase/compat/app").firestore.FieldValue.serverTimestamp();

const PROJECT_ID = "demo-ttb-account-deletion";
const BUCKET = `${PROJECT_ID}.appspot.com`;

let db;
let bucket;
let auth;
let deleteAccount;

before(() => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "run inside `firebase emulators:exec`");
  assert.ok(process.env.FIREBASE_STORAGE_EMULATOR_HOST, "run inside `firebase emulators:exec`");
  assert.ok(process.env.FIREBASE_AUTH_EMULATOR_HOST, "run inside `firebase emulators:exec`");
  process.env.STORAGE_EMULATOR_HOST = `http://${process.env.FIREBASE_STORAGE_EMULATOR_HOST}`;
  admin.initializeApp({ projectId: PROJECT_ID, storageBucket: BUCKET });
  db = admin.firestore();
  bucket = admin.storage().bucket();
  auth = admin.auth();
  const { deleteOwnAccountData } = require("../accountDeletion");
  deleteAccount = (uid) => deleteOwnAccountData({ db, bucket, auth, uid });
});

after(async () => {
  await admin.app().delete();
});

beforeEach(async () => {
  await clearFirestore();
  await clearAuth();
  await bucket.deleteFiles({ force: true });
  await seedWorld();
});

async function clearAuth() {
  const host = process.env.FIREBASE_AUTH_EMULATOR_HOST;
  const response = await fetch(
    `http://${host}/emulator/v1/projects/${PROJECT_ID}/accounts`,
    { method: "DELETE" }
  );
  assert.ok(response.ok, `clearing the Auth emulator failed: ${response.status}`);
}

async function authUserExists(uid) {
  try {
    await auth.getUser(uid);
    return true;
  } catch (error) {
    if (error.code === "auth/user-not-found") {
      return false;
    }
    throw error;
  }
}

async function clearFirestore() {
  const host = process.env.FIRESTORE_EMULATOR_HOST;
  const response = await fetch(
    `http://${host}/emulator/v1/projects/${PROJECT_ID}/databases/(default)/documents`,
    { method: "DELETE" }
  );
  assert.ok(response.ok, `clearing the Firestore emulator failed: ${response.status}`);
}

const answeredAt = Timestamp.fromDate(new Date("2026-10-01T10:00:00Z"));
const PROFILE_URL = "https://firebasestorage.googleapis.com/v0/b/x/o/profiles%2Falice%2Fprofile.jpg?alt=media&token=t";

// alice is the caller. bob and carol are other users whose data must survive, except the parts
// the brief names: their answers (and images and favorites) on alice's own questions, and alice's
// question ids in their lists.
async function seedWorld() {
  const docs = {
    "users/alice": { username: "Alice", usernameNormalized: "alice", profileImageURL: PROFILE_URL },
    "users/alice/aiQueries/q1": { question: "hi" },
    "users/alice/aiUsage/stats": { count: 3 },
    "users/alice/notificationDevices/d1": { isPushEligible: true },
    "users/alice/favorites/seeded1": { questionId: "seeded1" },
    "users/bob/favorites/seeded1": { questionId: "seeded1" },
    "users/bob/favorites/aliceQ": { questionId: "aliceQ" },
    "users/bob": { username: "Bob", usernameNormalized: "bob" },
    "users/bob/aiUsage/stats": { count: 1 },
    "usernames/alice": { uid: "alice", username: "Alice" },
    "usernames/alice-old": { uid: "alice", username: "Alice-Old" },
    "usernames/bob": { uid: "bob", username: "Bob" },
    "aiUsageDaily/alice": { aiQuery: { day: "2026-10-01", count: 2 } },
    "aiUsageDaily/bob": { aiQuery: { day: "2026-10-01", count: 1 } },

    // A seeded question both alice and bob answered and favorited.
    "questions/seeded1": {
      source: "seeded",
      favoriteUserIds: ["alice", "bob"],
      answerStats: { 0: { tea: 4 }, 1: { cake: 3 } },
      totalRespondents: 2,
      todayRespondents: 0,
      todayDate: "",
      lastAnsweredAt: answeredAt,
    },
    "questions/seeded1/serverState/answerStats": {
      slots: { 0: { tea: 4 }, 1: { cake: 3, pie: 1 } },
    },
    "questions/seeded1/userAnswers/alice": { userId: "alice", answers: ["tea", "cake"], answeredAt },
    "questions/seeded1/userAnswers/bob": { userId: "bob", answers: ["tea", "pie"], answeredAt },

    // Last written before the full counts had their own document.
    "questions/legacy1": {
      source: "seeded",
      answerStats: { 0: { tea: 4, "I am Alice": 1, "I am Bob": 1 } },
      totalRespondents: 6,
    },
    "questions/legacy1/userAnswers/alice": { userId: "alice", answers: ["I am Alice"], answeredAt },

    // An admin deleted this question, which leaves its subcollections behind.
    "questions/gone1/serverState/answerStats": { slots: { 0: { "I am Alice": 1 } } },
    "questions/gone1/userAnswers/alice": { userId: "alice", answers: ["I am Alice"], answeredAt },

    // alice's own community question, answered and favorited by bob.
    "questions/aliceQ": {
      source: "userCreated",
      createdBy: "alice",
      moderationStatus: "approved",
      favoriteUserIds: ["bob"],
      totalRespondents: 2,
    },
    "questions/aliceQ/userAnswers/alice": { userId: "alice", answers: ["a"], answeredAt },
    "questions/aliceQ/userAnswers/bob": { userId: "bob", answers: ["b"], answeredAt },
    "questions/bobQ": { source: "userCreated", createdBy: "bob", moderationStatus: "approved" },
    // An official question alice added as an admin: it belongs to the app, not to alice.
    "questions/officialQ": { source: "seeded", createdBy: "alice" },
    "questions/officialQ/userAnswers/bob": { userId: "bob", answers: ["c"], answeredAt },

    "questionLists/aliceList": { ownerId: "alice", name: "Mine", questionIds: ["seeded1", "aliceQ"] },
    "questionLists/bobList": { ownerId: "bob", name: "Bob's", questionIds: ["seeded1", "aliceQ", "bobQ"] },

    // alice's share, which bob accepted.
    "questionListShares/aliceShare": {
      ownerId: "alice", sourceListId: "aliceList", shareCode: "ALICE1", status: "active",
      isLinkEnabled: true, acceptedRecipientCount: 1, updatedAt: answeredAt,
    },
    "questionListShares/aliceShare/recipients/bob": {
      recipientId: "bob", status: "accepted", updatedAt: answeredAt,
    },
    // bob's share of bobList, accepted by alice and carol. It copies alice's question and the
    // answers to it: bob's own (ownerAnswerSnapshots) and carol's reply.
    "questionListShares/bobShare": {
      ownerId: "bob", sourceListId: "bobList", shareCode: "BOB111", status: "active",
      isLinkEnabled: true, acceptedRecipientCount: 2, updatedAt: answeredAt,
      questionIds: ["seeded1", "aliceQ", "bobQ"],
      includeOwnerAnswers: true,
      ownerAnswerSnapshots: { seeded1: ["tea", "pie"], aliceQ: ["b"] },
    },
    "questionListShares/bobShare/recipients/alice": {
      recipientId: "alice", recipientDisplayName: "Alice", status: "accepted", updatedAt: answeredAt,
    },
    "questionListShares/bobShare/recipients/carol": {
      recipientId: "carol", status: "accepted", updatedAt: answeredAt,
      latestReplyAnswerSnapshots: { seeded1: ["x"], aliceQ: ["y"] },
    },
    // carol's share, which alice accepted and then left.
    "questionListShares/carolShare": {
      ownerId: "carol", sourceListId: "carolList", shareCode: "CAROL1", status: "active",
      isLinkEnabled: true, acceptedRecipientCount: 0, updatedAt: answeredAt,
    },
    "questionListShares/carolShare/recipients/alice": {
      recipientId: "alice", status: "left", updatedAt: answeredAt,
    },
    // dave's revoked share, which alice had accepted.
    "questionListShares/daveShare": {
      ownerId: "dave", sourceListId: "daveList", shareCode: "DAVE11", status: "revoked",
      isLinkEnabled: false, acceptedRecipientCount: 0, updatedAt: answeredAt,
    },
    "questionListShares/daveShare/recipients/alice": {
      recipientId: "alice", status: "revoked", updatedAt: answeredAt,
    },
  };

  const batch = db.batch();
  for (const [path, data] of Object.entries(docs)) {
    batch.set(db.doc(path), data);
  }
  await batch.commit();

  await auth.createUser({ uid: "alice", email: "alice@example.com", password: "secret-1" });
  await auth.createUser({ uid: "bob", email: "bob@example.com", password: "secret-2" });

  const files = [
    "profiles/alice/profile.jpg",
    "profiles/bob/profile.jpg",
    "answers/alice/seeded1/slot_0.jpg",
    "answers/alice/aliceQ/slot_1.jpg",
    "answers/alice/goneQuestion/slot_2.jpg",
    "answers/bob/seeded1/slot_0.jpg",
    "answers/bob/aliceQ/slot_0.jpg",
  ];
  await Promise.all(files.map((name) =>
    bucket.file(name).save(Buffer.from("jpeg"), { contentType: "image/jpeg", resumable: false })
  ));
}

async function exists(path) {
  return (await db.doc(path).get()).exists;
}

async function data(path) {
  return (await db.doc(path).get()).data();
}

async function fileExists(name) {
  const [found] = await bucket.file(name).exists();
  return found;
}

describe("deleteOwnAccountData", () => {
  test("deletes every item the caller owns", async () => {
    const result = await deleteAccount("alice");

    assert.equal(result.success, true);
    assert.equal(result.profileImageURL, PROFILE_URL);
    assert.equal(result.authUserDeleted, true);
    assert.equal(await authUserExists("alice"), false, "the Auth user should be deleted");

    for (const path of [
      "users/alice",
      "users/alice/aiQueries/q1",
      "users/alice/aiUsage/stats",
      "users/alice/notificationDevices/d1",
      "users/alice/favorites/seeded1",
      "users/bob/favorites/aliceQ",
      "usernames/alice",
      "usernames/alice-old",
      "aiUsageDaily/alice",
      "questions/seeded1/userAnswers/alice",
      "questions/aliceQ",
      "questions/aliceQ/userAnswers/alice",
      "questionLists/aliceList",
      "questionListShares/aliceShare",
      "questionListShares/aliceShare/recipients/bob",
      "questionListShares/bobShare/recipients/alice",
      "questionListShares/carolShare/recipients/alice",
      "questionListShares/daveShare/recipients/alice",
    ]) {
      assert.equal(await exists(path), false, `${path} should be deleted`);
    }

    for (const name of [
      "profiles/alice/profile.jpg",
      "answers/alice/seeded1/slot_0.jpg",
      "answers/alice/aliceQ/slot_1.jpg",
      "answers/alice/goneQuestion/slot_2.jpg",
    ]) {
      assert.equal(await fileExists(name), false, `${name} should be deleted`);
    }

    // The share link resolves through the share document's shareCode, so it is gone too.
    const linkQuery = await db.collection("questionListShares").where("shareCode", "==", "ALICE1").get();
    assert.equal(linkQuery.size, 0);
  });

  test("removes other users' answers, images and favorites on the caller's own questions", async () => {
    await deleteAccount("alice");

    assert.equal(await exists("questions/aliceQ/userAnswers/bob"), false);
    assert.equal(await fileExists("answers/bob/aliceQ/slot_0.jpg"), false);
    assert.deepEqual((await data("questionLists/bobList")).questionIds, ["seeded1", "bobQ"]);
  });

  test("removes the caller's questions and the answers copied with them from other users' shares", async () => {
    await deleteAccount("alice");

    const share = await data("questionListShares/bobShare");
    assert.deepEqual(share.questionIds, ["seeded1", "bobQ"]);
    assert.deepEqual(share.ownerAnswerSnapshots, { seeded1: ["tea", "pie"] });
    assert.equal(share.shareCode, "BOB111");
    assert.deepEqual(
      (await data("questionListShares/bobShare/recipients/carol")).latestReplyAnswerSnapshots,
      { seeded1: ["x"] }
    );
  });

  test("leaves other users' data alone", async () => {
    await deleteAccount("alice");

    for (const path of [
      "users/bob",
      "users/bob/aiUsage/stats",
      "users/bob/favorites/seeded1",
      "usernames/bob",
      "aiUsageDaily/bob",
      "questions/seeded1/userAnswers/bob",
      "questions/bobQ",
      "questions/officialQ",
      "questions/officialQ/userAnswers/bob",
      "questionListShares/daveShare",
      "questionLists/bobList",
      "questionListShares/bobShare/recipients/carol",
      "questionListShares/carolShare",
    ]) {
      assert.equal(await exists(path), true, `${path} should stay`);
    }
    assert.equal(await authUserExists("bob"), true, "another user's Auth account should stay");

    for (const name of ["profiles/bob/profile.jpg", "answers/bob/seeded1/slot_0.jpg"]) {
      assert.equal(await fileExists(name), true, `${name} should stay`);
    }

    const seeded = await data("questions/seeded1");
    assert.deepEqual(seeded.favoriteUserIds, ["bob"]);
    assert.equal(seeded.totalRespondents, 1);
    // Two people are left with "cake", too few to publish; the server keeps the full counts.
    assert.deepEqual(seeded.answerStats, { 0: { tea: 3 } });
    assert.deepEqual((await data("questions/seeded1/serverState/answerStats")).slots, {
      0: { tea: 3 },
      1: { cake: 2, pie: 1 },
    });

    assert.equal((await data("questionListShares/bobShare")).acceptedRecipientCount, 1);
    assert.equal((await data("questionListShares/carolShare")).acceptedRecipientCount, 0);
  });

  test("removes the user's answer text from questions without a full counts document or without a question", async () => {
    await deleteAccount("alice");

    assert.deepEqual((await data("questions/legacy1")).answerStats, { 0: { tea: 4 } });
    assert.deepEqual((await data("questions/legacy1/serverState/answerStats")).slots, {
      0: { tea: 4, "I am Bob": 1 },
    });
    assert.equal(await exists("questions/gone1/serverState/answerStats"), false);
  });

  test("a second run succeeds and finds nothing left", async () => {
    const first = await deleteAccount("alice");
    const second = await deleteAccount("alice");

    assert.equal(second.success, true);
    assert.equal(second.profileImageURL, null);
    // The Auth user is already gone; that counts as done, not as a failure.
    assert.equal(first.authUserDeleted, true);
    assert.equal(second.authUserDeleted, false);
    for (const [key, count] of Object.entries(second.counts)) {
      assert.equal(count, 0, `second run counted ${count} ${key}`);
    }
    assert.ok(first.counts.answers > 0);
    assert.equal((await data("questionListShares/bobShare")).acceptedRecipientCount, 1);
    assert.equal((await data("questions/seeded1")).totalRespondents, 1);
  });

  test("an unauthenticated caller is refused before anything is deleted", async () => {
    await assert.rejects(
      () => deleteAccount(undefined),
      (error) => error.code === "unauthenticated"
    );
    assert.equal(await exists("users/alice"), true);
    assert.equal(await authUserExists("alice"), true);
  });
});

// The deleted uid's ID token stays valid for up to an hour, for example on the user's second device.
// authenticatedContext stands for that token.
describe("a token that outlives its account", () => {
  const token = { firebase: { sign_in_provider: "password" }, email: "user@example.com" };
  let rulesEnv;

  before(async () => {
    rulesEnv = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      firestore: { rules: fs.readFileSync(path.join(__dirname, "..", "..", "firestore.rules"), "utf8") },
    });
  });

  after(async () => {
    await rulesEnv.cleanup();
  });

  const client = (uid) => rulesEnv.authenticatedContext(uid, token).firestore();
  // What AuthModelDependencies.ensureExists writes at the next app launch when the document is gone.
  const freshProfile = () => ({
    username: "User", usernameNormalized: "user", email: token.email, isAnonymous: false,
    createdAt: serverTimestamp(), updatedAt: serverTimestamp(),
  });
  // What NotificationService.syncCurrentDeviceRegistration writes when the app comes to the front.
  const device = () => ({
    fcmToken: "token", localeCode: "en", contentUpdatesEnabled: true, authorizationStatus: "authorized",
    isPushEligible: true, platform: "ios", appVersion: "1.0", lastRegisteredAt: serverTimestamp(),
  });

  test("cannot create the profile again", async () => {
    await deleteAccount("alice");

    await assertFails(client("alice").doc("users/alice").set(freshProfile(), { merge: true }));
    assert.equal(await exists("users/alice"), false);
  });

  test("cannot register a device for pushes again", async () => {
    await deleteAccount("alice");

    await assertFails(client("alice").doc("users/alice/notificationDevices/d1").set(device(), { merge: true }));
    assert.equal(await exists("users/alice/notificationDevices/d1"), false);
  });

  test("cannot create a question again", async () => {
    await deleteAccount("alice");
    const alice = client("alice");

    await assertFails(alice.doc("questions/again").set({
      text: "What would you take to a desert island?",
      category: "general",
      source: "userCreated",
      createdAt: new Date(),
      createdBy: "alice",
      moderationStatus: "pending",
    }));
  });

  test("cannot store an AI query or AI usage again", async () => {
    await deleteAccount("alice");
    const alice = client("alice");

    await assertFails(alice.doc("users/alice/aiQueries/q9").set({
      question: "hi", category: "fun", responses: ["a"], timestamp: serverTimestamp(),
    }));
    await assertFails(alice.doc("users/alice/aiUsage/stats").set({
      dailyQueries: 1, weeklyQueries: 1, monthlyQueries: 1, totalQueries: 1, lastResetDate: serverTimestamp(),
    }));
  });

  test("cannot lift the block, and no user can put one on someone else", async () => {
    await deleteAccount("alice");

    await assertFails(client("alice").doc("deletedAccounts/alice").delete());
    await assertFails(client("bob").doc("deletedAccounts/carol").set({ expiresAt: new Date(Date.now() + 1e9) }));
  });

  // A deletion that failed halfway leaves the marker behind on an account the user still has.
  test("an ended block lets the owner write again", async () => {
    await db.doc("deletedAccounts/dora").set({ expiresAt: new Date(Date.now() - 1000) });

    await assertSucceeds(client("dora").doc("users/dora").set(freshProfile(), { merge: true }));
  });

  test("another user can still create both", async () => {
    await deleteAccount("alice");

    await assertSucceeds(client("newbie").doc("users/newbie").set(freshProfile(), { merge: true }));
    await assertSucceeds(client("newbie").doc("users/newbie/notificationDevices/d9").set(device(), { merge: true }));
  });

  test("cannot toggle a favorite", async () => {
    await deleteAccount("alice");
    const { toggleQuestionFavorite } = require("../questionMutations");

    await assert.rejects(
      () => toggleQuestionFavorite({
        db,
        user: { uid: "alice" },
        data: { questionId: "seeded1" },
      }),
      (error) => error.code === "unauthenticated"
    );
    assert.deepEqual((await data("questions/seeded1")).favoriteUserIds, ["bob"]);
  });

  test("a favorite toggle whose transaction starts after the marker is written does not land", async () => {
    const { toggleQuestionFavorite } = require("../questionMutations");
    const { markAccountDeleted } = require("../deletedAccounts");
    const racingDb = {
      collection: (...args) => db.collection(...args),
      runTransaction: async (callback) => {
        await markAccountDeleted({ db, uid: "alice" });
        return db.runTransaction(callback);
      },
    };

    await assert.rejects(
      () => toggleQuestionFavorite({
        db: racingDb,
        user: { uid: "alice" },
        data: { questionId: "seeded1" },
      }),
      (error) => error.code === "unauthenticated"
    );
    // Deletion never ran, so alice is still on the question; the refused toggle must not change that.
    assert.deepEqual((await data("questions/seeded1")).favoriteUserIds, ["alice", "bob"]);
  });
});

describe("a share write that overlaps the deletion of a question's author", () => {
  const answers = { answers: ["b"], answeredAt };

  // Runs alice's whole deletion after the callable read its data and before it writes.
  function dbWithDeletionBeforeTransaction() {
    return {
      collection: (...args) => db.collection(...args),
      getAll: (...args) => db.getAll(...args),
      runTransaction: async (callback) => {
        await deleteAccount("alice");
        return db.runTransaction(callback);
      },
    };
  }

  test("a new share does not bring the deleted question back", async () => {
    const { createQuestionListShare } = require("../questionListShares");
    await db.doc("questions/bobQ/userAnswers/bob").set({ userId: "bob", ...answers });

    const { shareId } = await createQuestionListShare({
      db: dbWithDeletionBeforeTransaction(),
      user: { uid: "bob", isAnonymous: false },
      data: { listId: "bobList", includeOwnerAnswers: true },
      createServerTimestamp: () => answeredAt,
    });

    const share = await data(`questionListShares/${shareId}`);
    assert.deepEqual(share.questionIds, ["seeded1", "bobQ"]);
    assert.deepEqual(Object.keys(share.ownerAnswerSnapshots).sort(), ["bobQ", "seeded1"]);
  });

  test("a reply does not bring answers to the deleted question back", async () => {
    const { sendQuestionListShareReply } = require("../questionListShares");
    await db.doc("questions/aliceQ/userAnswers/carol").set({ userId: "carol", ...answers });
    await db.doc("questions/seeded1/userAnswers/carol").set({ userId: "carol", ...answers });

    await sendQuestionListShareReply({
      db: dbWithDeletionBeforeTransaction(),
      user: { uid: "carol", isAnonymous: false },
      data: { shareId: "bobShare" },
      createServerTimestamp: () => answeredAt,
    });

    const reply = await data("questionListShares/bobShare/recipients/carol");
    assert.deepEqual(Object.keys(reply.latestReplyAnswerSnapshots), ["seeded1"]);
  });
});

test("a new reply replaces the old one, so an answer the recipient erased is gone", async () => {
  const { sendQuestionListShareReply } = require("../questionListShares");
  await db.doc("questions/seeded1/userAnswers/carol").set({ userId: "carol", answers: ["new"], answeredAt });

  await sendQuestionListShareReply({
    db,
    user: { uid: "carol", isAnonymous: false },
    data: { shareId: "bobShare" },
    createServerTimestamp: () => answeredAt,
  });

  const reply = await data("questionListShares/bobShare/recipients/carol");
  assert.deepEqual(reply.latestReplyAnswerSnapshots, { seeded1: ["new", "", ""] });
});

test("the suite ran against the emulators", () => {
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST);
});
