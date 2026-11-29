'use strict';

// Owner-scoped FCM token registration tests against the LOCAL emulators with
// the authoritative firestore.rules loaded. Uses only demo-sangaso-local and
// synthetic token strings. No real FCM token, ID token, or credential value is
// printed or written to evidence.

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const PROJECT = 'demo-sangaso-local';
const AUTH_BASE = 'http://127.0.0.1:9099';
const FIRESTORE_BASE = 'http://127.0.0.1:8080';
const CREDENTIALS_FILE = path.join(__dirname, 'fake-credentials.local.json');
const OUTPUT_FILE = process.argv[2] || path.join(__dirname, 'fcm-token-test.json');

delete process.env.GOOGLE_APPLICATION_CREDENTIALS;

const str = (value) => ({ stringValue: value });
const num = (value) => ({ integerValue: String(value) });
const ts = (value) => ({ timestampValue: new Date(value).toISOString() });

function assertLoopback(raw, label) {
  const url = new URL(raw);
  if (
    url.protocol !== 'http:' ||
    !['localhost', '127.0.0.1', '::1'].includes(url.hostname) ||
    !String(url.port).match(/^\d+$/)
  ) {
    throw new Error(`${label} must be a loopback http endpoint`);
  }
  return url.origin;
}

const authBase = assertLoopback(AUTH_BASE, 'Auth emulator');
const firestoreBase = assertLoopback(FIRESTORE_BASE, 'Firestore emulator');

const results = [];
function record(name, expected, actual, detail) {
  const pass = expected === actual;
  results.push({
    name,
    expected,
    actual,
    result: pass ? 'PASS' : 'FAIL',
    detail: detail || '',
  });
  console.log(`${pass ? 'PASS' : 'FAIL'} ${name}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
}

function syntheticToken(label) {
  return `synthetic-${label}-${crypto.randomBytes(8).toString('hex')}`;
}

function tokenDocId(token) {
  return crypto.createHash('sha256').update(token, 'utf8').digest('hex');
}

function tokenPath(uid, token) {
  return `users/${uid}/fcmTokens/${tokenDocId(token)}`;
}

function tokenFields(token, platform = 'android', when = new Date().toISOString()) {
  return {
    token: str(token),
    platform: str(platform),
    createdAt: ts(when),
    updatedAt: ts(when),
  };
}

async function authRequest(endpoint, body) {
  const response = await fetch(`${authBase}/identitytoolkit.googleapis.com/v1/${endpoint}?key=fake-api-key`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  });
  const payload = await response.json();
  if (!response.ok) throw new Error(`Local Auth request failed: HTTP ${response.status}`);
  return payload;
}

async function signIn(email, password) {
  const payload = await authRequest('accounts:signInWithPassword', {
    email,
    password,
    returnSecureToken: true,
  });
  return { uid: payload.localId, token: payload.idToken };
}

async function signUp(email, password) {
  const payload = await authRequest('accounts:signUp', {
    email,
    password,
    returnSecureToken: true,
  });
  return { uid: payload.localId, token: payload.idToken };
}

async function ensureSignIn(email, password) {
  try {
    return await signIn(email, password);
  } catch (_) {
    return signUp(email, password);
  }
}

async function firestoreRequest(method, documentPath, token, fields, updateFields) {
  const query = updateFields && updateFields.length
    ? `?${updateFields.map((field) => `updateMask.fieldPaths=${encodeURIComponent(field)}`).join('&')}`
    : '';
  const headers = { 'Content-Type': 'application/json' };
  if (token) headers.Authorization = `Bearer ${token}`;
  const response = await fetch(
    `${firestoreBase}/v1/projects/${PROJECT}/databases/(default)/documents/${documentPath}${query}`,
    {
      method,
      headers,
      body: fields ? JSON.stringify({ fields }) : undefined,
    },
  );
  return { status: response.status };
}

async function firestoreQuery(parentPath, collectionId, token) {
  const response = await fetch(
    `${firestoreBase}/v1/projects/${PROJECT}/databases/(default)/documents/${parentPath}:runQuery`,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({ structuredQuery: { from: [{ collectionId }] } }),
    },
  );
  if (!response.ok) return { status: response.status, count: -1 };
  const rows = await response.json();
  return { status: response.status, count: rows.filter((row) => row.document).length };
}

(async () => {
  const credentials = JSON.parse(fs.readFileSync(CREDENTIALS_FILE, 'utf8'));
  const seeker = await ensureSignIn(credentials.seeker.email, credentials.seeker.password);
  const unrelatedEmail = `token-other-${crypto.randomBytes(5).toString('hex')}@demo-sangaso-local.test`;
  const other = await signUp(unrelatedEmail, crypto.randomBytes(18).toString('base64url'));

  const tokenA = syntheticToken('owner-a');
  const tokenB = syntheticToken('device-b');
  const tokenC = syntheticToken('refreshed-c');
  const timeA = new Date().toISOString();
  const timeB = new Date(Date.now() + 1000).toISOString();
  const timeC = new Date(Date.now() + 2000).toISOString();

  // Positive lifecycle.
  const initial = await firestoreRequest('PATCH', tokenPath(seeker.uid, tokenA), seeker.token,
    tokenFields(tokenA, 'android', timeA));
  record('owner can register initial token', 200, initial.status,
    'users/{uid}/fcmTokens/{sha256(token)}:isValidFcmTokenData');

  const initialRead = await firestoreRequest('GET', tokenPath(seeker.uid, tokenA), seeker.token);
  record('owner can read own token document', 200, initialRead.status);

  const reRegister = await firestoreRequest('PATCH', tokenPath(seeker.uid, tokenA), seeker.token,
    { updatedAt: ts(timeB) }, ['updatedAt']);
  record('owner can re-register same token without replacement', 200, reRegister.status,
    'update changes only updatedAt; token/platform/createdAt remain immutable');

  const countAfterReRegister = await firestoreQuery(`users/${seeker.uid}`, 'fcmTokens', seeker.token);
  record('re-registration creates no duplicate token document', 1, countAfterReRegister.count);

  const multiDevice = await firestoreRequest('PATCH', tokenPath(seeker.uid, tokenB), seeker.token,
    tokenFields(tokenB, 'android', timeB));
  record('second device token is stored separately', 200, multiDevice.status);
  const countAfterMultiDevice = await firestoreQuery(`users/${seeker.uid}`, 'fcmTokens', seeker.token);
  record('multiple device tokens coexist', 2, countAfterMultiDevice.count);

  const refreshDelete = await firestoreRequest('DELETE', tokenPath(seeker.uid, tokenA), seeker.token);
  const refreshWrite = await firestoreRequest('PATCH', tokenPath(seeker.uid, tokenC), seeker.token,
    tokenFields(tokenC, 'android', timeC));
  record('owner removes superseded token during refresh', 200, refreshDelete.status);
  record('owner registers refreshed token', 200, refreshWrite.status);
  const oldTokenRead = await firestoreRequest('GET', tokenPath(seeker.uid, tokenA), seeker.token);
  record('superseded token document is gone', 404, oldTokenRead.status);
  const countAfterRefresh = await firestoreQuery(`users/${seeker.uid}`, 'fcmTokens', seeker.token);
  record('refresh does not accumulate stale documents', 2, countAfterRefresh.count);

  const expiredDelete = await firestoreRequest('DELETE', tokenPath(seeker.uid, tokenB), seeker.token);
  record('owner removes expired token', 200, expiredDelete.status);
  const countAfterRemoval = await firestoreQuery(`users/${seeker.uid}`, 'fcmTokens', seeker.token);
  record('expired token document is gone', 1, countAfterRemoval.count);

  // Account switching: the other account's token is independent.
  const otherToken = syntheticToken('other-account');
  const otherRegister = await firestoreRequest('PATCH', tokenPath(other.uid, otherToken), other.token,
    tokenFields(otherToken, 'ios', timeB));
  record('other account can register its own token', 200, otherRegister.status);
  const otherRead = await firestoreRequest('GET', tokenPath(other.uid, otherToken), other.token);
  record('other account can read its own token', 200, otherRead.status);
  const ownerStillRead = await firestoreRequest('GET', tokenPath(seeker.uid, tokenC), seeker.token);
  record('account switching leaves original token intact', 200, ownerStillRead.status);

  // Negative authorization tests.
  const unauthWrite = await firestoreRequest('PATCH', tokenPath(seeker.uid, syntheticToken('unauth')), null,
    tokenFields(syntheticToken('unauth')));
  record('unauthenticated registration is denied', 403, unauthWrite.status);

  const crossWriteToken = syntheticToken('cross-write');
  const crossWrite = await firestoreRequest('PATCH', tokenPath(other.uid, crossWriteToken), seeker.token,
    tokenFields(crossWriteToken));
  record('user A cannot register under user B', 403, crossWrite.status);

  const crossRead = await firestoreRequest('GET', tokenPath(other.uid, otherToken), seeker.token);
  record('user A cannot read user B token', 403, crossRead.status);

  const crossDelete = await firestoreRequest('DELETE', tokenPath(other.uid, otherToken), seeker.token);
  record('user A cannot delete user B token', 403, crossDelete.status);
  const crossDeleteStillExists = await firestoreRequest('GET', tokenPath(other.uid, otherToken), other.token);
  record('denied cross-account delete left document intact', 200, crossDeleteStillExists.status);

  // Negative schema tests.
  const invalidTokenValues = [
    ['non-string token', { ...tokenFields(syntheticToken('non-string')), token: num(12345) }],
    ['empty token', { ...tokenFields(''), token: str('') }],
    ['oversized token', { ...tokenFields('x'.repeat(513)), token: str('x'.repeat(513)) }],
    ['unexpected field', { ...tokenFields(syntheticToken('extra')), unexpected: str('no') }],
  ];
  for (const [label, fields] of invalidTokenValues) {
    const docToken = label === 'empty token' ? '' : label === 'oversized token' ? 'x'.repeat(513) : syntheticToken(label);
    const result = await firestoreRequest('PATCH', tokenPath(other.uid, docToken), other.token, fields);
    record(`${label} is rejected`, 403, result.status, 'firestore.rules:isValidFcmTokenData');
  }

  const legacyMapWrite = await firestoreRequest('PATCH', `users/${seeker.uid}`, seeker.token,
    { fcmTokens: { mapValue: { fields: { [tokenC]: ts(timeC) } } } }, ['fcmTokens']);
  record('legacy fcmTokens map remains client-unwritable', 403, legacyMapWrite.status);

  const summary = {
    pass: results.filter((r) => r.result === 'PASS').length,
    fail: results.filter((r) => r.result === 'FAIL').length,
  };
  fs.writeFileSync(OUTPUT_FILE, JSON.stringify({ project: PROJECT, summary, results }, null, 2));
  console.log(`SUMMARY ${JSON.stringify(summary)}`);
  if (summary.fail > 0) process.exitCode = 1;
})().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
