const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { createRequire } = require("node:module");
const test = require("node:test");
const { compileFunction } = require("node:vm");

// Load the real exported handler without initializing an Admin app or starting an HTTP server.
// Only SDK initialization and HTTP registration are replaced; routing and rendering are real.
function loadSharePage() {
  const indexPath = require.resolve("./index");
  const requireFromIndex = createRequire(indexPath);
  const lookups = [];
  const db = {
    collection(name) {
      assert.equal(name, "questionListShares");
      return {
        where(field, comparator, code) {
          assert.equal(field, "shareCode");
          assert.equal(comparator, "==");
          return {
            limit(count) {
              assert.equal(count, 1);
              return {
                async get() {
                  lookups.push(code);
                  return {
                    docs: code === "known code" ? [{
                      data: () => ({
                        status: "active",
                        isLinkEnabled: true,
                        listName: "Fixture list",
                        questionIds: [],
                      }),
                    }] : [],
                  };
                },
              };
            },
          };
        },
      };
    },
  };

  const load = (name) => {
    if (name === "firebase-admin") {
      return {
        initializeApp() {},
        firestore: () => db,
        messaging: () => ({}),
        storage: () => ({}),
      };
    }
    if (name === "firebase-functions/v2/https") {
      return { ...requireFromIndex(name), onRequest: (_options, handler) => handler };
    }
    if (name === "firebase-functions/v2") {
      return { ...requireFromIndex(name), setGlobalOptions() {} };
    }
    return requireFromIndex(name);
  };

  const exports = {};
  compileFunction(readFileSync(indexPath, "utf8"), ["require", "exports"], {
    filename: indexPath,
  })(load, exports);
  return { handler: exports.questionSharePage, lookups };
}

async function requestPage(request) {
  const { handler, lookups } = loadSharePage();
  const result = { headers: {}, lookups };
  const response = {
    set(headersOrName, value) {
      if (typeof headersOrName === "string") {
        result.headers[headersOrName] = value;
      } else {
        Object.assign(result.headers, headersOrName);
      }
      return this;
    },
    status(code) {
      result.status = code;
      return this;
    },
    send(html) {
      result.html = html;
      return this;
    },
  };
  await handler(request, response);
  return result;
}

test("malformed list share URLs use the generic unavailable response without looking up a share", async (t) => {
  const unknown = await requestPage({ path: "/share/lists/unknown" });
  assert.equal(unknown.status, 404);
  assert.deepEqual(unknown.headers, {
    "X-Robots-Tag": "noindex, nofollow",
    "Cache-Control": "private, no-store",
  });
  assert.match(unknown.html, /<h1>Bu liste kullanılamıyor<\/h1>/);
  assert.deepEqual(unknown.lookups, ["unknown"]);

  for (const request of [
    { path: "/share/lists/%E0" },
    { path: "/share/lists/a%2Fb" },
    { path: "/share/lists/__x__" },
    { path: "/share/lists/" },
    { path: "/share/lists" },
    { originalUrl: "/l/__x__?source=test" },
    { url: "/l/?source=test" },
    { path: "/l" },
    { path: "/share/lists/known%20code/extra" },
  ]) {
    await t.test(JSON.stringify(request), async () => {
      const result = await requestPage(request);
      assert.equal(result.status, 404);
      assert.deepEqual(result.headers, unknown.headers);
      assert.equal(result.html, unknown.html);
      assert.deepEqual(result.lookups, []);
    });
  }
});

test("valid list routes preserve the preview and privacy headers", async () => {
  for (const request of [
    { path: "/share/lists/known%20code" },
    { originalUrl: "/l/known%20code/?source=test" },
  ]) {
    const result = await requestPage(request);
    assert.equal(result.status, 200);
    assert.match(result.html, /<h1>Fixture list<\/h1>/);
    assert.equal(result.headers["X-Robots-Tag"], "noindex, nofollow");
    assert.equal(result.headers["Cache-Control"], "private, no-store");
    assert.deepEqual(result.lookups, ["known code"]);
  }
});

test("the question demo and unrelated neighbors still return the demo", async () => {
  const demo = await requestPage({ path: "/q/demo" });
  assert.equal(demo.status, 200);
  assert.match(demo.html, /Kendini en çok hangi üç yerde evinde hissediyorsun\?/);
  assert.deepEqual(demo.lookups, []);

  for (const path of ["/share/lists-extra/%E0", "/links/__x__", "/nested/share/lists/unknown"]) {
    const result = await requestPage({ path });
    assert.equal(result.status, 200);
    assert.equal(result.html, demo.html);
    assert.deepEqual(result.headers, demo.headers);
    assert.deepEqual(result.lookups, []);
  }
});
