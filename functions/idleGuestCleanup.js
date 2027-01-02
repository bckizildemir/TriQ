// Deletes guest accounts that were not used for 12 months, with their data. The privacy policy
// promises this. The data is removed by deleteOwnAccountData, the same path the app's Delete
// Account button uses.
const { deleteOwnAccountData } = require("./accountDeletion");
const { markAccountDeleted, unmarkAccountDeleted } = require("./deletedAccounts");

// Only this value deletes. Anything else, also a missing value, is a dry run that only counts.
const DELETE_MODE = "delete";
const MAX_DELETIONS_PER_RUN = 100;
const LIST_PAGE_SIZE = 1000;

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

async function listIdleGuests({ auth, cutoff, summary }) {
  const idle = [];
  let pageToken;
  do {
    const page = await auth.listUsers(LIST_PAGE_SIZE, pageToken);
    for (const user of page.users) {
      summary.usersSeen += 1;
      if (!isGuest(user)) {
        continue;
      }
      summary.guests += 1;
      if (lastActivity(user) === null) {
        summary.guestsWithoutActivityDate += 1;
      } else if (isIdleGuest(user, cutoff)) {
        idle.push(user.uid);
      }
    }
    pageToken = page.pageToken;
  } while (pageToken);
  summary.idleGuests = idle.length;
  return idle;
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

class CameBackError extends Error {}

// Returns the summary field that counts what happened to this account.
async function deleteIfStillIdle({ db, bucket, auth, uid, cutoff, now }) {
  // Marked before the last read. From here claimUsername refuses this uid, and an upgrade claims a
  // name before it links, so no new upgrade can start. One that was already past the claim had to
  // refresh its token first, which the read below sees.
  await markAccountDeleted({ db, uid, now });
  let user;
  try {
    user = await readUser(auth, uid);
  } catch (error) {
    await unmarkAccountDeleted({ db, uid });
    throw error;
  }
  if (user === null || !isIdleGuest(user, cutoff)) {
    await unmarkAccountDeleted({ db, uid });
    return user === null ? "alreadyGone" : "cameBack";
  }

  // Linking a credential calls Auth directly, so the marker cannot stop it. Look once more at the
  // one step that cannot be taken back, and keep an account that is no longer an idle guest.
  const guardedAuth = {
    async deleteUser(id) {
      if (!isIdleGuest(await auth.getUser(id), cutoff)) {
        throw new CameBackError();
      }
      await auth.deleteUser(id);
    },
  };
  try {
    await deleteOwnAccountData({ db, bucket, auth: guardedAuth, uid });
  } catch (error) {
    if (!(error instanceof CameBackError)) {
      throw error;
    }
    await unmarkAccountDeleted({ db, uid });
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
  maxDeletions = MAX_DELETIONS_PER_RUN,
}) {
  const cutoff = idleCutoff(now);
  const summary = {
    dryRun: mode !== DELETE_MODE,
    usersSeen: 0,
    guests: 0,
    guestsWithoutActivityDate: 0,
    idleGuests: 0,
    deleted: 0,
    cameBack: 0,
    cameBackAfterDataRemoved: 0,
    alreadyGone: 0,
    failed: 0,
    leftForLaterRuns: 0,
    errorCodes: {},
  };

  const idle = await listIdleGuests({ auth, cutoff, summary });

  if (!summary.dryRun) {
    let tried = 0;
    // Failures have their own limit, so they cannot keep the rest from being deleted, and a
    // broken backend does not get one attempt per idle account.
    while (tried < idle.length && summary.deleted < maxDeletions && summary.failed < maxDeletions) {
      const uid = idle[tried];
      tried += 1;
      try {
        summary[await deleteIfStillIdle({ db, bucket, auth, uid, cutoff, now })] += 1;
      } catch (error) {
        const code = String(error?.code ?? error?.name ?? "unknown");
        summary.failed += 1;
        summary.errorCodes[code] = (summary.errorCodes[code] ?? 0) + 1;
      }
    }
    summary.leftForLaterRuns = idle.length - tried;
  }

  const level = summary.failed > 0 || summary.cameBackAfterDataRemoved > 0 ? "warn" : "info";
  logger[level]("Idle guest cleanup finished", summary);
  return summary;
}

module.exports = {
  MAX_DELETIONS_PER_RUN,
  idleCutoff,
  runIdleGuestCleanup,
};
