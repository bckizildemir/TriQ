const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const {
  canonicalListShareUrl,
  canonicalQuestionUrl,
  listShareRouteFromPath,
} = require("./shareRoutes");
const { renderListSharePage, renderListUnavailablePage } = require("./listSharePage");

test("list share routes parse modern and legacy paths", () => {
  assert.deepEqual(listShareRouteFromPath("/share/lists/share-code"), { code: "share-code" });
  assert.deepEqual(listShareRouteFromPath("/l/share-code"), { code: "share-code" });
  assert.deepEqual(listShareRouteFromPath("/share/lists/share%20code?utm=test"), { code: "share code" });
});

test("share routes and pages use only the running project's host", async (t) => {
  const projectKeys = ["GCLOUD_PROJECT", "GOOGLE_CLOUD_PROJECT", "FIREBASE_CONFIG"];
  const original = projectKeys.map((key) => process.env[key]);
  t.after(() => {
    projectKeys.forEach((key, index) => {
      if (original[index] === undefined) delete process.env[key];
      else process.env[key] = original[index];
    });
  });

  // Load the real HTTP handler with inert Admin services; the demo route needs no database.
  const functions = {};
  const admin = {
    initializeApp: () => {},
    firestore: () => ({}),
    messaging: () => ({}),
    storage: () => ({}),
  };
  vm.runInNewContext(fs.readFileSync(`${__dirname}/index.js`, "utf8"), {
    exports: functions,
    require: (name) => name === "firebase-admin" ? admin : require(name),
  });

  for (const [project, host] of [
    ["triq-staging-20261217", "https://triq-staging-20261217.web.app"],
    ["ttbp-9d652", "https://triq.web.app"],
    ["other-project", "https://triq.web.app"],
    [undefined, "https://triq.web.app"],
  ]) {
    for (const key of projectKeys) delete process.env[key];
    if (project !== undefined) process.env.GCLOUD_PROJECT = project;

    const shareUrl = canonicalListShareUrl("share code");
    assert.equal(shareUrl, `${host}/share/lists/share%20code`);
    assert.equal(canonicalQuestionUrl("question id"), `${host}/q/question%20id`);

    const html = renderListSharePage({ shareUrl, appUrl: "ttbp://l/share%20code" });
    assert.ok(html.includes(`<link rel="canonical" href="${host}/share/lists/share%20code">`));
    assert.ok(html.includes(`<meta property="og:image" content="${host}/assets/launch-logo.png">`));
    assert.ok(html.includes(`<a class="brand" href="${host}/">`));
    const unavailable = renderListUnavailablePage();
    assert.ok(unavailable.includes(`<a class="brand" href="${host}/">`));
    assert.ok(unavailable.includes(`<a class="button secondary" href="${host}/">`));

    let questionHtml;
    await functions.questionSharePage({
      path: "/q/demo",
      headers: { host: "untrusted.example", "x-forwarded-host": "untrusted.example" },
    }, {
      status(code) {
        assert.equal(code, 200);
        return this;
      },
      send(html) { questionHtml = html; },
    });
    assert.ok(questionHtml.includes(`<link rel="canonical" href="${host}/q/demo">`));
    assert.ok(questionHtml.includes(`<meta property="og:image" content="${host}/assets/launch-logo.png">`));
    assert.doesNotMatch(questionHtml, /untrusted\.example/);
  }
});

test("share routes return null for malformed or path-walking ids", () => {
  const { questionIdFromPath, listShareRouteFromPath } = require("./shareRoutes");

  assert.equal(questionIdFromPath("/q/%E0"), null);
  assert.equal(questionIdFromPath("/q/Q%2FuserAnswers%2Fvictim"), null);
  assert.deepEqual(listShareRouteFromPath("/share/lists/%E0"), { code: null });
  assert.deepEqual(listShareRouteFromPath("/l/a%2Fb"), { code: null });
  assert.equal(listShareRouteFromPath("/share/lists-extra/abc"), null);
  assert.equal(questionIdFromPath("/q/abc123"), "abc123");
});
