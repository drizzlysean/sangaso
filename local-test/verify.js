'use strict';

// Prints a sanitised snapshot of the LOCAL Firestore emulator documents used
// by the Android QA workflows. No credentials, tokens, or production access.
// Admin SDK access is emulator-only and bypasses Security Rules; client
// authorization is tested separately in rules-auth.js.
const fs = require('fs');
const path = require('path');

const PROJECT = 'demo-sangaso-local';

function assertLocalHttpEndpoint(raw, label) {
  const value = String(raw || '').trim();
  const url = new URL(value.includes('://') ? value : `http://${value}`);
  if (url.protocol !== 'http:' || !['localhost', '127.0.0.1', '::1'].includes(url.hostname)) {
    throw new Error(`${label} must be a loopback http endpoint`);
  }
  return url;
}

const firestoreEndpoint = assertLocalHttpEndpoint(
  process.env.SANGASO_FIRESTORE_EMULATOR_HOST || 'http://127.0.0.1:8080',
  'Firestore emulator host',
);
process.env.FIRESTORE_EMULATOR_HOST =
  firestoreEndpoint.hostname === '::1'
    ? `[::1]:${firestoreEndpoint.port || 8080}`
    : `${firestoreEndpoint.hostname}:${firestoreEndpoint.port || 8080}`;
delete process.env.GOOGLE_APPLICATION_CREDENTIALS;

const { initializeApp, getApps } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');

if (!getApps().length) {
  initializeApp({ projectId: PROJECT });
}
const db = getFirestore();

async function list(collection) {
  const snapshot = await db.collection(collection).get();
  return snapshot.docs.map((doc) => ({
    name: `${collection}/${doc.id}`,
    fields: doc.data(),
  }));
}

function plain(doc) {
  const id = doc.name.split('/').pop();
  return { id, ...(doc.fields || {}) };
}

function byId(docs, id) {
  return docs.find((doc) => doc.id === id) || null;
}

async function main() {
  const statePath = path.join(__dirname, 'seed-state.json');
  if (!fs.existsSync(statePath)) {
    throw new Error('Missing seed-state.json; run node seed.js first');
  }
  const state = JSON.parse(fs.readFileSync(statePath, 'utf8'));
  if (state.project !== PROJECT) {
    throw new Error('seed-state.json is not for demo-sangaso-local');
  }

  const [userDocs, serviceDocs, bookingDocs, notificationDocs] = await Promise.all([
    list('users'),
    list('services'),
    list('bookings'),
    list('notifications'),
  ]);
  const users = userDocs.map(plain);
  const services = serviceDocs.map(plain);
  const bookings = bookingDocs.map(plain);
  const notifications = notificationDocs.map(plain);
  const ids = new Set([state.seekerUid, state.providerUid]);

  const snapshot = {
    project: PROJECT,
    capturedAt: new Date().toISOString(),
    seekerUid: state.seekerUid,
    providerUid: state.providerUid,
    seeker: byId(users, state.seekerUid),
    provider: byId(users, state.providerUid),
    services: services.filter((doc) => doc.providerId === state.providerUid),
    bookings: bookings.filter(
      (doc) => ids.has(doc.seekerId) || ids.has(doc.providerId),
    ),
    notifications: notifications.filter((doc) => ids.has(doc.userId)),
    counts: {
      users: users.length,
      services: services.length,
      relatedBookings: bookings.filter(
        (doc) => ids.has(doc.seekerId) || ids.has(doc.providerId),
      ).length,
      relatedNotifications: notifications.filter((doc) => ids.has(doc.userId)).length,
    },
  };

  const output = process.argv[2];
  const text = `${JSON.stringify(snapshot, null, 2)}\n`;
  if (output) {
    fs.writeFileSync(output, text);
    console.log(`Wrote ${output}`);
  } else {
    process.stdout.write(text);
  }
}

main().catch((error) => {
  console.error('Verify failed:', error && error.message ? error.message : error);
  process.exit(1);
});
