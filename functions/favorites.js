// questions/{id}.favoriteUserIds tells every signed-in reader who saved a question. Each user's own
// copy lives here instead, where only they can read it. Until the app reads this copy, both are
// written in one transaction and the list on the question stays the source of truth.
function favoriteRef(db, uid, questionId) {
  return db.collection("users").doc(uid).collection("favorites").doc(questionId);
}

/** The copy names its question, so a collection-group query can find every copy of one question. */
function favoriteValue(questionId) {
  return { questionId };
}

function favoriteUserIdsOf(question) {
  return Array.isArray(question?.favoriteUserIds)
    ? question.favoriteUserIds.filter((value) => typeof value === "string")
    : [];
}

module.exports = { favoriteRef, favoriteUserIdsOf, favoriteValue };
