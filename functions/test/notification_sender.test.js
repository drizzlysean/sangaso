'use strict';

const test = require('node:test');
const assert = require('node:assert');
const sender = require('../lib/notification_sender');

function createMessaging(options = { invalidTokens: [] }) {
  const calls = [];
  return {
    calls,
    sendEachForMulticast: async (message) => {
      calls.push(message);
      const responses = message.tokens.map((token) => {
        const invalid = options.invalidTokens.includes(token);
        if (invalid) {
          return { success: false, error: { code: 'messaging/registration-token-not-registered' } };
        }
        return { success: true, messageId: `msg-${token}` };
      });
      const successCount = responses.filter((response) => response.success).length;
      return {
        responses,
        successCount,
        failureCount: responses.length - successCount,
      };
    },
  };
}

function createToken(token, platform) {
  const deleted = [];
  const ref = { id: token };
  return {
    token,
    platform,
    document: { delete: async () => { deleted.push(token); } },
    deleted,
    ref,
  };
}

function createDeliveryStore(initial = new Map()) {
  const deliveries = new Map(initial);
  const makeDoc = (deliveryId) => ({
    get: async () => ({
      exists: deliveries.has(deliveryId),
      data: () => deliveries.get(deliveryId),
    }),
    set: async (data) => {
      deliveries.set(deliveryId, { ...(deliveries.get(deliveryId) || {}), ...data });
    },
  });
  return {
    collection: () => ({ doc: makeDoc }),
    deliveries,
  };
}

function createUsersFirestore(owners) {
  return {
    collection: () => ({
      doc: (uid) => ({
        collection: () => ({
          get: async () => ({ docs: owners.get(uid) || [] }),
        }),
      }),
    }),
  };
}

const validNotification = {
  userId: 'owner-uid',
  title: 'New Booking Request',
  message: 'You have a new request for a service.',
  type: 'bookingRequest',
  relatedId: 'booking-1',
};

test('rejects malformed notifications and missing recipients without sending', async () => {
  assert.equal(sender.isValidNotification(null), false);
  assert.equal(sender.isValidNotification('not-an-object'), false);
  assert.equal(sender.isValidNotification({}), false);
  assert.equal(
    sender.isValidNotification({
      userId: '',
      title: 'New Booking Request',
      message: 'You have a new request.',
      type: 'bookingRequest',
      relatedId: 'booking-1',
    }),
    false,
  );
  assert.equal(
    sender.isValidNotification({
      userId: 'owner-uid',
      title: '   ',
      message: 'You have a new request.',
      type: 'bookingRequest',
      relatedId: 'booking-1',
    }),
    false,
  );
  assert.equal(
    sender.isValidNotification({
      userId: 'owner-uid',
      title: 'New Booking Request',
      message: 'You have a new request.',
      type: 'bookingRequest',
      relatedId: '',
    }),
    false,
  );

  const messaging = createMessaging();
  const firestore = createDeliveryStore();
  const result = await sender.sendNotificationToTokens({
    messaging,
    tokens: [],
    notification: { ...validNotification, userId: '' },
    idempotencyKey: 'missing-recipient',
    firestore,
  });

  assert.equal(result.sent, false);
  assert.equal(result.duplicate, false);
  assert.equal(result.sentCount, 0);
  assert.equal(result.failedCount, 0);
  assert.equal(result.staleTokenCount, 0);
  assert.equal(messaging.calls.length, 0);
  assert.equal(firestore.deliveries.get('missing-recipient').status, 'completed');
});

test('looks up only the tokens belonging to the recipient owner', async () => {
  const owners = new Map();
  owners.set('owner', [
    { data: () => ({ token: 'token-owner-a', platform: 'android' }), ref: { id: 'token-owner-a' } },
    { data: () => ({ token: 'token-owner-b', platform: 'ios' }), ref: { id: 'token-owner-b' } },
  ]);
  owners.set('other', [
    { data: () => ({ token: 'token-other-a', platform: 'android' }), ref: { id: 'token-other-a' } },
    { data: () => ({ token: '', platform: 'android' }), ref: { id: 'token-bad' } },
    { data: () => ({ token: 'token-bad-platform', platform: 'carrier' }), ref: { id: 'token-bad-platform' } },
  ]);

  const firestore = createUsersFirestore(owners);
  const tokens = await sender.getRecipientTokens(firestore, 'owner');
  assert.equal(tokens.length, 2);
  assert.deepEqual(tokens.map((token) => token.token), ['token-owner-a', 'token-owner-b']);
  assert.ok(!tokens.some((token) => token.token === 'token-other-a'));

  const otherTokens = await sender.getRecipientTokens(firestore, 'other');
  assert.equal(otherTokens.length, 1);
  assert.equal(otherTokens[0].token, 'token-other-a');
});

test('builds a multicast message from valid recipient tokens', () => {
  assert.equal(sender.buildMulticastMessage(validNotification, []), null);

  const tokens = [
    { token: 'token-device-a', platform: 'android', document: { id: 'token-device-a' } },
    { token: 'token-device-b', platform: 'android', document: { id: 'token-device-b' } },
  ];
  const message = sender.buildMulticastMessage(validNotification, tokens);
  assert.deepEqual(message.tokens, ['token-device-a', 'token-device-b']);
  assert.equal(message.notification.title, validNotification.title);
  assert.equal(message.notification.body, validNotification.message);
  assert.deepEqual(message.data, { type: validNotification.type, relatedId: validNotification.relatedId });
});

test('sends one multicast message to every registered device and records delivery', async () => {
  const messaging = createMessaging();
  const firestore = createDeliveryStore();
  const tokens = [
    createToken('token-device-a', 'android'),
    createToken('token-device-b', 'android'),
  ];
  const result = await sender.sendNotificationToTokens({
    messaging,
    tokens,
    notification: validNotification,
    idempotencyKey: 'notification-ok',
    firestore,
  });

  assert.equal(result.sent, true);
  assert.equal(result.duplicate, false);
  assert.equal(result.sentCount, 2);
  assert.equal(result.failedCount, 0);
  assert.equal(result.staleTokenCount, 0);
  assert.equal(messaging.calls.length, 1);

  const message = messaging.calls[0];
  assert.deepEqual(message.tokens, ['token-device-a', 'token-device-b']);
  assert.equal(message.notification.body, validNotification.message);
  assert.deepEqual(message.data, { type: validNotification.type, relatedId: validNotification.relatedId });
  assert.equal(firestore.deliveries.get('notification-ok').status, 'sent');
});

test('removes stale tokens after a failed invalid-token response', async () => {
  const messaging = createMessaging({ invalidTokens: ['token-stale-a'] });
  const firestore = createDeliveryStore();
  const token = createToken('token-stale-a', 'android');
  const result = await sender.sendNotificationToTokens({
    messaging,
    tokens: [token],
    notification: validNotification,
    idempotencyKey: 'notification-stale',
    firestore,
  });

  assert.equal(result.sent, false);
  assert.equal(result.failedCount, 1);
  assert.equal(result.staleTokenCount, 1);
  assert.equal(token.deleted.length, 1);
  assert.equal(token.deleted[0], 'token-stale-a');
});

test('handles partial multicast failures and cleans up stale tokens', async () => {
  const messaging = createMessaging({ invalidTokens: ['token-stale-b'] });
  const firestore = createDeliveryStore();
  const first = createToken('token-good-a', 'android');
  const second = createToken('token-stale-b', 'android');
  const result = await sender.sendNotificationToTokens({
    messaging,
    tokens: [first, second],
    notification: validNotification,
    idempotencyKey: 'notification-partial',
    firestore,
  });

  assert.equal(result.sent, true);
  assert.equal(result.sentCount, 1);
  assert.equal(result.failedCount, 1);
  assert.equal(result.staleTokenCount, 1);
  assert.equal(first.deleted.length, 0);
  assert.equal(second.deleted.length, 1);
});

test('does not resend an already completed notification', async () => {
  const messaging = createMessaging();
  const firestore = createDeliveryStore(new Map([
    ['notification-duplicate', { status: 'sent', notificationId: 'notification-duplicate' }],
  ]));
  const result = await sender.sendNotificationToTokens({
    messaging,
    tokens: [createToken('token-device-a', 'android')],
    notification: validNotification,
    idempotencyKey: 'notification-duplicate',
    firestore,
  });

  assert.equal(result.duplicate, true);
  assert.equal(result.sent, false);
  assert.equal(messaging.calls.length, 0);
});

test('returns not-sent without dispatching when no valid tokens remain', async () => {
  const messaging = createMessaging();
  const firestore = createDeliveryStore();
  const result = await sender.sendNotificationToTokens({
    messaging,
    tokens: [{ token: '', platform: 'android', document: { id: 'token-empty' } }],
    notification: validNotification,
    idempotencyKey: 'notification-no-tokens',
    firestore,
  });

  assert.equal(result.sent, false);
  assert.equal(result.duplicate, false);
  assert.equal(result.sentCount, 0);
  assert.equal(result.failedCount, 0);
  assert.equal(result.staleTokenCount, 0);
  assert.equal(messaging.calls.length, 0);
});
