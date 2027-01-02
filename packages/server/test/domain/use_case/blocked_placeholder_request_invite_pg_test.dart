@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/port/phantom_merge_wake_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_case.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/link_proposal_confirm.dart';
import '../../support/owner_graph_contention.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/session_database_di_harness.dart';
import '../../support/post_pending_forward_pg_fixture.dart';

const _owner = 'U0a1100000001';
const _joiner = 'U0a1100000002';
const _note = 'Could you bring a spare shovel?';
const _unknownInvitePreview = {
  'inviter': null,
  'codeStatus': 'invalid',
  'callerStatus': 'anonymous',
  'suggestedAction': 'invalid',
};
const _blockedRequestPreview = {
  'inviter': null,
  'codeStatus': 'blocked',
  'callerStatus': 'existing-user',
  'suggestedAction': 'blocked',
};

typedef _Row = Map<String, Object?>;

Matcher _hasFields(_Row expected) => allOf([
  for (final field in expected.entries) containsPair(field.key, field.value),
]);
typedef _Pending = ({String id, String request, String person, String invite});

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_BLOCKED_PLACEHOLDER_INVITE_TEST_DB',
    defaultNamePrefix: 'tentura_test_blocked_placeholder_invite',
    useDevBindings: true,
  );
  final skip = await pgSkipReason(target);

  group('Blocked placeholder Request invites', () {
    late _Fixture fixture;
    late Handler api;

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      await enforceOwnerScope(session);
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      getIt.registerSingleton<PhantomMergeWakePort>(
        const PhantomMergeWakePort.disabled(),
      );
      await configureSessionDatabaseTestGraph(target.databaseEnv);
      fixture = _Fixture(session.writer);
    });

    const title = 'Plant the community garden';
    const excerpt = 'Bring a spare shovel.';

    setUp(() async {
      await fixture.reset();
      api = (await getIt.getAsync<RootRouter>()).routeHandler();
    });

    Future<_Pending> shareRequest() async => fixture.pending(
      request: await fixture.request(title: title, description: excerpt),
    );

    group('Posts pending for saved people', () {
      test(
        'a blocked caller cannot distinguish an invite scoped to a pending Post from an unknown code',
        () async {
          final share = await shareRequest();
          final post = await seedPendingPost(
            fixture._writer,
            owner: _owner,
            phantoms: [share.person],
          );
          await fixture.insertBlock(_owner, _joiner);

          Future<_Row> read(String code, String id) =>
              _inviteRequest(api, 'GET', _previewPath(code, id), _joiner);
          final unknown = await read(generateId('I'), post);
          expect(unknown, _unknownInvitePreview);
          expect(
            await read(share.invite, share.request),
            _blockedRequestPreview,
          );
          expect(await read(share.invite, post), unknown);
        },
      );

      for (final requestEdge in [false, true]) {
        test(
          requestEdge
              ? 'a live Request edge preserves the blocked recipient’s plain invite preview'
              : 'a live Post edge alone grants no plain invite preview to a blocked recipient',
          () async {
            final share = await shareRequest();
            final post = await seedPendingPost(
              fixture._writer,
              owner: _owner,
              phantoms: [share.person],
            );
            await fixture.addLiveForward(
              requestEdge ? share.request : post,
              _joiner,
            );
            await fixture.insertBlock(_owner, _joiner);

            Future<_Row> read(String code) => _inviteRequest(
              api,
              'GET',
              '/api/v2/invite/$code/preview',
              _joiner,
            );
            final actual = await read(share.invite);
            if (requestEdge) {
              expect(
                actual,
                _hasFields({
                  'inviter': null,
                  'codeStatus': 'available',
                  'callerStatus': 'existing-user',
                }),
              );
            } else {
              final unknown = await read(generateId('I'));
              expect(unknown, _unknownInvitePreview);
              expect(actual, unknown);
            }
          },
        );
      }
    });

    group('Blocked personal handover for mixed Request and Post shares', () {
      for (final (label, blocker, blocked, inherited) in [
        ('the author blocks the caller', _owner, _joiner, false),
        ('the caller blocks the author', _joiner, _owner, false),
        (
          'the caller inherits a block against the author',
          _joiner,
          _owner,
          true,
        ),
      ]) {
        test(
          'preview is inert and claiming refuses both shares when $label',
          () async {
            final share = await shareRequest();
            final other = await getIt<PhantomCase>().create(
              ownerId: _owner,
              name: 'Other neighbour',
            );
            await getIt<PhantomCase>().saveInvite(
              ownerId: _owner,
              id: other,
              rotate: false,
            );
            final post = await seedPendingPost(
              fixture._writer,
              owner: _owner,
              phantoms: [share.person, other],
            );
            Future<List<_Row>> snapshot() =>
                pendingForwardSnapshot(fixture._writer, _owner);
            final before = await snapshot();
            expect(
              before.map((r) => (r['phantom_id'], r['beacon_id'], r['state'])),
              unorderedEquals([
                (share.person, share.request, 'pending'),
                (share.person, post, 'pending'),
                (other, post, 'pending'),
              ]),
            );
            if (inherited) {
              final origin = await fixture.addUser();
              await fixture.insertBlock(blocker, origin);
              await fixture.sql(
                '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @origin)
''',
                {'blocker': blocker, 'blocked': blocked, 'origin': origin},
              );
            } else {
              await getIt<UserBlockCase>().block(
                blockerId: blocker,
                blockedId: blocked,
                cascadeMode: 0,
              );
            }
            final afterBlock = await snapshot();
            final unknownCode = generateId('I');
            final afterPreview = <String, List<_Row>>{};
            for (final method in ['GET', 'POST']) {
              final unknown = await _inviteRequest(
                api,
                method,
                _previewPath(unknownCode, post),
                _joiner,
              );
              final actual = await _inviteRequest(
                api,
                method,
                _previewPath(share.invite, post),
                _joiner,
              );
              expect(unknown, _unknownInvitePreview);
              expect(actual, unknown, reason: method);
              afterPreview[method] = await snapshot();
            }
            final unknown = await _inviteResponse(
              api,
              'POST',
              _acceptPath(unknownCode),
              _joiner,
            );
            final refused = await _inviteResponse(
              api,
              'POST',
              _acceptPath(share.invite),
              _joiner,
            );
            expect(unknown.status, 404, reason: unknown.body);
            expect(refused.status, unknown.status, reason: refused.body);
            expect(
              jsonDecode(refused.body.replaceAll(share.invite, '<code>')),
              jsonDecode(unknown.body.replaceAll(unknownCode, '<code>')),
            );
            expect(await snapshot(), [
              for (final row in before)
                if (row['phantom_id'] == share.person)
                  _hasFields({
                    'id': row['id'],
                    'beacon_id': row['beacon_id'],
                    'state': 'lapsed',
                    'forward_edge_id': null,
                  })
                else
                  row,
            ]);
            for (final id in [share.request, post]) {
              expect(await fixture.edgesToRecipient(id, _joiner), isEmpty);
              expect(await fixture.canRead(id, _joiner), isFalse);
            }
            await fixture.expectUnmerged(share);
            expect(
              {'block': afterBlock, ...afterPreview},
              {'block': before, 'GET': before, 'POST': before},
            );
          },
        );
      }
    });

    group('Placeholder forwards after a block', () {
      test(
        'the sent forward keeps the linked account name after a block',
        () async {
          const accountName = 'Avery Chen';
          const privateName = 'Avery from gardening';
          await fixture.sql(
            'UPDATE public."user" SET display_name = @name WHERE id = @user',
            {'name': accountName, 'user': _joiner},
          );
          await fixture.sql(
            '''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@author, @recipient, 1), (@recipient, @author, 1)
''',
            {'author': _owner, 'recipient': _joiner},
          );
          final share = await fixture.pending(name: privateName);

          Future<_Row> readForward() async {
            final reply = await _authorGraphql(
              api,
              r'''
query SentForwardNames($request: String!) {
  beaconPendingForwards(beaconId: $request) { id displayName state }
}''',
              {'request': share.request},
            );
            expect(reply['errors'], isNull, reason: jsonEncode(reply));
            return ((reply['data']! as _Row)['beaconPendingForwards']! as List)
                .cast<_Row>()
                .singleWhere((row) => row['id'] == share.id);
          }

          expect((await readForward())['displayName'], privateName);
          expect(
            await _authorGraphql(
              api,
              r'''
mutation LinkForwardRecipient($person: String!, $user: String!) {
  phantomLink(phantomId: $person, userId: $user)
}''',
              {'person': share.person, 'user': _joiner},
            ),
            {
              'data': {'phantomLink': true},
            },
          );
          await confirmPendingLink(
            (query, variables) =>
                _authorGraphql(api, query, variables, actor: _joiner),
          );
          expect(await readForward(), {
            'id': share.id,
            'displayName': accountName,
            'state': 'offered',
          });

          await getIt<UserBlockCase>().block(
            blockerId: _owner,
            blockedId: _joiner,
            cascadeMode: 0,
            confirmTrustLoss: true,
          );
          final directory = Platform.environment['TENTURA_NAME_WIRE_DIR'];
          if (directory != null) {
            final reply = await _authorGraphql(
              api,
              r'''
query SentForwardNamesWire($request: String!) {
  beaconPendingForwards(beaconId: $request) {
    __typename
    id
    phantomId
    senderId
    displayName
    state
    isAccount
    mergeId
  }
}''',
              {'request': share.request},
            );
            expect(reply['errors'], isNull, reason: jsonEncode(reply));
            await File('$directory/linked.json').writeAsString(
              jsonEncode({
                'authorId': _owner,
                'requestId': share.request,
                'body': jsonEncode({
                  'data': {
                    '__typename': 'query_root',
                    ...reply['data']! as _Row,
                  },
                }),
              }),
            );
          }
          expect(await readForward(), {
            'id': share.id,
            'displayName': accountName,
            'state': 'lapsed',
          });
        },
      );

      test(
        'a block withdraws a linked offer or refuses an invite claim without delivery',
        () async {
          final outcomes = <String, Object?>{};
          final expected = <String, Object?>{};
          for (final (direction, blocker, blocked) in [
            ('recipient blocks author', _joiner, _owner),
            ('author blocks recipient', _owner, _joiner),
          ]) {
            await fixture.reset();
            await fixture.sql(
              '''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@author, @recipient, 1), (@recipient, @author, 1)
''',
              {'author': _owner, 'recipient': _joiner},
            );
            final request = await fixture.request();
            final linked = await fixture.pending(
              request: request,
              name: 'Priv',
            );
            final unrelated = await fixture.pending(
              request: request,
              name: 'Anya',
            );

            expect(
              await _authorGraphql(
                api,
                r'''
mutation Link($person: String!, $user: String!) {
  phantomLink(phantomId: $person, userId: $user)
}''',
                {'person': linked.person, 'user': _joiner},
              ),
              {
                'data': {'phantomLink': true},
              },
            );
            await confirmPendingLink(
              (query, variables) =>
                  _authorGraphql(api, query, variables, actor: _joiner),
            );
            final offered = await _authorForwardRows(api, request);
            final merge = offered.singleWhere(
              (row) => row['id'] == linked.id,
            )['mergeId'];
            expect(merge, isA<String>());
            expect(
              offered,
              unorderedEquals([
                {'id': linked.id, 'state': 'offered', 'mergeId': merge},
                {'id': unrelated.id, 'state': 'pending', 'mergeId': null},
              ]),
            );

            await getIt<UserBlockCase>().block(
              blockerId: blocker,
              blockedId: blocked,
              cascadeMode: 0,
              confirmTrustLoss: true,
            );
            final afterBlock = await _authorForwardRows(api, request);
            Future<_Row> confirm(String id) => _authorGraphql(
              api,
              r'''
mutation Confirm($id: String!, $merge: String) {
  phantomForwardConfirm(id: $id, mergeId: $merge)
}''',
              {'id': id, 'merge': merge},
            );
            final unknownId = generateId('PF');
            final unknown = await confirm(unknownId);
            expect(
              unknown['errors'],
              [containsPair('extensions', containsPair('code', '1002'))],
            );
            outcomes[direction] = {
              'forwards': afterBlock,
              'confirmation': jsonDecode(
                jsonEncode(
                  await confirm(linked.id),
                ).replaceAll(linked.id, '<id>'),
              ),
              'recipient edges': await fixture.edgesToRecipient(
                request,
                _joiner,
              ),
              'recipient can read': await fixture.canRead(request, _joiner),
            };
            expected[direction] = {
              'forwards': unorderedEquals([
                {'id': linked.id, 'state': 'lapsed', 'mergeId': null},
                {'id': unrelated.id, 'state': 'pending', 'mergeId': null},
              ]),
              'confirmation': jsonDecode(
                jsonEncode(unknown).replaceAll(unknownId, '<id>'),
              ),
              'recipient edges': isEmpty,
              'recipient can read': false,
            };
          }
          await fixture.reset();
          final request = await fixture.request(
            title: title,
            description: excerpt,
          );
          final phantoms = getIt<PhantomCase>();
          final person = await phantoms.create(ownerId: _owner, name: 'Priv');
          final code = await phantoms.saveInvite(
            ownerId: _owner,
            id: person,
            rotate: false,
          );
          final share = await fixture.pending(person: person, request: request);
          final unrelated = await fixture.pending(
            request: request,
            name: 'Anya',
          );
          expect(share.invite, code);
          expect(unrelated.invite, isNot(code));

          await getIt<UserBlockCase>().block(
            blockerId: _owner,
            blockedId: _joiner,
            cascadeMode: 0,
          );
          await _expectForwardStates(api, request, {
            share.id: 'pending',
            unrelated.id: 'pending',
          });
          final unknown = generateId('I');
          final unknownPreview = await _inviteResponse(
            api,
            'GET',
            _previewPath(unknown, share.request),
            _joiner,
          );
          final blockedPreview = await _inviteResponse(
            api,
            'GET',
            _previewPath(code, share.request),
            _joiner,
          );
          final previewBody = jsonDecode(blockedPreview.body) as _Row;
          expect(blockedPreview.status, 200);
          expect(unknownPreview.status, 200);
          expect(jsonDecode(unknownPreview.body), _unknownInvitePreview);
          expect(previewBody, _blockedRequestPreview);

          final unknownClaim = await _inviteResponse(
            api,
            'POST',
            _acceptPath(unknown),
            _joiner,
          );
          final blockedClaim = await _inviteResponse(
            api,
            'POST',
            _acceptPath(code),
            _joiner,
          );
          expect(unknownClaim.status, 404);
          expect(blockedClaim.status, 404);
          expect(
            jsonDecode(blockedClaim.body.replaceAll(code, '<code>')),
            jsonDecode(unknownClaim.body.replaceAll(unknown, '<code>')),
          );
          for (final secret in [share.request, title, excerpt]) {
            expect(blockedPreview.body, isNot(contains(secret)));
            expect(blockedClaim.body, isNot(contains(secret)));
          }
          final afterClaim = await _authorForwardRows(api, share.request);
          await fixture.runMergeWorker();
          await fixture.expectUnmerged(share);
          expect(
            await fixture.rows(
              '''
SELECT id FROM public.phantom_merge_job
WHERE phantom_id = @person AND user_id = @user AND state = 'done'
''',
              {'person': share.person, 'user': _joiner},
            ),
            isEmpty,
          );
          expect(
            await fixture.edgesToRecipient(share.request, _joiner),
            isEmpty,
          );
          expect(await fixture.canRead(share.request, _joiner), isFalse);
          expect(
            afterClaim,
            unorderedEquals([
              {'id': share.id, 'state': 'lapsed', 'mergeId': null},
              {'id': unrelated.id, 'state': 'pending', 'mergeId': null},
            ]),
          );

          expect(outcomes, expected);
        },
      );
    });

    for (final (direction, blocker, blocked) in [
      ('the issuer blocks the caller', _owner, _joiner),
      ('the caller blocks the issuer', _joiner, _owner),
    ]) {
      test(
        'an unused invite preview matches an unknown code when $direction',
        () async {
          final otherCaller = await fixture.addUser();
          final invite = await getIt<InvitationCase>().create(
            userId: _owner,
            addresseeName: 'Morgan',
          );
          Future<({int status, String body})> preview(
            String code,
            String actor,
          ) => _inviteResponse(
            api,
            'GET',
            '/api/v2/invite/$code/preview',
            actor,
          );

          final available = await preview(invite.id, _joiner);
          expect(available.status, 200);
          expect(
            jsonDecode(available.body),
            _hasFields({
              'codeStatus': 'available',
              'inviter': containsPair('id', _owner),
            }),
          );

          await getIt<UserBlockCase>().block(
            blockerId: blocker,
            blockedId: blocked,
            cascadeMode: 0,
          );

          final unknown = await preview(generateId('I'), _joiner);
          expect(unknown.status, 200);
          expect(jsonDecode(unknown.body), {
            'inviter': null,
            'codeStatus': 'invalid',
            'callerStatus': 'anonymous',
            'suggestedAction': 'invalid',
          });
          expect(await preview(invite.id, _joiner), unknown);
          final unblocked = await preview(invite.id, otherCaller);
          expect(unblocked.status, 200);
          expect(
            jsonDecode(unblocked.body),
            _hasFields({
              'codeStatus': 'available',
              'inviter': containsPair('id', _owner),
            }),
          );
        },
      );
    }

    for (final (direction, blocker, blocked) in [
      ('the author blocks the caller', _owner, _joiner),
      ('the caller blocks the author', _joiner, _owner),
    ]) {
      test(
        'a forwarded Request invite preview matches an unknown code when $direction',
        () async {
          final bob = await fixture.addUser();
          final request = await fixture.request(
            title: title,
            description: excerpt,
          );
          await fixture.addLiveForward(request, bob);
          final invite = await getIt<InvitationCase>().create(
            userId: bob,
            addresseeName: 'Carol',
            beaconId: request,
          );

          Future<_Row> preview(String code, String caller) => _inviteRequest(
            api,
            'GET',
            '/api/v2/invite/$code/preview',
            caller,
          );

          final availableExcerpt = _hasFields({
            'codeStatus': 'available',
            'beacon': _hasFields({
              'id': request,
              'title': title,
              'description': excerpt,
            }),
          });
          expect(await preview(invite.id, _joiner), availableExcerpt);

          await getIt<UserBlockCase>().block(
            blockerId: blocker,
            blockedId: blocked,
            cascadeMode: 0,
          );

          expect(await preview(invite.id, bob), availableExcerpt);
          final unknownPreview = await preview(generateId('I'), _joiner);
          expect(unknownPreview, {
            'inviter': null,
            'codeStatus': 'invalid',
            'callerStatus': 'anonymous',
            'suggestedAction': 'invalid',
          });
          expect(await preview(invite.id, _joiner), unknownPreview);
        },
      );
    }

    for (final (direction, visitorBlocksOwner) in [
      ('the visitor blocks the owner', true),
      ('the owner blocks the visitor', false),
    ]) {
      Future<void> blockVisitor(String visitor) => getIt<UserBlockCase>().block(
        blockerId: visitorBlocksOwner ? visitor : _owner,
        blockedId: visitorBlocksOwner ? _owner : visitor,
        cascadeMode: 0,
      );

      test(
        'a landing opening lapses only the opened Request when $direction',
        () async {
          final first = await shareRequest();
          final second = await fixture.pending(person: first.person);
          expect(second.invite, first.invite);
          final visitor = await fixture.addUser();
          await blockVisitor(visitor);
          final before = await fixture.forwardRow(second);

          // The landing authenticates by session cookie, not a bearer token.
          final sessions = getIt<SessionCase>();
          final token = await sessions.createSession(accountId: visitor);
          final path = _previewPath(first.invite, first.request);
          final response = await api(
            Request(
              'GET',
              Uri.parse('http://127.0.0.1:2080$path'),
              headers: {
                'cookie': '${sessions.sessionCookieName()}=$token',
                'sec-fetch-site': 'same-origin',
                'X-Tentura-Invite-Opening': '1',
              },
            ),
          );
          final body = await response.readAsString();
          expect(response.statusCode, 200, reason: body);
          expect(jsonDecode(body), _blockedRequestPreview);
          await _expectForwardStates(api, first.request, {first.id: 'lapsed'});
          expect(await fixture.forwardRow(second), before);

          expect(
            await _inviteRequest(
              api,
              'POST',
              _acceptPath(second.invite),
              _joiner,
            ),
            containsPair('ok', true),
          );
          await fixture.runMergeWorker();
          expect(
            await fixture.forwardRow(second),
            _hasFields({'state': 'delivered', 'recipient_id': _joiner}),
          );
          expect(await fixture.canRead(second.request, _joiner), isTrue);
        },
      );

      test(
        'a third-party invite preview preserves delivery when $direction',
        () async {
          final first = await shareRequest();
          final second = await fixture.pending(person: first.person);
          final visitor = await fixture.addUser();
          await blockVisitor(visitor);
          final beforePreview = {
            for (final share in [first, second])
              share.request: await fixture.forwardRow(share),
          };
          for (final row in beforePreview.values) {
            expect(
              row,
              _hasFields({
                'state': 'pending',
                'lapse_reason': null,
                'resolved_at': null,
                'recipient_id': null,
                'forward_edge_id': null,
              }),
            );
          }

          final unknownPreview = await _inviteRequest(
            api,
            'GET',
            _previewPath(generateId('I'), first.request),
            visitor,
          );
          final blockedPreview = await _inviteRequest(
            api,
            'GET',
            _previewPath(first.invite, first.request),
            visitor,
          );
          expect(unknownPreview, _unknownInvitePreview);
          expect(blockedPreview, _blockedRequestPreview);
          final afterPreview = {
            for (final share in [first, second])
              share.request: await fixture.forwardRow(share),
          };

          expect(
            await _inviteRequest(
              api,
              'POST',
              _acceptPath(first.invite),
              _joiner,
            ),
            containsPair('ok', true),
          );
          await fixture.runMergeWorker();
          expect(await fixture.mergeJob(first), containsPair('state', 'done'));

          final delivered = await fixture.forwardRow(first);
          expect(
            {
              'forwards after preview': afterPreview,
              'forward after claim': delivered,
              'recipient edges': await fixture.edgesToRecipient(
                first.request,
                _joiner,
              ),
              'recipient can read': await fixture.canRead(
                first.request,
                _joiner,
              ),
            },
            {
              'forwards after preview': beforePreview,
              'forward after claim': _hasFields({
                'state': 'delivered',
                'recipient_id': _joiner,
                'forward_edge_id': isA<String>(),
              }),
              'recipient edges': [
                {'id': delivered['forward_edge_id'], 'cancelled_at': null},
              ],
              'recipient can read': true,
            },
          );
        },
      );
    }

    for (final (direction, blocker, blocked) in [
      ('the owner blocks the invitee', _owner, _joiner),
      ('the invitee blocks the owner', _joiner, _owner),
    ]) {
      Future<void> blockPair() => getIt<UserBlockCase>().block(
        blockerId: blocker,
        blockedId: blocked,
        cascadeMode: 0,
      );

      test('the preview hides Request details when $direction', () async {
        final share = await shareRequest();
        final other = await fixture.addUser();
        final control = await fixture.pending(request: share.request);
        final visible = await _inviteRequest(
          api,
          'GET',
          _previewPath(share.invite, share.request),
          _joiner,
        );
        expect(visible, containsPair('codeStatus', 'available'));
        expect(visible, containsPair('callerStatus', 'existing-user'));
        expect(
          visible,
          containsPair(
            'beacon',
            _hasFields({
              'id': share.request,
              'title': title,
              'description': excerpt,
            }),
          ),
        );
        expect(
          await _inviteRequest(
            api,
            'POST',
            _acceptPath(control.invite),
            other,
          ),
          containsPair('ok', true),
        );
        await fixture.runMergeWorker();
        expect(await fixture.mergeJob(control), containsPair('state', 'done'));
        final delivered = await fixture.forwardRow(control);
        expect(
          delivered,
          _hasFields({
            'state': 'delivered',
            'recipient_id': other,
            'forward_edge_id': isA<String>(),
          }),
        );
        expect(await fixture.edgesToRecipient(share.request, other), [
          _hasFields({
            'id': delivered['forward_edge_id'],
            'cancelled_at': null,
          }),
        ]);
        expect(await fixture.canRead(share.request, other), isTrue);

        await blockPair();
        final unknownPreview = await _inviteRequest(
          api,
          'GET',
          _previewPath(generateId('I'), share.request),
          _joiner,
        );
        expect(unknownPreview, _unknownInvitePreview);
        expect(
          await _inviteRequest(
            api,
            'GET',
            _previewPath(share.invite, share.request),
            _joiner,
          ),
          _blockedRequestPreview,
        );
      });

      for (final blockBeforeSharing in [true, false]) {
        final timing = blockBeforeSharing
            ? 'before the Request is shared'
            : 'after the Request is shared';
        test(
          'a refused claim lapses delivery when $direction $timing',
          () async {
            if (blockBeforeSharing) await blockPair();
            final share = await shareRequest();
            if (!blockBeforeSharing) await blockPair();

            await _expectForwardStates(api, share.request, {
              share.id: 'pending',
            });
            final relationship = await fixture.joinerRelationship();
            final unknownCode = generateId('I');
            final unknownClaim = await _inviteResponse(
              api,
              'POST',
              _acceptPath(unknownCode),
              _joiner,
            );
            final blockedClaim = await _inviteResponse(
              api,
              'POST',
              _acceptPath(share.invite),
              _joiner,
            );
            expect(unknownClaim.status, 404, reason: unknownClaim.body);
            expect(blockedClaim.status, 404, reason: blockedClaim.body);
            expect(
              jsonDecode(
                blockedClaim.body.replaceAll(share.invite, '<code>'),
              ),
              jsonDecode(unknownClaim.body.replaceAll(unknownCode, '<code>')),
            );
            for (final secret in [share.request, title, excerpt]) {
              expect(blockedClaim.body, isNot(contains(secret)));
            }
            await _expectForwardStates(api, share.request, {
              share.id: 'lapsed',
            });
            await fixture.expectUnmerged(share);
            await fixture.expectBlockedForwardsLapsed([share], relationship);
          },
        );
      }

      test(
        'retrying a lapsed invite returns the ordinary unknown-code error when $direction',
        () async {
          final share = await shareRequest();
          final wirePath = blocker == _owner
              ? Platform.environment['TENTURA_BLOCKED_FORWARD_WIRE']
              : null;
          final other = wirePath == null
              ? null
              : await fixture.pending(request: share.request, name: 'Anya');
          await blockPair();

          Future<({int status, String body})> claim(String code) =>
              _inviteResponse(api, 'POST', _acceptPath(code), _joiner);

          final refusedClaim = await claim(share.invite);
          expect(refusedClaim.status, 404, reason: refusedClaim.body);
          await _expectForwardStates(api, share.request, {
            share.id: 'lapsed',
            if (other != null) other.id: 'pending',
          });
          if (wirePath != null) {
            await _captureForwardResponse(api, share.request, wirePath);
          }

          final lapsedClaim = await claim(share.invite);
          final unknownCode = generateId('I');
          final unknownClaim = await claim(unknownCode);
          expect(lapsedClaim.status, 404, reason: lapsedClaim.body);
          expect(unknownClaim.status, 404, reason: unknownClaim.body);
          for (final secret in [share.request, title, excerpt]) {
            expect(lapsedClaim.body, isNot(contains(secret)));
          }
          expect(
            await fixture.edgesToRecipient(share.request, _joiner),
            isEmpty,
          );
          expect(await fixture.canRead(share.request, _joiner), isFalse);
          expect(
            jsonDecode(lapsedClaim.body.replaceAll(share.invite, '<code>')),
            jsonDecode(unknownClaim.body.replaceAll(unknownCode, '<code>')),
          );
        },
      );

      test(
        'all shares lapse when $direction between claim and merge',
        () async {
          final first = await shareRequest();
          final second = await fixture.pending(person: first.person);
          final unrelated = await fixture.pending(request: first.request);
          final relationship = await fixture.joinerRelationship();

          expect(
            await _inviteRequest(
              api,
              'POST',
              _acceptPath(first.invite),
              _joiner,
            ),
            containsPair('ok', true),
          );
          expect(await fixture.mergeJob(first), {
            'state': 'queued',
            'reason': null,
            'user_id': _joiner,
          });
          // Insert the block at the worker boundary to exercise its guard.
          await fixture.insertBlock(blocker, blocked);
          await fixture.runMergeWorker();

          expect(await fixture.mergeJob(first), {
            'state': 'skipped',
            'reason': PhantomMergeGuardFailure.blocked.reason,
            'user_id': _joiner,
          });
          await _expectForwardStates(api, first.request, {
            first.id: 'lapsed',
            unrelated.id: 'pending',
          });
          await _expectForwardStates(api, second.request, {
            second.id: 'lapsed',
          });
          await fixture.expectUnmerged(first);
          expect(
            await fixture.forwardRow(unrelated),
            containsPair('state', 'pending'),
          );
          await fixture.expectBlockedForwardsLapsed([
            first,
            second,
          ], relationship);
        },
      );
    }
  }, skip: skip);
}

String _previewPath(String code, String request) => Uri(
  path: '/api/v2/invite/$code/preview',
  queryParameters: {'r': request},
).toString();

String _acceptPath(String code) => '/api/v2/invite/$code/accept-as-existing';

Future<_Row> _inviteRequest(
  Handler api,
  String method,
  String path,
  String caller,
) async {
  final response = await _inviteResponse(api, method, path, caller);
  expect(response.status, 200, reason: response.body);
  return jsonDecode(response.body) as _Row;
}

Future<({int status, String body})> _inviteResponse(
  Handler api,
  String method,
  String path,
  String caller, {
  String? body,
}) async {
  final jwt = getIt<AuthCase>().issueAccessToken(caller);
  final response = await api(
    Request(
      method,
      Uri.parse('http://127.0.0.1:2080$path'),
      headers: {
        'authorization': 'Bearer ${jwt.rawToken}',
        if (body != null) 'content-type': 'application/json',
      },
      body: body,
    ),
  );
  return (status: response.statusCode, body: await response.readAsString());
}

Future<_Row> _authorGraphql(
  Handler api,
  String query,
  _Row variables, {
  String actor = _owner,
}) async {
  final response = await _inviteResponse(
    api,
    'POST',
    '/api/v2/graphql',
    actor,
    body: jsonEncode({'query': query, 'variables': variables}),
  );
  expect(response.status, 200, reason: response.body);
  return jsonDecode(response.body) as _Row;
}

Future<List<_Row>> _authorForwardRows(Handler api, String request) async {
  final reply = await _authorGraphql(
    api,
    r'''
query AuthorForwardRows($request: String!) {
  beaconPendingForwards(beaconId: $request) { id state mergeId }
}''',
    {'request': request},
  );
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  return ((reply['data']! as _Row)['beaconPendingForwards']! as List)
      .cast<_Row>();
}

Future<void> _expectForwardStates(
  Handler api,
  String request,
  Map<String, String> states,
) async {
  final response = await _inviteResponse(
    api,
    'POST',
    '/api/v2/graphql',
    _owner,
    body: jsonEncode({
      'query': r'''
query AuthorForwards($beaconId: String!) {
  beaconPendingForwards(beaconId: $beaconId) {
    id
    state
  }
}
''',
      'variables': {'beaconId': request},
    }),
  );
  expect(response.status, 200, reason: response.body);
  expect(
    jsonDecode(response.body),
    {
      'data': {
        'beaconPendingForwards': unorderedEquals([
          for (final MapEntry(key: id, value: state) in states.entries)
            {'id': id, 'state': state},
        ]),
      },
    },
    reason: response.body,
  );
}

// Capture the operation the Flutter client sends, with the original response
// body intact so the widget test can replay it through Ferry.
Future<void> _captureForwardResponse(
  Handler api,
  String request,
  String path,
) async {
  final response = await _inviteResponse(
    api,
    'POST',
    '/api/v2/graphql',
    _owner,
    body: jsonEncode({
      'query': r'''
query ForwardReasonsFetch($beaconId: String!, $includePlaceholders: Boolean!) {
  __typename
  beaconPendingForwards(beaconId: $beaconId) @include(if: $includePlaceholders) {
    __typename
    id
    phantomId
    senderId
    displayName
    state
    isAccount
    mergeId
  }
}
''',
      'variables': {'beaconId': request, 'includePlaceholders': true},
    }),
  );
  expect(response.status, 200, reason: response.body);
  expect(jsonDecode(response.body), isNot(contains('errors')));
  await File(path).writeAsString(
    jsonEncode({
      'authorId': _owner,
      'requestId': request,
      'body': response.body,
    }),
  );
}

final class _Fixture {
  const _Fixture(this._writer);

  final Connection _writer;

  Future<Result> sql(String query, [Map<String, Object?> args = const {}]) =>
      _writer.execute(Sql.named(query), parameters: args);

  Future<List<_Row>> rows(
    String query, [
    Map<String, Object?> args = const {},
  ]) async => (await sql(query, args)).map((row) => row.toColumnMap()).toList();

  Future<void> reset() async {
    await sql('TRUNCATE public."user", public.attention_occurrence CASCADE');
    for (final (index, user) in [_owner, _joiner].indexed) {
      await sql(
        '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@user, @user, @key)
''',
        {'user': user, 'key': pgTestPublicKey('blockedPlaceholder', index + 1)},
      );
    }
  }

  Future<String> addUser() async {
    final id = generateId('U');
    await sql(
      'INSERT INTO public."user" (id, display_name, public_key) VALUES (@id, @id, @key)',
      {'id': id, 'key': pgTestPublicKey('blockedPlaceholder', 3)},
    );
    return id;
  }

  Future<String> request({
    String title = 'Help with the garden',
    String description = '',
  }) async =>
      (await sql(
            '''
INSERT INTO public.beacon
  (user_id, title, description, status, forward_policy, is_discoverable, published_at)
VALUES (@author, @title, @description, @status, @policy, false, now())
RETURNING id
''',
            {
              'author': _owner,
              'title': title,
              'description': description,
              'status': BeaconStatus.open.smallintValue,
              'policy': BeaconForwardPolicyValue.open.value,
            },
          )).single.single!
          as String;

  Future<void> addLiveForward(String request, String recipient) => sql(
    '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@request, @author, @recipient)
''',
    {'request': request, 'author': _owner, 'recipient': recipient},
  );

  Future<_Pending> pending({
    String? person,
    String? request,
    String name = 'Avery',
  }) async {
    final phantoms = getIt<PhantomCase>();
    final target = person ?? await phantoms.create(ownerId: _owner, name: name);
    final beacon = request ?? await this.request();
    final invite = await phantoms.forwardRequest(
      ownerId: _owner,
      phantomId: target,
      beaconId: beacon,
      note: _note,
    );
    final row = (await rows(
      '''
SELECT * FROM public.phantom_pending_forward
WHERE phantom_id = @person AND beacon_id = @beacon
''',
      {'person': target, 'beacon': beacon},
    )).single;
    expect(
      row,
      _hasFields({
        'state': 'pending',
        'note': _note,
        'sender_id': _owner,
        'merge_id': null,
        'recipient_id': null,
      }),
    );
    return (
      id: row['id']! as String,
      request: beacon,
      person: target,
      invite: invite,
    );
  }

  Future<void> runMergeWorker() => getIt<PhantomMergeCase>().runDue(
    leaseOwner: 'blocked-placeholder-invite-test-worker',
    clock: DateTime.timestamp,
  );

  Future<void> insertBlock(String blocker, String blocked) => sql(
    '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocked)
''',
    {'blocker': blocker, 'blocked': blocked},
  );

  Future<_Row> forwardRow(_Pending share) async => (await rows(
    'SELECT * FROM public.phantom_pending_forward WHERE id = @id',
    {'id': share.id},
  )).single;

  Future<_Row> mergeJob(_Pending share) async => (await rows(
    '''
SELECT state, reason, user_id FROM public.phantom_merge_job
WHERE invitation_id = @invite
''',
    {'invite': share.invite},
  )).single;

  Future<void> expectUnmerged(_Pending share) async {
    expect(
      await rows(
        '''
SELECT current_merge_id, merged_user_id FROM public.phantom WHERE id = @person
''',
        {'person': share.person},
      ),
      [
        {'current_merge_id': null, 'merged_user_id': null},
      ],
    );
    expect(
      await rows(
        '''
SELECT id FROM public.phantom_merge WHERE phantom_id = @person AND user_id = @user
''',
        {'person': share.person, 'user': _joiner},
      ),
      isEmpty,
    );
  }

  Future<List<_Row>> joinerRelationship() => rows(
    '''
WITH pair(source, target) AS (
  VALUES (@owner::text, @joiner::text), (@joiner::text, @owner::text)
)
SELECT 'contact' AS kind, source, target, to_jsonb(c) AS entry
FROM public.user_contact c JOIN pair ON (c.viewer_id, c.subject_id) = (source, target)
UNION ALL
SELECT 'vote', source, target, to_jsonb(v)
FROM public.vote_user v JOIN pair ON (v.subject, v.object) = (source, target)
UNION ALL
SELECT 'trust', source, target, to_jsonb(t)
FROM public.user_trust_edge t JOIN pair ON (t.subject, t.object) = (source, target)
ORDER BY 1, 2, 3, 4
''',
    {'owner': _owner, 'joiner': _joiner},
  );

  Future<void> expectBlockedForwardsLapsed(
    List<_Pending> shares,
    List<_Row> relationshipBeforeClaim,
  ) async {
    final beforeSweep = [for (final share in shares) await forwardRow(share)];
    for (final share in shares) {
      await _expectNoDelivery(share);
    }
    await getIt<PhantomForwardDeliveryCase>().sweep();
    final afterSweep = [for (final share in shares) await forwardRow(share)];
    for (final share in shares) {
      await _expectNoDelivery(share);
    }
    expect(afterSweep, beforeSweep, reason: 'A sweep cannot reopen delivery.');
    expect(
      {
        'forwards': [
          for (final row in afterSweep)
            (
              state: row['state'],
              reasonRecorded:
                  (row['lapse_reason'] as String?)?.isNotEmpty ?? false,
              edge: row['forward_edge_id'],
            ),
        ],
        'relationship': await joinerRelationship(),
      },
      {
        'forwards': [
          for (final _ in shares)
            (state: 'lapsed', reasonRecorded: true, edge: null),
        ],
        'relationship': relationshipBeforeClaim,
      },
    );
  }

  Future<void> _expectNoDelivery(_Pending share) async {
    expect(await canRead(share.request, _joiner), isFalse);
    expect(await edgesToRecipient(share.request, _joiner), isEmpty);
    final params = {'request': share.request, 'user': _joiner};
    expect(
      await rows('''
SELECT beacon_id FROM public.inbox_item WHERE beacon_id = @request AND user_id = @user
''', params),
      isEmpty,
    );
    expect(
      await rows('''
SELECT o.id, o.event_type
FROM public.attention_occurrence o
JOIN public.attention_occurrence_recipient r ON r.occurrence_id = o.id
WHERE o.immutable_payload ->> 'beaconId' = @request AND r.account_id = @user
''', params),
      isEmpty,
    );
  }

  Future<List<_Row>> edgesToRecipient(String request, String recipient) => rows(
    '''
SELECT id, cancelled_at
FROM public.beacon_forward_edge
WHERE beacon_id = @request AND recipient_id = @user
ORDER BY id
''',
    {'request': request, 'user': recipient},
  );

  Future<bool> canRead(String request, String viewer) async =>
      (await sql(
            'SELECT public.beacon_can_read_content(@request, @viewer)',
            {'request': request, 'viewer': viewer},
          )).single.single!
          as bool;
}
