// One-off copy of questions/{id}.favoriteUserIds onto users/{uid}/favorites/{questionId}.
// Dry-run is the default. Reports hold counts only: never user ids.
const { FieldPath } = require("firebase-admin/firestore");
const { favoriteRef, favoriteUserIdsOf, favoriteValue } = require("./favorites");
const { isDocId } = require("./firestoreIds");

const PAGE_SIZE = 100;
// Firestore allows 500 writes in one transaction. Stay under it.
const COPY_CHUNK_SIZE = 200;

async function forEachDocument(query, visit) {
  let last = null;
  for (;;) {
    const page = query.orderBy(FieldPath.documentId()).limit(PAGE_SIZE);
    const snapshot = await (last ? page.startAfter(last) : page).get();
    for (const document of snapshot.docs) {
      await visit(document);
    }
    if (snapshot.size < PAGE_SIZE) {
      return;
    }
    last = snapshot.docs[snapshot.docs.length - 1];
  }
}

async function missingCopies(db, question) {
  const refs = [...new Set(favoriteUserIdsOf(question.data()))]
    .filter(isDocId)
    .map((uid) => ({ uid, ref: favoriteRef(db, uid, question.id) }));
  if (refs.length === 0) {
    return [];
  }
  const copies = await db.getAll(...refs.map(({ ref }) => ref));
  return refs.filter((_, index) => !copies[index].exists).map(({ uid }) => uid);
}

// Reads the list again inside the transaction: a favorite removed since the scan, or an account
// deleted since then, must not come back as a copy.
async function copyFavorites(db, questionRef, uids) {
  return db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(questionRef);
    const current = new Set(favoriteUserIdsOf(snapshot.data()));
    const stillFavorite = uids.filter((uid) => current.has(uid));
    for (const uid of stillFavorite) {
      transaction.set(favoriteRef(db, uid, questionRef.id), favoriteValue(questionRef.id));
    }
    return stillFavorite.length;
  });
}

async function backfillFavorites({ db, write = false }) {
  const report = { wrote: write === true, questionsScanned: 0, copiesMissing: 0, copiesWritten: 0 };

  await forEachDocument(db.collection("questions"), async (question) => {
    report.questionsScanned += 1;
    const uids = await missingCopies(db, question);
    report.copiesMissing += uids.length;
    if (write !== true) {
      return;
    }
    for (let start = 0; start < uids.length; start += COPY_CHUNK_SIZE) {
      report.copiesWritten += await copyFavorites(
        db,
        question.ref,
        uids.slice(start, start + COPY_CHUNK_SIZE)
      );
    }
  });

  return report;
}

/** Compares both directions, so the app may switch to the private copies only when they agree. */
async function checkFavorites({ db }) {
  const report = { ok: true, questionsScanned: 0, copiesMissing: 0, copiesWithoutFavorite: 0 };

  await forEachDocument(db.collection("questions"), async (question) => {
    report.questionsScanned += 1;
    report.copiesMissing += (await missingCopies(db, question)).length;

    const favoriteUserIds = new Set(favoriteUserIdsOf(question.data()));
    const copies = await db.collectionGroup("favorites").where("questionId", "==", question.id).get();
    report.copiesWithoutFavorite += copies.docs
      .filter((copy) => !favoriteUserIds.has(copy.ref.parent.parent.id))
      .length;
  });

  report.ok = report.copiesMissing === 0 && report.copiesWithoutFavorite === 0;
  return report;
}

module.exports = { backfillFavorites, checkFavorites };
