// Deletes guest accounts that were not used for 12 months, with their data. The privacy policy
// promises this. The data is removed by deleteOwnAccountData, the same path the app's Delete
// Account button uses.
const { deleteOwnAccountData } = require("./accountDeletion");
const { markAccountDeletedIfUnmarked, unmarkAccountDeletedIfOwn } = require("./deletedAccounts");

// Only this value deletes. Anything else, also a missing value, is a dry run that only counts.
const DELETE_MODE = "delete";
const MAX_DELETIONS_PER_RUN = 100;
const LIST_PAGE_SIZE = 1000;
const PROFILE_READS_AT_ONCE = 50;
// The function stops at 540 seconds. No new account is started after this, so the run can finish
// and log what it did.
const TIME_BUDGET_MS = 7 * 60 * 1000;
// What the job puts on an account while it holds it disabled. The claim, which only the server can
// write, goes first. The name goes in the same call as the disable. Both together mean this job
// disabled the account, and a later run may enable it. A disable by anyone else has no name.
const DISABLE_CLAIM = "idleGuestCleanup";
const DISABLED_NAME = "idle-guest-cleanup";
// Longer than the function can run, so a younger claim may belong to a run that is still working.
const ABANDONED_AFTER_MS = 10 * 60 * 1000;

/** The moment 12 calendar months before `now`, in UTC. */
function idleCutoff(now) {
  const cutoff = new Date(now.getTime());
  cutoff.setUTCFullYear(cutoff.getUTCFullYear() - 1);
  // 29 February has no day a year back and rolls into March, which would delete a day early.
  if (cutoff.getUTCMonth() !== now.getUTCMonth()) {
    cutoff.setUTCDate(0);
  }
  return cutoff;
}

/** No linked provider, no email and no phone. An unknown provider list is not a guest. */
function isGuest(user) {
  return Array.isArray(user.providerData)
    && user.providerData.length === 0
    && !user.email
    && !user.phoneNumber;
}

/**
 * The last time the account was used, or null when Auth cannot tell.
 *
 * A guest signs in once and then stays signed in, so creationTime and lastSignInTime never move
 * again. lastRefreshTime is the one that does: the ID token lives one hour, so an app that is
 * opened later and talks to Firebase has to refresh it. All three must be there; the newest wins.
 */
function lastActivity(user) {
  const times = ["creationTime", "lastSignInTime", "lastRefreshTime"]
    .map((field) => Date.parse(user.metadata?.[field] ?? ""));
  return times.some(Number.isNaN) ? null : new Date(Math.max(...times));
}

function isIdleGuest(user, cutoff) {
  if (!isGuest(user)) {
    return false;
  }
  const used = lastActivity(user);
  return used !== null && used < cutoff;
}

async function readUser(auth, uid) {
  try {
    return await auth.getUser(uid);
  } catch (error) {
    if (error?.code === "auth/user-not-found") {
      return null;
    }
    throw error;
  }
}

// A custom-token user also has no provider, email or phone. Its profile says it is not a guest.
async function profileSaysNotGuest(db, uid) {
  return (await db.collection("users").doc(uid).get()).data()?.isAnonymous === false;
}

function countFailure(summary, error) {
  const code = String(error?.code ?? error?.name ?? "unknown");
  summary.failed += 1;
  summary.errorCodes[code] = (summary.errorCodes[code] ?? 0) + 1;
}

// MARK: - Disable and enable

// A disabled account gets no new ID token and cannot link a credential, so the guest cannot come
// back or register while the data goes.
async function disableGuest({ auth, user, now }) {
  await auth.setCustomUserClaims(user.uid, { ...user.customClaims, [DISABLE_CLAIM]: now.getTime() });
  await auth.updateUser(user.uid, { disabled: true, displayName: DISABLED_NAME });
}

// For an account this job disabled. `claims` are the account's claims from before or with ours.
async function enableGuest({ auth, uid, claims }) {
  await auth.updateUser(uid, { disabled: false, displayName: null });
  await dropClaim({ auth, uid, claims });
}

async function dropClaim({ auth, uid, claims }) {
  const { [DISABLE_CLAIM]: _, ...others } = claims ?? {};
  await auth.setCustomUserClaims(uid, Object.keys(others).length > 0 ? others : null);
}

// Enables an account this run disabled. It needs no read, so it also works when reads fail. A
// failure here must not hide why the account is being enabled: the claim stays, so a later run
// enables it.
async function restore({ auth, uid, claims, summary }) {
  try {
    await enableGuest({ auth, uid, claims });
  } catch (error) {
    if (error?.code !== "auth/user-not-found") {
      summary.notRestored += 1;
    }
  }
}

// An account that still has the claim was left by a run that stopped halfway. If this job's disable
// is on it, it is enabled again, in a dry run too, and then looked at like any other. Returns null
// when it must be left alone.
async function recover({ auth, user, now, summary }) {
  const claimedAt = user.customClaims?.[DISABLE_CLAIM];
  if (claimedAt === undefined) {
    return user;
  }
  if (now.getTime() - claimedAt < ABANDONED_AFTER_MS) {
    summary.inProgress += 1;
    return null;
  }
  const claims = user.customClaims;
  try {
    if (user.disabled && user.displayName === DISABLED_NAME) {
      await enableGuest({ auth, uid: user.uid, claims });
      summary.restored += 1;
    } else {
      await dropClaim({ auth, uid: user.uid, claims });
    }
    return await readUser(auth, user.uid);
  } catch (error) {
    countFailure(summary, error);
    return null;
  }
}

// MARK: - Select

async function listIdleGuests({ db, auth, cutoff, now, summary }) {
  const candidates = [];
  let pageToken;
  do {
    const page = await auth.listUsers(LIST_PAGE_SIZE, pageToken);
    for (const listed of page.users) {
      summary.usersSeen += 1;
      const user = await recover({ auth, user: listed, now, summary });
      if (user === null || !isGuest(user)) {
        continue;
      }
      summary.guests += 1;
      if (lastActivity(user) === null) {
        summary.guestsWithoutActivityDate += 1;
      } else if (isIdleGuest(user, cutoff)) {
        candidates.push(user.uid);
      }
    }
    pageToken = page.pageToken;
  } while (pageToken);

  const idle = [];
  for (let start = 0; start < candidates.length; start += PROFILE_READS_AT_ONCE) {
    await Promise.all(candidates.slice(start, start + PROFILE_READS_AT_ONCE).map(async (uid) => {
      try {
        if (await profileSaysNotGuest(db, uid)) {
          summary.keptByProfile += 1;
        } else {
          idle.push(uid);
        }
      } catch (error) {
        countFailure(summary, error);
      }
    }));
  }
  summary.idleGuests = idle.length;
  return idle;
}

// MARK: - Delete

class CameBackError extends Error {}

// "alreadyGone", "cameBack" or the account, which is then still an idle guest.
async function readIdleGuest({ db, auth, uid, cutoff }) {
  const user = await readUser(auth, uid);
  if (user === null) {
    return "alreadyGone";
  }
  if (!isIdleGuest(user, cutoff) || await profileSaysNotGuest(db, uid)) {
    return "cameBack";
  }
  return user;
}

// Returns the summary field that counts what happened to this account.
async function deleteIfStillIdle({ db, bucket, auth, uid, cutoff, now, summary }) {
  const markedUntil = await markAccountDeletedIfUnmarked({ db, uid, now });
  if (markedUntil === null) {
    return "skippedMarked";
  }
  const unmark = () => unmarkAccountDeletedIfOwn({ db, uid, expiresAt: markedUntil });

  // Set when this run disables the account: its claims from before, to put back.
  let disabledHere = null;
  const restoreIfDisabledHere = async () => {
    if (disabledHere !== null) {
      await restore({ auth, uid, claims: disabledHere.claims, summary });
    }
  };
  let found;
  try {
    // First without disabling: a disable can end the guest's session, so one who is already back
    // is never disabled.
    found = await readIdleGuest({ db, auth, uid, cutoff });
    if (typeof found !== "string" && !found.disabled) {
      disabledHere = { claims: found.customClaims };
      await disableGuest({ auth, user: found, now });
      // The last read before the data goes. A token issued before the disable shows here.
      found = await readIdleGuest({ db, auth, uid, cutoff });
    }
  } catch (error) {
    await restoreIfDisabledHere();
    await unmark();
    throw error;
  }
  if (typeof found === "string") {
    await restoreIfDisabledHere();
    // A user who is gone was deleted by someone else, whose marker may be the one there now.
    if (found !== "alreadyGone") {
      await unmark();
    }
    return found;
  }

  // The last guard, at the one step that cannot be taken back: an account that is no longer an
  // idle guest is kept.
  const guardedAuth = {
    async deleteUser(id) {
      if (!isIdleGuest(await auth.getUser(id), cutoff)) {
        throw new CameBackError();
      }
      await auth.deleteUser(id);
    },
  };
  try {
    // `now` makes the marker it writes the same as ours, so ours is still recognised afterwards.
    await deleteOwnAccountData({ db, bucket, auth: guardedAuth, uid, now });
  } catch (error) {
    await restoreIfDisabledHere();
    // On any other failure the marker stays: part of the data is gone.
    if (!(error instanceof CameBackError)) {
      throw error;
    }
    await unmark();
    return "cameBackAfterDataRemoved";
  }
  return "deleted";
}

/**
 * One run: counts the idle guests and, in delete mode, deletes at most `maxDeletions` of them. An
 * account that fails keeps its Auth user, so a later run finds it again. Logs counts and error
 * codes only, never a uid or anything a user wrote.
 */
async function runIdleGuestCleanup({
  db,
  bucket,
  auth,
  logger,
  mode,
  now = new Date(),
  clock = Date.now,
  maxDeletions = MAX_DELETIONS_PER_RUN,
}) {
  const startedAt = clock();
  const cutoff = idleCutoff(now);
  const summary = {
    dryRun: mode !== DELETE_MODE,
    usersSeen: 0,
    guests: 0,
    guestsWithoutActivityDate: 0,
    keptByProfile: 0,
    idleGuests: 0,
    deleted: 0,
    cameBack: 0,
    cameBackAfterDataRemoved: 0,
    alreadyGone: 0,
    skippedMarked: 0,
    inProgress: 0,
    restored: 0,
    notRestored: 0,
    failed: 0,
    leftForLaterRuns: 0,
    stoppedForTime: false,
    errorCodes: {},
  };

  const idle = await listIdleGuests({ db, auth, cutoff, now, summary });

  if (!summary.dryRun) {
    let tried = 0;
    // Failures have their own limit, so they cannot keep the rest from being deleted, and a
    // broken backend does not get one attempt per idle account.
    while (tried < idle.length && summary.deleted < maxDeletions && summary.failed < maxDeletions) {
      if (clock() - startedAt >= TIME_BUDGET_MS) {
        summary.stoppedForTime = true;
        break;
      }
      const uid = idle[tried];
      tried += 1;
      try {
        summary[await deleteIfStillIdle({ db, bucket, auth, uid, cutoff, now, summary })] += 1;
      } catch (error) {
        countFailure(summary, error);
      }
    }
    summary.leftForLaterRuns = idle.length - tried;
  }

  const needsALook = summary.failed + summary.notRestored + summary.cameBackAfterDataRemoved > 0;
  logger[needsALook ? "warn" : "info"]("Idle guest cleanup finished", summary);
  return summary;
}

module.exports = {
  MAX_DELETIONS_PER_RUN,
  idleCutoff,
  runIdleGuestCleanup,
};
