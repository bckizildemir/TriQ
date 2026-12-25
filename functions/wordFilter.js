// Words that must not reach other people: in a username, or in the public answer counts. A user's
// own saved answer is never checked. The list is short on purpose and never complete; reports and
// blocks catch the rest.
//
// Answers are compared word by word, never inside a word: "klasiktir" and "Scunthorpe" are fine.
// ı and i are different letters here, because "sık" (often) must pass.

// No innocent reading in either language, so also found when a Turkish word is typed with a plain
// capital I ("SIKTIR").
const BLOCKED_WORDS = new Set([
  // Turkish, with the endings people use
  "siktir", "siktirgit", "siktirin", "hassiktir", "sikeyim", "sikerim", "sikerler", "sikiyim",
  "orospu", "orospular", "orospunun", "orospuçocuğu", "orospucocugu",
  "piç", "piçler", "piçin", "piçlik", "göt", "götü", "götün", "götveren", "götlek",
  "amcık", "amcıklar", "amcik", "amk", "amq", "yarrak", "yarrağı", "yarrağım", "yarak",
  "taşşak", "taşak", "ibne", "ibneler", "pezevenk", "pezevenkler", "gavat", "kaltak", "kahpe",
  "puşt", "puştlar",
  "götüm", "amcığım", "amınakoyim", "aminakoyim", "yavşak", "orospuluk",
  // English
  "fuck", "fucks", "fucked", "fucker", "fuckers", "fuckin", "fucking", "motherfucker", "motherfuckers",
  "shit", "shits", "shitty", "bullshit", "bitch", "bitches", "asshole", "assholes", "dickhead",
  "cocksucker", "cunt", "cunts", "pussy", "whore", "whores", "slut", "sluts", "wanker", "twat",
  "nigger", "niggers", "nigga", "niggas", "faggot", "faggots",
  "fuckyou", "motherfucking",
]);

// With a plain capital I these are everyday words: "SIK" often, "SIKTI" bored, "SIKICI" boring.
const BLOCKED_WORDS_WITH_TURKISH_CASE = new Set([
  "sik", "siki", "sikim", "sikik", "sikiş", "sikti", "siktim", "siktiğim", "siktiğimin", "sikici",
  "siktiler", "sikecem",
]);

const BLOCKED_PHRASES = [
  "amına koyayım", "amına koyim", "amına koyduğum", "amına koyduğumun", "amına koydum",
  "amina koyayim", "amina koyim", "amina koydugum",
];

// A username has no spaces, so these are also looked for inside it. Only words that no ordinary
// name or word contains: "siktir" is inside "eksiktir", "cunt" inside "Scunthorpe".
const BLOCKED_INSIDE_USERNAME = [
  "fuck", "asshole", "bitch", "nigger", "faggot", "orospu", "yarrak", "pezevenk", "hassiktir",
];

// The words of a text, without digits and signs, in lower case.
function wordsOf(text, locale) {
  return String(text || "")
    .normalize("NFC")
    .toLocaleLowerCase(locale)
    // English lower case turns İ into i plus a loose dot.
    .replace(/i\u0307/g, "i")
    .match(/\p{L}+/gu) || [];
}

function hasBlockedWord(text) {
  const turkishWords = wordsOf(text, "tr");
  const plainWords = wordsOf(text, "en");
  return turkishWords.some((word) => BLOCKED_WORDS.has(word) || BLOCKED_WORDS_WITH_TURKISH_CASE.has(word))
    || plainWords.some((word) => BLOCKED_WORDS.has(word))
    || [turkishWords, plainWords].some((words) => {
      const line = ` ${words.join(" ")} `;
      return BLOCKED_PHRASES.some((phrase) => line.includes(` ${phrase} `));
    });
}

function isBlockedUsername(username) {
  if (hasBlockedWord(username)) {
    return true;
  }
  const names = [wordsOf(username, "tr").join(" "), wordsOf(username, "en").join(" ")];
  return BLOCKED_INSIDE_USERNAME.some((word) => names.some((name) => name.includes(word)));
}

module.exports = { hasBlockedWord, isBlockedUsername };
