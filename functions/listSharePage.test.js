const test = require("node:test");
const assert = require("node:assert/strict");

const {
  installUrlFromEnv,
  listSharePageForCode,
  questionPreviewsForListShare,
  renderListSharePage,
  renderListUnavailablePage,
  supportEmailFromEnv,
} = require("./listSharePage");

test("list share previews include up to three current shareable questions", async () => {
  const db = createFakeDb({
    "questions/q1": {
      source: "seeded",
      localizedTexts: { tr: "Birinci soru?" },
      category: "Daily",
    },
    "questions/q2": {
      source: "userCreated",
      moderationStatus: "approved",
      text: "Second question?",
      category: "Friends",
    },
    "questions/q3": {
      source: "userCreated",
      moderationStatus: "rejected",
      text: "Rejected question?",
      category: "Hidden",
    },
    "questions/q4": {
      source: "seeded",
      text: "Fourth question?",
      category: "Life",
    },
    "questions/q5": {
      source: "seeded",
      text: "Fifth question?",
      category: "Work",
    },
  });

  const result = await questionPreviewsForListShare(db, ["q1", "q2", "q3", "q4", "q5"], 3);

  assert.deepEqual(result.previews, [
    { id: "q1", text: "Birinci soru?", category: "Daily" },
    { id: "q2", text: "Second question?", category: "Friends" },
    { id: "q4", text: "Fourth question?", category: "Life" },
  ]);
  assert.equal(result.overflowCount, 2);
});

test("list share page renders previews, overflow, canonical URL, and asset path", () => {
  const html = renderListSharePage({
    title: "Friends - TriQ",
    description: "A shared list",
    listName: "Friends",
    ownerDisplayName: "@berke",
    questionCount: 4,
    includesAnswers: true,
    shareUrl: "https://triq.web.app/share/lists/code",
    appUrl: "ttbp://l/code",
    questionPreviews: [
      { text: "Question one?", category: "Daily" },
      { text: "Question two?", category: "Work" },
      { text: "Question three?", category: "Friends" },
    ],
    overflowCount: 1,
  });

  assert.match(html, /<link rel="canonical" href="https:\/\/triq\.web\.app\/share\/lists\/code">/);
  assert.match(html, /\/assets\/launch-logo\.png/);
  assert.match(html, /Question one\?/);
  assert.match(html, /\+1 soru daha/);
  assert.match(html, /TriQ'yu indir/);
  assert.doesNotMatch(html, /answerSnapshots|ownerAnswerSnapshots|latestReplyAnswerSnapshots/);
});

const TEST_CONFIG = { installUrl: "https://apps.example/triq", supportEmail: "" };

function renderActivePage(overrides = {}) {
  return renderListSharePage({
    title: "Arkadaşlar - TriQ",
    description: "Bir liste",
    listName: "Arkadaşlar",
    ownerDisplayName: "@berke",
    questionCount: 2,
    includesAnswers: false,
    shareUrl: "https://triq.web.app/share/lists/code",
    appUrl: "ttbp://l/code",
    config: TEST_CONFIG,
    ...overrides,
  });
}

test("list share page is real Turkish and not indexed", () => {
  const html = renderActivePage({ includesAnswers: true });

  assert.match(html, /<meta name="robots" content="noindex, nofollow">/);
  assert.match(html, /<html lang="tr">/);
  assert.match(html, /kabulden sonra uygulamada görünür/);
  assert.match(html, /yanıtlayabilir ve cevaplarını geri gönderebilirsin/);
  assert.match(html, /Uygulamada aç/);
  assert.doesNotMatch(html, /Uygulamada ac|yanitlayabilir|cevaplarini|gonderebilirsin/);
});

test("list share page opens the app with the universal link and keeps a visible ttbp fallback", () => {
  const html = renderActivePage();

  assert.match(html, /id="open-in-app-link" href="https:\/\/triq\.web\.app\/share\/lists\/code"/);
  assert.match(html, /id="open-in-app-fallback-link" href="ttbp:\/\/l\/code"/);
  // The universal link is the only open-in-app button; ttbp:// is never the primary action.
  assert.doesNotMatch(html, /class="button[^"]*" id="open-in-app-link" href="ttbp:/);
});

test("list share page install button and support line come from the one config", () => {
  const html = renderActivePage({
    config: { installUrl: "https://apps.apple.com/app/triq/id1", supportEmail: "help@triq.example" },
  });

  assert.match(html, /id="install-link" href="https:\/\/apps\.apple\.com\/app\/triq\/id1"/);
  assert.doesNotMatch(html, /testflight\.apple\.com/);
  assert.match(html, /mailto:help@triq\.example/);

  const defaults = renderActivePage({ config: undefined });
  assert.match(defaults, /testflight\.apple\.com\/join\/zc6p4XqX/);
  assert.doesNotMatch(defaults, /mailto:/);
});

test("config accepts only an https install URL and a plain email, else the safe default", () => {
  assert.equal(installUrlFromEnv(undefined), "https://testflight.apple.com/join/zc6p4XqX");
  assert.equal(installUrlFromEnv("javascript:alert(1)"), "https://testflight.apple.com/join/zc6p4XqX");
  assert.equal(installUrlFromEnv("http://insecure.example"), "https://testflight.apple.com/join/zc6p4XqX");
  assert.equal(installUrlFromEnv(' https://apps.apple.com/app/id1 '), "https://apps.apple.com/app/id1");
  assert.equal(supportEmailFromEnv(undefined), "");
  assert.equal(supportEmailFromEnv('x"><script>@a.b'), "");
  assert.equal(supportEmailFromEnv("help@triq.example"), "help@triq.example");
});

test("unavailable list page never takes list data and is not indexed", () => {
  const html = renderListUnavailablePage({ config: TEST_CONFIG });

  assert.match(html, /<meta name="robots" content="noindex, nofollow">/);
  assert.match(html, /Bu liste kullanılamıyor/);
  assert.match(html, /id="install-link" href="https:\/\/apps\.example\/triq"/);
  assert.doesNotMatch(html, /rel="canonical"|og:url/);

  const errorHtml = renderListUnavailablePage({ kind: "error", config: TEST_CONFIG });
  assert.match(errorHtml, /Sayfa şu anda yüklenemedi/);
});

function activeShare(overrides = {}) {
  return {
    shareCode: "code-1",
    ownerId: "owner",
    ownerDisplayName: "Berke",
    listName: "Gizli Liste",
    questionIds: ["q1", "q2"],
    includeOwnerAnswers: true,
    ownerAnswerSnapshots: { q1: ["secret answer"] },
    status: "active",
    isLinkEnabled: true,
    ...overrides,
  };
}

const PAGE_QUESTIONS = {
  "questions/q1": { source: "seeded", text: "Bir soru?", category: "Günlük" },
  "questions/q2": { source: "seeded", text: "İki soru?", category: "İş" },
};

test("an active list renders 200 with previews, no answers, noindex headers", async () => {
  const db = createFakeDb({
    "questionListShares/s1": activeShare(),
    ...PAGE_QUESTIONS,
  });

  const page = await listSharePageForCode(db, "code-1");

  assert.equal(page.status, 200);
  assert.match(page.html, /Gizli Liste/);
  assert.match(page.html, /Bir soru\?/);
  assert.doesNotMatch(page.html, /secret answer/);
  assert.equal(page.headers["X-Robots-Tag"], "noindex, nofollow");
  assert.equal(page.headers["Cache-Control"], "private, no-store");
});

test("a disabled, revoked, or unknown list shows the generic page without the list or owner name", async () => {
  const cases = {
    disabled: activeShare({ isLinkEnabled: false }),
    revoked: activeShare({ status: "revoked", isLinkEnabled: false }),
  };

  for (const [name, share] of Object.entries(cases)) {
    const db = createFakeDb({ "questionListShares/s1": share, ...PAGE_QUESTIONS });
    const page = await listSharePageForCode(db, "code-1");

    assert.equal(page.status, 404, name);
    assert.match(page.html, /Bu liste kullanılamıyor/, name);
    assert.doesNotMatch(page.html, /Gizli Liste|Berke|Bir soru/, name);
    assert.equal(page.headers["X-Robots-Tag"], "noindex, nofollow", name);
  }

  const unknown = await listSharePageForCode(createFakeDb({}), "nope");
  assert.equal(unknown.status, 404);
  assert.match(unknown.html, /Bu liste kullanılamıyor/);
});

test("a lookup failure returns the 500 page with the error for the caller to log", async () => {
  const failingDb = {
    collection() {
      throw new Error("firestore down");
    },
  };

  const page = await listSharePageForCode(failingDb, "code-1");

  assert.equal(page.status, 500);
  assert.match(page.html, /Sayfa şu anda yüklenemedi/);
  assert.equal(page.error.message, "firestore down");
});

test("preview scan is capped so a list of hidden questions costs a bounded number of reads", async () => {
  const documents = {};
  const ids = [];
  for (let index = 0; index < 120; index += 1) {
    ids.push(`h${index}`);
    documents[`questions/h${index}`] = { source: "userCreated", moderationStatus: "rejected", text: "x" };
  }
  const db = createFakeDb(documents);
  let reads = 0;
  const countingDb = {
    collection(path) {
      return {
        doc(id) {
          return {
            async get() {
              reads += 1;
              return db.collection(path).doc(id).get();
            },
          };
        },
      };
    },
  };

  const result = await questionPreviewsForListShare(countingDb, ids, 5);

  assert.equal(result.previews.length, 0);
  assert.equal(reads, 50);
  assert.equal(result.overflowCount, 120);
});

function createFakeDb(initialDocuments) {
  const documents = new Map(
    Object.entries(initialDocuments).map(([path, data]) => [path, structuredClone(data)])
  );

  return {
    collection(path) {
      return {
        where(field, op, value) {
          return {
            limit() {
              return {
                async get() {
                  const prefix = `${path}/`;
                  const docs = [...documents.entries()]
                    .filter(([key, data]) => key.startsWith(prefix) && op === "==" && data[field] === value)
                    .map(([key, data]) => createSnapshot(key.slice(prefix.length), key, data));
                  return { docs: docs.slice(0, 1) };
                },
              };
            },
          };
        },
        doc(id) {
          return {
            async get() {
              return createSnapshot(id, `${path}/${id}`, documents.get(`${path}/${id}`));
            },
          };
        },
      };
    },
  };
}

function createSnapshot(id, path, data) {
  return {
    id,
    path,
    exists: data !== undefined,
    data() {
      return data === undefined ? undefined : structuredClone(data);
    },
  };
}

test("the stored English fallback owner name is shown in Turkish", async () => {
  const db = createFakeDb({
    "questionListShares/s1": activeShare({ ownerDisplayName: "TriQ user" }),
    ...PAGE_QUESTIONS,
  });

  const page = await listSharePageForCode(db, "code-1");

  assert.match(page.html, /Bir TriQ kullanıcısı · 2 soru/);
  assert.doesNotMatch(page.html, /TriQ user/);
});

test("index.js keeps no second copy of the list page renderer", () => {
  const source = require("node:fs").readFileSync(`${__dirname}/index.js`, "utf8");

  assert.doesNotMatch(source, /function renderListSharePage\b/);
  assert.match(source, /listSharePageForCode/);
});
