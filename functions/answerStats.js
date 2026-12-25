const { hasBlockedWord } = require("./wordFilter");

// How many people gave each answer. Anyone signed in can read a question document, so its
// `answerStats` holds only answers that several people gave: one person's free text may be
// personal. The full counts stay in a subcollection no rule opens to clients.
const MIN_PEOPLE_TO_PUBLISH_ANSWER = 3;

// Under the question, so recursiveDelete removes it with the question. A plain delete does not:
// account deletion clears what that leaves behind.
function fullAnswerStatsRef(questionRef) {
  return questionRef.collection("serverState").doc("answerStats");
}

// The raw full counts. A question last written before this split has none yet; its public map
// still holds everything.
function fullAnswerStatsValue(fullStatsSnapshot, question) {
  return fullStatsSnapshot.exists ? fullStatsSnapshot.data()?.slots : question.answerStats;
}

function publishedAnswerStats(answerStats) {
  const published = {};
  if (!answerStats || typeof answerStats !== "object") {
    return published;
  }
  for (const [slot, slotStats] of Object.entries(answerStats)) {
    const shared = Object.entries(slotStats)
      .filter(([answer, count]) => count >= MIN_PEOPLE_TO_PUBLISH_ANSWER && !hasBlockedWord(answer));
    if (shared.length > 0) {
      published[slot] = Object.fromEntries(shared);
    }
  }
  return published;
}

module.exports = {
  MIN_PEOPLE_TO_PUBLISH_ANSWER,
  fullAnswerStatsRef,
  fullAnswerStatsValue,
  publishedAnswerStats,
};
