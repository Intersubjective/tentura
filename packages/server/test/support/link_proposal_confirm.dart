import 'dart:convert';

import 'package:test/test.dart';

/// Sends one V2 GraphQL request as the account answering the proposal.
typedef AccountGraphql =
    Future<Map<String, Object?>> Function(
      String query,
      Map<String, Object?> variables,
    );

/// A manual link only proposes the merge. The linked account answers
/// «That's me» to its one pending proposal, which merges the owner's entry
/// onto it.
Future<void> confirmPendingLink(AccountGraphql asAccount) async {
  final read = await asAccount('{ phantomLinkProposals { id } }', const {});
  expect(read['errors'], isNull, reason: jsonEncode(read));
  final data = read['data']! as Map<String, Object?>;
  final proposals = (data['phantomLinkProposals']! as List<Object?>)
      .cast<Map<String, Object?>>();
  expect(
    proposals,
    hasLength(1),
    reason: 'The account has exactly the one proposal to confirm.',
  );
  final answer = await asAccount(
    r'mutation Confirm($id: String!) {'
    r' phantomLinkProposalAnswer(id: $id, confirm: true) }',
    {'id': proposals.single['id']},
  );
  expect(answer, {
    'data': {'phantomLinkProposalAnswer': true},
  }, reason: jsonEncode(answer));
}
