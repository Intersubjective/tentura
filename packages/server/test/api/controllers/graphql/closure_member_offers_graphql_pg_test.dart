@Tags(['pg'])
library;

import 'dart:convert';

import 'package:graphql_server2/graphql_server2.dart' show GraphQL;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart'
    show UnauthorizedException;
import 'package:tentura_server/domain/port/forward_edge_repository_port.dart';
import 'package:tentura_server/env.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';

const _beaconId = 'Bcloffers0001';
const _reviewRequestId = 'Bcloffers0002';
const _authorId = 'Uclofferauth1';
const _helperId = 'Uclofferhelp1';
const _activeHelperId = 'Uclofferhelp2';
const _forwardedHelperId = 'Uclofferhelp3';
const _offers = {
  _helperId: (tags: ['time', 'skill'], text: 'I can repair two bicycles.'),
  _activeHelperId: (tags: ['money'], text: 'I can pay for spare parts.'),
  _forwardedHelperId: (tags: ['time'], text: 'I can staff the sign-in table.'),
};

const _closureState = r'''
query ClosureState($beaconId: String!) {
  closureState(beaconId: $beaconId) {
    role
    status
    members { id offerText notInRequest }
  }
}
''';

const _discussionState = r'''
query DiscussionState($beaconId: String!) {
  BeaconRoomStateGet(beaconId: $beaconId) { beaconId }
}
''';

const _helpOffers = r'''
query HelpOffers($id: String!) {
  helpOffersWithCoordination(id: $id) { userId message }
}
''';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CLOSURE_MEMBER_OFFERS_TEST_DB',
    defaultNamePrefix: 'tentura_test_closure_member_offers',
  );
  final skipReason = await pgSkipReason(target);
  late GraphQL graph;

  group('Closure state member offers', () {
    late Connection writer;

    Future<void> seedOffers(String beaconId) async {
      for (final MapEntry(key: helperId, value: offer) in _offers.entries) {
        await writer.execute(
          Sql.named('''
INSERT INTO public.beacon_help_offer (beacon_id, user_id, status, help_type, message)
VALUES (@beaconId, @helperId, 0, @tags, @text)
'''),
          parameters: {
            'beaconId': beaconId,
            'helperId': helperId,
            'tags': jsonEncode(offer.tags),
            'text': offer.text,
          },
        );
      }
    }

    Future<Map<String, dynamic>> run(
      String document, {
      required String viewerId,
      Map<String, dynamic> variables = const {},
    }) async =>
        await graph.parseAndExecute(
              document,
              variableValues: variables,
              globalVariables: {kGlobalInputQueryJwt: JwtEntity(sub: viewerId)},
            )
            as Map<String, dynamic>;

    setUpAll(() async {
      final session = await setUpDisposablePgWriter(
        target: target,
        lastInclusiveVersion: '0436',
      );
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      writer = session.writer;
      for (final (index, id) in [_authorId, ..._offers.keys].indexed) {
        await writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
          parameters: {
            'id': id,
            'key': pgTestPublicKey('closureoffers', index + 1),
          },
        );
      }
      await writer.execute('''
INSERT INTO public.beacon (id, user_id, title, description, status)
VALUES ('$_beaconId', '$_authorId', 'Repair day', 'Fix bikes together',
        ${BeaconStatus.reviewOpen.smallintValue})
''');
      await writer.execute('''
INSERT INTO public.beacon_closure (beacon_id, epoch, status, opened_at, closes_at)
VALUES ('$_beaconId', 1, 0, now(), now() + interval '6 days')
''');
      await seedOffers(_beaconId);
      for (final helperId in _offers.keys) {
        await writer.execute(
          Sql.named('''
INSERT INTO public.beacon_closure_member (beacon_id, epoch, user_id, active_at_open)
VALUES (@beaconId, 1, @helperId, true)
'''),
          parameters: {'beaconId': _beaconId, 'helperId': helperId},
        );
      }

      final db = target.databaseEnv;
      await configureDependencies(
        Env(
          environment: Environment.dev,
          serverUri: Uri.parse('http://127.0.0.1:2080'),
          publicKey: Env.kJwtPublicKey,
          privateKey: Env.kJwtPrivateKey,
          pgHost: db.pgHost,
          pgPort: db.pgPort,
          pgDatabase: db.pgDatabase,
          pgUsername: db.pgUsername,
          pgPassword: db.pgPassword,
          publicOrigin: 'http://127.0.0.1:2080',
          workersCount: 1,
          printEnv: false,
          isDebugModeOn: false,
        ),
      );
      addTearDown(getIt.reset);
      await getIt.allReady(ignorePendingAsyncCreation: true);
      graph = graphqlSchema;
    });

    Future<Map<String, dynamic>> closureState(
      String viewerId,
      String beaconId,
    ) async =>
        (await run(
              _closureState,
              viewerId: viewerId,
              variables: {'beaconId': beaconId},
            ))['closureState']
            as Map<String, dynamic>;

    Future<Map<String, Object?>> memberField(
      String viewerId,
      String role,
      String field,
    ) async {
      final state = await closureState(viewerId, _beaconId);
      expect(state['role'], role);
      final members = (state['members'] as List).cast<Map<String, dynamic>>();
      expect(
        members.map((member) => member['id']),
        unorderedEquals(_offers.keys),
      );
      return {
        for (final member in members) member['id'] as String: member[field],
      };
    }

    for (final (viewer, role) in [
      (_authorId, 'author'),
      (_helperId, 'voter'),
    ]) {
      test(
        'Tag-free V2 schema keeps original member offers visible to the $role without exposing stored categories',
        () async {
          // Each stored offer has nonempty historical categories. The message
          // must still be readable, but even explicit field discovery is closed.
          expect(await memberField(viewer, role, 'offerText'), {
            for (final entry in _offers.entries) entry.key: entry.value.text,
          });
          final result = await run(
            '{ __type(name: "ClosureMember") { fields(includeDeprecated: true) { name } } }',
            viewerId: viewer,
          );
          final member = result['__type'] as Map<String, dynamic>;
          final names = (member['fields'] as List)
              .cast<Map<String, dynamic>>()
              .map((field) => field['name']);
          expect(names, containsAll(['id', 'offerText', 'notInRequest']));
          expect(names, isNot(contains('helpTypes')));
        },
      );

      test('$role sees each member’s original offer message', () async {
        expect(await memberField(viewer, role, 'offerText'), {
          for (final MapEntry(key: id, value: offer) in _offers.entries)
            id: offer.text,
        });
      });
    }

    test(
      'a Field helper who withdraws keeps closure membership but cannot see other helpers’ offers',
      () async {
        // The two unforwarded helpers can discover the open Request through
        // reciprocal trust. Only the third helper has a delivery edge.
        await writer.execute('''
INSERT INTO public.beacon
  (id, user_id, title, description, status, published_at, is_discoverable)
VALUES ('$_reviewRequestId', '$_authorId', 'Repair day', 'Fix bikes together',
        ${BeaconStatus.open.smallintValue}, now(), true)
''');
        await writer.execute('''
INSERT INTO public.vote_user (subject, object, amount) VALUES
  ('$_authorId', '$_helperId', 1), ('$_helperId', '$_authorId', 1),
  ('$_authorId', '$_activeHelperId', 1), ('$_activeHelperId', '$_authorId', 1)
''');
        await getIt<ForwardEdgeRepositoryPort>().create(
          beaconId: _reviewRequestId,
          senderId: _authorId,
          recipientId: _forwardedHelperId,
          note: 'Please take a look',
        );
        Future<Map<String, dynamic>> readDiscussion(String viewerId) => run(
          _discussionState,
          viewerId: viewerId,
          variables: {'beaconId': _reviewRequestId},
        );

        Future<Map<String, dynamic>> readOffers(String viewerId) => run(
          _helpOffers,
          viewerId: viewerId,
          variables: {'id': _reviewRequestId},
        );

        Matcher denied(String description) => throwsA(
          isA<UnauthorizedException>().having(
            (error) => error.description,
            'description',
            description,
          ),
        );
        final discussionDenied = denied('Room access required');
        await expectLater(readDiscussion(_helperId), discussionDenied);
        expect(
          (await readOffers(_helperId))['helpOffersWithCoordination'],
          isEmpty,
        );

        for (final MapEntry(key: helperId, value: offer) in _offers.entries) {
          final offered = await run(
            r'''
mutation OfferHelp($id: String!, $text: String) {
  beaconOfferHelp(id: $id, message: $text)
}
''',
            viewerId: helperId,
            variables: {
              'id': _reviewRequestId,
              'text': offer.text,
            },
          );
          expect(offered['beaconOfferHelp'], isTrue);
        }
        await expectLater(readDiscussion(_helperId), discussionDenied);

        for (final helperId in _offers.keys) {
          final response = await run('''
mutation {
  acceptHelpOffer(id: "$_reviewRequestId", offerUserId: "$helperId") { beaconId }
}
''', viewerId: _authorId);
          expect(response['acceptHelpOffer'], {'beaconId': _reviewRequestId});
        }
        expect((await readDiscussion(_helperId))['BeaconRoomStateGet'], {
          'beaconId': _reviewRequestId,
        });
        expect(
          (await readOffers(_helperId))['helpOffersWithCoordination'],
          contains(containsPair('message', _offers[_activeHelperId]!.text)),
        );
        final close = await run('''
mutation { beaconClose(beaconId: "$_reviewRequestId") }
''', viewerId: _authorId);
        expect(close['beaconClose'], isTrue);

        Future<Map<String, Map<String, dynamic>>> readMembers(
          String viewerId,
          String role,
        ) async {
          final state = await closureState(viewerId, _reviewRequestId);
          expect(state['role'], role);
          expect(state['status'], 0, reason: 'The Request is in live review');
          final members = (state['members'] as List)
              .cast<Map<String, dynamic>>();
          expect(
            members.map((row) => row['id']),
            unorderedEquals(_offers.keys),
          );
          return {for (final row in members) row['id'] as String: row};
        }

        void expectActiveOffer(
          Map<String, Map<String, dynamic>> members,
          String helperId,
        ) {
          final offer = _offers[helperId]!;
          final row = members[helperId]!;
          expect(row['notInRequest'], isFalse);
          expect(row['offerText'], offer.text);
        }

        Future<void> withdraw(String helperId) async {
          final withdrawal = await run('''
mutation { beaconWithdraw(id: "$_reviewRequestId", withdrawReason: "timing") }
''', viewerId: helperId);
          expect(withdrawal['beaconWithdraw'], isTrue);
        }

        const remainingHelpers = [_activeHelperId, _forwardedHelperId];
        final beforeWithdrawal = await readMembers(_helperId, 'voter');
        expect(beforeWithdrawal[_helperId]!['notInRequest'], isFalse);
        for (final helperId in remainingHelpers) {
          expectActiveOffer(beforeWithdrawal, helperId);
        }

        await withdraw(_helperId);
        await expectLater(readDiscussion(_helperId), discussionDenied);
        await expectLater(
          readOffers(_helperId),
          denied('Viewer cannot read request involvement'),
        );

        for (final (viewer, role) in [
          (_authorId, 'author'),
          (_activeHelperId, 'voter'),
        ]) {
          final members = await readMembers(viewer, role);
          expect(members[_helperId]!['notInRequest'], isTrue);
          for (final helperId in remainingHelpers) {
            expectActiveOffer(members, helperId);
          }
        }

        final formerHelperView = await readMembers(_helperId, 'member');
        expect(formerHelperView[_helperId]!['notInRequest'], isTrue);
        for (final helperId in remainingHelpers) {
          expect(formerHelperView[helperId]!['notInRequest'], isFalse);
        }

        // A forward keeps involvement access even for a non-voting former
        // helper. Check that the closure role alone doesn't decide visibility.
        await withdraw(_forwardedHelperId);
        final forwardedView = await readMembers(_forwardedHelperId, 'member');
        expect(forwardedView[_forwardedHelperId]!['notInRequest'], isTrue);
        expectActiveOffer(forwardedView, _activeHelperId);

        // Both other offers were still active in this snapshot. The former
        // helper's own row is checked for membership, not offer visibility.
        expect(
          {
            for (final helperId in remainingHelpers)
              helperId: formerHelperView[helperId],
          },
          {
            for (final helperId in remainingHelpers)
              helperId: containsPair('offerText', isNull),
          },
        );
      },
    );
  }, skip: skipReason ?? false);
}
