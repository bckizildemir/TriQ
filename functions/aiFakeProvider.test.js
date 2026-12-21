const test = require("node:test");
const assert = require("node:assert/strict");

const { FakeProviderRefused, currentProjectId, fakeProviderContent } = require("./aiFakeProvider");

test("a list reply has the asked number of numbered lines", () => {
  const text = fakeProviderContent({ prompt: "p", expect: { kind: "list", count: 4 }, projectId: "triq-staging-20261217" });
  const lines = text.split("\n");
  assert.equal(lines.length, 4);
  assert.match(lines[0], /^1\. /);
  assert.match(lines[3], /^4\. /);
});

test("a question reply is one line ending in a question mark", () => {
  const text = fakeProviderContent({ prompt: "p", expect: { kind: "question" }, projectId: "triq-staging-20261217" });
  assert.equal(text.includes("\n"), false);
  assert.match(text, /\?$/);
});

test("a json reply carries the questions under both keys the parsers read", () => {
  const parsed = JSON.parse(
    fakeProviderContent({ prompt: "p", expect: { kind: "json", count: 2 }, projectId: "triq-staging-20261217" })
  );
  assert.equal(parsed.suggestions.length, 2);
  assert.deepEqual(parsed.variations, parsed.suggestions);
  assert.ok(parsed.suggestions.every((item) => item.endsWith("?")));
});

test("the same prompt gives the same text and another prompt gives other text", () => {
  const expect = { kind: "question" };
  const one = fakeProviderContent({ prompt: "alpha", expect, projectId: "triq-staging-20261217" });
  assert.equal(fakeProviderContent({ prompt: "alpha", expect, projectId: "triq-staging-20261217" }), one);
  assert.notEqual(fakeProviderContent({ prompt: "beta", expect, projectId: "triq-staging-20261217" }), one);
});

test("the production project is refused", () => {
  assert.throws(
    () => fakeProviderContent({ prompt: "p", expect: { kind: "question" }, projectId: "ttbp-9d652" }),
    FakeProviderRefused
  );
});

test("the fake provider refuses missing and unrecognized project identities", () => {
  for (const projectId of [undefined, "other-project"]) {
    assert.throws(
      () => fakeProviderContent({ prompt: "p", expect: { kind: "question" }, projectId }),
      FakeProviderRefused
    );
  }
});

test("an unknown reply shape is refused", () => {
  assert.throws(
    () => fakeProviderContent({ prompt: "p", expect: { kind: "poem" }, projectId: "triq-staging-20261217" }),
    FakeProviderRefused
  );
});

test("the running project comes from GCLOUD_PROJECT, then FIREBASE_CONFIG", () => {
  assert.equal(currentProjectId({ GCLOUD_PROJECT: "a" }), "a");
  assert.equal(currentProjectId({ FIREBASE_CONFIG: JSON.stringify({ projectId: "b" }) }), "b");
  assert.equal(currentProjectId({ FIREBASE_CONFIG: "not json" }), undefined);
  assert.equal(currentProjectId({}), undefined);
});
