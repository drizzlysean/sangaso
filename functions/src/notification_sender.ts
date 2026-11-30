import {
  type Messaging,
  type MulticastMessage,
} from 'firebase-admin/messaging';
import {
  type DocumentReference,
  type Firestore,
  FieldValue,
} from 'firebase-admin/firestore';

export interface SangasoNotification {
  userId: string;
  title: string;
  message: string;
  type: string;
  relatedId: string;
}

export interface FcmTokenRecord {
  token: string;
  platform?: string;
  document: DocumentReference;
}

export interface SendNotificationResult {
  sent: boolean;
  duplicate: boolean;
  sentCount: number;
  failedCount: number;
  staleTokenCount: number;
}

const ALLOWED_TOKEN_PLATFORMS = ['android', 'ios', 'web'];

export function isValidNotification(value: unknown): value is SangasoNotification {
  if (typeof value !== 'object' || value === null) return false;
  const data = value as Record<string, unknown>;
  const userId = data.userId;
  const title = data.title;
  const message = data.message;
  const type = data.type;
  const relatedId = data.relatedId;

  return (
    typeof userId === 'string' &&
    userId.trim().length > 0 &&
    userId.length <= 128 &&
    typeof title === 'string' &&
    title.trim().length > 0 &&
    typeof message === 'string' &&
    message.trim().length > 0 &&
    typeof type === 'string' &&
    type.trim().length > 0 &&
    typeof relatedId === 'string' &&
    relatedId.trim().length > 0
  );
}

export async function getRecipientTokens(
  firestore: Firestore,
  uid: string,
): Promise<FcmTokenRecord[]> {
  const snapshot = await firestore
    .collection('users')
    .doc(uid)
    .collection('fcmTokens')
    .get();

  const tokens: FcmTokenRecord[] = [];
  for (const doc of snapshot.docs) {
    const data = doc.data();
    const token = data?.token;
    const platform = data?.platform;

    if (typeof token !== 'string' || token.length === 0 || token.length > 512) {
      continue;
    }
    if (
      platform !== undefined &&
      platform !== null &&
      !ALLOWED_TOKEN_PLATFORMS.includes(platform as (typeof ALLOWED_TOKEN_PLATFORMS)[number])
    ) {
      continue;
    }

    tokens.push({
      token,
      platform: typeof platform === 'string' ? platform : undefined,
      document: doc.ref,
    });
  }

  return tokens;
}

export function buildMulticastMessage(
  notification: SangasoNotification,
  tokens: FcmTokenRecord[],
): MulticastMessage | null {
  if (tokens.length === 0) return null;

  return {
    tokens: tokens.map((token) => token.token),
    notification: {
      title: notification.title,
      body: notification.message,
    },
    data: {
      type: notification.type,
      relatedId: notification.relatedId,
    },
  };
}

function isInvalidTokenError(error: unknown): boolean {
  const firebaseError = error as { code?: unknown; message?: unknown };
  const code = typeof firebaseError?.code === 'string' ? firebaseError.code : '';
  const message = typeof firebaseError?.message === 'string' ? firebaseError.message : '';
  const haystack = `${code} ${message}`.toLowerCase();

  return (
    haystack.includes('registration-token-not-registered') ||
    haystack.includes('invalid-registration-token')
  );
}

async function markDelivery(
  firestore: Firestore,
  deliveryId: string,
  status: 'sending' | 'sent' | 'failed' | 'completed',
) {
  const deliveryRef = firestore.collection('notificationDeliveries').doc(deliveryId);
  if (status === 'sending') {
    await deliveryRef.set({ status, notificationId: deliveryId }, { merge: true });
    return;
  }

  const updateData: Record<string, unknown> = {
    notificationId: deliveryId,
    status,
  };
  if (status === 'sent') {
    updateData.sentAt = FieldValue.serverTimestamp();
  }

  await deliveryRef.set(updateData, { merge: true });
}

export async function sendNotificationToTokens(params: {
  messaging: Messaging;
  tokens: FcmTokenRecord[];
  notification: SangasoNotification;
  idempotencyKey?: string;
  firestore?: Firestore;
}): Promise<SendNotificationResult> {
  const { messaging, tokens, notification, idempotencyKey, firestore } = params;

  if (idempotencyKey && firestore) {
    const deliveryRef = firestore.collection('notificationDeliveries').doc(idempotencyKey);
    const deliverySnapshot = await deliveryRef.get();
    const deliveryData = deliverySnapshot.data();
    const priorStatus = deliveryData?.status;

    if (priorStatus === 'sent' || priorStatus === 'completed') {
      return {
        sent: false,
        duplicate: true,
        sentCount: 0,
        failedCount: 0,
        staleTokenCount: 0,
      };
    }

    await markDelivery(firestore, idempotencyKey, 'sending');
  }

  const validTokens = tokens.filter(
    (token) => token.token.length > 0 && token.token.length <= 512,
  );
  if (validTokens.length === 0) {
    if (idempotencyKey && firestore) {
      await markDelivery(firestore, idempotencyKey, 'completed');
    }
    return {
      sent: false,
      duplicate: false,
      sentCount: 0,
      failedCount: 0,
      staleTokenCount: 0,
    };
  }

  const message = buildMulticastMessage(notification, validTokens);
  if (!message) {
    if (idempotencyKey && firestore) {
      await markDelivery(firestore, idempotencyKey, 'completed');
    }
    return {
      sent: false,
      duplicate: false,
      sentCount: 0,
      failedCount: 0,
      staleTokenCount: 0,
    };
  }

  const response = await messaging.sendEachForMulticast(message);
  const staleTokens: FcmTokenRecord[] = [];

  for (let index = 0; index < response.responses.length; index += 1) {
    const sendResponse = response.responses[index];
    if (sendResponse.success) continue;

    const tokenRecord = validTokens[index];
    if (!tokenRecord) continue;

    if (isInvalidTokenError(sendResponse.error)) {
      await tokenRecord.document.delete();
      staleTokens.push(tokenRecord);
    }
  }

  const sent = response.successCount > 0;
  const status = sent ? 'sent' : 'failed';
  if (idempotencyKey && firestore) {
    await markDelivery(firestore, idempotencyKey, status);
  }

  return {
    sent,
    duplicate: false,
    sentCount: response.successCount,
    failedCount: response.failureCount,
    staleTokenCount: staleTokens.length,
  };
}
