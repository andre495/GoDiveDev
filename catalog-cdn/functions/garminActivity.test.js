const assert = require("assert");
const {
  isDiveOrSnorkelActivityType,
  parseGarminUserId,
  allowedCallbackURL,
  backfillURL,
  backfillWindow,
  isFitFile,
  processGarminNotification,
  finishGarminSignIn,
  normalizeHistoryImport,
  catalogItemFromSummary,
  shouldCatalogHistorySummary,
  historyWindows,
  selectedSummaryIds,
  requestHistoryBackfill,
  activityPingWindow,
  requestActivityPing,
} = require("./garminActivity");

assert.strictEqual(isDiveOrSnorkelActivityType("DIVING"), true);
assert.strictEqual(isDiveOrSnorkelActivityType("open-water swimming"), true);
assert.strictEqual(isDiveOrSnorkelActivityType("RUNNING"), false);
assert.strictEqual(isDiveOrSnorkelActivityType(""), false);

assert.strictEqual(parseGarminUserId({ userId: "d3315b1072421d0dd7c8f6b8e1de4df8" }).length, 32);
assert.strictEqual(parseGarminUserId({ userId: "short" }), null);
assert.strictEqual(parseGarminUserId({ userId: "../etc" }), null);

const callback = "https://apis.garmin.com/wellness-api/rest/activityFile?id=11607627";
assert.strictEqual(allowedCallbackURL(callback), callback);
assert.strictEqual(allowedCallbackURL("https://evil.example/wellness-api/rest/activityFile?id=1"), null);
assert.strictEqual(allowedCallbackURL("http://apis.garmin.com/wellness-api/rest/activityFile?id=1"), null);

const window = backfillWindow(1_700_000_000_000);
assert.ok(backfillURL("activityFiles", window.start, window.end).includes("summaryStartTimeInSeconds="));
assert.strictEqual(backfillURL("sleeps", window.start, window.end), null);
assert.strictEqual(backfillURL("activityFiles", window.end, window.start), null);

const fit = Buffer.alloc(16);
fit.write(".FIT", 8, "ascii");
assert.strictEqual(isFitFile(fit), true);
assert.strictEqual(isFitFile(Buffer.from("not a fit file!!!!")), false);

function fitResponse() {
  const bytes = Uint8Array.from(fit);
  return {
    ok: true,
    status: 200,
    headers: { get: () => "application/octet-stream" },
    arrayBuffer: async () => bytes.buffer,
    json: async () => ({}),
  };
}

async function runPing() {
  const saved = [];
  const deleted = [];
  const fetches = [];
  const result = await processGarminNotification({
    nowMs: 1_700_000_000_000,
    clientId: "client-id-value",
    clientSecret: "client-secret",
    body: {
      activityFiles: [
        {
          userId: "d3315b1072421d0dd7c8f6b8e1de4df8",
          summaryId: "11607627",
          activityType: "DIVING",
          deviceName: "Descent Mk3",
          callbackURL: callback,
          startTimeInSeconds: 1700000000,
        },
        {
          userId: "d3315b1072421d0dd7c8f6b8e1de4df8",
          summaryId: "999",
          activityType: "RUNNING",
          callbackURL: "https://apis.garmin.com/wellness-api/rest/activityFile?id=999",
        },
        {
          userId: "d3315b1072421d0dd7c8f6b8e1de4df8",
          summaryId: "11607628",
          activityType: "DIVING",
          callbackURL: "https://evil.example/activityFile?id=11607628",
        },
      ],
      deregistrations: [{ userId: "aaaaaaaaaaaaaaaa" }],
    },
    fetchImpl: async (url, init) => {
      fetches.push({ url, auth: init.headers && init.headers.Authorization });
      return fitResponse();
    },
    lookupUser: async (userId) => (userId.startsWith("d3315") || userId.startsWith("aaaa") ? "firebaseUid12345678" : null),
    loadConnection: async () => ({
      accessToken: "access-token",
      refreshToken: "refresh-token",
      accessExpiresAtMs: 1_700_000_000_000 + 60 * 60 * 1000,
      garminUserId: "d3315b1072421d0dd7c8f6b8e1de4df8",
    }),
    saveConnection: async () => {},
    deleteConnection: async (uid, userId) => {
      deleted.push({ uid, userId });
    },
    saveFit: async (file) => {
      saved.push(file);
    },
  });
  assert.strictEqual(saved.length, 1);
  assert.strictEqual(saved[0].objectName, "11607627");
  assert.strictEqual(saved[0].deviceName, "Descent Mk3");
  assert.strictEqual(saved[0].firebaseUid, "firebaseUid12345678");
  assert.ok(isFitFile(saved[0].bytes));
  assert.strictEqual(fetches.length, 1);
  assert.ok(fetches[0].url.includes("apis.garmin.com"));
  assert.strictEqual(fetches[0].auth, "Bearer access-token");
  assert.deepStrictEqual(deleted, [{ uid: "firebaseUid12345678", userId: "aaaaaaaaaaaaaaaa" }]);
  assert.strictEqual(result.stored, 1);
}

async function runRefresh() {
  const calls = [];
  let current = {
    accessToken: "old-access",
    refreshToken: "old-refresh-token",
    accessExpiresAtMs: 1,
    garminUserId: "d3315b1072421d0dd7c8f6b8e1de4df8",
  };
  await processGarminNotification({
    nowMs: 1_700_000_000_000,
    clientId: "client-id-value",
    clientSecret: "client-secret",
    body: {
      activityFiles: [
        {
          userId: "d3315b1072421d0dd7c8f6b8e1de4df8",
          summaryId: "11607627",
          activityType: "SNORKELING",
          callbackURL: callback,
        },
      ],
    },
    fetchImpl: async (url, init) => {
      calls.push(String(url));
      if (String(url).includes("/oauth/token")) {
        assert.ok(String(init.body).includes("grant_type=refresh_token"));
        assert.ok(!String(init.body).includes("old-access"));
        return {
          ok: true,
          status: 200,
          json: async () => ({
            access_token: "new-access",
            refresh_token: "new-refresh",
            expires_in: 86400,
            token_type: "bearer",
          }),
        };
      }
      assert.strictEqual(init.headers.Authorization, "Bearer new-access");
      return fitResponse();
    },
    lookupUser: async () => "firebaseUid12345678",
    loadConnection: async () => current,
    saveConnection: async (_uid, next) => {
      current = next;
    },
    deleteConnection: async () => {},
    saveFit: async () => {},
  });
  assert.ok(calls[0].includes("/oauth/token"));
  assert.strictEqual(current.accessToken, "new-access");
  assert.strictEqual(current.refreshToken, "new-refresh");
  assert.strictEqual(current.garminUserId, "d3315b1072421d0dd7c8f6b8e1de4df8");
}

async function runSignIn() {
  let backfillCalls = 0;
  const finished = await finishGarminSignIn({
    nowMs: 1_700_000_000_000,
    tokens: {
      access_token: "access-token",
      refresh_token: "refresh-token",
      expires_in: 86400,
      token_type: "bearer",
    },
    fetchImpl: async (url) => {
      const text = String(url);
      if (text.endsWith("/user/id")) {
        return { ok: true, status: 200, json: async () => ({ userId: "d3315b1072421d0dd7c8f6b8e1de4df8" }) };
      }
      backfillCalls += 1;
      return { ok: true, status: 202, json: async () => ({}) };
    },
  });
  assert.strictEqual(finished.ok, true);
  assert.strictEqual(finished.record.garminUserId, "d3315b1072421d0dd7c8f6b8e1de4df8");
  assert.strictEqual(finished.record.accessToken, "access-token");
  assert.strictEqual(finished.backfill, undefined);
  assert.strictEqual(backfillCalls, 0);
}

async function runHistoryChoice() {
  assert.strictEqual(normalizeHistoryImport("all"), "all");
  assert.strictEqual(normalizeHistoryImport("choose"), "choose");
  assert.strictEqual(normalizeHistoryImport("none"), "none");
  assert.strictEqual(normalizeHistoryImport("everything"), null);

  const end = 1_700_000_000;
  const windows = historyWindows(end, 2);
  assert.strictEqual(windows.length, 2);
  assert.strictEqual(windows[0].end - windows[0].start, 30 * 24 * 60 * 60);
  assert.strictEqual(windows[1].end, windows[0].start);

  const catalog = catalogItemFromSummary({
    summaryId: "dive-11607627",
    activityType: "DIVING",
    activityName: "Blue hole",
    deviceName: "Descent Mk3i",
    startTimeInSeconds: end - 100,
  });
  assert.strictEqual(catalog.summaryId, "dive-11607627");
  assert.strictEqual(catalogItemFromSummary({ summaryId: "x", activityType: "RUNNING", startTimeInSeconds: end }), null);
  assert.deepStrictEqual(selectedSummaryIds(["dive-11607627", "bad id", "dive-11607627", "ab"]), ["dive-11607627"]);

  const record = { historyImport: "choose", historyBeforeSeconds: end };
  assert.strictEqual(shouldCatalogHistorySummary(record, { startTimeInSeconds: end - 10 }), true);
  assert.strictEqual(shouldCatalogHistorySummary(record, { startTimeInSeconds: end + 10 }), false);
  assert.strictEqual(shouldCatalogHistorySummary({ historyImport: "all", historyBeforeSeconds: end }, { startTimeInSeconds: end - 10 }), false);

  const calls = [];
  const choose = await requestHistoryBackfill({
    accessToken: "access-token",
    fetchImpl: async (url) => {
      calls.push(String(url));
      return { status: 202 };
    },
    mode: "choose",
    endSeconds: end,
    chunks: 1,
  });
  assert.strictEqual(choose.done, false);
  assert.strictEqual(calls.length, 1);
  assert.ok(calls[0].includes("/backfill/activities"));
  assert.ok(!calls[0].includes("/backfill/activityFiles"));
  assert.ok(!calls[0].includes("access-token"));

  const none = await requestHistoryBackfill({
    accessToken: "access-token",
    fetchImpl: async () => {
      throw new Error("none should not request");
    },
    mode: "none",
    endSeconds: end,
    chunks: 1,
  });
  assert.strictEqual(none.done, true);
  assert.deepStrictEqual(none.statuses, []);
}

async function runActivityCheck() {
  const now = 1_700_000_000;
  assert.strictEqual(activityPingWindow(null, now), null);
  assert.strictEqual(activityPingWindow(now, now), null);
  const window = activityPingWindow(now - 3600, now);
  assert.strictEqual(window.start, now - 3600);
  assert.strictEqual(window.end, now);
  const capped = activityPingWindow(now - 40 * 24 * 60 * 60, now);
  assert.strictEqual(capped.end - capped.start, 30 * 24 * 60 * 60);

  const calls = [];
  const first = await requestActivityPing({
    accessToken: "access-token",
    fetchImpl: async () => {
      throw new Error("first check should not request history");
    },
    cursorSeconds: null,
    nowSeconds: now,
  });
  assert.strictEqual(first.requested, false);
  assert.strictEqual(first.cursorEnd, now);

  const next = await requestActivityPing({
    accessToken: "access-token",
    fetchImpl: async (url) => {
      calls.push(String(url));
      return { status: 202 };
    },
    cursorSeconds: now - 3600,
    nowSeconds: now,
  });
  assert.strictEqual(next.requested, true);
  assert.strictEqual(next.cursorEnd, now);
  assert.strictEqual(calls.length, 2);
  assert.ok(calls[0].includes("/backfill/activityFiles"));
  assert.ok(calls[1].includes("/backfill/activities"));
  assert.ok(!calls[0].includes("access-token"));
}

Promise.all([runPing(), runRefresh(), runSignIn(), runHistoryChoice(), runActivityCheck()])
  .then(() => console.log("garminActivity.test.js OK"))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
