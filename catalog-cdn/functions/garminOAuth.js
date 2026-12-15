/**
 * Garmin Connect OAuth 2.0 PKCE token exchange.
 * The client secret stays in Firebase Secret Manager. Callers never receive tokens.
 */

const TOKEN_URL = "https://diauth.garmin.com/di-oauth2-service/oauth/token";
const REDIRECT_URI = "https://links.godiveios.com/oauth/garmin";

const CODE_PATTERN = /^[A-Za-z0-9._~-]{8,512}$/;
const VERIFIER_PATTERN = /^[A-Za-z0-9._~-]{43,128}$/;

function validateAuthorizationCodeInput(code, codeVerifier) {
  if (typeof code !== "string" || !CODE_PATTERN.test(code)) {
    return "invalid_code";
  }
  if (typeof codeVerifier !== "string" || !VERIFIER_PATTERN.test(codeVerifier)) {
    return "invalid_code_verifier";
  }
  return null;
}

function authorizationCodeRequestBody({ code, codeVerifier, clientId, clientSecret }) {
  const params = new URLSearchParams();
  params.set("grant_type", "authorization_code");
  params.set("client_id", clientId);
  params.set("client_secret", clientSecret);
  params.set("code", code);
  params.set("code_verifier", codeVerifier);
  params.set("redirect_uri", REDIRECT_URI);
  return params;
}

/** Fields safe to return to the app. Tokens stay on the server. */
function clientResultFromTokenResponse() {
  return { connected: true };
}

/**
 * @param {{ fetchImpl: typeof fetch, clientId: string, clientSecret: string, code: string, codeVerifier: string }} args
 * @returns {Promise<{ ok: true, tokens: object } | { ok: false, status: number }>}
 */
function refreshTokenRequestBody({ clientId, clientSecret, refreshToken }) {
  const params = new URLSearchParams();
  params.set("grant_type", "refresh_token");
  params.set("client_id", clientId);
  params.set("client_secret", clientSecret);
  params.set("refresh_token", refreshToken);
  return params;
}

async function refreshAccessToken({ fetchImpl, clientId, clientSecret, refreshToken }) {
  if (typeof refreshToken !== "string" || refreshToken.length < 8 || refreshToken.length > 2048) {
    return { ok: false, status: 400, reason: "invalid_refresh_token" };
  }
  const response = await fetchImpl(TOKEN_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: refreshTokenRequestBody({ clientId, clientSecret, refreshToken }).toString(),
  });
  if (!response.ok) {
    return { ok: false, status: response.status };
  }
  const tokens = await response.json();
  if (!tokens || typeof tokens.access_token !== "string" || typeof tokens.refresh_token !== "string") {
    return { ok: false, status: 502 };
  }
  return { ok: true, tokens };
}

async function exchangeAuthorizationCode({ fetchImpl, clientId, clientSecret, code, codeVerifier }) {
  const validation = validateAuthorizationCodeInput(code, codeVerifier);
  if (validation) {
    return { ok: false, status: 400, reason: validation };
  }
  const body = authorizationCodeRequestBody({
    code,
    codeVerifier,
    clientId,
    clientSecret,
  });
  const response = await fetchImpl(TOKEN_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: body.toString(),
  });
  if (!response.ok) {
    return { ok: false, status: response.status };
  }
  const tokens = await response.json();
  if (!tokens || typeof tokens.access_token !== "string" || typeof tokens.refresh_token !== "string") {
    return { ok: false, status: 502 };
  }
  return { ok: true, tokens };
}


const AUTHORIZE_URL = "https://connect.garmin.com/oauth2Confirm";
const UNRESERVED_PATTERN = /^[A-Za-z0-9._~-]{43,128}$/;

function authorizationURL({ clientId, codeChallenge, state }) {
  if (typeof clientId !== "string" || clientId.length < 8 || clientId.length > 200) return null;
  if (typeof codeChallenge !== "string" || !UNRESERVED_PATTERN.test(codeChallenge)) return null;
  if (typeof state !== "string" || !UNRESERVED_PATTERN.test(state)) return null;
  const params = new URLSearchParams();
  params.set("client_id", clientId);
  params.set("response_type", "code");
  params.set("code_challenge", codeChallenge);
  params.set("code_challenge_method", "S256");
  params.set("redirect_uri", REDIRECT_URI);
  params.set("state", state);
  return `${AUTHORIZE_URL}?${params.toString()}`;
}

function connectionRecordFromTokens(tokens, nowMs) {
  const expiresIn = Number(tokens.expires_in);
  const refreshExpiresIn = Number(tokens.refresh_token_expires_in);
  const skewSeconds = 600;
  const record = {
    accessToken: tokens.access_token,
    refreshToken: tokens.refresh_token,
    tokenType: typeof tokens.token_type === "string" ? tokens.token_type : "bearer",
  };
  if (Number.isFinite(expiresIn) && expiresIn > skewSeconds) {
    record.accessExpiresAtMs = nowMs + (expiresIn - skewSeconds) * 1000;
  }
  if (Number.isFinite(refreshExpiresIn) && refreshExpiresIn > 0) {
    record.refreshExpiresAtMs = nowMs + refreshExpiresIn * 1000;
  }
  if (typeof tokens.scope === "string" && tokens.scope.length > 0 && tokens.scope.length <= 500) {
    record.scope = tokens.scope;
  }
  return record;
}

module.exports = {
  TOKEN_URL,
  REDIRECT_URI,
  AUTHORIZE_URL,
  validateAuthorizationCodeInput,
  authorizationCodeRequestBody,
  clientResultFromTokenResponse,
  exchangeAuthorizationCode,
  refreshTokenRequestBody,
  refreshAccessToken,
  connectionRecordFromTokens,
  authorizationURL,
};
