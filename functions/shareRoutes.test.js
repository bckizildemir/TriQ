const test = require("node:test");
const assert = require("node:assert/strict");

const {
  canonicalListShareUrl,
  listShareRouteFromPath,
} = require("./shareRoutes");

test("list share routes parse modern and legacy paths", () => {
  assert.deepEqual(listShareRouteFromPath("/share/lists/share-code"), { code: "share-code" });
  assert.deepEqual(listShareRouteFromPath("/l/share-code"), { code: "share-code" });
  assert.deepEqual(listShareRouteFromPath("/share/lists/share%20code?utm=test"), { code: "share code" });
});

test("canonical list share URL uses product route", () => {
  assert.equal(
    canonicalListShareUrl("share code"),
    "https://triq.web.app/share/lists/share%20code"
  );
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
