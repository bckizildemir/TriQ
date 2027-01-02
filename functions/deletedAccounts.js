const { HttpsError } = require("firebase-functions/v2/https");

// Firebase keeps a deleted user's ID token valid until it expires, up to one hour, and neither the
// security rules nor onCall check revocation. So a second device that is still signed in could
// create the user's data again after the deletion. This marker says "this uid was deleted"; the
// `accountIsDeleted` function in firestore.rules and withLiveAccount below refuse such a token.
const DELETED_ACCOUNTS_COLLECTION = "deletedAccounts";

// Longer than the one hour a token lives plus the five minutes the deletion itself may take. The
// marker is written first, so this also ends the block by itself if a deletion fails halfway and
// the user keeps the account.
const MARKER_LIFETIME_MS = 2 * 60 * 60 * 1000;

/**
 * What the block answers. A deletion that failed halfway leaves the account with its marker, so
 * this must not say the account is gone. The app shows its own localized text for `reason`.
 */
function accountDeletionRefusal() {
  return new HttpsError(
    "unauthenticated",
    "Account deletion was started, so this can't be changed now. Delete the account again to finish, or try again in 2 hours.",
    { reason: "account-deletion" }
  );
}

function markerRef(db, uid) {
  return db.collection(DELETED_ACCOUNTS_COLLECTION).doc(uid);
}

function markerPayload(now = new Date()) {
  return { expiresAt: new Date(now.getTime() + MARKER_LIFETIME_MS) };
}

/** The marker holds only its end time. The TTL policy in firestore.indexes.json removes it later. */
async function markAccountDeleted({ db, uid, now = new Date() }) {
  await markerRef(db, uid).set(markerPayload(now));
}

/**
 * Marks the uid only when no live marker is there, and returns the end of the marker it wrote, or
 * null. The idle guest job uses this so it never takes over a deletion someone else started.
 */
async function markAccountDeletedIfUnmarked({ db, uid, now = new Date() }) {
  const payload = markerPayload(now);
  return db.runTransaction(async (transaction) => {
    if (markerIsLive(await transaction.get(markerRef(db, uid)), now)) {
      return null;
    }
    transaction.set(markerRef(db, uid), payload);
    return payload.expiresAt;
  });
}

/** Removes the marker only while it is still the one that ends at `expiresAt`. */
async function unmarkAccountDeletedIfOwn({ db, uid, expiresAt }) {
  await db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(markerRef(db, uid));
    if (markerEndMillis(snapshot.data()?.expiresAt) === expiresAt.getTime()) {
      transaction.delete(markerRef(db, uid));
    }
  });
}

/**
 * Reads the profile and publishes the marker together. A failed read writes nothing, so one
 * deletion cannot lift a marker another deletion already published.
 */
async function readProfileAndMarkDeleted({ db, uid, now = new Date() }) {
  const userRef = db.collection("users").doc(uid);
  return db.runTransaction(async (transaction) => {
    const userSnapshot = await transaction.get(userRef);
    transaction.set(markerRef(db, uid), markerPayload(now));
    return userSnapshot;
  });
}

function markerEndMillis(expiresAt) {
  if (!expiresAt) {
    return null;
  }
  return typeof expiresAt.toMillis === "function" ? expiresAt.toMillis() : expiresAt.getTime();
}

function markerIsLive(snapshot, now = new Date()) {
  const end = markerEndMillis(snapshot.data()?.expiresAt);
  return end !== null && end > now.getTime();
}

async function isAccountDeleted({ db, uid, now = new Date() }) {
  return markerIsLive(await markerRef(db, uid).get(), now);
}

/** Reads the marker inside the caller's transaction, so a write cannot land after deletion starts. */
async function assertLiveAccountInTransaction(transaction, db, uid, now = new Date()) {
  if (markerIsLive(await transaction.get(markerRef(db, uid)), now)) {
    throw accountDeletionRefusal();
  }
}

async function unmarkAccountDeleted({ db, uid }) {
  await markerRef(db, uid).delete();
}

/**
 * Wraps a callable handler that can write the user's data back, such as `users/{uid}`, their
 * username or their favorites (the app migrates those at launch without a tap). A request without
 * a uid passes through: the handler itself refuses it.
 */
function withLiveAccount({ db }, handler) {
  return async (request) => {
    const uid = request.auth?.uid;
    if (uid && await isAccountDeleted({ db, uid })) {
      throw accountDeletionRefusal();
    }
    return handler(request);
  };
}

module.exports = {
  DELETED_ACCOUNTS_COLLECTION,
  MARKER_LIFETIME_MS,
  accountDeletionRefusal,
  assertLiveAccountInTransaction,
  isAccountDeleted,
  markAccountDeleted,
  markAccountDeletedIfUnmarked,
  readProfileAndMarkDeleted,
  unmarkAccountDeleted,
  unmarkAccountDeletedIfOwn,
  withLiveAccount,
};
