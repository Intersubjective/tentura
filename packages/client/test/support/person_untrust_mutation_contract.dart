// The production unconfirmed UserVote request. Keep this independent of the
// generated operation: profile, People, graph and server PG tests share it.
const personUntrustMutationDocument = r'''
mutation UserVote($objectId: String!, $amount: Int!, $confirmTrustLoss: Boolean) {
  __typename
  userVote(confirmTrustLoss: $confirmTrustLoss, objectId: $objectId, amount: $amount)
}
''';

Map<String, Object> personUntrustMutationRequest(String personId) => {
  'query': personUntrustMutationDocument,
  'operationName': 'UserVote',
  'variables': {'objectId': personId, 'amount': 0, 'confirmTrustLoss': false},
};
