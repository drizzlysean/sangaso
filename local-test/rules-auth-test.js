'use strict';

// Security-rules verification against the LOCAL Firebase emulators with the
// authoritative firestore.rules loaded. No production project or credential is
// used. Fake passwords are read from the local credential file in memory and
// are never printed or written to evidence.
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const PROJECT = 'demo-sangaso-local';
const AUTH_BASE = 'http://127.0.0.1:9099';
const FIRESTORE_BASE = 'http://127.0.0.1:8080';
const CREDENTIALS_FILE = path.join(__dirname, 'fake-credentials.local.json');

delete process.env.GOOGLE_APPLICATION_CREDENTIALS;
process.env.FIREBASE_AUTH_EMULATOR_HOST = '127.0.0.1:9099';
process.env.FIRESTORE_EMULATOR_HOST = '127.0.0.1:8080';

const { initializeApp, getApps } = require('firebase-admin/app');
const { getAuth } = require('firebase-admin/auth');
const { getFirestore } = require('firebase-admin/firestore');

if (!getApps().length) {
  initializeApp({ projectId: PROJECT });
}
const auth = getAuth();
const db = getFirestore();

const str = (value) => ({ stringValue: value });
const bool = (value) => ({ booleanValue: value });
const num = (value) => ({ doubleValue: value });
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
const state = JSON.parse(fs.readFileSync(path.join(__dirname, 'seed-state.json'), 'utf8'));
if (state.project !== PROJECT) throw new Error('seed-state.json is not for demo-sangaso-local');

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
  console.log(`${pass ? 'PASS' : 'FAIL'} ${name}: expected ${expected}, got ${actual}${detail ? ` (${detail})` : ''}`);
}

async function signIn(email, password) {
  const response = await fetch(
    `${authBase}/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=fake-api-key`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email, password, returnSecureToken: true }),
    },
  );
  if (!response.ok) {
    throw new Error(`Local Auth sign-in failed: HTTP ${response.status}`);
  }
  const body = await response.json();
  return { uid: body.localId, token: body.idToken };
}

async function findOrCreateUnrelatedUser() {
  const email = 'unrelated@demo-sangaso-local.test';
  const password = crypto.randomBytes(18).toString('base64url');
  let uid;
  try {
    uid = (await auth.getUserByEmail(email)).uid;
    await auth.updateUser(uid, { password });
  } catch (error) {
    if (error && error.code === 'auth/user-not-found') {
      uid = (await auth.createUser({ email, password, emailVerified: true })).uid;
    } else {
      throw error;
    }
  }
  return signIn(email, password);
}

async function firestoreRequest(method, documentPath, token, body, updateFields) {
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
      body: body ? JSON.stringify({ fields: body }) : undefined,
    },
  );
  return response.status;
}

async function firestoreListQuery(field, value, token) {
  const response = await fetch(
    `${firestoreBase}/v1/projects/${PROJECT}/databases/(default)/documents:runQuery`,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${token}`,
      },
      body: JSON.stringify({
        structuredQuery: {
          from: [{ collectionId: 'bookings' }],
          where: {
            fieldFilter: {
              field: { fieldPath: field },
              op: 'EQUAL',
              value: str(value),
            },
          },
        },
      }),
    },
  );
  return response.status;
}

function bookingFields(overrides = {}) {
  return {
    id: str(overrides.id),
    seekerId: str(overrides.seekerId),
    providerId: str(overrides.providerId),
    serviceId: str(overrides.serviceId || 'svc-clean-001'),
    serviceType: str('Deep apartment clean'),
    serviceName: str('Deep apartment clean'),
    scheduledTime: ts(new Date(Date.now() + 3 * 24 * 60 * 60 * 1000).toISOString()),
    address: str('QA Rules Address'),
    price: num(250),
    status: str(overrides.status || 'requested'),
    seekerName: str('Demo Seeker'),
    providerName: str('Sangaso Demo Provider'),
    createdAt: ts(new Date(Date.now() - 60 * 1000).toISOString()),
  };
}

async function adminWriteBooking(id, fields) {
  await db.collection('bookings').doc(id).set(
    Object.fromEntries(
      Object.entries(fields).map(([key, value]) => {
        if ('stringValue' in value) return [key, value.stringValue];
        if ('doubleValue' in value) return [key, value.doubleValue];
        if ('integerValue' in value) return [key, Number(value.integerValue)];
        if ('booleanValue' in value) return [key, value.booleanValue];
        if ('timestampValue' in value) return [key, new Date(value.timestampValue)];
        throw new Error(`Unsupported field ${key}`);
      }),
    ),
  );
}

async function adminStatus(id) {
  const doc = await db.collection('bookings').doc(id).get();
  return doc.exists ? doc.data().status : null;
}

async function resetRuleFixtures(ids) {
  for (const id of ids) {
    const ref = db.collection('bookings').doc(id);
    const messages = await ref.collection('messages').get();
    await Promise.all(messages.docs.map((message) => message.ref.delete()));
    await ref.delete();
  }
}

async function main() {
  const credentials = JSON.parse(fs.readFileSync(CREDENTIALS_FILE, 'utf8'));
  const seeker = await signIn(credentials.seeker.email, credentials.seeker.password);
  const provider = await signIn(credentials.provider.email, credentials.provider.password);
  const unrelated = await findOrCreateUnrelatedUser();

  const lifecycleId = 'rules-lifecycle-001';
  const cancelId = 'rules-cancel-001';
  const messageId = 'rules-messages-001';
  const createId = 'rules-create-001';

  // The harness is repeatable: only its own fixed fixture ids are removed.
  await resetRuleFixtures([
    lifecycleId,
    cancelId,
    messageId,
    createId,
    'rules-create-denied',
  ]);

  await Promise.all([
    adminWriteBooking(lifecycleId, bookingFields({
      id: lifecycleId,
      seekerId: state.seekerUid,
      providerId: state.providerUid,
    })),
    adminWriteBooking(cancelId, bookingFields({
      id: cancelId,
      seekerId: state.seekerUid,
      providerId: state.providerUid,
    })),
    adminWriteBooking(messageId, bookingFields({
      id: messageId,
      seekerId: state.seekerUid,
      providerId: state.providerUid,
      status: 'accepted',
    })),
  ]);

  record('seeker participant can read booking', 200,
    await firestoreRequest('GET', `bookings/${lifecycleId}`, seeker.token));
  record('provider participant can read booking', 200,
    await firestoreRequest('GET', `bookings/${lifecycleId}`, provider.token));
  record('unrelated account cannot read booking', 403,
    await firestoreRequest('GET', `bookings/${lifecycleId}`, unrelated.token));
  record('missing booking read is denied (null resource.data)', 403,
    await firestoreRequest('GET', 'bookings/missing-booking-rules-check', seeker.token),
    'firestore.rules:355-358; client must query by document id instead');
  record('seeker can list own bookings', 200,
    await firestoreListQuery('seekerId', seeker.uid, seeker.token),
    'firestore.rules:355-359 null-safe participant read');
  record('provider can list own bookings', 200,
    await firestoreListQuery('providerId', provider.uid, provider.token),
    'firestore.rules:355-359 null-safe participant read');
  record('unrelated account cannot list participant bookings', 403,
    await firestoreListQuery('seekerId', seeker.uid, unrelated.token),
    'firestore.rules:355-359 still denies non-participants');
  record('missing booking id query is denied by rules', 403,
    await firestoreListQuery('__name__',
      'bookings/missing-booking-rules-check', seeker.token),
    'client treats denied idempotency lookup as no visible record');

  const now = new Date().toISOString();
  record('provider can accept requested booking', 200,
    await firestoreRequest(
      'PATCH',
      `bookings/${lifecycleId}`,
      provider.token,
      {
        status: str('accepted'),
        acceptedAt: ts(now),
        updatedAt: ts(now),
      },
      ['status', 'acceptedAt', 'updatedAt'],
    ),
    `firestore.rules:399-403; persisted=${await adminStatus(lifecycleId)}`,
  );
  record('accepted status persisted', 'accepted', await adminStatus(lifecycleId));

  record('seeker cannot accept a booking', 403,
    await firestoreRequest(
      'PATCH',
      `bookings/${cancelId}`,
      seeker.token,
      { status: str('accepted'), acceptedAt: ts(now), updatedAt: ts(now) },
      ['status', 'acceptedAt', 'updatedAt'],
    ),
    'firestore.rules:393-396 only permits seeker cancellation',
  );

  record('seeker can cancel requested booking', 200,
    await firestoreRequest(
      'PATCH',
      `bookings/${cancelId}`,
      seeker.token,
      { status: str('cancelled'), updatedAt: ts(now) },
      ['status', 'updatedAt'],
    ),
    `persisted=${await adminStatus(cancelId)}`,
  );
  record('cancelled status persisted', 'cancelled', await adminStatus(cancelId));

  const participantMessagePath = `bookings/${messageId}/messages/msg-participant`;
  const messagePayload = {
    bookingId: str(messageId),
    senderId: str(seeker.uid),
    receiverId: str(provider.uid),
    text: str('Rules-enabled participant message'),
    timestamp: ts(now),
    isRead: bool(false),
  };
  record('participant can create chat message', 200,
    await firestoreRequest('PATCH', participantMessagePath, seeker.token, messagePayload));

  const strangerMessagePath = `bookings/${messageId}/messages/msg-stranger`;
  const strangerMessagePayload = {
    bookingId: str(messageId),
    senderId: str(unrelated.uid),
    receiverId: str(provider.uid),
    text: str('Unauthorized message'),
    timestamp: ts(now),
    isRead: bool(false),
  };
  record('unrelated account cannot create chat message', 403,
    await firestoreRequest('PATCH', strangerMessagePath, unrelated.token, strangerMessagePayload));

  record('participant can read chat messages', 200,
    await firestoreRequest('GET', `bookings/${messageId}/messages`, provider.token));
  record('unrelated account cannot read chat messages', 403,
    await firestoreRequest('GET', `bookings/${messageId}/messages`, unrelated.token));

  const createFields = bookingFields({
    id: createId,
    seekerId: seeker.uid,
    providerId: provider.uid,
  });
  const createMasks = Object.keys(createFields);
  record('seeker can create own valid booking', 200,
    await firestoreRequest('PATCH', `bookings/${createId}`, seeker.token, createFields, createMasks));
  record('unrelated account cannot create booking as another seeker', 403,
    await firestoreRequest(
      'PATCH',
      'bookings/rules-create-denied',
      unrelated.token,
      bookingFields({ id: 'rules-create-denied', seekerId: seeker.uid, providerId: provider.uid }),
      createMasks,
    ));

  const createdDoc = await db.collection('bookings').doc(createId).get();
  const data = createdDoc.data() || {};
  record('normal client booking omits private phone fields', true,
    !('seekerPhone' in data) && !('providerPhone' in data));

  const output = process.argv[2];
  const report = {
    project: PROJECT,
    rulesFile: 'firestore.rules',
    emulator: { auth: '127.0.0.1:9099', firestore: '127.0.0.1:8080' },
    checkedAt: new Date().toISOString(),
    results,
    summary: {
      pass: results.filter((item) => item.result === 'PASS').length,
      fail: results.filter((item) => item.result === 'FAIL').length,
    },
  };
  const text = `${JSON.stringify(report, null, 2)}\n`;
  if (output) {
    fs.writeFileSync(output, text);
    console.log(`Wrote ${output}`);
  } else {
    process.stdout.write(text);
  }
  if (report.summary.fail > 0) process.exitCode = 1;
}

main().catch((error) => {
  console.error('Rules authorization test failed:', error && error.message ? error.message : error);
  process.exit(1);
});
