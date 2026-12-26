const test = require("node:test");
const assert = require("node:assert/strict");

const { hasBlockedWord, isBlockedUsername } = require("./wordFilter");
const { publishedAnswerStats } = require("./answerStats");

test("hasBlockedWord finds Turkish and English words in any case", () => {
  for (const text of [
    "fuck", "FUCK", "What the fuck!", "SHIT", "siktir", "SİKTİR", "SIKTIR git", "Orospu", "piç", "PİÇ",
    "amcık", "AMCIK", "Amına koyayım", "sen bir göt müsün", "sik", "SİK",
  ]) {
    assert.equal(hasBlockedWord(text), true, text);
  }
});

test("hasBlockedWord finds the common forms", () => {
  for (const text of [
    "götüm", "GÖTÜM", "amcığım", "AMCIĞIM", "siktiler", "SİKTİLER", "sikecem", "SİKECEM", "amınakoyim",
    "AMINAKOYIM", "aminakoyim", "yavşak", "YAVŞAK", "orospuluk", "fuckyou", "FuckYou", "motherfucking",
  ]) {
    assert.equal(hasBlockedWord(text), true, text);
  }
});

test("hasBlockedWord leaves words that only look like those alone", () => {
  for (const text of [
    "götürüm", "amcam", "amcacığım", "sıktılar", "SIKTILAR", "sıkacam", "sikke", "aminoasit",
    "yavaş", "yavşan otu", "oruç", "fug", "mother",
  ]) {
    assert.equal(hasBlockedWord(text), false, text);
  }
});

test("hasBlockedWord finds a word next to digits, signs and decomposed letters", () => {
  for (const text of ["siktir31", "fuck_you", "(piç)", "pic\u0327"]) {
    assert.equal(hasBlockedWord(text), true, text);
  }
});

test("hasBlockedWord finds shouted words without Turkish letters that have no innocent reading", () => {
  for (const text of ["SIKTILER", "Bizi SIKTILER!", "SIKECEM"]) {
    assert.equal(hasBlockedWord(text), true, text);
  }
  for (const text of ["SIKTI", "SIKTILAR", "sıktılar", "SIKACAK"]) {
    assert.equal(hasBlockedWord(text), false, text);
  }
});

test("hasBlockedWord leaves innocent words alone", () => {
  for (const text of [
    "klasik", "müzik", "sık sık", "SIK SIK", "CANIMI SIKTI", "SIKICI", "sıkıcı", "eksiktir", "klasiktir",
    "götürmek", "amca", "ama", "I am here", "Amina", "class", "document", "Scunthorpe", "Moby Dick",
    "pic", "bok choy", "peacock", "tasarım", "", "🙂",
  ]) {
    assert.equal(hasBlockedWord(text), false, text);
  }
});

test("isBlockedUsername also finds the plain words inside a name", () => {
  for (const name of ["xxfuckxx", "OrospuCocugu", "siktir_31", "ayarrakb", "piç.kurusu"]) {
    assert.equal(isBlockedUsername(name), true, name);
  }
  for (const name of ["Berke", "klasiktir", "scunthorpe", "sıkıcı", "amca", "Amina", "götürücü", "cassandra"]) {
    assert.equal(isBlockedUsername(name), false, name);
  }
});

test("publishedAnswerStats leaves out a blocked answer however many people gave it", () => {
  assert.deepEqual(
    publishedAnswerStats({ 0: { Tea: 3, "what the fuck": 9 }, 1: { siktir: 5 } }),
    { 0: { Tea: 3 } }
  );
});
