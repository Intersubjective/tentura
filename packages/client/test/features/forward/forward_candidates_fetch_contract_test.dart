import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../support/forward_unanswered_contract.dart';
import '../../support/typography_expectations.dart';
import 'support/forward_screen_wire_harness.dart';

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets('ForwardCandidatesFetch requests the unanswered Request count', (
    tester,
  ) async {
    final wire = ForwardScreenWire(
      people: [wireForwardPerson('Uanna00000001', 'Anna')],
    );
    final documents = <String>[];
    wire.onOperation = (request, document) {
      if (request.operationName == 'ForwardCandidatesFetch') {
        documents.add(document);
      }
    };
    await wire.run(tester, () async {
      expect(documents, isNotEmpty);
      expect(documents, everyElement(contains(unansweredField)));
    });
  });

  test(
    'ForwardCandidatesFetch queries V2 forwardCandidates via UserPublicModel',
    () {
      final source = File(
        'lib/features/forward/data/gql/forward_candidates_fetch.graphql',
      ).readAsStringSync();
      expect(source, contains('query ForwardCandidatesFetch'));
      expect(source, contains(r'forwardCandidates(context: $context)'));
      expect(source, contains('...UserPublicModel'));
      expect(
        File('lib/data/gql/user_public_model.graphql').readAsStringSync(),
        allOf(contains('mutual_since'), contains('forward_reach')),
      );
      expect(source, isNot(contains('mutually_visible_users')));
      expect(source, isNot(contains('UserModel')));
    },
  );
}
