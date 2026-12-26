const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");

const { isAccountDeleted, markAccountDeleted, withLiveAccount } = require("./deletedAccounts");

function fakeDb() {
  const documents = new Map();
  return {
    documents,
    collection: (collection) => ({
      doc: (id) => ({
        set: async (data) => documents.set(`${collection}/${id}`, data),
        get: async () => ({ data: () => documents.get(`${collection}/${id}`) }),
      }),
    }),
  };
}

const deletedAt = new Date("2026-12-01T10:00:00Z");
const minutesLater = (minutes) => new Date(deletedAt.getTime() + minutes * 60 * 1000);

test("a deleted uid is refused for longer than its token can live, then the block ends", async () => {
  const db = fakeDb();
  await markAccountDeleted({ db, uid: "u1", now: deletedAt });

  assert.equal(await isAccountDeleted({ db, uid: "u1", now: minutesLater(65) }), true);
  assert.equal(await isAccountDeleted({ db, uid: "u1", now: minutesLater(121) }), false);
  assert.equal(await isAccountDeleted({ db, uid: "u2", now: deletedAt }), false);
});

test("the marker keeps nothing about the user but its end time", async () => {
  const db = fakeDb();
  await markAccountDeleted({ db, uid: "u1", now: deletedAt });

  assert.deepEqual(Object.keys(db.documents.get("deletedAccounts/u1")), ["expiresAt"]);
});

test("a wrapped callable runs for a live account and refuses a deleted one", async () => {
  const db = fakeDb();
  await markAccountDeleted({ db, uid: "gone" });
  const calls = [];
  const handler = withLiveAccount({ db }, async (request) => {
    calls.push(request.auth?.uid);
    return "ran";
  });

  assert.equal(await handler({ auth: { uid: "live" } }), "ran");
  assert.equal(await handler({}), "ran");
  await assert.rejects(() => handler({ auth: { uid: "gone" } }), { code: "unauthenticated" });
  assert.deepEqual(calls, ["live", undefined]);
});

// The guard is invisible where a callable is used, so read the wiring from the source, as
// aiCallableWiring.test.js does.
test("every callable the app can call by itself and that writes user data is wrapped", () => {
  const source = fs.readFileSync(path.join(__dirname, "index.js"), "utf8");

  for (const name of [
    "toggleQuestionFavorite",
    "addQuestionFavorites",
    "saveQuestionAnswers",
    "claimUsername",
    "releaseUsername",
    "createQuestionList",
    "updateQuestionList",
    "deleteQuestionList",
    "setQuestionInList",
    "createQuestionListShare",
    "acceptQuestionListShare",
    "disableQuestionListShare",
    "regenerateQuestionListShareLink",
    "revokeQuestionListShare",
    "leaveQuestionListShare",
    "sendQuestionListShareReply",
    "markQuestionListShareReplySeen",
    "saveSuggestedAnswerImage",
  ]) {
    const start = source.indexOf(`exports.${name} = onCall(`);
    assert.notEqual(start, -1, `${name} is exported`);
    const next = source.indexOf("\nexports.", start + 1);
    const block = source.slice(start, next === -1 ? undefined : next);
    assert.match(block, /withLiveAccount\(\{ db \},/, `${name} must refuse a deleted account's leftover token`);
  }
});
