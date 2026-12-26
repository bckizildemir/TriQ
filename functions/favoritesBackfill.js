// One-off copy of questions/{id}.favoriteUserIds onto users/{uid}/favorites/{questionId}.
// Dry-run is the default. Reports hold counts only: never user ids. The list on the question is the
// truth here, so this must not write any more once that list is removed.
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

// Copies are read page by page on their own, so a copy whose question was deleted is found too.
async function forEachCopyWithoutFavorite(db, visit) {
  await forEachDocument(db.collectionGroup("favorites"), async (copy) => {
    const questionRef = db.collection("questions").doc(copy.id);
    if (!isFavorite(await questionRef.get(), copy)) {
      await visit(copy, questionRef);
    }
  });
}

function isFavorite(questionSnapshot, copy) {
  return favoriteUserIdsOf(questionSnapshot.data()).includes(copy.ref.parent.parent.id);
}

async function removeCopy(db, copy, questionRef) {
  return db.runTransaction(async (transaction) => {
    if (isFavorite(await transaction.get(questionRef), copy)) {
      return 0;
    }
    transaction.delete(copy.ref);
    return 1;
  });
}

async function backfillFavorites({ db, write = false }) {
  const report = {
    wrote: write === true,
    questionsScanned: 0,
    copiesMissing: 0,
    copiesWithoutFavorite: 0,
    copiesWritten: 0,
    copiesRemoved: 0,
  };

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
  await forEachCopyWithoutFavorite(db, async (copy, questionRef) => {
    report.copiesWithoutFavorite += 1;
    if (write === true) {
      report.copiesRemoved += await removeCopy(db, copy, questionRef);
    }
  });

  return report;
}

/** Compares both directions, so the app may switch to the private copies only when they agree. */
async function checkFavorites({ db }) {
  const { questionsScanned, copiesMissing, copiesWithoutFavorite } = await backfillFavorites({ db });
  return {
    ok: copiesMissing === 0 && copiesWithoutFavorite === 0,
    questionsScanned,
    copiesMissing,
    copiesWithoutFavorite,
  };
}

module.exports = { backfillFavorites, checkFavorites };
