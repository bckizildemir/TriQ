const test = require("node:test");
const assert = require("node:assert/strict");

const { deleteOwnAccountData } = require("./accountDeletion");
const { isAccountDeleted } = require("./deletedAccounts");

function dbWithFailingProfileRead() {
  const documents = new Map();
  return {
    documents,
    collection(name) {
      return {
        doc(id) {
          const path = `${name}/${id}`;
          return {
            path,
            set: async (data) => documents.set(path, data),
            get: async () => {
              if (name === "users") {
                throw new Error("profile read failed");
              }
              return {
                exists: documents.has(path),
                data: () => documents.get(path),
              };
            },
            delete: async () => documents.delete(path),
          };
        },
      };
    },
  };
}

test("a failed first profile read leaves a still-live account unblocked", async () => {
  const db = dbWithFailingProfileRead();

  await assert.rejects(
    () => deleteOwnAccountData({ db, bucket: {}, auth: {}, uid: "u1" }),
    /profile read failed/
  );
  assert.equal(await isAccountDeleted({ db, uid: "u1" }), false);
  assert.equal(db.documents.has("deletedAccounts/u1"), false);
});
