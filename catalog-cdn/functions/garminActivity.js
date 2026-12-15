/**
 * Garmin Activity API notifications.
 * Pings carry a callback URL. We download the FIT file and stage it briefly.
 * Callback URLs can embed one-time tokens, so they are never logged or stored.
 */

const {
  connectionRecordFromTokens,
  refreshAccessToken,
} = require("./garminOAuth");

const USER_ID_URL = "https://apis.garmin.com/wellness-api/rest/user/id";
const BACKFILL_SECONDS = 30 * 24 * 60 * 60;
const INBOX_TTL_MS = 7 * 24 * 60 * 60 * 1000;
const MAX_FIT_BYTES = 8 * 1024 * 1024;
const MAX_FILES = 20;

const ALLOWED_ACTIVITY_TYPES = new Set([
  "DIVING",
  "SNORKELING",
  "OPEN_WATER_SWIMMING",
  "APNEA_DIVING",
  "MULTI_SPORT",
]);

function isDiveOrSnorkelActivityType(value) {
  if (typeof value !== "string") return false;
  const normalized = value.trim().toUpperCase().replace(/[\s-]+/g, "_");
  if (!normalized) return false;
  if (ALLOWED_ACTIVITY_TYPES.has(normalized)) return true;
  return normalized.includes("DIVE") || normalized.includes("SNORKEL");
}

function parseGarminUserId(body) {
  const userId = body && typeof body.userId === "string" ? body.userId : "";
  if (!/^[A-Za-z0-9-]{8,80}$/.test(userId)) return null;
  return userId;
}

function parseGarminNotification(body) {
  const empty = { files: [], summaries: [], deregistrations: [] };
  if (!body || typeof body !== "object" || Array.isArray(body)) return empty;
  return {
    files: Array.isArray(body.activityFiles) ? body.activityFiles : [],
    summaries: Array.isArray(body.activities) ? body.activities : [],
    deregistrations: Array.isArray(body.deregistrations) ? body.deregistrations : [],
  };
}

function allowedCallbackURL(raw) {
  if (typeof raw !== "string" || raw.length > 2000) return null;
  let url;
  try {
    url = new URL(raw);
  } catch {
    return null;
  }
  if (url.protocol !== "https:") return null;
  if (url.hostname !== "apis.garmin.com") return null;
  if (!url.pathname.startsWith("/wellness-api/rest/")) return null;
  if (url.username || url.password) return null;
  return url.toString();
}

function activityFileURL(summaryId) {
  if (typeof summaryId !== "string" || !/^[A-Za-z0-9_-]{1,80}$/.test(summaryId)) return null;
  return `https://apis.garmin.com/wellness-api/rest/activityFile?id=${encodeURIComponent(summaryId)}`;
}

function stagingObjectName(summaryId) {
  if (typeof summaryId !== "string") return null;
  const cleaned = summaryId.replace(/[^A-Za-z0-9_-]/g, "").slice(0, 80);
  if (cleaned.length < 4) return null;
  return cleaned;
}

function backfillURL(type, startSeconds, endSeconds) {
  if (type !== "activityFiles" && type !== "activities") return null;
  if (!Number.isInteger(startSeconds) || !Number.isInteger(endSeconds)) return null;
  if (endSeconds <= startSeconds) return null;
  if (endSeconds - startSeconds > BACKFILL_SECONDS) return null;
  return `https://apis.garmin.com/wellness-api/rest/backfill/${type}?summaryStartTimeInSeconds=${startSeconds}&summaryEndTimeInSeconds=${endSeconds}`;
}

function backfillWindow(nowMs) {
  const end = Math.floor(nowMs / 1000);
  return { start: end - BACKFILL_SECONDS, end };
}

function isFitFile(bytes) {
  if (!Buffer.isBuffer(bytes)) return false;
  if (bytes.length < 14 || bytes.length > MAX_FIT_BYTES) return false;
  return bytes[8] === 0x2e && bytes[9] === 0x46 && bytes[10] === 0x49 && bytes[11] === 0x54;
}

function cleanDeviceName(value) {
  if (typeof value !== "string") return null;
  const cleaned = value.replace(/[\u0000-\u001f]/g, "").trim().slice(0, 80);
  return cleaned.length ? cleaned : null;
}

function finiteInt(value) {
  const number = Number(value);
  if (!Number.isFinite(number)) return null;
  return Math.trunc(number);
}

function accessTokenIsCurrent(record, nowMs) {
  if (!record || typeof record.accessToken !== "string" || record.accessToken.length < 8) return false;
  if (typeof record.accessExpiresAtMs !== "number") return true;
  return record.accessExpiresAtMs > nowMs + 60 * 1000;
}

function interpretDownload(bytes, contentType) {
  const type = String(contentType || "").toLowerCase();
  const looksJson = type.includes("json") || (bytes.length > 0 && (bytes[0] === 0x7b || bytes[0] === 0x5b));
  if (looksJson) {
    try {
      return { kind: "json", value: JSON.parse(bytes.toString("utf8")) };
    } catch {
      return { kind: "reject" };
    }
  }
  if (isFitFile(bytes)) return { kind: "fit", bytes };
  return { kind: "reject" };
}

function summariesFromJson(value) {
  if (Array.isArray(value)) return value.filter((item) => item && typeof item === "object");
  if (value && Array.isArray(value.activities)) return value.activities;
  return [];
}

async function downloadGarmin(url, accessToken, fetchImpl) {
  const response = await fetchImpl(url, {
    method: "GET",
    redirect: "manual",
    headers: {
      Authorization: `Bearer ${accessToken}`,
      Accept: "application/octet-stream, application/json",
    },
  });
  const status = response.status;
  if (status >= 300 && status < 400) return { status, kind: "reject" };
  if (!response.ok) return { status, kind: "reject" };
  const bytes = Buffer.from(await response.arrayBuffer());
  if (bytes.length > MAX_FIT_BYTES) return { status: 413, kind: "reject" };
  const contentType = response.headers && response.headers.get ? response.headers.get("content-type") : "";
  return { status, ...interpretDownload(bytes, contentType) };
}

async function refreshedRecord(record, firebaseUid, deps) {
  const refreshed = await refreshAccessToken({
    fetchImpl: deps.fetchImpl,
    clientId: deps.clientId,
    clientSecret: deps.clientSecret,
    refreshToken: record.refreshToken,
  });
  if (!refreshed.ok) return null;
  const next = connectionRecordFromTokens(refreshed.tokens, deps.nowMs);
  next.garminUserId = record.garminUserId;
  await deps.saveConnection(firebaseUid, next);
  return next;
}

function summaryIdFromCallback(callback) {
  try {
    return new URL(callback).searchParams.get("id") || "";
  } catch {
    return "";
  }
}

function fileJobFromItem(item, { allowSummaryWithoutCallback }) {
  if (!item || typeof item !== "object") return null;
  if (!isDiveOrSnorkelActivityType(item.activityType)) return null;
  const userId = parseGarminUserId(item);
  const callback = item.callbackURL
    ? allowedCallbackURL(item.callbackURL)
    : allowSummaryWithoutCallback
      ? activityFileURL(item.summaryId)
      : null;
  const summarySource = typeof item.summaryId === "string" && item.summaryId
    ? item.summaryId
    : summaryIdFromCallback(callback || "");
  const objectName = stagingObjectName(summarySource);
  if (!userId || !objectName || !callback) return null;
  return {
    userId,
    callback,
    objectName,
    activityType: String(item.activityType).trim().slice(0, 80),
    deviceName: cleanDeviceName(item.deviceName),
    startTimeInSeconds: finiteInt(item.startTimeInSeconds),
  };
}

async function storeFitDownload(job, downloaded, firebaseUid, deps) {
  if (downloaded.kind !== "fit") return false;
  await deps.saveFit({
    firebaseUid,
    objectName: job.objectName,
    bytes: downloaded.bytes,
    activityType: job.activityType,
    deviceName: job.deviceName,
    startTimeInSeconds: job.startTimeInSeconds,
    expiresAtMs: deps.nowMs + INBOX_TTL_MS,
  });
  return true;
}

async function processGarminNotification(deps) {
  const parsed = parseGarminNotification(deps.body);
  let received = 0;
  let stored = 0;
  let skipped = 0;

  for (const item of parsed.deregistrations) {
    const userId = parseGarminUserId(item);
    if (!userId) {
      skipped += 1;
      continue;
    }
    received += 1;
    const firebaseUid = await deps.lookupUser(userId);
    if (!firebaseUid) continue;
    await deps.deleteConnection(firebaseUid, userId);
  }

  const jobs = [];
  for (const item of parsed.files) {
    const job = fileJobFromItem(item, { allowSummaryWithoutCallback: false });
    if (job) jobs.push(job);
    else skipped += 1;
  }
  for (const item of parsed.summaries) {
    const userId = parseGarminUserId(item);
    const firebaseUid = userId ? await deps.lookupUser(userId) : null;
    const record = firebaseUid ? await deps.loadConnection(firebaseUid) : null;
    if (firebaseUid && shouldCatalogHistorySummary(record, item) && deps.saveCatalog) {
      const catalog = catalogItemFromSummary(item);
      if (catalog) {
        received += 1;
        await deps.saveCatalog({ firebaseUid, ...catalog });
        continue;
      }
    }
    const job = fileJobFromItem(item, { allowSummaryWithoutCallback: true });
    if (job) jobs.push(job);
    else skipped += 1;
  }
  const limited = jobs.slice(0, MAX_FILES);
  skipped += jobs.length - limited.length;

  for (const job of limited) {
    received += 1;
    const firebaseUid = await deps.lookupUser(job.userId);
    if (!firebaseUid) {
      skipped += 1;
      continue;
    }
    let record = await deps.loadConnection(firebaseUid);
    if (!record) {
      skipped += 1;
      continue;
    }
    if (!accessTokenIsCurrent(record, deps.nowMs)) {
      record = await refreshedRecord(record, firebaseUid, deps);
      if (!record) {
        skipped += 1;
        continue;
      }
    }
    let downloaded = await downloadGarmin(job.callback, record.accessToken, deps.fetchImpl);
    if (downloaded.status === 401) {
      record = await refreshedRecord(record, firebaseUid, deps);
      if (!record) {
        skipped += 1;
        continue;
      }
      downloaded = await downloadGarmin(job.callback, record.accessToken, deps.fetchImpl);
    }
    if (await storeFitDownload(job, downloaded, firebaseUid, deps)) {
      stored += 1;
      continue;
    }
    if (downloaded.kind === "json") {
      const nested = summariesFromJson(downloaded.value);
      for (const summary of nested) {
        const nestedJob = fileJobFromItem(
          { ...summary, userId: job.userId },
          { allowSummaryWithoutCallback: true }
        );
        if (!nestedJob || nestedJob.objectName === job.objectName && nestedJob.callback === job.callback) {
          continue;
        }
        const file = await downloadGarmin(nestedJob.callback, record.accessToken, deps.fetchImpl);
        if (await storeFitDownload(nestedJob, file, firebaseUid, deps)) stored += 1;
      }
      continue;
    }
    skipped += 1;
  }

  return { received, stored, skipped };
}

async function fetchGarminUserId({ accessToken, fetchImpl }) {
  const response = await fetchImpl(USER_ID_URL, {
    method: "GET",
    redirect: "manual",
    headers: { Authorization: `Bearer ${accessToken}`, Accept: "application/json" },
  });
  if (!response.ok) return { userId: null, status: response.status };
  const body = await response.json();
  return { userId: parseGarminUserId(body), status: response.status };
}

async function requestActivityBackfill({ accessToken, nowMs, fetchImpl }) {
  const window = backfillWindow(nowMs);
  const statuses = {};
  for (const type of ["activityFiles", "activities"]) {
    const url = backfillURL(type, window.start, window.end);
    const response = await fetchImpl(url, {
      method: "GET",
      redirect: "manual",
      headers: { Authorization: `Bearer ${accessToken}` },
    });
    statuses[type] = response.status;
  }
  return statuses;
}

async function finishGarminSignIn({ tokens, fetchImpl, nowMs }) {
  const record = connectionRecordFromTokens(tokens, nowMs);
  const user = await fetchGarminUserId({ accessToken: record.accessToken, fetchImpl });
  if (!user.userId) return { ok: false, status: user.status };
  record.garminUserId = user.userId;
  return { ok: true, record };
}

const HISTORY_MAX_CHUNKS = 120;
const HISTORY_CHUNKS_PER_RUN = 4;

function cleanLabel(value, max) {
  if (typeof value !== "string") return null;
  const cleaned = value.replace(/[\u0000-\u001f]/g, "").trim().slice(0, max);
  return cleaned.length ? cleaned : null;
}

function normalizeHistoryImport(value) {
  if (value === "all" || value === "choose" || value === "none") return value;
  return null;
}

function catalogItemFromSummary(item) {
  if (!item || typeof item !== "object") return null;
  if (!isDiveOrSnorkelActivityType(item.activityType)) return null;
  const summaryId = stagingObjectName(typeof item.summaryId === "string" ? item.summaryId : "");
  const startTimeInSeconds = finiteInt(item.startTimeInSeconds);
  if (!summaryId || startTimeInSeconds == null || startTimeInSeconds <= 0) return null;
  return {
    summaryId,
    activityType: String(item.activityType).trim().slice(0, 80),
    activityName: cleanLabel(item.activityName, 120),
    deviceName: cleanDeviceName(item.deviceName),
    startTimeInSeconds,
  };
}

function shouldCatalogHistorySummary(record, item) {
  if (!record || record.historyImport !== "choose") return false;
  const cutoff = finiteInt(record.historyBeforeSeconds);
  const start = finiteInt(item && item.startTimeInSeconds);
  if (cutoff == null || start == null) return false;
  return start < cutoff;
}

function historyWindows(endSeconds, count) {
  if (!Number.isInteger(endSeconds) || !Number.isInteger(count) || count < 1) return [];
  const windows = [];
  let end = endSeconds;
  for (let index = 0; index < count; index += 1) {
    const start = end - BACKFILL_SECONDS;
    if (start < 0) break;
    windows.push({ start, end });
    end = start;
  }
  return windows;
}

function historyFloorSeconds(nowSeconds) {
  if (!Number.isInteger(nowSeconds)) return null;
  return nowSeconds - HISTORY_MAX_CHUNKS * BACKFILL_SECONDS;
}

/** Activities since the last check. The first check only marks "now" and does not pull history. */
function activityPingWindow(cursorSeconds, nowSeconds) {
  if (!Number.isInteger(nowSeconds) || nowSeconds <= 0) return null;
  const hasCursor = Number.isInteger(cursorSeconds) && cursorSeconds > 0;
  if (!hasCursor || nowSeconds <= cursorSeconds) return null;
  const end = Math.min(nowSeconds, cursorSeconds + BACKFILL_SECONDS);
  if (end <= cursorSeconds) return null;
  return { start: cursorSeconds, end };
}

async function requestActivityPing({ accessToken, fetchImpl, cursorSeconds, nowSeconds }) {
  const window = activityPingWindow(cursorSeconds, nowSeconds);
  const fallbackCursor = Number.isInteger(cursorSeconds) && cursorSeconds > 0 ? cursorSeconds : nowSeconds;
  if (!window) {
    return { requested: false, cursorEnd: fallbackCursor, statuses: [] };
  }
  const statuses = [];
  for (const type of ["activityFiles", "activities"]) {
    const url = backfillURL(type, window.start, window.end);
    const response = await fetchImpl(url, {
      method: "GET",
      redirect: "manual",
      headers: { Authorization: `Bearer ${accessToken}` },
    });
    statuses.push(response.status);
    if (response.status === 409) {
      return { requested: false, cursorEnd: cursorSeconds, statuses };
    }
    if (response.status !== 200 && response.status !== 202) {
      return { requested: false, cursorEnd: cursorSeconds, statuses };
    }
  }
  return { requested: true, cursorEnd: window.end, statuses };
}

async function runActivityPing({ record, firebaseUid, deps }) {
  let current = record;
  if (!current) return { ok: false, requested: false };
  if (!accessTokenIsCurrent(current, deps.nowMs)) {
    current = await refreshedRecord(current, firebaseUid, deps);
    if (!current) return { ok: false, requested: false };
  }
  const nowSeconds = Math.floor(deps.nowMs / 1000);
  const result = await requestActivityPing({
    accessToken: current.accessToken,
    fetchImpl: deps.fetchImpl,
    cursorSeconds: finiteInt(current.activityPingCursorSeconds),
    nowSeconds,
  });
  if (Number.isInteger(result.cursorEnd) && result.cursorEnd > 0) {
    current.activityPingCursorSeconds = result.cursorEnd;
    await deps.saveConnection(firebaseUid, current);
  }
  return { ok: true, requested: result.requested === true };
}

function selectedSummaryIds(value) {
  if (!Array.isArray(value)) return [];
  const ids = [];
  const pattern = /^[A-Za-z0-9_-]{4,80}$/;
  for (const item of value) {
    if (typeof item !== "string" || !pattern.test(item) || ids.includes(item)) continue;
    ids.push(item);
    if (ids.length === 40) break;
  }
  return ids;
}

async function requestHistoryBackfill({ accessToken, fetchImpl, mode, endSeconds, chunks }) {
  const choice = normalizeHistoryImport(mode);
  const types = choice === "all"
    ? ["activityFiles", "activities"]
    : choice === "choose"
      ? ["activities"]
      : [];
  const windows = historyWindows(endSeconds, chunks || HISTORY_CHUNKS_PER_RUN);
  if (!types.length || !windows.length) {
    return { statuses: [], nextEnd: endSeconds, done: true };
  }
  const statuses = [];
  for (const window of windows) {
    for (const type of types) {
      const url = backfillURL(type, window.start, window.end);
      const response = await fetchImpl(url, {
        method: "GET",
        redirect: "manual",
        headers: { Authorization: `Bearer ${accessToken}` },
      });
      statuses.push(response.status);
      if (response.status === 409) {
        return { statuses, nextEnd: window.end, done: false };
      }
      if (response.status !== 200 && response.status !== 202) {
        return { statuses, nextEnd: window.start, done: true };
      }
    }
  }
  return { statuses, nextEnd: windows[windows.length - 1].start, done: false };
}

async function runHistoryBackfill({ record, firebaseUid, mode, endSeconds, chunks, deps }) {
  let current = record;
  if (!accessTokenIsCurrent(current, deps.nowMs)) {
    current = await refreshedRecord(current, firebaseUid, deps);
    if (!current) return { ok: false, done: true, nextEnd: endSeconds, statuses: [] };
  }
  const result = await requestHistoryBackfill({
    accessToken: current.accessToken,
    fetchImpl: deps.fetchImpl,
    mode,
    endSeconds,
    chunks,
  });
  return { ok: true, ...result };
}

async function stageSelectedGarminActivities(deps) {
  const ids = selectedSummaryIds(deps.summaryIds);
  let staged = 0;
  let record = await deps.loadConnection(deps.firebaseUid);
  if (!record) return { staged };
  for (const summaryId of ids) {
    const item = await deps.loadCatalog(deps.firebaseUid, summaryId);
    if (!item || !isDiveOrSnorkelActivityType(item.activityType)) continue;
    if (!accessTokenIsCurrent(record, deps.nowMs)) {
      record = await refreshedRecord(record, deps.firebaseUid, deps);
      if (!record) break;
    }
    const callback = activityFileURL(summaryId);
    if (!callback) continue;
    let downloaded = await downloadGarmin(callback, record.accessToken, deps.fetchImpl);
    if (downloaded.status === 401) {
      record = await refreshedRecord(record, deps.firebaseUid, deps);
      if (!record) break;
      downloaded = await downloadGarmin(callback, record.accessToken, deps.fetchImpl);
    }
    const stored = await storeFitDownload(
      {
        objectName: summaryId,
        activityType: String(item.activityType).trim().slice(0, 80),
        deviceName: cleanDeviceName(item.deviceName),
        startTimeInSeconds: finiteInt(item.startTimeInSeconds),
      },
      downloaded,
      deps.firebaseUid,
      deps
    );
    if (!stored) continue;
    staged += 1;
    await deps.deleteCatalog(deps.firebaseUid, summaryId);
  }
  return { staged };
}

module.exports = {
  USER_ID_URL,
  INBOX_TTL_MS,
  MAX_FIT_BYTES,
  isDiveOrSnorkelActivityType,
  parseGarminUserId,
  parseGarminNotification,
  allowedCallbackURL,
  activityFileURL,
  stagingObjectName,
  backfillURL,
  backfillWindow,
  isFitFile,
  processGarminNotification,
  fetchGarminUserId,
  requestActivityBackfill,
  finishGarminSignIn,
  HISTORY_CHUNKS_PER_RUN,
  normalizeHistoryImport,
  catalogItemFromSummary,
  shouldCatalogHistorySummary,
  historyWindows,
  historyFloorSeconds,
  selectedSummaryIds,
  requestHistoryBackfill,
  runHistoryBackfill,
  stageSelectedGarminActivities,
  activityPingWindow,
  requestActivityPing,
  runActivityPing,
};
