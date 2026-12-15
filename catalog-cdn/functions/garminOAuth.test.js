const assert = require("assert");
const {
  REDIRECT_URI,
  validateAuthorizationCodeInput,
  authorizationCodeRequestBody,
  clientResultFromTokenResponse,
  exchangeAuthorizationCode,
  connectionRecordFromTokens,
  authorizationURL,
  AUTHORIZE_URL,
} = require("./garminOAuth");

const verifier = "A".repeat(43);
const code = "d6a8b166c9b74e6fade0e081e26f2212";

assert.strictEqual(validateAuthorizationCodeInput(code, verifier), null);
assert.strictEqual(validateAuthorizationCodeInput("short", verifier), "invalid_code");
assert.strictEqual(validateAuthorizationCodeInput(code, "too-short"), "invalid_code_verifier");
assert.strictEqual(validateAuthorizationCodeInput(code + " ", verifier), "invalid_code");

const body = authorizationCodeRequestBody({
  code,
  codeVerifier: verifier,
  clientId: "client-id",
  clientSecret: "client-secret",
});
assert.strictEqual(body.get("grant_type"), "authorization_code");
assert.strictEqual(body.get("redirect_uri"), REDIRECT_URI);
assert.strictEqual(body.get("code_verifier"), verifier);
assert.strictEqual(body.get("client_secret"), "client-secret");

assert.deepStrictEqual(clientResultFromTokenResponse(), { connected: true });
assert.strictEqual("access_token" in clientResultFromTokenResponse(), false);

const record = connectionRecordFromTokens(
  {
    access_token: "access",
    refresh_token: "refresh",
    expires_in: 86400,
    refresh_token_expires_in: 7775998,
    token_type: "bearer",
    scope: "CONNECT_READ",
  },
  1_000_000
);
assert.strictEqual(record.accessToken, "access");
assert.strictEqual(record.refreshToken, "refresh");
assert.strictEqual(record.accessExpiresAtMs, 1_000_000 + (86400 - 600) * 1000);
assert.strictEqual(record.scope, "CONNECT_READ");


const challenge = "B".repeat(43);
const state = "C".repeat(43);
const authorize = authorizationURL({
  clientId: "client-id-value",
  codeChallenge: challenge,
  state,
});
assert.ok(authorize.startsWith(AUTHORIZE_URL + "?"));
const parsed = new URL(authorize);
assert.strictEqual(parsed.searchParams.get("response_type"), "code");
assert.strictEqual(parsed.searchParams.get("code_challenge_method"), "S256");
assert.strictEqual(parsed.searchParams.get("redirect_uri"), REDIRECT_URI);
assert.strictEqual(parsed.searchParams.get("code_challenge"), challenge);
assert.strictEqual(parsed.searchParams.get("state"), state);
assert.strictEqual(parsed.searchParams.get("client_id"), "client-id-value");
assert.strictEqual(authorizationURL({ clientId: "short", codeChallenge: challenge, state }), null);
assert.strictEqual(authorizationURL({ clientId: "client-id-value", codeChallenge: "short", state }), null);

async function runExchange() {
  const calls = [];
  const result = await exchangeAuthorizationCode({
    clientId: "client-id",
    clientSecret: "client-secret",
    code,
    codeVerifier: verifier,
    fetchImpl: async (url, init) => {
      calls.push({ url, body: init.body });
      return {
        ok: true,
        status: 200,
        json: async () => ({
          access_token: "access",
          refresh_token: "refresh",
          expires_in: 86400,
          token_type: "bearer",
        }),
      };
    },
  });
  assert.strictEqual(result.ok, true);
  assert.strictEqual(result.tokens.access_token, "access");
  assert.strictEqual(calls.length, 1);
  assert.ok(calls[0].body.includes("client_secret=client-secret"));
  assert.ok(!JSON.stringify(clientResultFromTokenResponse()).includes("access"));

  const rejected = await exchangeAuthorizationCode({
    clientId: "client-id",
    clientSecret: "client-secret",
    code,
    codeVerifier: verifier,
    fetchImpl: async () => ({ ok: false, status: 400, json: async () => ({ error: "invalid_grant" }) }),
  });
  assert.strictEqual(rejected.ok, false);
  assert.strictEqual(rejected.status, 400);
  assert.strictEqual(rejected.tokens, undefined);
}

runExchange()
  .then(() => {
    console.log("garminOAuth.test.js OK");
  })
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });
