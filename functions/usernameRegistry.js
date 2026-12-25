let HttpsError;
try {
  ({ HttpsError } = require("firebase-functions/v2/https"));
} catch {
  HttpsError = class extends Error {
    constructor(code, message) {
      super(message);
      this.code = code;
    }
  };
}
const { assertLiveAccountInTransaction } = require("./deletedAccounts");
const { isBlockedUsername } = require("./wordFilter");

// The first username AuthModelDependencies.defaultUserData writes, one pair per app language
// (auth.placeholder.guestUser / auth.placeholder.user). firestore.rules isPlaceholderUsername holds
// the same list; firestoreRulesStatic.test.js fails when the two drift apart.
const PLACEHOLDER_USERNAMES = Object.freeze(["Guest User", "User", "Misafir Kullanıcı", "Kullanıcı"]);

function isPlaceholderUsername(username) {
  return PLACEHOLDER_USERNAMES.includes(username);
}

// True when the profile shows the name in either field (an older write can leave only one of them current).
function profileShows(userData, normalizedUsername) {
  return normalizeUsername(userData.usernameNormalized) === normalizedUsername
    || normalizeUsername(userData.username) === normalizedUsername;
}

const ANONYMOUS_HOLD_GRACE_MS = 10 * 60 * 1000;

// Only a Firestore Timestamp (or a Date) tells its age; anything else counts as old.
function isFreshClaim(updatedAt) {
  const millis = typeof updatedAt?.toMillis === "function"
    ? updatedAt.toMillis()
    : updatedAt instanceof Date ? updatedAt.getTime() : null;
  return millis !== null && Date.now() - millis < ANONYMOUS_HOLD_GRACE_MS;
}

// The first username a new account shows (AuthModelDependencies.defaultUserData).
function placeholderPatch(isAnonymous) {
  const username = isAnonymous ? PLACEHOLDER_USERNAMES[0] : PLACEHOLDER_USERNAMES[1];
  return { username, usernameNormalized: normalizeUsername(username) };
}

function normalizeUsername(username) {
  return String(username || "").trim().toLowerCase();
}

function cleanedUsername(username) {
  return String(username || "").trim();
}

function validateNormalizedUsername(normalizedUsername) {
  if (!normalizedUsername) {
    throw new HttpsError("invalid-argument", "Username is required.");
  }

  if (normalizedUsername.includes("/")) {
    throw new HttpsError("invalid-argument", "Username cannot contain '/'.");
  }

  if (normalizedUsername.length > 64) {
    throw new HttpsError("invalid-argument", "Username is too long.");
  }

  // Every new account shows a placeholder, so nobody may own one.
  if (PLACEHOLDER_USERNAMES.some((placeholder) => normalizeUsername(placeholder) === normalizedUsername)) {
    throw new HttpsError("invalid-argument", "This username is reserved.");
  }
}

// New names only: Latin letters (which covers English and Turkish), ASCII digits, single spaces,
// ".", "_" and "-". Other scripts, invisible format characters and compatibility forms are what
// let one name look like another ("аlice" with a Cyrillic а, "alice\u200B", a fullwidth "ａlice").
// Existing names are not re-checked, so resolveUsername and releaseUsername keep working for them.
const CLAIMABLE_USERNAME = /^[\p{Script=Latin}0-9._-]+(?: [\p{Script=Latin}0-9._-]+)*$/u;

function isClaimableUsername(displayUsername) {
  return displayUsername.normalize("NFKC") === displayUsername && CLAIMABLE_USERNAME.test(displayUsername);
}

function validateClaimableUsername(displayUsername) {
  if (!isClaimableUsername(displayUsername)) {
    throw new HttpsError(
      "invalid-argument",
      "Usernames may use Latin letters, digits, single spaces, '.', '_' and '-'."
    );
  }
  if (isBlockedUsername(displayUsername)) {
    throw new HttpsError("invalid-argument", "This username is not allowed.", {
      reason: "username-not-allowed",
    });
  }
}

// Runs inside the transaction that writes, so an e-mail change cannot land between check and write.
function assertTokenEmailIsCurrent({ emailIsFromToken, email, userData }) {
  const stored = normalizeEmail(userData.email);
  if (emailIsFromToken && stored && stored !== normalizeEmail(email)) {
    throw new HttpsError("unavailable", "Could not verify this account. Try again.");
  }
}

function normalizeEmail(email) {
  return typeof email === "string" ? email.trim().toLowerCase() : "";
}

async function claimUsername({
  db,
  user,
  username,
  email,
  isAnonymous,
  emailIsFromToken = false,
  createServerTimestamp,
  isReclaimableHolder,
}) {
  if (!user?.uid) {
    throw new HttpsError("unauthenticated", "Authentication is required.");
  }

  const displayUsername = cleanedUsername(username);
  const normalizedUsername = normalizeUsername(displayUsername);
  validateNormalizedUsername(normalizedUsername);
  validateClaimableUsername(displayUsername);

  const now = createServerTimestamp();
  const userRef = db.collection("users").doc(user.uid);
  const usernameRef = db.collection("usernames").doc(normalizedUsername);

  // A name stays held by an account that can no longer use it (a Guest whose upgrade was cut off,
  // a deleted account whose cleanup lost the answer). The caller injects the check against Firebase
  // Auth; it runs outside the transaction, which re-checks that the same account still holds the name.
  // It answers "gone" (no Auth user), "anonymous" (a Guest) or a falsy value (a permanent account).
  // A Guest's name is only taken once its claim is older than ANONYMOUS_HOLD_GRACE_MS, so a claim
  // that is about to be linked is never taken away mid-upgrade.
  let reclaimableHolderUid = null;
  let reclaimableHolderKind = null;
  if (typeof isReclaimableHolder === "function") {
    const heldSnapshot = await usernameRef.get();
    const heldBy = heldSnapshot.data()?.uid;
    if (heldSnapshot.exists && heldBy && heldBy !== user.uid) {
      reclaimableHolderKind = (await isReclaimableHolder(heldBy)) || null;
      if (reclaimableHolderKind) reclaimableHolderUid = heldBy;
    }
  }

  await db.runTransaction(async (transaction) => {
    await assertLiveAccountInTransaction(transaction, db, user.uid);
    const [usernameSnapshot, userSnapshot] = await Promise.all([
      transaction.get(usernameRef),
      transaction.get(userRef),
    ]);

    const usernameData = usernameSnapshot.data() || {};
    let takenOverFrom = null;
    if (usernameSnapshot.exists && usernameData.uid !== user.uid) {
      const holderUid = usernameData.uid;
      const holderRef = holderUid ? db.collection("users").doc(holderUid) : null;
      const holderSnapshot = holderRef ? await transaction.get(holderRef) : null;
      // A missing users document alone proves nothing: the Auth check must also call the holder
      // gone, or an anonymous Guest without a profile.
      const authSaysReclaimable = holderUid === reclaimableHolderUid;
      const holderHasProfile = Boolean(holderSnapshot?.exists);
      const holderGone = authSaysReclaimable && (
        reclaimableHolderKind === "gone" || (reclaimableHolderKind === "anonymous" && !holderHasProfile)
      );
      const holderIdleGuest = authSaysReclaimable
        && reclaimableHolderKind === "anonymous"
        && !isFreshClaim(usernameData.updatedAt);
      if (!holderGone && !holderIdleGuest) {
        throw new HttpsError("already-exists", "This username is already taken.");
      }
      takenOverFrom = { ref: holderRef, snapshot: holderSnapshot };
    }

    const userData = userSnapshot.data() || {};
    assertTokenEmailIsCurrent({ emailIsFromToken, email, userData });
    const previousNormalizedUsername =
      normalizeUsername(userData.usernameNormalized) || normalizeUsername(userData.username);

    let previousUsernameSnapshot = null;
    let previousUsernameRef = null;
    if (previousNormalizedUsername && previousNormalizedUsername !== normalizedUsername) {
      previousUsernameRef = db.collection("usernames").doc(previousNormalizedUsername);
      previousUsernameSnapshot = await transaction.get(previousUsernameRef);
    }

    if (previousUsernameSnapshot?.exists && previousUsernameSnapshot.data()?.uid === user.uid) {
      transaction.delete(previousUsernameRef);
    }

    const nextEmail = typeof email === "string" ? email.trim() : userData.email || "";
    const nextIsAnonymous =
      typeof isAnonymous === "boolean" ? isAnonymous : Boolean(userData.isAnonymous);

    if (takenOverFrom?.snapshot?.exists) {
      const holderData = takenOverFrom.snapshot.data() || {};
      if (profileShows(holderData, normalizedUsername)) {
        transaction.set(
          takenOverFrom.ref,
          { ...placeholderPatch(holderData.isAnonymous !== false), updatedAt: now },
          { merge: true }
        );
      }
    }

    transaction.set(
      usernameRef,
      {
        uid: user.uid,
        username: displayUsername,
        usernameNormalized: normalizedUsername,
        email: nextEmail,
        isAnonymous: nextIsAnonymous,
        updatedAt: now,
        createdAt: usernameSnapshot.exists && !takenOverFrom
          ? usernameData.createdAt || now
          : now,
      },
      { merge: true }
    );

    transaction.set(
      userRef,
      {
        username: displayUsername,
        usernameNormalized: normalizedUsername,
        email: nextEmail,
        isAnonymous: nextIsAnonymous,
        updatedAt: now,
      },
      { merge: true }
    );
  });

  return {
    username: displayUsername,
    usernameNormalized: normalizedUsername,
  };
}

// `getAuthEmail(uid)` returns the email Firebase Auth has for the account. The stored copy is never
// returned: after "change email" (#262) it is the old address, which can belong to someone else.
async function resolveUsername({ db, username, getAuthEmail, logger }) {
  const normalizedUsername = normalizeUsername(username);
  validateNormalizedUsername(normalizedUsername);

  const snapshot = await db.collection("usernames").doc(normalizedUsername).get();
  if (!snapshot.exists) {
    throw new HttpsError("not-found", "No user was found for this username.");
  }

  const { uid } = snapshot.data() || {};
  if (typeof uid !== "string" || uid.length === 0) {
    throw new HttpsError("not-found", "No email was found for this username.");
  }

  let authEmail;
  try {
    authEmail = await getAuthEmail(uid);
  } catch (error) {
    if (error?.code === "auth/user-not-found") {
      throw new HttpsError("not-found", "No user was found for this username.");
    }
    logger?.warn?.("resolveUsername: Auth email lookup failed", {
      uid,
      code: error?.code,
      message: error?.message,
    });
    throw new HttpsError("unavailable", "The email could not be checked. Try again.");
  }

  if (typeof authEmail !== "string" || authEmail.trim().length === 0) {
    throw new HttpsError("not-found", "No email was found for this username.");
  }

  return { email: authEmail.trim() };
}

async function releaseUsername({
  db,
  user,
  username,
  restoreUsername,
  restoreEmail,
  restoreIsAnonymous,
  emailIsFromToken = false,
  createServerTimestamp,
}) {
  if (!user?.uid) {
    throw new HttpsError("unauthenticated", "Authentication is required.");
  }

  const normalizedUsername = normalizeUsername(username);
  validateNormalizedUsername(normalizedUsername);

  const usernameRef = db.collection("usernames").doc(normalizedUsername);
  const userRef = db.collection("users").doc(user.uid);
  const now = createServerTimestamp();

  const cleanedRestoreUsername = cleanedUsername(restoreUsername);
  const normalizedRestoreUsername = normalizeUsername(cleanedRestoreUsername);
  // The client chooses restoreUsername, so it may only bring back a placeholder or a name that is
  // free or already the caller's. Anything else would let a caller wear another user's name.
  const restoreRef = cleanedRestoreUsername
    && !isPlaceholderUsername(cleanedRestoreUsername)
    && normalizedRestoreUsername !== normalizedUsername
    && !normalizedRestoreUsername.includes("/")
    && normalizedRestoreUsername.length <= 64
    && isClaimableUsername(cleanedRestoreUsername)
    && !isBlockedUsername(cleanedRestoreUsername)
    ? db.collection("usernames").doc(normalizedRestoreUsername)
    : null;

  await db.runTransaction(async (transaction) => {
    await assertLiveAccountInTransaction(transaction, db, user.uid);
    const usernameSnapshot = await transaction.get(usernameRef);
    const restoreSnapshot = restoreRef ? await transaction.get(restoreRef) : null;
    const userSnapshot = await transaction.get(userRef);
    const userData = userSnapshot.data() || {};
    assertTokenEmailIsCurrent({ emailIsFromToken, email: restoreEmail, userData });
    const usernameData = usernameSnapshot.data() || {};
    if (usernameSnapshot.exists && usernameData.uid === user.uid) {
      transaction.delete(usernameRef);
    }

    const restorePatch = { updatedAt: now };
    if (cleanedRestoreUsername && isPlaceholderUsername(cleanedRestoreUsername)) {
      restorePatch.username = cleanedRestoreUsername;
      restorePatch.usernameNormalized = normalizedRestoreUsername;
    } else if (restoreSnapshot && (!restoreSnapshot.exists || restoreSnapshot.data()?.uid === user.uid)) {
      restorePatch.username = cleanedRestoreUsername;
      restorePatch.usernameNormalized = normalizedRestoreUsername;
      transaction.set(
        restoreRef,
        {
          uid: user.uid,
          username: cleanedRestoreUsername,
          usernameNormalized: normalizedRestoreUsername,
          ...(typeof restoreEmail === "string" ? { email: restoreEmail.trim() } : {}),
          ...(typeof restoreIsAnonymous === "boolean" ? { isAnonymous: restoreIsAnonymous } : {}),
          updatedAt: now,
          createdAt: restoreSnapshot.exists ? restoreSnapshot.data()?.createdAt || now : now,
        },
        { merge: true }
      );
    }

    // No restore name applied: the profile must not keep showing a name the registry no longer holds
    // for it (the client's profile read can fail, or the restore name can be taken).
    if (restorePatch.username === undefined && profileShows(userData, normalizedUsername)) {
      const wasAnonymous = typeof restoreIsAnonymous === "boolean"
        ? restoreIsAnonymous
        : userData.isAnonymous !== false;
      Object.assign(restorePatch, placeholderPatch(wasAnonymous));
    }

    if (typeof restoreEmail === "string") {
      restorePatch.email = restoreEmail.trim();
    }

    if (typeof restoreIsAnonymous === "boolean") {
      restorePatch.isAnonymous = restoreIsAnonymous;
    }

    // A set with merge would create a stub profile for an account whose document is gone (sign-up cleanup).
    if (userSnapshot.exists) {
      transaction.set(userRef, restorePatch, { merge: true });
    }
  });

  return { success: true };
}

module.exports = {
  PLACEHOLDER_USERNAMES,
  claimUsername,
  cleanedUsername,
  normalizeUsername,
  releaseUsername,
  resolveUsername,
};
