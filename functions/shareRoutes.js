const { isDocId } = require("./firestoreIds");
const { currentProjectId, STAGING_PROJECT_ID } = require("./aiFakeProvider");

const LIST_SHARE_ROUTE_PREFIX = "/share/lists";
const LEGACY_LIST_SHARE_ROUTE_PREFIX = "/l";
const QUESTION_ROUTE_PREFIX = "/q";

function publicHost() {
  return currentProjectId() === STAGING_PROJECT_ID
    ? "https://triq-staging-20261217.web.app"
    : "https://triq.web.app";
}

// A malformed escape ("%E0") makes decodeURIComponent throw, and a decoded "%2F" would turn one
// path segment into a Firestore sub-path. Either way the URL names no document.
function decodedDocIdOrNull(segment) {
  let decoded;
  try {
    decoded = decodeURIComponent(segment);
  } catch {
    return null;
  }
  return isDocId(decoded) ? decoded : null;
}

function questionIdFromPath(path) {
  const pathname = String(path).split("?")[0];
  const match = pathname.match(/\/q\/([^/]+)/);
  return match ? decodedDocIdOrNull(match[1]) : null;
}

// Null means this is not a list route. A matching namespace with no valid code still
// belongs to the list handler, which can respond without querying Firestore.
function listShareRouteFromPath(path) {
  const pathname = String(path).split("?")[0];
  const prefix = [LIST_SHARE_ROUTE_PREFIX, LEGACY_LIST_SHARE_ROUTE_PREFIX]
    .find((candidate) => pathname === candidate || pathname.startsWith(candidate + "/"));
  if (!prefix) {
    return null;
  }

  const segment = pathname.slice(prefix.length + 1).replace(/\/$/, "");
  return { code: decodedDocIdOrNull(segment) };
}

function canonicalQuestionUrl(questionId) {
  return `${publicHost()}${QUESTION_ROUTE_PREFIX}/${encodeURIComponent(questionId)}`;
}

function canonicalListShareUrl(shareCode) {
  return `${publicHost()}${LIST_SHARE_ROUTE_PREFIX}/${encodeURIComponent(shareCode)}`;
}

function appQuestionUrl(questionId) {
  return `ttbp://q/${encodeURIComponent(questionId)}`;
}

function appListShareUrl(shareCode) {
  return `ttbp://l/${encodeURIComponent(shareCode)}`;
}

module.exports = {
  appListShareUrl,
  appQuestionUrl,
  canonicalListShareUrl,
  canonicalQuestionUrl,
  listShareRouteFromPath,
  publicHost,
  questionIdFromPath,
};
