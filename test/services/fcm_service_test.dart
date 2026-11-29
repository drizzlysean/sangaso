import 'dart:async';

import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sangaso/src/services/fcm_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const ownerUid = 'owner-uid';
  const tokenOne = 'synthetic-fcm-token-one';
  const tokenTwo = 'synthetic-fcm-token-two';

  Future<List<Map<String, dynamic>>> tokenDocs(
    FakeFirebaseFirestore firestore,
    String uid,
  ) async {
    final snapshot = await firestore
        .collection('users')
        .doc(uid)
        .collection('fcmTokens')
        .get();
    return snapshot.docs.map((doc) => doc.data()).toList();
  }

  test('saveToken writes the owner subcollection with a validated schema',
      () async {
    final firestore = FakeFirebaseFirestore();
    final service = FcmService(
      firestore: firestore,
      tokenProvider: () async => tokenOne,
      platform: 'android',
    );

    await service.saveToken(ownerUid);
    final docs = await tokenDocs(firestore, ownerUid);

    expect(docs, hasLength(1));
    expect(docs.single['token'], tokenOne);
    expect(docs.single['platform'], 'android');
    expect(docs.single['createdAt'], isNotNull);
    expect(docs.single['updatedAt'], isNotNull);

    final userDoc = await firestore.collection('users').doc(ownerUid).get();
    expect(userDoc.exists, isFalse);
  });

  test('re-registering the same token updates one document without duplicates',
      () async {
    final firestore = FakeFirebaseFirestore();
    final service = FcmService(
      firestore: firestore,
      tokenProvider: () async => tokenOne,
      platform: 'android',
    );

    await service.saveToken(ownerUid);
    await service.saveToken(ownerUid);
    final docs = await tokenDocs(firestore, ownerUid);

    expect(docs, hasLength(1));
    expect(docs.single['token'], tokenOne);
  });

  test('token refresh replaces the old token document for the same account',
      () async {
    final firestore = FakeFirebaseFirestore();
    final controller = StreamController<String>();
    addTearDown(controller.close);
    final service = FcmService(
      firestore: firestore,
      tokenProvider: () async => tokenOne,
      tokenRefreshStream: controller.stream,
      platform: 'android',
    );

    service.init(onForeground: (_) {}, onMessageTapped: (_) {});
    await service.saveToken(ownerUid);
    controller.add(tokenTwo);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final docs = await tokenDocs(firestore, ownerUid);
    expect(docs, hasLength(1));
    expect(docs.single['token'], tokenTwo);
  });

  test('sign-out removes the token before the next account registers',
      () async {
    final firestore = FakeFirebaseFirestore();
    var currentToken = tokenOne;
    final service = FcmService(
      firestore: firestore,
      tokenProvider: () async => currentToken,
      platform: 'android',
    );

    await service.saveToken('account-a');
    expect(await tokenDocs(firestore, 'account-a'), hasLength(1));

    await service.removeToken(service.lastUid!);
    expect(await tokenDocs(firestore, 'account-a'), isEmpty);

    currentToken = tokenTwo;
    await service.saveToken('account-b');
    expect(await tokenDocs(firestore, 'account-a'), isEmpty);
    final targetDocs = await tokenDocs(firestore, 'account-b');
    expect(targetDocs, hasLength(1));
    expect(targetDocs.single['token'], tokenTwo);
  });

  test('Firestore denial propagates from registration', () async {
    const deniedRules = '''
service cloud.firestore {
  match /databases/{database}/documents {
    match /users/{userId}/fcmTokens/{tokenId} {
      allow read, write: if false;
    }
  }
}''';
    final firestore = FakeFirebaseFirestore(securityRules: deniedRules);
    final service = FcmService(
      firestore: firestore,
      tokenProvider: () async => tokenOne,
      platform: 'android',
    );

    expect(service.saveToken(ownerUid), throwsA(anything));
  });
}
