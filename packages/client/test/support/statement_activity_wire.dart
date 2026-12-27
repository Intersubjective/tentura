// The server's Activity, as far as statement tests need it: the feed, its
// counts and the receipts that the statement dispatch writes.

import 'dart:convert';

import 'forward_outcome_wire.dart';

typedef ActivityRow = Map<String, Object?>;

/// Answers for `StatementPeer.surroundings`. [rows] is the feed of an account
/// in any order, [unread] the number of its receipts nobody has seen.
Map<String, Object?> activitySurroundings({
  required List<ActivityRow> Function(String account) rows,
  required int Function(String account) unread,
}) => {
  'attentionFeed': (String account) => {
    '__typename': 'v2_AttentionFeed',
    'summary': {
      '__typename': 'v2_AttentionSummary',
      'unreadTotal': unread(account),
      'needsYouTotal': 0,
    },
    'page': {
      '__typename': 'v2_AttentionPage',
      'nextCursor': null,
      'items': rows(account)
        ..sort((a, b) => '${b['createdAt']}'.compareTo('${a['createdAt']}')),
    },
  },
  'attentionSurfaceSummary': (String account) => {
    '__typename': 'v2_AttentionSurfaceSummary',
    'unreadTotal': unread(account),
    'needsYouTotal': 0,
    'myDeskDot': false,
    'myDeskCount': 0,
    'forYouDot': unread(account) > 0,
    'forYouSweepEligible': true,
    'forYouReceiptSweepEligible': true,
  },
  'attentionMarkSeen': 1,
  'attentionMarkSeenForBeacon': 1,
  'attentionMarkUnseen': 1,
  'activityOffers': {
    '__typename': 'v2_ActivityOfferPage',
    'totalCount': 0,
    'nextCursor': null,
    'items': const <Object?>[],
  },
};

/// An item that has nothing to do with statements and was seen before.
ActivityRow unrelatedActivityRow({required String title, required String at}) =>
    attentionStreamRowWire(
      id: 'N-$title',
      itemKind: 'receipt',
      beaconId: 'B${title.hashCode}',
      title: title,
      createdAt: at,
      seenAt: at,
    );

/// The very receipt the server's Activity dispatch writes: it carries no
/// name, wording, note or decision.
ActivityRow statementReceiptRow({
  required String id,
  required String revisionId,
  required String eventType,
  required String presentationKey,
  required String title,
  required String body,
  required String address,
  required String createdAt,
}) => {
  ...attentionStreamRowWire(
    id: id,
    itemKind: 'receipt',
    beaconId: '',
    kind: 'reviewReady',
    title: title,
    createdAt: createdAt,
    presentationPayloadJson: jsonEncode({'eventType': eventType}),
  ),
  'body': body,
  'actionUrl': '/#$address',
  'sourceEventKey': '$eventType:$revisionId',
  'destinationKind': 'safeTerminal',
  'targetEntityId': revisionId,
  'presentationKey': presentationKey,
  for (final field in [
    'beaconId',
    'beaconTitle',
    'beaconAuthorId',
    'beaconAuthorName',
    'allowsForward',
  ])
    field: null,
};

/// The receipt of a feedback prompt as the server sends it: general wording of
/// its own, and the Request and [collaborators] read live for this answer.
ActivityRow feedbackReceiptRow({
  required String id,
  required String requestId,
  required String requestTitle,
  required List<Map<String, Object?>> collaborators,
  required String createdAt,
}) => {
  ...attentionStreamRowWire(
    id: id,
    itemKind: 'receipt',
    beaconId: '',
    kind: 'coordinationChanged',
    title: 'Give feedback',
    createdAt: createdAt,
    presentationPayloadJson: jsonEncode({
      'eventType': 'feedbackPrompt',
      'relatedBeaconId': requestId,
      'epoch': 1,
      'collaborators': collaborators,
    }),
  ),
  'category': 'connections',
  'body': 'What did they help with?',
  'actionUrl': '',
  'sourceEventKey': 'feedbackPrompt:P-$id',
  'destinationKind': 'safeTerminal',
  'targetEntityId': 'P-$id',
  'presentationKey': 'feedback_prompt',
  'relatedBeaconTitle': requestTitle,
  for (final field in [
    'beaconId',
    'beaconTitle',
    'beaconAuthorId',
    'beaconAuthorName',
    'allowsForward',
  ])
    field: null,
};
