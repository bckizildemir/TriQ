const test = require("node:test");
const assert = require("node:assert/strict");
const { Timestamp } = require("firebase-admin/firestore");

const {
  isInvalidMessagingTokenError,
  languageForLocaleCode,
  sendContentReleaseNotifications,
  sendTestContentReleaseNotification,
  sendTestContentReleaseNotificationForRequest,
} = require("./contentReleaseNotifications");

test("languageForLocaleCode buckets Turkish locales separately from default English", () => {
  assert.equal(languageForLocaleCode("tr"), "tr");
  assert.equal(languageForLocaleCode("tr-TR"), "tr");
  assert.equal(languageForLocaleCode("en-US"), "en");
  assert.equal(languageForLocaleCode(undefined), "en");
});

test("isInvalidMessagingTokenError recognizes stale token failures only", () => {
  assert.equal(
    isInvalidMessagingTokenError({ code: "messaging/registration-token-not-registered" }),
    true
  );
  assert.equal(
    isInvalidMessagingTokenError({ code: "messaging/invalid-registration-token" }),
    true
  );
  assert.equal(
    isInvalidMessagingTokenError({
      code: "messaging/invalid-argument",
      message: "The registration token is not a valid FCM registration token",
    }),
    true
  );
  assert.equal(
    isInvalidMessagingTokenError({
      code: "messaging/invalid-argument",
      message: "The APNS payload is invalid",
    }),
    false
  );
  assert.equal(
    isInvalidMessagingTokenError({ code: "messaging/quota-exceeded" }),
    false
  );
});

test("sendContentReleaseNotifications localizes by device locale and prunes invalid tokens", async () => {
  const db = createFakeNotificationDb([
    {
      id: "en-device",
      data: {
        fcmToken: "token-en",
        localeCode: "en-US",
        isPushEligible: true,
      },
    },
    {
      id: "tr-device",
      data: {
        fcmToken: "token-tr",
        localeCode: "tr-TR",
        isPushEligible: true,
      },
    },
    {
      id: "empty-token",
      data: {
        fcmToken: "",
        localeCode: "en-US",
        isPushEligible: true,
      },
    },
  ]);
  const sentPayloads = [];
  const messaging = {
    async sendEachForMulticast(payload) {
      sentPayloads.push(payload);
      return {
        successCount: payload.tokens.includes("token-en") ? 0 : payload.tokens.length,
        failureCount: payload.tokens.includes("token-en") ? 1 : 0,
        responses: payload.tokens.map((token) => {
          if (token === "token-en") {
            return {
              success: false,
              error: { code: "messaging/registration-token-not-registered" },
            };
          }

          return { success: true };
        }),
      };
    },
  };

  const result = await sendContentReleaseNotifications({
    db,
    messaging,
    releaseId: "release-1",
    localizedTitle: {
      en: "Fresh prompts",
      tr: "Yeni sorular",
    },
    localizedBody: {
      en: "Open the app",
      tr: "Uygulamayi ac",
    },
  });

  assert.equal(result.attemptedCount, 2);
  assert.equal(result.successCount, 1);
  assert.equal(result.failureCount, 1);
  assert.equal(result.prunedCount, 1);
  assert.equal(db.deletedPaths.length, 1);
  assert.equal(db.deletedPaths[0], "users/user-1/notificationDevices/en-device");
  assert.equal(sentPayloads.length, 2);

  const englishPayload = sentPayloads.find((payload) => payload.tokens.includes("token-en"));
  const turkishPayload = sentPayloads.find((payload) => payload.tokens.includes("token-tr"));

  assert.equal(englishPayload.notification.title, "Fresh prompts");
  assert.equal(englishPayload.notification.body, "Open the app");
  assert.deepEqual(englishPayload.data, { releaseId: "release-1" });
  assert.equal(turkishPayload.notification.title, "Yeni sorular");
  assert.equal(turkishPayload.notification.body, "Uygulamayi ac");
  assert.deepEqual(turkishPayload.apns.payload.aps, { sound: "default" });
});

test("sendContentReleaseNotifications keeps retryable failures for later attempts", async () => {
  const db = createFakeNotificationDb([
    {
      id: "rate-limited-device",
      data: {
        fcmToken: "token-rate-limited",
        localeCode: "en-US",
        isPushEligible: true,
      },
    },
  ]);
  const messaging = {
    async sendEachForMulticast(payload) {
      return {
        successCount: 0,
        failureCount: payload.tokens.length,
        responses: [
          {
            success: false,
            error: { code: "messaging/quota-exceeded" },
          },
        ],
      };
    },
  };

  const result = await sendContentReleaseNotifications({
    db,
    messaging,
    releaseId: "release-1",
    localizedTitle: { en: "Fresh prompts" },
    localizedBody: { en: "Open the app" },
  });

  assert.equal(result.attemptedCount, 1);
  assert.equal(result.failureCount, 1);
  assert.equal(result.prunedCount, 0);
  assert.deepEqual(db.deletedPaths, []);
});

test("sendContentReleaseNotifications does not call messaging when no eligible tokens exist", async () => {
  const db = createFakeNotificationDb([
    {
      id: "disabled-device",
      data: {
        fcmToken: "token-disabled",
        localeCode: "en-US",
        isPushEligible: false,
      },
    },
    {
      id: "empty-token",
      data: {
        fcmToken: "",
        localeCode: "tr-TR",
        isPushEligible: true,
      },
    },
  ]);
  let sendCount = 0;
  const messaging = {
    async sendEachForMulticast() {
      sendCount += 1;
      throw new Error("messaging should not be called");
    },
  };

  const result = await sendContentReleaseNotifications({
    db,
    messaging,
    releaseId: "release-1",
    localizedTitle: { en: "Fresh prompts" },
    localizedBody: { en: "Open the app" },
  });

  assert.deepEqual(result, {
    attemptedCount: 0,
    successCount: 0,
    failureCount: 0,
    prunedCount: 0,
  });
  assert.equal(sendCount, 0);
});

test("sendContentReleaseNotifications chunks multicast sends at Firebase token limits", async () => {
  const devices = Array.from({ length: 501 }, (_, index) => ({
    id: `device-${index}`,
    data: {
      fcmToken: `token-${index}`,
      localeCode: "en-US",
      isPushEligible: true,
    },
  }));
  const db = createFakeNotificationDb(devices);
  const chunkSizes = [];
  const messaging = {
    async sendEachForMulticast(payload) {
      chunkSizes.push(payload.tokens.length);
      return {
        successCount: payload.tokens.length,
        failureCount: 0,
        responses: payload.tokens.map(() => ({ success: true })),
      };
    },
  };

  const result = await sendContentReleaseNotifications({
    db,
    messaging,
    releaseId: "release-1",
    localizedTitle: { en: "Fresh prompts" },
    localizedBody: { en: "Open the app" },
  });

  assert.deepEqual(chunkSizes, [500, 1]);
  assert.equal(result.attemptedCount, 501);
  assert.equal(result.successCount, 501);
  assert.equal(result.failureCount, 0);
  assert.equal(result.prunedCount, 0);
});

test("sendContentReleaseNotifications falls back to English copy when localized copy is missing", async () => {
  const db = createFakeNotificationDb([
    {
      id: "tr-device",
      data: {
        fcmToken: "token-tr",
        localeCode: "tr-TR",
        isPushEligible: true,
      },
    },
  ]);
  let sentPayload;
  const messaging = {
    async sendEachForMulticast(payload) {
      sentPayload = payload;
      return {
        successCount: 1,
        failureCount: 0,
        responses: [{ success: true }],
      };
    },
  };

  await sendContentReleaseNotifications({
    db,
    messaging,
    releaseId: "release-1",
    localizedTitle: { en: "Fresh prompts" },
    localizedBody: { en: "Open the app" },
  });

  assert.equal(sentPayload.notification.title, "Fresh prompts");
  assert.equal(sentPayload.notification.body, "Open the app");
});

test("sendContentReleaseNotifications does not over-report pruned devices when prune commit fails", async () => {
  const db = createFakeNotificationDb([
    {
      id: "invalid-device",
      data: {
        fcmToken: "token-invalid",
        localeCode: "en-US",
        isPushEligible: true,
      },
    },
  ], { failPruneCommit: true });
  const messaging = {
    async sendEachForMulticast(payload) {
      return {
        successCount: 0,
        failureCount: payload.tokens.length,
        responses: [
          {
            success: false,
            error: { code: "messaging/registration-token-not-registered" },
          },
        ],
      };
    },
  };

  const result = await sendContentReleaseNotifications({
    db,
    messaging,
    releaseId: "release-1",
    localizedTitle: { en: "Fresh prompts" },
    localizedBody: { en: "Open the app" },
    logger: { warn: () => {} },
  });

  assert.equal(result.attemptedCount, 1);
  assert.equal(result.failureCount, 1);
  assert.equal(result.prunedCount, 0);
  assert.deepEqual(db.deletedPaths, []);
});

test("sendTestContentReleaseNotification sends only current admin eligible devices", async () => {
  const db = createFakeNotificationDb([
    {
      id: "admin-enabled",
      userId: "admin-1",
      data: {
        fcmToken: "token-admin-enabled",
        localeCode: "en-US",
        isPushEligible: true,
      },
    },
    {
      id: "admin-disabled",
      userId: "admin-1",
      data: {
        fcmToken: "token-admin-disabled",
        localeCode: "en-US",
        isPushEligible: false,
      },
    },
    {
      id: "other-user",
      userId: "user-2",
      data: {
        fcmToken: "token-other-user",
        localeCode: "en-US",
        isPushEligible: true,
      },
    },
  ]);
  const sentPayloads = [];
  const messaging = {
    async sendEachForMulticast(payload) {
      sentPayloads.push(payload);
      return {
        successCount: payload.tokens.length,
        failureCount: 0,
        responses: payload.tokens.map(() => ({ success: true })),
      };
    },
  };

  const result = await sendTestContentReleaseNotification({
    db,
    messaging,
    userId: "admin-1",
    localizedTitle: { en: "Test notification" },
    localizedBody: { en: "This goes only to you." },
  });

  assert.equal(result.attemptedCount, 1);
  assert.equal(result.successCount, 1);
  assert.equal(sentPayloads.length, 1);
  assert.deepEqual(sentPayloads[0].tokens, ["token-admin-enabled"]);
  assert.equal(sentPayloads[0].data, undefined);
});

test("sendTestContentReleaseNotification reports no eligible device without messaging call", async () => {
  const db = createFakeNotificationDb([
    {
      id: "admin-empty-token",
      userId: "admin-1",
      data: {
        fcmToken: "",
        localeCode: "en-US",
        isPushEligible: true,
      },
    },
    {
      id: "admin-disabled",
      userId: "admin-1",
      data: {
        fcmToken: "token-admin-disabled",
        localeCode: "en-US",
        isPushEligible: false,
      },
    },
  ]);
  let sendCount = 0;
  const messaging = {
    async sendEachForMulticast() {
      sendCount += 1;
      throw new Error("messaging should not be called");
    },
  };

  const result = await sendTestContentReleaseNotification({
    db,
    messaging,
    userId: "admin-1",
    localizedTitle: { en: "Test notification" },
    localizedBody: { en: "This goes only to you." },
  });

  assert.deepEqual(result, {
    attemptedCount: 0,
    successCount: 0,
    failureCount: 0,
    prunedCount: 0,
  });
  assert.equal(sendCount, 0);
});

test("sendTestContentReleaseNotification prunes invalid current-admin device tokens", async () => {
  const db = createFakeNotificationDb([
    {
      id: "admin-invalid",
      userId: "admin-1",
      data: {
        fcmToken: "token-admin-invalid",
        localeCode: "en-US",
        isPushEligible: true,
      },
    },
  ]);
  const messaging = {
    async sendEachForMulticast(payload) {
      return {
        successCount: 0,
        failureCount: payload.tokens.length,
        responses: [
          {
            success: false,
            error: { code: "messaging/registration-token-not-registered" },
          },
        ],
      };
    },
  };

  const result = await sendTestContentReleaseNotification({
    db,
    messaging,
    userId: "admin-1",
    localizedTitle: { en: "Test notification" },
    localizedBody: { en: "This goes only to you." },
  });

  assert.equal(result.attemptedCount, 1);
  assert.equal(result.failureCount, 1);
  assert.equal(result.prunedCount, 1);
  assert.deepEqual(db.deletedPaths, ["users/admin-1/notificationDevices/admin-invalid"]);
});

test("sendTestContentReleaseNotificationForRequest rejects unauthenticated callers", async () => {
  await assert.rejects(
    () => sendTestContentReleaseNotificationForRequest({
      request: { data: {} },
      userIsAdmin: async () => true,
      HttpsError: FakeHttpsError,
      sendTestNotification: async () => ({}),
    }),
    (error) => error.code === "unauthenticated"
  );
});

test("sendTestContentReleaseNotificationForRequest rejects non-admin callers", async () => {
  await assert.rejects(
    () => sendTestContentReleaseNotificationForRequest({
      request: {
        auth: { uid: "user-1" },
        data: {
          localizedTitle: { en: "Test" },
          localizedBody: { en: "Body" },
        },
      },
      userIsAdmin: async () => false,
      HttpsError: FakeHttpsError,
      sendTestNotification: async () => ({}),
    }),
    (error) => error.code === "permission-denied"
  );
});

test("sendTestContentReleaseNotificationForRequest validates English title and body", async () => {
  await assert.rejects(
    () => sendTestContentReleaseNotificationForRequest({
      request: {
        auth: { uid: "admin-1" },
        data: {
          localizedTitle: { tr: "Test" },
          localizedBody: { en: "Body" },
        },
      },
      userIsAdmin: async () => true,
      HttpsError: FakeHttpsError,
      sendTestNotification: async () => ({}),
    }),
    (error) => error.code === "invalid-argument"
  );
});

test("sendTestContentReleaseNotificationForRequest sends normalized copy as admin self-test", async () => {
  let receivedPayload;
  const result = await sendTestContentReleaseNotificationForRequest({
    request: {
      auth: { uid: "admin-1" },
      data: {
        localizedTitle: { en: " Test title ", tr: " Deneme " },
        localizedBody: { en: " Test body ", tr: "" },
      },
    },
    userIsAdmin: async (uid) => uid === "admin-1",
    HttpsError: FakeHttpsError,
    sendTestNotification: async (payload) => {
      receivedPayload = payload;
      return {
        attemptedCount: 1,
        successCount: 1,
        failureCount: 0,
        prunedCount: 0,
      };
    },
  });

  assert.deepEqual(receivedPayload, {
    userId: "admin-1",
    localizedTitle: { en: "Test title", tr: "Deneme" },
    localizedBody: { en: "Test body" },
  });
  assert.deepEqual(result, {
    success: true,
    attemptedCount: 1,
    successCount: 1,
    failureCount: 0,
    prunedCount: 0,
  });
});

class FakeHttpsError extends Error {
  constructor(code, message) {
    super(message);
    this.code = code;
  }
}

function createFakeNotificationDb(devices, options = {}) {
  const records = new Map();
  let version = 0;
  for (const { id, userId = "user-1", data, hasVersion = true } of devices) {
    records.set(notificationDevicePath(id, userId), { data: structuredClone(data), version: hasVersion ? ++version : undefined });
  }

  const fakeDb = {
    deletedPaths: [],
    transactionReadCounts: [],
    getDevice(path) {
      return structuredClone(records.get(path)?.data);
    },
    setDevice(path, data, hasVersion = true) {
      records.set(path, { data: structuredClone(data), version: hasVersion ? ++version : undefined });
    },
    removeDevice(path) {
      records.delete(path);
    },
    collection(collectionName) {
      assert.equal(collectionName, "users");
      return {
        doc(userId) {
          return {
            collection(childCollectionName) {
              assert.equal(childCollectionName, "notificationDevices");
              return eligibleDevicesQuery(userId);
            },
          };
        },
      };
    },
    collectionGroup(collectionName) {
      assert.equal(collectionName, "notificationDevices");
      return eligibleDevicesQuery();
    },
    batch() {
      const refs = [];
      return {
        delete(ref) { refs.push(ref); },
        async commit() { commitDeletions(refs); },
      };
    },
    async runTransaction(callback) {
      // Queue writes until commit and retry using fresh snapshots if a read record changed.
      for (let attempt = 1; attempt <= 5; attempt++) {
        const reads = new Map();
        const refs = [];
        const result = await callback({
          async getAll(...references) {
            assert.equal(refs.length, 0, "all reads must precede writes");
            fakeDb.transactionReadCounts.push(references.length);
            return references.map((ref) => {
              const record = records.get(ref.path);
              reads.set(ref.path, record);
              return snapshotFor(ref.path, record);
            });
          },
          delete(ref) {
            assert.ok(reads.has(ref.path), "pruning must read the document in the same transaction");
            refs.push(ref);
          },
        });
        await options.beforeTransactionCommit?.(fakeDb, attempt);
        if ([...reads].some(([path, record]) => records.get(path) !== record)) continue;
        commitDeletions(refs);
        return result;
      }
      throw new Error("fake transaction contention exhausted");
    },
  };

  function commitDeletions(refs) {
    if (options.failPruneCommit) throw new Error("commit failed");
    for (const ref of refs) {
      records.delete(ref.path);
      fakeDb.deletedPaths.push(ref.path);
    }
  }

  function eligibleDevicesQuery(userId) {
    return {
      where(field, operator, value) {
        assert.equal(field, "isPushEligible");
        assert.equal(operator, "==");
        assert.equal(value, true);
        return {
          async get() {
            const docs = [...records]
              .filter(([path, record]) => (userId === undefined || path.startsWith(`users/${userId}/`))
                && record.data.isPushEligible === true)
              .map(([path, record]) => snapshotFor(path, record));
            return { empty: docs.length === 0, docs };
          },
        };
      },
    };
  }

  return fakeDb;
}

function snapshotFor(path, record) {
  return {
    exists: record !== undefined,
    data: () => structuredClone(record?.data),
    ref: { path },
    updateTime: record?.version === undefined ? undefined : new Timestamp(1, record.version),
  };
}

function notificationDevicePath(id, userId = "user-1") {
  return `users/${userId}/notificationDevices/${id}`;
}

function eligibleDevice(id, overrides = {}) {
  return {
    id,
    data: {
      fcmToken: `token-${id}`,
      localeCode: "en-US",
      isPushEligible: true,
      contentUpdatesEnabled: true,
      lastRegisteredAt: "previous",
      ...overrides,
    },
  };
}

function invalidTokenResult(tokens) {
  return {
    successCount: 0,
    failureCount: tokens.length,
    responses: tokens.map(() => ({
      success: false,
      error: { code: "messaging/registration-token-not-registered" },
    })),
  };
}

function sendRelease(db, messaging) {
  return sendContentReleaseNotifications({
    db,
    messaging,
    releaseId: "release-1",
    localizedTitle: { en: "Fresh prompts" },
    localizedBody: { en: "Open the app" },
  });
}

for (const [name, update, hasCurrentVersion] of [
  ["a replacement token", { fcmToken: "replacement-token" }, true],
  ["a same-token refresh", { lastRegisteredAt: "refreshed" }, true],
  ["an opt-out", { isPushEligible: false, contentUpdatesEnabled: false }, true],
  ["a current record without version metadata", {}, false],
]) {
  test(`a stale invalid-token response keeps ${name} during a release broadcast`, async () => {
    const device = eligibleDevice("racing");
    const path = notificationDevicePath(device.id);
    const next = { ...device.data, ...update };
    const db = createFakeNotificationDb([device]);

    const result = await sendRelease(db, {
      async sendEachForMulticast({ tokens }) {
        assert.deepEqual(tokens, [device.data.fcmToken]);
        db.setDevice(path, next, hasCurrentVersion);
        return invalidTokenResult(tokens);
      },
    });

    assert.deepEqual(db.getDevice(path), next, "the newer registration must remain intact");
    assert.deepEqual(result, { attemptedCount: 1, successCount: 0, failureCount: 1, prunedCount: 0 });
    assert.deepEqual(db.deletedPaths, []);
  });
}

test("a stale invalid-token response does not count a device already gone", async () => {
  const device = eligibleDevice("gone");
  const path = notificationDevicePath(device.id);
  const db = createFakeNotificationDb([device, eligibleDevice("unchanged")]);

  const result = await sendRelease(db, {
    async sendEachForMulticast({ tokens }) {
      assert.deepEqual(tokens, ["token-gone", "token-unchanged"]);
      db.removeDevice(path);
      return invalidTokenResult(tokens);
    },
  });

  assert.deepEqual(result, { attemptedCount: 2, successCount: 0, failureCount: 2, prunedCount: 1 });
  assert.deepEqual(db.deletedPaths, [notificationDevicePath("unchanged")]);
  assert.equal(db.getDevice(path), undefined);
});

test("a stale invalid-token response does not prune a send snapshot without version metadata", async () => {
  const device = { ...eligibleDevice("unknown-version"), hasVersion: false };
  const db = createFakeNotificationDb([device]);

  const result = await sendRelease(db, {
    async sendEachForMulticast({ tokens }) { return invalidTokenResult(tokens); },
  });

  assert.deepEqual(db.getDevice(notificationDevicePath(device.id)), device.data);
  assert.equal(result.prunedCount, 0);
});

test("a stale invalid-token response keeps a new registration during the admin self-test", async () => {
  const device = { ...eligibleDevice("admin-racing"), userId: "admin-1" };
  const path = notificationDevicePath(device.id, device.userId);
  const other = eligibleDevice("not-admin");
  const db = createFakeNotificationDb([device, other]);
  const next = { ...device.data, fcmToken: "replacement-token" };

  const result = await sendTestContentReleaseNotificationForRequest({
    request: {
      auth: { uid: device.userId },
      data: { localizedTitle: { en: "Test" }, localizedBody: { en: "Admin only" } },
    },
    userIsAdmin: async (uid) => uid === device.userId,
    HttpsError: FakeHttpsError,
    sendTestNotification: (options) => sendTestContentReleaseNotification({
      ...options,
      db,
      messaging: {
        async sendEachForMulticast({ tokens }) {
          assert.deepEqual(tokens, [device.data.fcmToken]);
          db.setDevice(path, next);
          return invalidTokenResult(tokens);
        },
      },
    }),
  });

  assert.deepEqual(db.getDevice(path), next);
  assert.deepEqual(db.getDevice(notificationDevicePath(other.id)), other.data);
  assert.deepEqual(result, { success: true, attemptedCount: 1, successCount: 0, failureCount: 1, prunedCount: 0 });
});

test("a prune transaction retries a concurrent refresh, without resending or overcounting", async () => {
  const refreshed = eligibleDevice("retry");
  const unchanged = eligibleDevice("unchanged");
  const path = notificationDevicePath(refreshed.id);
  const next = { ...refreshed.data, lastRegisteredAt: "refreshed" };
  const db = createFakeNotificationDb([refreshed, unchanged], {
    beforeTransactionCommit(fakeDb, attempt) {
      if (attempt === 1) fakeDb.setDevice(path, next);
    },
  });
  let sends = 0;

  const result = await sendRelease(db, {
    async sendEachForMulticast({ tokens }) {
      sends++;
      return invalidTokenResult(tokens);
    },
  });

  assert.equal(sends, 1);
  assert.deepEqual(db.transactionReadCounts, [2, 2], "contention should cause one fresh read");
  assert.deepEqual(db.getDevice(path), next);
  assert.deepEqual(db.deletedPaths, [notificationDevicePath(unchanged.id)]);
  assert.equal(result.prunedCount, 1);
});

test("invalid device pruning stays within the 450-document transaction limit", async () => {
  const devices = Array.from({ length: 501 }, (_, index) => eligibleDevice(`limit-${index}`));
  const db = createFakeNotificationDb(devices);
  const sendSizes = [];
  const result = await sendRelease(db, {
    async sendEachForMulticast({ tokens }) {
      sendSizes.push(tokens.length);
      return invalidTokenResult(tokens);
    },
  });

  assert.deepEqual(sendSizes, [500, 1]);
  assert.deepEqual(db.transactionReadCounts.sort((a, b) => b - a), [450, 50, 1]);
  assert.equal(result.prunedCount, 501);
  assert.equal(new Set(db.deletedPaths).size, 501);
});
