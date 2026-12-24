import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/profile.dart';

const activityOfferActor = Profile(
  id: 'Uanna0000001',
  displayName: 'Anna Visser',
);
const activityJoiner = Profile(id: 'Ulena0000001', displayName: 'Lena Smit');
const activityOfferTitle = 'Fix my bike';

AttentionReceipt activityOfferReceipt({
  required DateTime createdAt,
  bool pending = false,
  bool withPhoto = false,
  Profile? actor = activityOfferActor,
}) {
  final requestTitle = pending ? 'Repair the gate' : activityOfferTitle;
  return AttentionReceipt(
    id: pending ? 'pending-offer' : 'optional-offer',
    category: 'requestProgress',
    kind: 'helpOfferSubmitted',
    priority: 'normal',
    title: actor?.displayName ?? 'Help offered',
    body: requestTitle,
    actionUrl: '/#/',
    createdAt: createdAt,
    collapsedCount: 1,
    presentationKey: 'help_offer_submitted',
    presentationPayloadJson: jsonEncode({
      'eventType': 'helpOfferSubmitted',
      'beaconTitle': requestTitle,
    }),
    surface: AttentionSurface.activity,
    actorUserId: actor?.id,
    beaconId: pending ? 'Bgate0000001' : 'Bbike0000001',
    beaconAuthorId: 'Uauthor00001',
    beaconTitle: requestTitle,
    beaconImageId: withPhoto ? 'Icover000001' : null,
    requiresAction: pending,
    // The pending receipt is already read, so its decision indicator can't
    // be mistaken for the independent unread dot.
    seenAt: pending ? createdAt : null,
  );
}

AttentionReceipt activityInviteReceipt(DateTime createdAt) => AttentionReceipt(
  id: 'invite-accepted',
  category: 'connections',
  kind: 'inviteAccepted',
  priority: 'normal',
  title: 'Invitation accepted',
  body: 'Already had a Tentura account. You are now connected.',
  actionUrl: '/#/',
  createdAt: createdAt,
  collapsedCount: 1,
  presentationKey: 'invite_accepted',
  presentationPayloadJson: '{"inviteOrigin":"existing_account"}',
  surface: AttentionSurface.activity,
  actorUserId: activityJoiner.id,
  targetEntityId: activityJoiner.id,
);

// The English copy is specified verbatim. Check the Russian meaning without
// pinning punctuation, case, or the choice of «ждёт» vs «ожидает».
Finder activityWaitingText(String languageCode) => find.textContaining(
  languageCode == 'ru'
      ? RegExp(r'жд[её]|ожида', caseSensitive: false)
      : 'waiting for your answer',
);

// Allow the age in the same Text, but not the old paragraph about whether the
// joiner created an account. A connection receipt gets a short standalone fact.
Finder activityConnectedText(String languageCode) => find.textContaining(
  RegExp(
    languageCode == 'ru'
        ? r'^(?:[^·]*·\s*)?Теперь.*(?:связ|знаком|контакт)'
        : r"^(?:[^·]*·\s*)?You['’]re now connected",
    caseSensitive: false,
  ),
);
