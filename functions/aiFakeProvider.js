// A deterministic stand-in for the AI provider (docs/adr/0014).
//
// Tests, the emulator and agent runs on staging set AI_PROVIDER=fake: no network call, no API key,
// no quota spent, and the same input always gives the same answer. It never runs on production: the
// pinned staging or named demo project is required.
//
// The text is shaped like a real model's reply for each kind of call, so the same parsers in
// aiProviderProxy.js run on it and a parser regression still shows up.

const FAKE_PROVIDER = "fake";
const STAGING_PROJECT_ID = "triq-staging-20261217";
const FAKE_PROJECT_IDS = new Set([STAGING_PROJECT_ID, "demo-ttb-rules"]);

class FakeProviderRefused extends Error {
  constructor(message) {
    super(message);
    this.name = "FakeProviderRefused";
  }
}

// The project the function runs in. Cloud Functions and the emulator set GCLOUD_PROJECT; FIREBASE_CONFIG
// carries it too. Missing identity is refused by the fake provider.
function currentProjectId(env = process.env) {
  if (env.GCLOUD_PROJECT) return env.GCLOUD_PROJECT;
  if (env.GOOGLE_CLOUD_PROJECT) return env.GOOGLE_CLOUD_PROJECT;
  try {
    const config = JSON.parse(env.FIREBASE_CONFIG || "{}");
    return typeof config.projectId === "string" ? config.projectId : undefined;
  } catch {
    return undefined;
  }
}

// FNV-1a, so different prompts give different (but stable) text without any randomness.
function shortHash(text) {
  let hash = 0x811c9dc5;
  for (let index = 0; index < text.length; index += 1) {
    hash ^= text.charCodeAt(index);
    hash = Math.imul(hash, 0x01000193) >>> 0;
  }
  return hash.toString(16).padStart(8, "0").slice(0, 6);
}

/**
 * @param {object} options
 * @param {string} options.prompt   the prompt the real provider would get
 * @param {{kind: "list"|"question"|"json", count?: number}} options.expect  the reply shape the caller parses
 * @param {string} [options.projectId]  the running project; unknown and production project IDs are refused
 * @returns {string} the reply text
 */
function fakeProviderContent({ prompt, expect, projectId }) {
  if (!FAKE_PROJECT_IDS.has(projectId)) {
    throw new FakeProviderRefused("The fake AI provider requires the pinned staging or local demo project.");
  }
  const tag = shortHash(String(prompt || ""));
  const count = Number.isInteger(expect?.count) && expect.count > 0 ? expect.count : 3;

  switch (expect?.kind) {
    case "list":
      return Array.from({ length: count }, (_, index) => `${index + 1}. Test answer ${index + 1} [${tag}]`).join("\n");
    case "question":
      return `Is this test question ${tag} a good one?`;
    case "json": {
      // Trio reads `suggestions`, variations read `variations`; both get the same questions.
      const questions = Array.from({ length: count }, (_, index) => `Test question ${index + 1} about ${tag}?`);
      return JSON.stringify({ suggestions: questions, variations: questions });
    }
    default:
      throw new FakeProviderRefused(`Unknown reply shape: ${expect?.kind}`);
  }
}

module.exports = {
  STAGING_PROJECT_ID,
  FAKE_PROVIDER,
  FakeProviderRefused,
  currentProjectId,
  fakeProviderContent,
};
