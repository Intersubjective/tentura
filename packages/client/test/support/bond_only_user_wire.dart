/// A UserPublicModel row for a person visible only through a shared Request.
Map<String, dynamic> bondOnlyUserWire({
  required String id,
  required String name,
}) => {
  '__typename': 'query_root',
  'forwardCandidates': [
    {
      '__typename': 'v2_user',
      'id': id,
      'displayName': name,
      'handle': null,
      'description': '',
      'my_vote': 0,
      'trusts_viewer': false,
      'is_mutual_friend': false,
      'scores': <Object>[],
      'shares_active_context': true,
      'image': null,
      'user_presence': null,
      'user_availability': null,
    },
  ],
};
