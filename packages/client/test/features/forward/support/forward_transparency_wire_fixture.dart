import 'forward_transparency_harness.dart';

final forwardTransparencyWireResponses = <String, Map<String, dynamic>>{
  'BeaconFetchById': {
    '__typename': 'query_root',
    'beacon_by_pk': {
      '__typename': 'beacon',
      'id': forwardRequestId,
      'title': 'Bring a ladder',
      'description': '',
      'created_at': '2026-10-20T12:00:00Z',
      'updated_at': '2026-10-20T12:00:00Z',
      'status': 0,
      'kind': 0,
      'cover_source': 0,
      'needs': '',
      'tags': '',
      'beacon_images': <Object>[],
      'help_offers_aggregate': _emptyOffers,
      'unanswered_help_offers': _emptyOffers,
      'admitted_helpers_aggregate': _emptyOffers,
      'post_draft_attachments': <Object>[],
      'active_help_offers': <Object>[],
      'participant_help_offers': <Object>[],
      'admitted_helpers': <Object>[],
      'is_discoverable': true,
      'viewer_can_forward': true,
      'can_read_content': true,
      'can_read_involvement': true,
      'forward_policy': 1,
      'access_level': 2,
      'access_reasons': 32,
      'author': {
        '__typename': 'user',
        'id': 'Uauthor000001',
        'display_name': 'Alex',
        'description': '',
      },
    },
  },
  'ForwardCandidatesFetch': {
    '__typename': 'query_root',
    'forwardCandidates': [
      {
        '__typename': 'v2_user',
        'id': forwardRecipient.id,
        'displayName': forwardRecipient.displayName,
        'description': '',
        'my_vote': 1,
        'trusts_viewer': true,
        'is_mutual_friend': true,
        'shares_active_context': true,
        'scores': <Object>[],
      },
    ],
  },
  'BeaconInvolvementData': {
    '__typename': 'query_root',
    'beaconInvolvement': {
      '__typename': 'v2_BeaconInvolvement',
      'forwardedToIds': <String>[],
      'helpOfferedIds': <String>[],
      'withdrawnIds': <String>[],
      'rejectedIds': <String>[],
      'watchingIds': <String>[],
      'onwardForwarderIds': <String>[],
      'declinedOfferIds': <String>[],
      'myForwardedRecipients': <Object>[],
    },
  },
};

const _emptyOffers = {
  '__typename': 'beacon_help_offer_aggregate',
  'aggregate': null,
};
