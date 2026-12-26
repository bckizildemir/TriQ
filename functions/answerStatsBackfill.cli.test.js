const test = require("node:test");
const assert = require("node:assert/strict");
const { spawnSync } = require("node:child_process");
const path = require("node:path");

const CLI = path.join(__dirname, "answerStatsBackfill.cli.js");

function run(args, env) {
  return spawnSync(process.execPath, [CLI, ...args], {
    encoding: "utf8",
    env: { ...process.env, ...env },
  });
}

test("the backfill CLI refuses to start without an emulator or a named project", () => {
  const result = run([], { FIRESTORE_EMULATOR_HOST: "" });
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Refusing to start/);
  assert.equal(result.stdout.includes("Tea"), false);
});

test("the backfill CLI refuses --write and --check together", () => {
  const result = run(["--write", "--check"], { FIRESTORE_EMULATOR_HOST: "127.0.0.1:8080" });
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /only one of --write or --check/);
});
