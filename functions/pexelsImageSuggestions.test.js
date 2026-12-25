const test = require("node:test");
const assert = require("node:assert/strict");

const {
  imageSearchQuery,
  saveSuggestedAnswerImage,
  suggestAnswerImages,
} = require("./pexelsImageSuggestions");

test("imageSearchQuery handles common Turkish activity phrases", () => {
  assert.equal(imageSearchQuery("kahve içmek"), "kahve");
  assert.equal(imageSearchQuery("yürüyüş yapmak"), "yürüyüş yapan insan");
  assert.equal(imageSearchQuery("uyumak"), "uyuyan insan");
  assert.equal(imageSearchQuery("kitap okumak"), "kitap okumak");
});

test("suggestAnswerImages rejects unauthenticated calls", async () => {
  await assert.rejects(
    () => suggestAnswerImages({
      user: null,
      data: { slotIndex: 0, answerText: "kahve" },
      pexelsApiKey: "key",
      fetchImpl: async () => ({ ok: true, json: async () => ({ photos: [] }) }),
    }),
    /Authentication is required/
  );
});

test("suggestAnswerImages validates slot and text", async () => {
  await assert.rejects(
    () => suggestAnswerImages({
      user: { uid: "user-1" },
      data: { slotIndex: 4, answerText: "kahve" },
      pexelsApiKey: "key",
      fetchImpl: async () => ({ ok: true, json: async () => ({ photos: [] }) }),
    }),
    /slotIndex/
  );

  await assert.rejects(
    () => suggestAnswerImages({
      user: { uid: "user-1" },
      data: { slotIndex: 0, answerText: " " },
      pexelsApiKey: "key",
      fetchImpl: async () => ({ ok: true, json: async () => ({ photos: [] }) }),
    }),
    /answerText/
  );
});

test("suggestAnswerImages normalizes Pexels search results", async () => {
  let requestedURL;
  const result = await suggestAnswerImages({
    user: { uid: "user-1" },
    data: { slotIndex: 1, answerText: "kahve içmek", locale: "tr-TR" },
    pexelsApiKey: "pexels-key",
    fetchImpl: async (url, options) => {
      requestedURL = url;
      assert.equal(options.headers.Authorization, "pexels-key");
      return {
        ok: true,
        json: async () => ({
          photos: [
            {
              id: 123,
              url: "https://www.pexels.com/photo/coffee-123/",
              photographer: "Ada",
              photographer_url: "https://www.pexels.com/@ada",
              src: {
                tiny: "https://images.pexels.com/photos/123/tiny.jpeg",
                medium: "https://images.pexels.com/photos/123/medium.jpeg",
                large: "https://images.pexels.com/photos/123/large.jpeg",
                large2x: "https://images.pexels.com/photos/123/large2x.jpeg",
              },
            },
          ],
        }),
      };
    },
  });

  assert.equal(requestedURL.searchParams.get("query"), "kahve");
  assert.equal(requestedURL.searchParams.get("per_page"), "4");
  assert.equal(requestedURL.searchParams.get("locale"), "tr-TR");
  assert.equal(result.slotIndex, 1);
  assert.deepEqual(result.suggestions, [
    {
      id: "123",
      photoId: "123",
      thumbnailURL: "https://images.pexels.com/photos/123/tiny.jpeg",
      previewURL: "https://images.pexels.com/photos/123/medium.jpeg",
      fullSizeURL: "https://images.pexels.com/photos/123/large2x.jpeg",
      photographer: "Ada",
      photographerURL: "https://www.pexels.com/@ada",
      photoURL: "https://www.pexels.com/photo/coffee-123/",
    },
  ]);
});

test("suggestAnswerImages maps Pexels failures to unavailable", async () => {
  await assert.rejects(
    () => suggestAnswerImages({
      user: { uid: "user-1" },
      data: { slotIndex: 0, answerText: "kahve" },
      pexelsApiKey: "key",
      fetchImpl: async () => ({ ok: false, status: 500 }),
    }),
    /Image search is currently unavailable/
  );
});

test("saveSuggestedAnswerImage writes selected Pexels image to the answer slot path", async () => {
  const savedFiles = [];
  const result = await saveSuggestedAnswerImage({
    db: questionDb(),
    user: { uid: "user-1" },
    data: {
      questionId: "question-1",
      slotIndex: 2,
      suggestion: {
        photoId: "123",
        thumbnailURL: "https://images.pexels.com/photos/123/tiny.jpeg",
        previewURL: "https://images.pexels.com/photos/123/medium.jpeg",
        fullSizeURL: "https://images.pexels.com/photos/123/large.jpeg",
        photographer: "Ada",
        photographerURL: "https://www.pexels.com/@ada",
        photoURL: "https://www.pexels.com/photo/coffee-123/",
      },
    },
    bucket: {
      name: "bucket-name",
      file(path) {
        return {
          async save(buffer, options) {
            savedFiles.push({ path, buffer, options });
          },
        };
      },
    },
    fetchImpl: async () => ({
      ok: true,
      headers: { get: () => "image/jpeg" },
      arrayBuffer: async () => Buffer.from("image-bytes"),
    }),
  });

  assert.equal(savedFiles.length, 1);
  assert.equal(savedFiles[0].path, "answers/user-1/question-1/slot_2.jpg");
  assert.equal(savedFiles[0].options.contentType, "image/jpeg");
  assert.match(result.downloadURL, /answers%2Fuser-1%2Fquestion-1%2Fslot_2\.jpg/);
  assert.deepEqual(result.attribution, {
    provider: "pexels",
    photoId: "123",
    photographer: "Ada",
    photographerURL: "https://www.pexels.com/@ada",
    photoURL: "https://www.pexels.com/photo/coffee-123/",
  });
});

test("saveSuggestedAnswerImage rejects non-Pexels image URLs", async () => {
  await assert.rejects(
    () => saveSuggestedAnswerImage({
      user: { uid: "user-1" },
      data: {
        questionId: "question-1",
        slotIndex: 0,
        suggestion: {
          photoId: "123",
          fullSizeURL: "https://example.com/image.jpg",
        },
      },
      db: questionDb(),
      bucket: { name: "bucket", file: () => ({ save: async () => {} }) },
      fetchImpl: async () => ({ ok: true }),
    }),
    /Only Pexels image URLs/
  );
});

function questionDb(existingIds = ["question-1"], extraDocuments = {}) {
  const documents = new Map(Object.entries(extraDocuments));
  return {
    collection(name) {
      return {
        doc(id) {
          const path = `${name}/${id}`;
          return {
            id,
            path,
            get: async () => {
              if (name === "questions") {
                return { exists: existingIds.includes(id) };
              }
              return {
                exists: documents.has(path),
                data: () => documents.get(path),
              };
            },
          };
        },
      };
    },
  };
}

function saveRequest(overrides = {}) {
  return {
    db: questionDb(),
    user: { uid: "user-1" },
    data: {
      questionId: "question-1",
      slotIndex: 0,
      suggestion: {
        photoId: "123",
        fullSizeURL: "https://images.pexels.com/photos/123/pexels-photo-123.jpeg",
      },
    },
    bucket: { name: "bucket", file: () => ({ save: async () => {} }) },
    fetchImpl: async () => ({
      ok: true,
      headers: { get: () => "image/jpeg" },
      arrayBuffer: async () => Buffer.from("image-bytes"),
    }),
    ...overrides,
  };
}

const liveMarker = () => ({ expiresAt: new Date(Date.now() + 60 * 60 * 1000) });

test("saveSuggestedAnswerImage refuses a leftover token and stores no file", async () => {
  const savedFiles = [];
  await assert.rejects(
    () => saveSuggestedAnswerImage(saveRequest({
      db: questionDb(["question-1"], { "deletedAccounts/user-1": liveMarker() }),
      bucket: {
        name: "bucket",
        file(path) {
          return {
            async save() { savedFiles.push(path); },
            async delete() {},
          };
        },
      },
    })),
    (error) => error.code === "unauthenticated"
  );
  assert.deepEqual(savedFiles, []);
});

test("an image save that finishes after deletion starts does not leave the file behind", async () => {
  const documents = new Map();
  const files = new Set();
  const db = questionDb(["question-1"]);
  db.collection = (name) => ({
    doc(id) {
      const path = `${name}/${id}`;
      return {
        id,
        path,
        get: async () => {
          if (name === "questions") {
            return { exists: id === "question-1" };
          }
          return {
            exists: documents.has(path),
            data: () => documents.get(path),
          };
        },
      };
    },
  });

  await assert.rejects(
    () => saveSuggestedAnswerImage(saveRequest({
      db,
      bucket: {
        name: "bucket",
        file(path) {
          return {
            async save() {
              files.add(path);
              documents.set("deletedAccounts/user-1", liveMarker());
            },
            async delete() { files.delete(path); },
          };
        },
      },
    })),
    (error) => error.code === "unauthenticated"
  );
  assert.equal(files.size, 0);
});

test("an image save that cannot tell whether the account was deleted does not leave the file behind", async () => {
  const files = new Set();
  const db = questionDb();
  const collection = db.collection;
  db.collection = (name) => (name === "deletedAccounts" && files.size > 0
    ? { doc: () => ({ get: async () => { throw new Error("offline"); } }) }
    : collection(name));

  await assert.rejects(
    () => saveSuggestedAnswerImage(saveRequest({
      db,
      bucket: {
        name: "bucket",
        file: (path) => ({
          async save() { files.add(path); },
          async delete() { files.delete(path); },
        }),
      },
    })),
    /offline/
  );
  assert.equal(files.size, 0);
});

test("saveSuggestedAnswerImage refuses a question that does not exist", async () => {
  await assert.rejects(
    () => saveSuggestedAnswerImage(saveRequest({ db: questionDb([]) })),
    /Question not found/
  );
});

test("saveSuggestedAnswerImage refuses an id that walks into another path", async () => {
  const request = saveRequest();
  request.data.questionId = "question-1/userAnswers/victim";
  await assert.rejects(() => saveSuggestedAnswerImage(request), /questionId is required/);
});

test("saveSuggestedAnswerImage refuses a redirect away from Pexels", async () => {
  await assert.rejects(
    () => saveSuggestedAnswerImage(saveRequest({
      fetchImpl: async () => ({
        ok: true,
        url: "https://attacker.example/big.jpg",
        headers: { get: () => "image/jpeg" },
        arrayBuffer: async () => Buffer.from("image-bytes"),
      }),
    })),
    /Only Pexels image URLs/
  );
});

test("saveSuggestedAnswerImage refuses SVG and oversized bodies", async () => {
  await assert.rejects(
    () => saveSuggestedAnswerImage(saveRequest({
      fetchImpl: async () => ({
        ok: true,
        headers: { get: (name) => (name === "content-type" ? "image/svg+xml" : null) },
        arrayBuffer: async () => Buffer.from("<svg/>"),
      }),
    })),
    /not an image/
  );
  await assert.rejects(
    () => saveSuggestedAnswerImage(saveRequest({
      fetchImpl: async () => ({
        ok: true,
        headers: { get: (name) => (name === "content-type" ? "image/jpeg" : null) },
        arrayBuffer: async () => Buffer.alloc(5 * 1024 * 1024 + 1),
      }),
    })),
    /size is invalid/
  );
});
