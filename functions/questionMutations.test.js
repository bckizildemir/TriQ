const test = require("node:test");
const assert = require("node:assert/strict");

const {
  addQuestionFavorites,
  saveQuestionAnswers,
  toggleQuestionFavorite,
  updatedPeriodCounts,
} = require("./questionMutations");

test("toggleQuestionFavorite updates only the authenticated user's membership", async () => {
  const db = createFakeDb({
    "questions/q1": {
      source: "seeded",
      favoriteUserIds: ["user-2"],
    },
  });

  const first = await toggleQuestionFavorite({
    db,
    user: { uid: "user-1" },
    data: { questionId: "q1" },
  });
  const second = await toggleQuestionFavorite({
    db,
    user: { uid: "user-1" },
    data: { questionId: "q1" },
  });

  assert.deepEqual(first, { isFavorite: true, favoriteCount: 2 });
  assert.deepEqual(second, { isFavorite: false, favoriteCount: 1 });
  assert.deepEqual(db.getDocument("questions/q1").favoriteUserIds, ["user-2"]);
});

test("toggleQuestionFavorite keeps the caller's private copy in step with the question", async () => {
  const db = createFakeDb({ "questions/q1": { source: "seeded", favoriteUserIds: ["user-2"] } });
  const toggle = () => toggleQuestionFavorite({ db, user: { uid: "user-1" }, data: { questionId: "q1" } });

  await toggle();
  assert.deepEqual(db.getDocument("users/user-1/favorites/q1"), { questionId: "q1" });
  assert.equal(db.getDocument("users/user-2/favorites/q1"), undefined);

  await toggle();
  assert.equal(db.getDocument("users/user-1/favorites/q1"), undefined);
});

test("addQuestionFavorites gives every accepted question a private copy, also one that was already a favorite", async () => {
  const db = createFakeDb({
    "questions/new": { source: "seeded", favoriteUserIds: [] },
    "questions/old": { source: "seeded", favoriteUserIds: ["user-1"] },
    "questions/pending": { source: "userCreated", moderationStatus: "pending" },
  });

  await addQuestionFavorites({
    db,
    user: { uid: "user-1", isAnonymous: false },
    data: { questionIds: ["new", "old", "pending"] },
  });

  assert.deepEqual(db.getDocument("users/user-1/favorites/new"), { questionId: "new" });
  assert.deepEqual(db.getDocument("users/user-1/favorites/old"), { questionId: "old" });
  assert.equal(db.getDocument("users/user-1/favorites/pending"), undefined);
});

test("toggleQuestionFavorite with isFavorite false takes the star off and never adds one", async () => {
  const db = createFakeDb({ "questions/q1": { source: "seeded", favoriteUserIds: ["user-1", "user-2"] } });
  const remove = () => toggleQuestionFavorite({
    db,
    user: { uid: "user-1" },
    data: { questionId: "q1", isFavorite: false, userId: "user-1" },
  });

  assert.deepEqual(await remove(), { isFavorite: false, favoriteCount: 1 });
  assert.deepEqual(await remove(), { isFavorite: false, favoriteCount: 1 });
  assert.deepEqual(db.getDocument("questions/q1").favoriteUserIds, ["user-2"]);
  assert.equal(db.getDocument("users/user-1/favorites/q1"), undefined);
});

test("toggleQuestionFavorite refuses a call meant for another account", async () => {
  const db = createFakeDb({ "questions/q1": { source: "seeded", favoriteUserIds: ["user-2"] } });

  await assert.rejects(
    () => toggleQuestionFavorite({
      db,
      user: { uid: "user-2" },
      data: { questionId: "q1", isFavorite: false, userId: "user-1" },
    }),
    (error) => error.code === "failed-precondition"
  );
  assert.deepEqual(db.getDocument("questions/q1").favoriteUserIds, ["user-2"]);
});

test("toggleQuestionFavorite refuses an isFavorite that is not true or false", async () => {
  const db = createFakeDb({ "questions/q1": { source: "seeded", favoriteUserIds: [] } });

  await assert.rejects(
    () => toggleQuestionFavorite({ db, user: { uid: "user-1" }, data: { questionId: "q1", isFavorite: "no" } }),
    (error) => error.code === "invalid-argument"
  );
});

test("toggleQuestionFavorite rejects unavailable community questions", async () => {
  const db = createFakeDb({
    "questions/q1": {
      source: "userCreated",
      moderationStatus: "pending",
    },
  });

  await assert.rejects(
    () => toggleQuestionFavorite({
      db,
      user: { uid: "user-1" },
      data: { questionId: "q1" },
    }),
    (error) => error.code === "permission-denied"
  );
});

test("addQuestionFavorites adds the caller to every available question", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", favoriteUserIds: ["user-2"] },
    "questions/q2": { source: "seeded" },
    "questions/q3": { source: "userCreated", moderationStatus: "approved", favoriteUserIds: [] },
  });

  const result = await addQuestionFavorites({
    db,
    user: { uid: "user-1", isAnonymous: false },
    data: { questionIds: ["q1", "q2", "q3"] },
  });

  assert.deepEqual(result, {
    added: 3,
    alreadyFavorite: 0,
    unavailable: 0,
    unavailableQuestionIds: [],
  });
  assert.deepEqual(db.getDocument("questions/q1").favoriteUserIds, ["user-2", "user-1"]);
  assert.deepEqual(db.getDocument("questions/q2").favoriteUserIds, ["user-1"]);
  assert.deepEqual(db.getDocument("questions/q3").favoriteUserIds, ["user-1"]);
});

test("addQuestionFavorites is idempotent, so a retried migration adds nothing", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", favoriteUserIds: [] },
  });

  await addQuestionFavorites({
    db,
    user: { uid: "user-1", isAnonymous: false },
    data: { questionIds: ["q1"] },
  });
  const second = await addQuestionFavorites({
    db,
    user: { uid: "user-1", isAnonymous: false },
    data: { questionIds: ["q1", "q1"] },
  });

  assert.deepEqual(second, {
    added: 0,
    alreadyFavorite: 1,
    unavailable: 0,
    unavailableQuestionIds: [],
  });
  assert.deepEqual(db.getDocument("questions/q1").favoriteUserIds, ["user-1"]);
});

test("addQuestionFavorites skips unavailable questions instead of stranding the rest", async () => {
  const db = createFakeDb({
    "questions/pending": { source: "userCreated", moderationStatus: "pending" },
    "questions/kept": { source: "seeded", favoriteUserIds: [] },
  });

  const result = await addQuestionFavorites({
    db,
    user: { uid: "user-1", isAnonymous: false },
    data: { questionIds: ["pending", "deleted", "kept"] },
  });

  assert.deepEqual(result, {
    added: 1,
    alreadyFavorite: 0,
    unavailable: 2,
    unavailableQuestionIds: ["pending", "deleted"],
  });
  assert.deepEqual(db.getDocument("questions/kept").favoriteUserIds, ["user-1"]);
  assert.equal(db.getDocument("questions/pending").favoriteUserIds, undefined);
});

test("addQuestionFavorites requires a permanent account", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", favoriteUserIds: [] },
  });

  await assert.rejects(
    () => addQuestionFavorites({
      db,
      user: { uid: "guest", isAnonymous: true },
      data: { questionIds: ["q1"] },
    }),
    (error) => error.code === "permission-denied"
  );
  await assert.rejects(
    () => addQuestionFavorites({
      db,
      user: {},
      data: { questionIds: ["q1"] },
    }),
    (error) => error.code === "unauthenticated"
  );
  assert.deepEqual(db.getDocument("questions/q1").favoriteUserIds, []);
});

test("addQuestionFavorites refuses a padded id and does not favorite the trimmed one", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", favoriteUserIds: [] },
    "questions/ q1 ": { source: "seeded", favoriteUserIds: [] },
  });

  await assert.rejects(
    () => addQuestionFavorites({
      db,
      user: { uid: "user-1", isAnonymous: false },
      data: { questionIds: [" q1 "] },
    }),
    (error) => error.code === "invalid-argument"
  );
  assert.deepEqual(db.getDocument("questions/q1").favoriteUserIds, []);
  assert.deepEqual(db.getDocument("questions/ q1 ").favoriteUserIds, []);
});

test("addQuestionFavorites validates the id list", async () => {
  const db = createFakeDb({});

  for (const questionIds of [undefined, "q1", [], ["", "   "], [42]]) {
    await assert.rejects(
      () => addQuestionFavorites({
        db,
        user: { uid: "user-1", isAnonymous: false },
        data: { questionIds },
      }),
      (error) => error.code === "invalid-argument"
    );
  }

  await assert.rejects(
    () => addQuestionFavorites({
      db,
      user: { uid: "user-1", isAnonymous: false },
      data: { questionIds: Array.from({ length: 51 }, (_, index) => `q${index}`) },
    }),
    (error) => error.code === "invalid-argument"
  );
});

test("saveQuestionAnswers writes per-user answers and aggregate stats", async () => {
  const db = createFakeDb({
    "questions/q1": {
      source: "seeded",
      category: "Daily",
      answerStats: {},
      totalRespondents: 0,
      todayRespondents: 0,
      todayDate: "",
    },
    "users/user-1": {
      totalAnswered: 0,
      dailyAnswers: 0,
      weeklyAnswers: 0,
      completedQuestionIds: [],
      categoryAnswers: {},
      currentStreak: 0,
      unlockedBadges: [],
      badgeProgress: {},
    },
    "badges/first": {
      targetCount: 1,
      type: "total",
    },
  });

  const result = await saveQuestionAnswers({
    db,
    user: { uid: "user-1", isAnonymous: false },
    data: {
      questionId: "q1",
      answers: [" One ", "Two", "Three"],
      imageURLs: ["", "", ""],
      imageAttributions: [{}, {}, {}],
    },
    createTimestampFromDate: (date) => date,
  });

  assert.deepEqual(result, { didWrite: true });
  assert.deepEqual(db.getDocument("questions/q1/serverState/answerStats").slots, {
    0: { One: 1 },
    1: { Two: 1 },
    2: { Three: 1 },
  });
  assert.equal(db.getDocument("questions/q1").totalRespondents, 1);
  assert.equal(db.getDocument("questions/q1").todayRespondents, 1);
  assert.deepEqual(db.getDocument("questions/q1/userAnswers/user-1").answers, ["One", "Two", "Three"]);
  assert.deepEqual(db.getDocument("users/user-1").completedQuestionIds, ["q1"]);
  assert.deepEqual(db.getDocument("users/user-1").categoryAnswers, { Daily: 1 });
  assert.deepEqual(db.getDocument("users/user-1").unlockedBadges, ["first"]);
  assert.deepEqual(db.getDocument("users/user-1").badgeProgress, { first: 1 });
});

test("saveQuestionAnswers starts today's and this week's counts over after eight days", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", category: "Daily", answerStats: {}, todayDate: "" },
    "users/user-1": {
      totalAnswered: 9,
      dailyAnswers: 4,
      weeklyAnswers: 9,
      lastAnsweredDate: new Date(Date.now() - 8 * 86_400_000),
    },
  });

  await saveQuestionAnswers({
    db,
    user: { uid: "user-1", isAnonymous: false },
    data: {
      questionId: "q1",
      answers: ["One", "Two", "Three"],
      imageURLs: ["", "", ""],
      imageAttributions: [{}, {}, {}],
    },
    createTimestampFromDate: (date) => date,
  });

  const user = db.getDocument("users/user-1");
  assert.deepEqual([user.dailyAnswers, user.weeklyAnswers, user.totalAnswered], [1, 1, 10]);
});

test("updatedPeriodCounts counts per UTC day and per week from Monday", () => {
  // 2026-12-28 is a Monday.
  const monday = new Date("2026-12-28T00:00:00Z");
  const cases = [
    ["the same day", "2026-12-28T00:00:00Z", "2026-12-28T23:59:59Z", 5, 8],
    ["the next day of the week", "2026-12-28T23:59:59Z", "2026-12-29T00:00:00Z", 1, 8],
    ["Monday to Sunday", "2026-12-28T12:00:00Z", "2027-01-03T23:59:59Z", 1, 8],
    ["Sunday to Monday", "2026-12-27T23:59:59Z", "2026-12-28T00:00:00Z", 1, 1],
    ["the same weekday a week later", "2026-12-21T12:00:00Z", "2026-12-28T12:00:00Z", 1, 1],
  ];
  assert.equal(monday.getUTCDay(), 1);

  for (const [name, last, now, dailyAnswers, weeklyAnswers] of cases) {
    assert.deepEqual(
      updatedPeriodCounts({ dailyAnswers: 4, weeklyAnswers: 7 }, new Date(last), new Date(now)),
      { dailyAnswers, weeklyAnswers },
      name
    );
  }
  assert.deepEqual(updatedPeriodCounts({}, null, monday), { dailyAnswers: 1, weeklyAnswers: 1 });
});

test("saveQuestionAnswers edits previous answers without double-counting completion", async () => {
  const yesterday = new Date(Date.now() - 86_400_000);
  const db = createFakeDb({
    "questions/q1": {
      source: "seeded",
      category: "Daily",
      answerStats: {
        0: { Old: 1 },
        1: { Two: 1 },
        2: { Three: 1 },
      },
      totalRespondents: 1,
      todayRespondents: 0,
      todayDate: "2000-01-01",
    },
    "questions/q1/userAnswers/user-1": {
      userId: "user-1",
      answers: ["Old", "Two", "Three"],
      answeredAt: yesterday,
    },
    "users/user-1": {
      totalAnswered: 1,
      completedQuestionIds: ["q1"],
      categoryAnswers: { Daily: 1 },
    },
  });

  await saveQuestionAnswers({
    db,
    user: { uid: "user-1", isAnonymous: false },
    data: {
      questionId: "q1",
      answers: ["New", "Two", "Three"],
    },
    createTimestampFromDate: (date) => date,
  });

  assert.deepEqual(db.getDocument("questions/q1/serverState/answerStats").slots, {
    0: { New: 1 },
    1: { Two: 1 },
    2: { Three: 1 },
  });
  assert.equal(db.getDocument("questions/q1").totalRespondents, 1);
  assert.equal(db.getDocument("questions/q1").todayRespondents, 1);
  assert.equal(db.getDocument("users/user-1").totalAnswered, 1);
});

test("saveQuestionAnswers publishes an answer only once three people gave it", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", category: "Daily", answerStats: {}, totalRespondents: 0 },
  });
  const save = (uid, answers) => saveQuestionAnswers({
    db,
    user: { uid, isAnonymous: true },
    data: { questionId: "q1", answers },
    createTimestampFromDate: (date) => date,
  });
  const published = () => db.getDocument("questions/q1").answerStats;

  await save("user-1", ["Tea", "My name is Ada", ""]);
  assert.deepEqual(published(), {});
  await save("user-2", ["Tea", "", ""]);
  assert.deepEqual(published(), {});
  await save("user-3", ["Tea", "", ""]);
  assert.deepEqual(published(), { 0: { Tea: 3 } });
  await save("user-3", ["Coffee", "", ""]);
  assert.deepEqual(published(), {});
});

test("saveQuestionAnswers saves a blocked word for its writer and never publishes it", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", category: "Daily", answerStats: {}, totalRespondents: 0 },
  });
  for (const uid of ["user-1", "user-2", "user-3"]) {
    await saveQuestionAnswers({
      db,
      user: { uid, isAnonymous: true },
      data: { questionId: "q1", answers: ["siktir", "Tea", ""] },
      createTimestampFromDate: (date) => date,
    });
  }

  assert.deepEqual(db.getDocument("questions/q1/userAnswers/user-1").answers, ["siktir", "Tea", ""]);
  assert.deepEqual(db.getDocument("questions/q1").answerStats, { 1: { Tea: 3 } });
  assert.deepEqual(db.getDocument("questions/q1/serverState/answerStats").slots, {
    0: { siktir: 3 },
    1: { Tea: 3 },
  });
});

test("saveQuestionAnswers keeps the counts a question published before the threshold", async () => {
  const db = createFakeDb({
    "questions/q1": {
      source: "seeded",
      category: "Daily",
      answerStats: { 0: { Tea: 2, "My name is Ada": 1 } },
      totalRespondents: 3,
    },
  });

  await saveQuestionAnswers({
    db,
    user: { uid: "user-4", isAnonymous: true },
    data: { questionId: "q1", answers: ["Tea", "", ""] },
    createTimestampFromDate: (date) => date,
  });

  assert.deepEqual(db.getDocument("questions/q1").answerStats, { 0: { Tea: 3 } });
  assert.deepEqual(db.getDocument("questions/q1/serverState/answerStats").slots, {
    0: { Tea: 3, "My name is Ada": 1 },
  });
});

function createFakeDb(initialDocuments) {
  const documents = new Map(
    Object.entries(initialDocuments).map(([path, data]) => [path, structuredClone(data)])
  );

  return {
    collection(path) {
      return createCollectionReference(path);
    },
    getDocument(path) {
      return structuredClone(documents.get(path));
    },
    setDocument(path, data) {
      documents.set(path, structuredClone(data));
    },
    async runTransaction(callback) {
      const operations = [];
      const transaction = {
        async get(ref) {
          return createSnapshot(ref.id, ref.path, documents.get(ref.path));
        },
        update(ref, data) {
          operations.push({ type: "update", ref, data: structuredClone(data) });
        },
        set(ref, data, options = {}) {
          operations.push({
            type: "set",
            ref,
            data: structuredClone(data),
            merge: options.merge === true,
          });
        },
        delete(ref) {
          operations.push({ type: "delete", ref });
        },
      };

      const result = await callback(transaction);

      for (const operation of operations) {
        if (operation.type === "delete") {
          documents.delete(operation.ref.path);
          continue;
        }
        const current = documents.get(operation.ref.path) || {};
        if (operation.type === "update" || operation.merge) {
          documents.set(operation.ref.path, { ...current, ...operation.data });
        } else {
          documents.set(operation.ref.path, operation.data);
        }
      }

      return result;
    },
  };

  function createCollectionReference(path) {
    return {
      doc(id) {
        return createDocumentReference(`${path}/${id}`, id);
      },
      async get() {
        const prefix = `${path}/`;
        const docs = [...documents.entries()]
          .filter(([documentPath]) => {
            const remainder = documentPath.slice(prefix.length);
            return documentPath.startsWith(prefix) && remainder.length > 0 && !remainder.includes("/");
          })
          .map(([documentPath, data]) => {
            const id = documentPath.split("/").at(-1);
            return createSnapshot(id, documentPath, data);
          });
        return { docs };
      },
    };
  }

  function createDocumentReference(path, id) {
    return {
      id,
      path,
      collection(name) {
        return createCollectionReference(`${path}/${name}`);
      },
    };
  }
}

function createSnapshot(id, path, data) {
  return {
    id,
    ref: { id, path },
    exists: data !== undefined,
    data() {
      return data === undefined ? undefined : structuredClone(data);
    },
  };
}

test("saveQuestionAnswers refuses ids, answers and image URLs that reach past the caller's own data", async () => {
  const request = (data) => saveQuestionAnswers({
    db: { collection: () => assert.fail("no Firestore access for invalid input") },
    user: { uid: "attacker", isAnonymous: false },
    data: {
      questionId: "q1",
      answers: ["One", "Two", "Three"],
      imageURLs: ["", "", ""],
      imageAttributions: [{}, {}, {}],
      ...data,
    },
    createTimestampFromDate: (date) => date,
  });

  await assert.rejects(request({ questionId: "q1/userAnswers/victim" }), /questionId is not a valid id/);
  await assert.rejects(request({ questionId: "__name__" }), /questionId is not a valid id/);
});

function answerLimitDb(previousAnswer) {
  return createFakeDb({
    "questions/q1": { source: "seeded", category: "Daily", answerStats: {}, totalRespondents: 0 },
    "users/user-1": { totalAnswered: 0, completedQuestionIds: [], categoryAnswers: {} },
    ...(previousAnswer ? { "questions/q1/userAnswers/user-1": previousAnswer } : {}),
  });
}

function saveAnswers(db, data) {
  return saveQuestionAnswers({
    db,
    user: { uid: "user-1", isAnonymous: true },
    data: { questionId: "q1", imageURLs: ["", "", ""], imageAttributions: [{}, {}, {}], ...data },
    createTimestampFromDate: (date) => date,
  });
}

test("saveQuestionAnswers shortens a new long answer instead of refusing it", async () => {
  const db = answerLimitDb();
  await saveAnswers(db, { answers: ["x".repeat(250), "Two", "Three"] });

  assert.equal(db.getDocument("questions/q1/userAnswers/user-1").answers[0], "x".repeat(200));
});

test("saveQuestionAnswers keeps an unchanged legacy answer and image URL", async () => {
  const legacyAnswer = "y".repeat(250);
  const legacyURL = "https://legacy.example/old.jpg";
  const db = answerLimitDb({ answers: [legacyAnswer, "Two", "Three"], imageURLs: [legacyURL, "", ""] });

  await saveAnswers(db, { answers: [legacyAnswer, "Two edited", "Three"], imageURLs: [legacyURL, "", ""] });

  const saved = db.getDocument("questions/q1/userAnswers/user-1");
  assert.equal(saved.answers[0], legacyAnswer);
  assert.equal(saved.answers[1], "Two edited");
  assert.equal(saved.imageURLs[0], legacyURL);
});

test("saveQuestionAnswers refuses a new image URL outside Firebase Storage", async () => {
  await assert.rejects(
    saveAnswers(answerLimitDb(), {
      answers: ["One", "Two", "Three"],
      imageURLs: ["https://attacker.example/pixel.gif", "", ""],
    }),
    /Firebase Storage download URLs/
  );
});

const liveMarker = () => ({ expiresAt: new Date(Date.now() + 60 * 60 * 1000) });

test("toggleQuestionFavorite refuses a leftover token and leaves the favorite list unchanged", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", favoriteUserIds: [] },
    "deletedAccounts/user-1": liveMarker(),
  });

  await assert.rejects(
    () => toggleQuestionFavorite({
      db,
      user: { uid: "user-1" },
      data: { questionId: "q1" },
    }),
    (error) => error.code === "unauthenticated"
  );
  assert.deepEqual(db.getDocument("questions/q1").favoriteUserIds, []);
});

test("addQuestionFavorites refuses a leftover token and leaves the favorite list unchanged", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", favoriteUserIds: [] },
    "deletedAccounts/user-1": liveMarker(),
  });

  await assert.rejects(
    () => addQuestionFavorites({
      db,
      user: { uid: "user-1", isAnonymous: false },
      data: { questionIds: ["q1"] },
    }),
    (error) => error.code === "unauthenticated"
  );
  assert.deepEqual(db.getDocument("questions/q1").favoriteUserIds, []);
});

test("saveQuestionAnswers refuses a leftover token and writes no answer", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", answerStats: {}, totalRespondents: 0 },
    "deletedAccounts/user-1": liveMarker(),
  });

  await assert.rejects(
    () => saveQuestionAnswers({
      db,
      user: { uid: "user-1", isAnonymous: true },
      data: {
        questionId: "q1",
        answers: ["One", "Two", "Three"],
        imageURLs: ["", "", ""],
        imageAttributions: [{}, {}, {}],
      },
      createTimestampFromDate: (date) => date,
    }),
    (error) => error.code === "unauthenticated"
  );
  assert.equal(db.getDocument("questions/q1/userAnswers/user-1"), undefined);
});

test("a favorite toggle whose transaction starts after the marker is written does not land", async () => {
  const db = createFakeDb({
    "questions/q1": { source: "seeded", favoriteUserIds: [] },
  });
  const original = db.runTransaction.bind(db);
  db.runTransaction = async (callback) => {
    db.setDocument("deletedAccounts/user-1", liveMarker());
    return original(callback);
  };

  await assert.rejects(
    () => toggleQuestionFavorite({
      db,
      user: { uid: "user-1" },
      data: { questionId: "q1" },
    }),
    (error) => error.code === "unauthenticated"
  );
  assert.deepEqual(db.getDocument("questions/q1").favoriteUserIds, []);
});

test("toggleQuestionFavorite refuses a path-walking id", async () => {
  await assert.rejects(
    toggleQuestionFavorite({
      db: { collection: () => assert.fail("no Firestore access for invalid input") },
      user: { uid: "attacker" },
      data: { questionId: "q1/userAnswers/victim" },
    }),
    /questionId is not a valid id/
  );
});
