@Tags(['pg', 'multi-connection'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request, Response;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/phantom_pending_forward.dart';
import 'package:tentura_server/domain/entity/post_publish_result.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/policy/beacon_forward_policy.dart';
import 'package:tentura_server/domain/port/beacon_repository_port.dart';
import 'package:tentura_server/domain/port/phantom_pending_forward_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/credential_auth_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/domain/use_case/phantom_forward_delivery_case.dart';
import 'package:tentura_server/domain/use_case/post_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_notification_recorder.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';
import '../../../support/post_pending_forward_pg_fixture.dart';
import '../../../support/post_phantom_preparation_fixture.dart';

const _owner = 'U8f3100000001';
const _author = 'U8f3100000002';
const _participant = 'U8f3100000004';
const _unrelated = 'U8f3100000005';
const _contactLabel = 'Private greenhouse contact';
const _postNote = 'Private instructions for the greenhouse';
const _joiner = 'U8f3100000003';
const _origin = 'http://127.0.0.1:2080';
const _note = 'for you';
const _unauthorized = '1102';
const _forwardField = 'beaconForwardToPhantom';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_REQUEST_FORWARD_PERSON_INVITE_TEST_DB',
    defaultNamePrefix: 'tentura_test_forward_person_invite',
  );
  final skip = await pgSkipReason(target);

  group('Forwarding a Request to someone not on Tentura yet', () {
    late _Fixtures fixtures;
    late _RequestApi api;
    late String person;

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      fixtures = _Fixtures(session.writer);

      final db = target.databaseEnv;
      await configureSessionDatabaseTestGraph(
        Env(
          environment: Environment.dev,
          serverUri: Uri.parse(_origin),
          publicOrigin: _origin,
          publicKey: Env.kJwtPublicKey,
          privateKey: Env.kJwtPrivateKey,
          pgHost: db.pgHost,
          pgPort: db.pgPort,
          pgDatabase: db.pgDatabase,
          pgUsername: db.pgUsername,
          pgPassword: db.pgPassword,
          maxConnectionCount: 8,
          workersCount: 1,
          printEnv: false,
          isDebugModeOn: false,
        ),
      );
      api = _RequestApi((await getIt.getAsync<RootRouter>()).routeHandler());
    });

    setUp(() async {
      await fixtures.reset();
      final reply = await api.post('mutation { phantomCreate(name: "Avery") }');
      person = _field(reply, 'phantomCreate')! as String;
    });

    Future<void> expectRefused(
      String request, {
      String actor = _owner,
      String? code,
    }) async {
      final invitesBefore = await fixtures.invitations();
      final reply = await api.forward(request, person, actor: actor);

      expect(await fixtures.pendingForwards(), isEmpty);
      expect(await fixtures.invitations(), invitesBefore);
      expect((reply['data'] as Map<String, Object?>?)?[_forwardField], isNull);
      // Require a coded domain refusal.
      expect(reply['errors'], [
        containsPair(
          'extensions',
          containsPair(
            'code',
            code ?? allOf(isA<String>(), isNot('1000')),
          ),
        ),
      ], reason: jsonEncode(reply));
    }

    group('Posts pending for saved people', () {
      test(
        'GraphQL refuses forwarding a Post to a phantom even if it is already pending',
        () async {
          final post = await seedPendingPost(
            fixtures._writer,
            owner: _owner,
            phantoms: [person],
          );
          final invites = await fixtures.invitations();
          final pending = await pendingForwardSnapshot(
            fixtures._writer,
            _owner,
          );
          final reply = await api.forward(post, person);

          expect(
            (reply['data'] as Map<String, Object?>?)?[_forwardField],
            isNull,
          );
          expect(reply['errors'], [
            containsPair('extensions', containsPair('code', '1321')),
          ], reason: jsonEncode(reply));
          expect(
            jsonEncode(reply),
            isNot(anyOf(contains('/invite/'), contains(pendingPostBody))),
          );
          expect(await fixtures.invitations(), invites);
          expect(
            await pendingForwardSnapshot(fixtures._writer, _owner),
            pending,
          );
        },
      );

      test(
        'Request forwarding refuses a Post queued by its author and leaves the delivery unchanged',
        () async {
          final post = await seedPostAwaitingRoot(fixtures._writer, _owner);
          final codes = await preparePostRecipients(post, _owner, [person]);
          expect(codes, {person: await fixtures.onlyLiveInviteCode(person)});
          final invites = await fixtures.invitations();
          final pending = await pendingForwardSnapshot(
            fixtures._writer,
            _owner,
          );
          expect(
            pending.single,
            allOf(
              containsPair('beacon_id', post),
              containsPair('phantom_id', person),
              containsPair('state', 'pending'),
            ),
          );

          await expectLater(
            getIt<ForwardCase>().checkPhantomForward(
              beaconId: post,
              senderId: _owner,
            ),
            throwsA(isA<BeaconNotRequestException>()),
          );
          final reply = await api.forward(post, person);
          expect(
            (reply['data'] as Map<String, Object?>?)?[_forwardField],
            isNull,
          );
          expect(reply['errors'], [
            containsPair('extensions', containsPair('code', '1321')),
          ], reason: jsonEncode(reply));
          expect(await fixtures.invitations(), invites);
          expect(
            await pendingForwardSnapshot(fixtures._writer, _owner),
            pending,
          );
        },
      );

      test(
        'GraphQL pending Request deliveries omit a Post for the same person',
        () async {
          final request = await fixtures.request();
          final link = _field(
            await api.forward(request, person),
            _forwardField,
          );
          expect(
            link,
            _link(await fixtures.onlyLiveInviteCode(person), request),
          );
          final requestRow = (await pendingForwardSnapshot(
            fixtures._writer,
            _owner,
          )).single;
          final post = await seedPendingPost(
            fixtures._writer,
            owner: _owner,
            phantoms: [person],
          );

          Future<Object?> read(String id) async => _field(
            await api.post(
              r'query PendingForwards($id: String!) {'
              r' beaconPendingForwards(beaconId: $id) { id phantomId state } }',
              variables: {'id': id},
            ),
            'beaconPendingForwards',
          );
          expect(await read(request), [
            {'id': requestRow['id'], 'phantomId': person, 'state': 'pending'},
          ]);
          expect(await read(post), isEmpty);
        },
      );

      test(
        'revoking a personal link lapses both Request and Post pending deliveries',
        () async {
          final request = await fixtures.request();
          final link = _field(
            await api.forward(request, person),
            _forwardField,
          );
          final code = await fixtures.onlyLiveInviteCode(person);
          expect(link, _link(code, request));
          final post = await seedPendingPost(
            fixtures._writer,
            owner: _owner,
            phantoms: [person],
          );
          final before = await pendingForwardSnapshot(fixtures._writer, _owner);
          expect(
            before.map((row) => row['beacon_id']),
            unorderedEquals([request, post]),
          );
          expect(before.map((row) => row['state']), everyElement('pending'));

          expect(await api.deleteInvite(code), isTrue);
          expect(await fixtures.invitations(), isEmpty);
          expect(
            await fixtures.forwardStates(),
            unorderedEquals([
              for (final row in before)
                allOf(
                  containsPair('id', row['id']),
                  containsPair('beacon_id', row['beacon_id']),
                  containsPair('state', 'lapsed'),
                  containsPair(
                    'lapse_reason',
                    PhantomForwardLapsed.cancelledByOwner.reason,
                  ),
                ),
            ]),
          );
        },
      );
    });

    group('Personal handover for mixed Request and Post shares', () {
      Future<String> createContact(String name) async =>
          _field(
                await api.post(
                  r'mutation Contact($name: String!) { phantomCreate(name: $name) }',
                  variables: {'name': name},
                ),
                'phantomCreate',
              )!
              as String;

      Future<List<Map<String, Object?>>> pending() =>
          pendingForwardSnapshot(fixtures._writer, _owner);

      Future<({String request, String code})> shareRequest({
        String author = _owner,
      }) async {
        final request = await fixtures.request(author: author);
        if (author != _owner) {
          await fixtures.edge(request, author, _owner);
          await fixtures.sql(
            '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@request, @sender, 2, 0, 3)
''',
            {'request': request, 'sender': _owner},
          );
        }
        expect(
          _field(await api.forward(request, person), _forwardField),
          _link(await fixtures.onlyLiveInviteCode(person), request),
        );
        return (
          request: request,
          code: await fixtures.onlyLiveInviteCode(person),
        );
      }

      Future<PostPublishResult> publish({
        List<String> accounts = const [],
      }) async {
        final draft =
            (await fixtures.sql(
                  '''
INSERT INTO public.beacon
  (user_id, title, description, kind, status, forward_policy, is_discoverable)
VALUES (@owner, '', '', 1, @draft, 1, false) RETURNING id
''',
                  {
                    'owner': _owner,
                    'draft': BeaconStatus.draft.smallintValue,
                  },
                )).single.single!
                as String;
        return getIt<PostCase>().publish(
          authorId: _owner,
          beaconId: draft,
          body: pendingPostBody,
          mentionUserIds: [],
          mentionOffsets: [],
          mentionLengths: [],
          recipientIds: accounts,
          phantomRecipientIds: [person],
          notes: {person: _postNote},
        );
      }

      Future<void> accept(String code, {String actor = _joiner}) async {
        final response = await api.acceptAsExisting(code, actor: actor);
        final body = await response.readAsString();
        expect(response.statusCode, 200, reason: body);
        expect(jsonDecode(body), containsPair('ok', true));
      }

      Future<void> runMerge() => getIt<PhantomMergeCase>().runDue(
        leaseOwner: 'mixed-handover-test',
        clock: DateTime.timestamp,
      );

      Future<void> expectInvalid(String code) async {
        expect(
          jsonDecode(await api.preview(code)),
          containsPair('codeStatus', 'invalid'),
        );
        final reply = await api.post(
          r'mutation Accept($id: String!) { invitationAccept(id: $id) }',
          variables: {'id': code},
          actor: _joiner,
        );
        expect(reply['errors'], [
          containsPair('extensions', containsPair('code', '1002')),
        ]);
        expect(
          (reply['data'] as Map<String, Object?>?)?['invitationAccept'],
          isNull,
        );
      }

      Future<void> expectDelivered(String request, String post) async {
        final rows = await pending();
        expect(
          rows.map((row) => row['beacon_id']),
          unorderedEquals([request, post]),
        );
        for (final row in rows) {
          final id = row['beacon_id']! as String;
          final edges = await fixtures.edgeSnapshot(id);
          expect(edges, hasLength(1));
          expect(
            edges.single,
            allOf(
              containsPair('id', row['forward_edge_id']),
              containsPair('cancelled_at', null),
            ),
          );
          expect(
            row,
            allOf(
              containsPair('state', 'delivered'),
              containsPair('recipient_id', _joiner),
            ),
          );
          expect(await fixtures.canRead(id, viewer: _joiner), isTrue);
        }
      }

      test(
        'publication reuses the personal code and keeps unused and consumed previews private',
        () async {
          person = await createContact(_contactLabel);
          final (:request, :code) = await shareRequest(author: _author);
          await fixtures.addAccount(_participant, 4);
          await fixtures.addAccount(_unrelated, 5);
          await fixtures.sql(
            '''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@owner, @recipient, 1), (@recipient, @owner, 1)
''',
            {'owner': _owner, 'recipient': _participant},
          );
          final publication = await publish(accounts: [_participant]);
          final post = publication.beaconId;
          expect(publication.phantomInviteCodes, {person: code});
          expect(await fixtures.invitations(), [
            allOf(
              containsPair('id', code),
              containsPair('phantom_id', person),
              containsPair('beacon_id', null),
              containsPair('parent_forward_edge_id', null),
            ),
          ]);
          final queue = await pending();
          expect(
            queue,
            unorderedEquals([
              for (final id in [request, post])
                allOf(
                  containsPair('beacon_id', id),
                  containsPair('phantom_id', person),
                  containsPair('state', 'pending'),
                  containsPair('note', id == post ? _postNote : _note),
                ),
            ]),
          );
          expect(await fixtures.edgeSnapshot(post), isEmpty);
          final attachment = generateId('A');
          await fixtures.sql(
            '''
INSERT INTO public.beacon_room_message_attachment (id, message_id, kind, file_url, file_name)
VALUES (@id, @root, 2, 'https://example.test/greenhouse.pdf', 'greenhouse.pdf')
''',
            {'id': attachment, 'root': publication.rootMessageId},
          );
          expect(await fixtures.canRead(post, viewer: _participant), isTrue);
          expect(await fixtures.canRead(post, viewer: _author), isFalse);
          expect(await fixtures.canRead(post, viewer: _unrelated), isFalse);

          void expectNoSecrets(String raw, {bool requestProjection = false}) {
            for (final secret in [
              post,
              pendingPostBody,
              _postNote,
              attachment,
              _participant,
              if (!requestProjection) ...[_contactLabel, person],
            ]) {
              expect(raw, isNot(contains(secret)));
            }
          }

          Future<void> checkPreviews(
            String status,
            List<String?> callers,
          ) async {
            for (final caller in callers) {
              final plain = await api.preview(code, actor: caller);
              final forged = await api.preview(
                code,
                actor: caller,
                scope: post,
              );
              expect(
                jsonDecode(forged),
                jsonDecode(plain),
                reason: 'caller: $caller',
              );
              expect(
                jsonDecode(forged),
                allOf(
                  containsPair('codeStatus', status),
                  isNot(contains('beacon')),
                ),
              );
              expectNoSecrets(plain);
              expectNoSecrets(forged);
              if (status == 'available') {
                final scoped = await api.preview(
                  code,
                  actor: caller,
                  scope: request,
                );
                expect(
                  jsonDecode(scoped),
                  containsPair(
                    'beacon',
                    allOf(
                      containsPair('id', request),
                      containsPair('title', 'Help with the garden'),
                    ),
                  ),
                );
                expectNoSecrets(scoped);
              }
            }
          }

          Future<String> projection(String id, String actor) => api.postRaw(
            r'query Pending($id: String!) { beaconPendingForwards(beaconId: $id) '
            '{ id beaconId phantomId senderId displayName state isAccount mergeId } }',
            variables: {'id': id},
            actor: actor,
          );
          Future<void> expectPrivatePostProjection(String caller) async {
            final reply = await projection(post, caller);
            expect(
              _field(
                jsonDecode(reply) as Map<String, Object?>,
                'beaconPendingForwards',
              ),
              isEmpty,
              reason: 'Post pending projection for $caller',
            );
            expectNoSecrets(reply);
          }

          for (final caller in [_author, _participant, _unrelated]) {
            await expectPrivatePostProjection(caller);
          }
          final authorReply = await projection(request, _author);
          expect(
            _field(
              jsonDecode(authorReply) as Map<String, Object?>,
              'beaconPendingForwards',
            ),
            [
              allOf(
                containsPair(
                  'id',
                  queue.singleWhere((row) => row['beacon_id'] == request)['id'],
                ),
                containsPair('beaconId', request),
                containsPair('senderId', _owner),
                containsPair('state', 'pending'),
              ),
            ],
          );
          expectNoSecrets(authorReply, requestProjection: true);

          await checkPreviews('available', [
            null,
            _joiner,
            _author,
            _unrelated,
          ]);
          await accept(code);
          await runMerge();
          await expectDelivered(request, post);
          await expectPrivatePostProjection(_joiner);
          await checkPreviews('consumed', [null, _joiner, _author, _unrelated]);

          // Ignoring r must also preserve the ordinary closed-Request fallback.
          expect(
            _field(
              await api.post(
                r'mutation Close($id: String!) { beaconClose(beaconId: $id) }',
                actor: _author,
                variables: {'id': request},
              ),
              'beaconClose',
            ),
            isTrue,
          );
          for (final caller in [null, _joiner, _author, _unrelated]) {
            final plain = await api.preview(code, actor: caller);
            final forged = await api.preview(code, actor: caller, scope: post);
            expectNoSecrets(forged);
            expect(
              jsonDecode(forged),
              jsonDecode(plain),
              reason: 'caller: $caller',
            );
          }
        },
      );

      test(
        'revocation and contact deletion leave other recipients of the same Post pending',
        () async {
          final (:request, :code) = await shareRequest();
          final other = await createContact('Other greenhouse contact');
          final third = await createContact('Third greenhouse contact');
          final otherCode = await api.ensureInvite(other);
          final thirdShare = await api.forward(request, third);
          final thirdCode = await fixtures.onlyLiveInviteCode(third);
          expect(_field(thirdShare, _forwardField), _link(thirdCode, request));
          final post = await seedPendingPost(
            fixtures._writer,
            owner: _owner,
            phantoms: [person, other, third],
          );
          final before = await pending();
          final invitations = await fixtures.invitations();
          expect(
            before.map((r) => (r['phantom_id'], r['beacon_id'], r['state'])),
            unorderedEquals([
              (person, request, 'pending'),
              (person, post, 'pending'),
              (other, post, 'pending'),
              (third, request, 'pending'),
              (third, post, 'pending'),
            ]),
          );

          expect(await api.deleteInvite(code, actor: _author), isFalse);
          expect(await pending(), before);
          expect(await fixtures.invitations(), invitations);
          expect(await api.deleteInvite(code), isTrue);
          final afterRevoke = await pending();
          expect(afterRevoke, [
            for (final row in before)
              if (row['phantom_id'] == person)
                allOf(
                  containsPair('id', row['id']),
                  containsPair('beacon_id', row['beacon_id']),
                  containsPair('state', 'lapsed'),
                  containsPair(
                    'lapse_reason',
                    PhantomForwardLapsed.cancelledByOwner.reason,
                  ),
                )
              else
                row,
          ]);
          expect(
            await fixtures.invitations(),
            invitations.where((row) => row['id'] != code).toList(),
          );
          await expectInvalid(code);

          expect(
            _field(
              await api.post(
                r'mutation Remove($id: String!) { phantomDelete(id: $id) }',
                variables: {'id': third},
              ),
              'phantomDelete',
            ),
            isTrue,
          );
          expect(
            await pending(),
            afterRevoke.where((row) => row['phantom_id'] != third).toList(),
          );
          expect(
            await fixtures.invitations(),
            invitations.where((row) => row['id'] == otherCode).toList(),
          );
          expect(
            jsonDecode(await api.preview(thirdCode)),
            containsPair('codeStatus', 'invalid'),
          );
          for (final id in [request, post]) {
            expect(await fixtures.edgeSnapshot(id), isEmpty);
          }
        },
      );

      test(
        'rotation preserves the queue and cancelling an unread Post does not redeliver it',
        () async {
          final (:request, :code) = await shareRequest();
          final post = (await publish()).beaconId;
          final before = await pending();
          expect(
            before.map((r) => (r['beacon_id'], r['state'])),
            unorderedEquals([
              (request, 'pending'),
              (post, 'pending'),
            ]),
          );
          final replacement =
              _field(
                    await api.post(
                      r'mutation Rotate($id: String!) { phantomInviteRotate(id: $id) }',
                      variables: {'id': person},
                    ),
                    'phantomInviteRotate',
                  )!
                  as String;
          expect(replacement, allOf(isNotEmpty, isNot(code)));
          expect(await pending(), before);
          await expectInvalid(code);
          await accept(replacement);
          await runMerge();
          await expectDelivered(request, post);

          final delivered = await pending();
          final requestEdges = await fixtures.edgeSnapshot(request);
          final postEdge = (await fixtures.edgeSnapshot(post)).single['id'];
          expect(
            _field(
              await api.post(
                r'mutation Cancel($id: String!) { beaconForwardCancel(id: $id) }',
                variables: {'id': postEdge},
              ),
              'beaconForwardCancel',
            ),
            isTrue,
          );
          final cancelled = await fixtures.edgeSnapshot(post);
          expect(cancelled, [
            allOf(
              containsPair('id', postEdge),
              containsPair('cancelled_at', isNotNull),
            ),
          ]);
          final notices = await fixtures.postNotices(post);
          for (var round = 0; round < 3; round++) {
            if (round > 0) await getIt<PhantomForwardDeliveryCase>().sweep();
            expect(await fixtures.canRead(post, viewer: _joiner), isFalse);
            expect(await fixtures.canRead(request, viewer: _joiner), isTrue);
            expect(await fixtures.edgeSnapshot(request), requestEdges);
            expect(await fixtures.edgeSnapshot(post), cancelled);
            expect(await pending(), delivered);
            expect(await fixtures.postNotices(post), notices);
          }
        },
      );

      test(
        'an explicit Post invitation previews and admits only to its Post without consuming the personal link',
        () async {
          final (:request, :code) = await shareRequest();
          final post = await seedPendingPost(
            fixtures._writer,
            owner: _owner,
            phantoms: [person],
          );
          final queue = await pending();
          final personal = (await fixtures.invitations()).single;
          final explicit =
              (_field(
                        await api.post(
                          r'mutation Invite($id: String!) { invitationCreate(addresseeName: "Explicit guest", beaconId: $id) { id } }',
                          variables: {'id': post},
                        ),
                        'invitationCreate',
                      )!
                      as Map<String, Object?>)['id']!
                  as String;
          expect(explicit, isNot(code));
          expect(
            await fixtures.invitations(),
            unorderedEquals([
              personal,
              allOf(
                containsPair('id', explicit),
                containsPair('beacon_id', post),
                containsPair('phantom_id', null),
              ),
            ]),
          );
          expect(
            jsonDecode(await api.preview(explicit)),
            containsPair(
              'beacon',
              allOf(
                containsPair('id', post),
                containsPair('description', pendingPostBody),
              ),
            ),
          );
          expect(await fixtures.canRead(post, viewer: _joiner), isFalse);
          await accept(explicit);
          expect(await fixtures.canRead(post, viewer: _joiner), isTrue);
          expect(await fixtures.canRead(request, viewer: _joiner), isFalse);
          expect(await fixtures.edgeSnapshot(request), isEmpty);
          expect(await pending(), queue);
          expect(
            (await fixtures.invitations()).singleWhere((r) => r['id'] == code),
            personal,
          );
          expect(
            jsonDecode(await api.preview(code)),
            allOf(
              containsPair('codeStatus', 'available'),
              isNot(contains('beacon')),
            ),
          );
        },
      );
    });

    test(
      'an author gets an invite link and records their note as pending',
      () async {
        final request = await fixtures.request();
        expect(await fixtures.canRead(request), isTrue);

        final link = _field(await api.forward(request, person), _forwardField);

        final code = await fixtures.onlyLiveInviteCode(person);
        expect(link, _link(code, request));
        expect(await fixtures.pendingForwards(), [
          [_owner, person, request, _note, 'pending', null],
        ]);
      },
    );

    test(
      'two different Requests share the newly created live invite',
      () async {
        final firstRequest = await fixtures.request();
        final secondRequest = await fixtures.request();
        expect(await fixtures.invitations(), isEmpty);

        final first = _field(
          await api.forward(firstRequest, person),
          _forwardField,
        );
        final code = await fixtures.onlyLiveInviteCode(person);
        expect(first, _link(code, firstRequest));

        final second = _field(
          await api.forward(secondRequest, person),
          _forwardField,
        );

        expect(second, _link(code, secondRequest));
        expect(await fixtures.onlyLiveInviteCode(person), code);
        expect(
          await fixtures.pendingForwards(),
          unorderedEquals([
            [_owner, person, firstRequest, _note, 'pending', null],
            [_owner, person, secondRequest, _note, 'pending', null],
          ]),
        );
      },
    );

    group('Revoking an invite for a person without an account', () {
      late String firstRequest;
      late String secondRequest;
      late String code;

      setUp(() async {
        firstRequest = await fixtures.request();
        secondRequest = await fixtures.request();
        for (final request in [firstRequest, secondRequest]) {
          expect(
            _field(await api.forward(request, person), _forwardField),
            _link(await fixtures.onlyLiveInviteCode(person), request),
          );
        }
        code = await fixtures.onlyLiveInviteCode(person);
      });

      test(
        'only the issuer can revoke the link and only that person’s pending forwards lapse',
        () async {
          const note = 'Met at the garden';
          expect(
            _field(
              await api.post(
                r'mutation SaveNote($id: String!, $body: String!) {'
                r' personNoteUpsert(subjectPhantomId: $id, body: $body) }',
                variables: {'id': person, 'body': note},
              ),
              'personNoteUpsert',
            ),
            isTrue,
          );
          final other =
              _field(
                    await api.post('mutation { phantomCreate(name: "Blair") }'),
                    'phantomCreate',
                  )!
                  as String;
          expect(
            _field(await api.forward(firstRequest, other), _forwardField),
            _link(await fixtures.onlyLiveInviteCode(other), firstRequest),
          );
          for (final state in ['offered', 'delivered']) {
            await fixtures.addForwardHistory(
              person,
              await fixtures.request(),
              state,
            );
          }
          final before = await fixtures.forwardStates();
          final invitationsBefore = await fixtures.invitations();
          final pending = getIt<PhantomPendingForwardRepositoryPort>();
          Future<bool> hasPending() => pending.hasPending(
            phantomId: person,
            senderId: _owner,
            beaconId: firstRequest,
          );
          expect(await hasPending(), isTrue);
          Future<Object?> listedForwards() async => _field(
            await api.post(
              r'query PendingForwards($id: String!) {'
              r' beaconPendingForwards(beaconId: $id) { phantomId state } }',
              variables: {'id': firstRequest},
            ),
            'beaconPendingForwards',
          );
          expect(
            await listedForwards(),
            unorderedEquals([
              {'phantomId': person, 'state': 'pending'},
              {'phantomId': other, 'state': 'pending'},
            ]),
          );

          final listener = await Connection.open(
            target.databaseEnv.pgEndpoint,
            settings: target.databaseEnv.pgEndpointSettings,
          );
          addTearDown(listener.close);
          await listener.execute('LISTEN entity_changes');
          final recorder = PgNotificationRecorder(
            listener.channels['entity_changes'],
          );
          addTearDown(recorder.cancel);
          Future<void> barrier(String token) => fixtures.sql(
            "SELECT pg_notify('entity_changes', @payload)",
            {
              'payload': jsonEncode({'entity': 'barrier', 'id': token}),
            },
          );
          Iterable<Map<String, Object?>> forwardHints() => recorder.messages
              .where((message) => message['entity'] == 'forward');

          expect(await api.deleteInvite(code, actor: _author), isFalse);
          expect(await fixtures.invitations(), invitationsBefore);
          expect(await fixtures.forwardStates(), before);

          final invites = getIt<InvitationCase>();
          final ordinary = (await invites.create(
            userId: _owner,
            addresseeName: 'Ordinary invite',
          )).id;
          expect(await api.deleteInvite(ordinary), isTrue);
          expect(await fixtures.invitations(), invitationsBefore);
          expect(await fixtures.forwardStates(), before);
          expect(
            (await invites.preview(
              code: code,
              requestId: firstRequest,
            )).beacon?.id,
            firstRequest,
          );

          await recorder.flush(sendBarrier: barrier);
          expect(forwardHints(), isEmpty);

          expect(await api.deleteInvite(code), isTrue);
          expect(await api.deleteInvite(code), isFalse);
          await recorder.flush(sendBarrier: barrier);
          expect(
            forwardHints(),
            unorderedEquals([
              for (final id in [firstRequest, secondRequest])
                {
                  'entity': 'forward',
                  'id': id,
                  'event': 'update',
                  'user_ids': [_owner],
                  'actor_user_id': _owner,
                },
            ]),
          );
          expect(
            await fixtures.invitations(),
            invitationsBefore.where((invite) => invite['id'] != code).toList(),
          );
          final preview = (await invites.preview(
            code: code,
            requestId: firstRequest,
          )).toJson();
          expect(preview['codeStatus'], 'invalid');
          expect(preview['beacon'], isNull);
          final accept = await api.post(
            r'mutation Accept($id: String!) { invitationAccept(id: $id) }',
            variables: {'id': code},
            actor: _joiner,
          );
          expect(accept['errors'], [
            containsPair('extensions', containsPair('code', '1002')),
          ]);
          expect(
            (accept['data'] as Map<String, Object?>?)?['invitationAccept'],
            isNull,
          );
          final existing = await api.acceptAsExisting(code, actor: _author);
          final existingBody = await existing.readAsString();
          expect(existing.statusCode, 404, reason: existingBody);
          expect(
            jsonDecode(existingBody),
            containsPair('extensions', containsPair('code', '1002')),
          );
          for (final caller in [_joiner, _author]) {
            expect(
              await fixtures.forwardEdgesTo(caller, [
                firstRequest,
                secondRequest,
              ]),
              isEmpty,
            );
          }

          expect(
            await api.people(),
            contains(
              allOf(
                containsPair('id', person),
                containsPair('displayName', 'Avery'),
                containsPair('inviteState', 'none'),
              ),
            ),
          );
          expect(
            _field(
              await api.post(
                r'query ReadNote($id: String!) {'
                r' personNote(subjectPhantomId: $id) { body } }',
                variables: {'id': person},
              ),
              'personNote',
            ),
            [
              {'body': note},
            ],
          );

          expect(
            {
              'has pending': await hasPending(),
              'listed forwards': await listedForwards(),
              'stored forwards': await fixtures.forwardStates(),
            },
            {
              'has pending': false,
              'listed forwards': unorderedEquals([
                {'phantomId': person, 'state': 'lapsed'},
                {'phantomId': other, 'state': 'pending'},
              ]),
              'stored forwards': unorderedEquals([
                for (final row in before)
                  if (row['phantom_id'] == person && row['state'] == 'pending')
                    {
                      ...row,
                      'state': 'lapsed',
                      'lapse_reason': isNotNull,
                      'resolved_at': isNotNull,
                    }
                  else
                    row,
              ]),
            },
          );
        },
      );

      test(
        'a new account can use the replacement invite without receiving the revoked forwards',
        () async {
          final before = await fixtures.forwardStates();
          expect(
            {for (final row in before) row['beacon_id']: row['state']},
            {firstRequest: 'pending', secondRequest: 'pending'},
          );
          expect(before, hasLength(2));
          expect(await api.deleteInvite(code), isTrue);
          final afterRevocation = await fixtures.forwardStates();
          final replacement = await api.ensureInvite(person);
          expect(replacement, allOf(isNotEmpty, isNot(code)));
          final afterReplacement = await fixtures.forwardStates();
          final signup = await getIt<CredentialAuthCase>().resolveOrCreate(
            type: CredentialType.emailOtp,
            identifier: 'replacement-$replacement@example.test',
            displayName: 'Avery’s new account',
            inviteId: replacement,
          );
          expect(signup.isNewAccount, isTrue);
          await getIt<PhantomMergeCase>().runDue(
            leaseOwner: 'invite-replacement-test',
            clock: DateTime.timestamp,
          );
          final merged = await fixtures.sql(
            'SELECT merged_user_id FROM public.phantom WHERE id = @id',
            {'id': person},
          );
          expect(merged.single.single, signup.accountId);

          expect(
            {
              'forwards after revocation': afterRevocation,
              'forwards after minting the replacement': afterReplacement,
              'forwards after signup and merge': await fixtures.forwardStates(),
              'edges to the new account': await fixtures.forwardEdgesTo(
                signup.accountId,
                [firstRequest, secondRequest],
              ),
            },
            {
              'forwards after revocation': [
                for (final row in before)
                  {
                    ...row,
                    'state': 'lapsed',
                    'lapse_reason': isNotNull,
                    'resolved_at': isNotNull,
                  },
              ],
              'forwards after minting the replacement': afterRevocation,
              'forwards after signup and merge': afterRevocation,
              'edges to the new account': isEmpty,
            },
          );
        },
      );
    });

    test(
      'an existing live invite keeps its code and gains no duplicate',
      () async {
        final request = await fixtures.request();
        final code = await api.ensureInvite(person);
        final invitesBefore = await fixtures.invitations();

        final link = _field(await api.forward(request, person), _forwardField);

        expect(link, _link(code, request));
        expect(await fixtures.invitations(), invitesBefore);
        expect(await fixtures.onlyLiveInviteCode(person), code);
        expect(await fixtures.pendingForwards(), [
          [_owner, person, request, _note, 'pending', null],
        ]);
      },
    );

    test(
      'retrying a pending forward returns the same link and keeps one row',
      () async {
        final request = await fixtures.request();

        final first = _field(await api.forward(request, person), _forwardField);
        final recorded = await fixtures.forwardIds();
        expect(recorded, hasLength(1));
        final second = _field(
          await api.forward(request, person),
          _forwardField,
        );

        final code = await fixtures.onlyLiveInviteCode(person);
        expect(first, _link(code, request));
        expect(second, first);
        expect(await fixtures.forwardIds(), recorded);
        expect(await fixtures.pendingForwards(), [
          [_owner, person, request, _note, 'pending', null],
        ]);
      },
    );

    test(
      'forwarding a received Request records the active inbound edge',
      () async {
        final request = await fixtures.request(author: _author);
        final inbound = await fixtures.edge(request, _author, _owner);
        expect(await fixtures.canRead(request), isTrue);

        final link = _field(await api.forward(request, person), _forwardField);

        final code = await fixtures.onlyLiveInviteCode(person);
        expect(link, _link(code, request));
        expect(await fixtures.pendingForwards(), [
          [_owner, person, request, _note, 'pending', inbound],
        ]);
      },
    );

    test(
      'the author reads an admitted member’s placeholder forward before and after closing',
      () async {
        final request = await fixtures.request(author: _author);
        await fixtures.edge(request, _author, _owner);
        await fixtures.sql(
          '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@request, @sender, 2, 0, 3)
''',
          {'request': request, 'sender': _owner},
        );
        final access = await fixtures.sql(
          'SELECT public.beacon_access_level(@request, @sender)',
          {'request': request, 'sender': _owner},
        );
        expect(access.single.single, 1, reason: 'The sender is a member');
        expect(
          _field(await api.forward(request, person), _forwardField),
          _link(await fixtures.onlyLiveInviteCode(person), request),
        );

        Future<Object?> readForwards(String viewer) async => _field(
          await api.post(
            r'query PendingForwards($id: String!) {'
            r' beaconPendingForwards(beaconId: $id) {'
            ' phantomId senderId displayName state } }',
            variables: {'id': request},
            actor: viewer,
          ),
          'beaconPendingForwards',
        );

        final pending = {
          'phantomId': person,
          'senderId': _owner,
          'displayName': 'Avery',
          'state': 'pending',
        };
        expect(await readForwards(_owner), [pending]);
        final authorReadBeforeClose = await readForwards(_author);

        expect(
          _field(
            await api.post(
              r'mutation CloseRequest($id: String!) { beaconClose(beaconId: $id) }',
              variables: {'id': request},
              actor: _author,
            ),
            'beaconClose',
          ),
          isTrue,
        );
        final lapsed = {...pending, 'state': 'lapsed'};
        expect(await readForwards(_owner), [lapsed]);
        expect(
          {
            'before closing': authorReadBeforeClose,
            'after closing': await readForwards(_author),
          },
          {
            'before closing': [pending],
            'after closing': [lapsed],
          },
        );
      },
    );

    test(
      'an author can forward their Request after an inbound forward and records no parent',
      () async {
        final request = await fixtures.request();
        final outbound = await fixtures.edge(request, _owner, _author);
        await fixtures.edge(request, _author, _owner, parent: outbound);

        final link = _field(await api.forward(request, person), _forwardField);

        final code = await fixtures.onlyLiveInviteCode(person);
        expect(link, _link(code, request));
        expect(await fixtures.pendingForwards(), [
          [_owner, person, request, _note, 'pending', null],
        ]);
      },
    );

    test('an unreadable Request cannot be forwarded', () async {
      final request = await fixtures.request(author: _author);
      expect(await fixtures.canRead(request), isFalse);

      await expectRefused(request, code: _unauthorized);
    });

    test('a closed Request cannot be forwarded even by its author', () async {
      final request = await fixtures.request(status: BeaconStatus.closed);
      expect(await fixtures.canRead(request), isTrue);

      await expectRefused(request);
    });

    test(
      'a non-author cannot forward a readable open Request with author-only forwarding',
      () async {
        final request = await fixtures.requestWithAuthorOnlyForwarding(
          author: _author,
        );
        await fixtures.edge(request, _author, _owner);
        expect(await fixtures.canRead(request), isTrue);
        expect(await fixtures.invitations(), isEmpty);
        final beacon = await getIt<BeaconRepositoryPort>().getBeaconById(
          beaconId: request,
        );
        expect(beacon.kind, BeaconKind.request);
        expect(beacon.status, BeaconStatus.open);
        expect(
          BeaconForwardPolicy.canForward(beacon: beacon, senderId: _author),
          isTrue,
        );
        expect(
          BeaconForwardPolicy.canForward(beacon: beacon, senderId: _owner),
          isFalse,
        );

        await expectRefused(request, code: _unauthorized);
      },
    );

    test(
      'an author can forward their open Request with author-only forwarding',
      () async {
        final request = await fixtures.requestWithAuthorOnlyForwarding(
          author: _owner,
        );
        expect(await fixtures.canRead(request), isTrue);

        final link = _field(await api.forward(request, person), _forwardField);

        final code = await fixtures.onlyLiveInviteCode(person);
        expect(link, _link(code, request));
        expect(await fixtures.pendingForwards(), [
          [_owner, person, request, _note, 'pending', null],
        ]);
      },
    );

    for (final (description, blocker, blocked) in [
      ('the owner blocks the author', _owner, _author),
      ('the author blocks the owner', _author, _owner),
    ]) {
      test(
        'a received Request cannot be forwarded when $description',
        () async {
          final request = await fixtures.request(author: _author);
          await fixtures.edge(request, _author, _owner);
          expect(await fixtures.canRead(request), isTrue);
          await fixtures.block(blocker, blocked);
          expect(await fixtures.canRead(request), isFalse);

          await expectRefused(request);
        },
      );
    }

    test(
      'another account cannot forward to a person on the owner’s map',
      () async {
        final request = await fixtures.request(author: _author);
        expect(await fixtures.canRead(request, viewer: _author), isTrue);

        await expectRefused(request, actor: _author);
      },
    );

    test('a removed person cannot receive a pending forward', () async {
      final request = await fixtures.request();
      final reply = await api.post(
        r'mutation RemovePerson($id: String!) { phantomDelete(id: $id) }',
        variables: {'id': person},
      );
      expect(_field(reply, 'phantomDelete'), isTrue);

      await expectRefused(request);
    });

    test(
      'a person already linked to an account cannot receive a pending forward',
      () async {
        final request = await fixtures.request();
        await fixtures.markMerged(person);

        await expectRefused(request);
      },
    );

    test(
      'a person waiting for an account link cannot receive a pending forward',
      () async {
        final request = await fixtures.request();
        final code = await api.ensureInvite(person);
        await fixtures.queueMerge(person, code);

        await expectRefused(request);
      },
    );
  }, skip: skip);
}

String _link(String code, String request) => '/invite/$code?r=$request';

Object? _field(Map<String, Object?> reply, String field) {
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  return (reply['data']! as Map<String, Object?>)[field];
}

final class _RequestApi {
  const _RequestApi(this._handler);

  final Handler _handler;

  Future<Map<String, Object?>> forward(
    String request,
    String person, {
    String actor = _owner,
  }) => post(
    r'mutation ForwardToPerson($beaconId: String!, $phantomId: String!, $note: String!) { '
    '$_forwardField(beaconId: \$beaconId, phantomId: \$phantomId, note: \$note) }',
    variables: {'beaconId': request, 'phantomId': person, 'note': _note},
    actor: actor,
  );

  Future<String> ensureInvite(String person) async =>
      _field(
            await post(
              r'mutation EnsureInvite($id: String!) { phantomInviteEnsure(id: $id) }',
              variables: {'id': person},
            ),
            'phantomInviteEnsure',
          )!
          as String;

  Future<Object?> deleteInvite(String code, {String actor = _owner}) async =>
      _field(
        await post(
          r'mutation RevokeInvite($id: String!) { invitationDelete(id: $id) }',
          variables: {'id': code},
          actor: actor,
        ),
        'invitationDelete',
      );

  Future<Response> acceptAsExisting(
    String code, {
    required String actor,
  }) async => _handler(
    Request(
      'POST',
      Uri.parse('$_origin/api/v2/invite/$code/accept-as-existing'),
      headers: {
        'authorization':
            'Bearer ${getIt<AuthCase>().issueAccessToken(actor).rawToken}',
      },
    ),
  );

  Future<String> preview(String code, {String? actor, String? scope}) async {
    final response = await _handler(
      Request(
        'GET',
        Uri.parse('$_origin/api/v2/invite/$code/preview').replace(
          queryParameters: scope == null ? null : {'r': scope},
        ),
        headers: {
          if (actor != null)
            'authorization':
                'Bearer ${getIt<AuthCase>().issueAccessToken(actor).rawToken}',
        },
      ),
    );
    final raw = await response.readAsString();
    expect(response.statusCode, 200, reason: raw);
    return raw;
  }

  Future<Object?> people() async {
    final reply = await post('''
query PeopleOnMap {
  constellationField(projection: FULL) {
    phantoms { id displayName inviteState }
  }
}
''');
    final field = _field(reply, 'constellationField')! as Map<String, Object?>;
    return field['phantoms'];
  }

  Future<Map<String, Object?>> post(
    String query, {
    Map<String, Object?> variables = const {},
    String actor = _owner,
  }) async =>
      jsonDecode(await postRaw(query, variables: variables, actor: actor))
          as Map<String, Object?>;

  Future<String> postRaw(
    String query, {
    required Map<String, Object?> variables,
    required String actor,
  }) async {
    final token = getIt<AuthCase>().issueAccessToken(actor).rawToken;
    final response = await _handler(
      Request(
        'POST',
        Uri.parse('$_origin/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: jsonEncode({'query': query, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return body;
  }
}

final class _Fixtures {
  const _Fixtures(this._writer);

  final Connection _writer;

  Future<Result> sql(
    String statement, [
    Map<String, Object?> parameters = const {},
  ]) => _writer.execute(Sql.named(statement), parameters: parameters);

  Future<void> reset() async {
    await sql('TRUNCATE TABLE public."user" CASCADE');
    for (final (index, user) in [_owner, _author, _joiner].indexed) {
      await addAccount(user, index + 1);
    }
  }

  Future<void> addAccount(String user, int index) => sql(
    '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@user, @user, @key)
''',
    {'user': user, 'key': pgTestPublicKey('forward-person', index)},
  );

  Future<String> request({
    String author = _owner,
    BeaconStatus status = BeaconStatus.open,
    BeaconForwardPolicyValue forwardPolicy = BeaconForwardPolicyValue.open,
  }) async {
    final rows = await sql(
      '''
INSERT INTO public.beacon
  (user_id, title, description, status, forward_policy, is_discoverable, published_at)
VALUES (@author, 'Help with the garden', '', @status, @policy, false, now())
RETURNING id
''',
      {
        'author': author,
        'status': status.smallintValue,
        'policy': forwardPolicy.value,
      },
    );
    return rows.single.single! as String;
  }

  Future<String> requestWithAuthorOnlyForwarding({
    required String author,
  }) async {
    const constraint = 'beacon_forward_policy_ck';
    const table = 'public.beacon';
    final definition =
        (await sql('''
SELECT pg_get_constraintdef(oid) FROM pg_constraint
WHERE conrelid = '$table'::regclass AND conname = '$constraint'
''')).single.single!
            as String;
    // PostgreSQL reserves author-only forwarding for Posts. Relax the check
    // in this disposable database so the real Request path sees that policy.
    await sql('ALTER TABLE $table DROP CONSTRAINT $constraint');
    String? requestId;
    addTearDown(() async {
      if (requestId != null) {
        await sql('DELETE FROM $table WHERE id = @id', {'id': requestId});
      }
      await sql('ALTER TABLE $table ADD CONSTRAINT $constraint $definition');
    });
    // The closed enum value still permits the author to forward an open item.
    final id = await request(
      author: author,
      forwardPolicy: BeaconForwardPolicyValue.closed,
    );
    requestId = id;
    return id;
  }

  Future<bool> canRead(String request, {String viewer = _owner}) async {
    final rows = await sql(
      'SELECT public.beacon_can_read_content(@request, @viewer)',
      {'request': request, 'viewer': viewer},
    );
    return rows.single.single! as bool;
  }

  Future<String> edge(
    String request,
    String sender,
    String recipient, {
    String? parent,
  }) async {
    final rows = await sql(
      '''
INSERT INTO public.beacon_forward_edge
  (beacon_id, sender_id, recipient_id, parent_edge_id)
VALUES (@request, @sender, @recipient, @parent) RETURNING id
''',
      {
        'request': request,
        'sender': sender,
        'recipient': recipient,
        'parent': parent,
      },
    );
    return rows.single.single! as String;
  }

  Future<void> block(String blocker, String blocked) => sql(
    '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocked)
''',
    {'blocker': blocker, 'blocked': blocked},
  );

  Future<void> markMerged(String person) async {
    final merge = generateId('PM');
    final parameters = {
      'person': person,
      'owner': _owner,
      'joiner': _joiner,
      'merge': merge,
    };
    await _writer.executeWithOwnerScopes(
      [_owner],
      Sql.named('''
INSERT INTO public.phantom_merge (id, phantom_id, owner_id, user_id, origin, undo)
VALUES (@merge, @person, @owner, @joiner, 2, '{}'::jsonb)
'''),
      parameters: parameters,
    );
    await _writer.executeWithOwnerScopes(
      [_owner],
      Sql.named('''
UPDATE public.phantom
SET merged_at = now(), merged_user_id = @joiner, merge_origin = 2, current_merge_id = @merge
WHERE id = @person AND owner_id = @owner
'''),
      parameters: parameters,
    );
  }

  Future<void> queueMerge(String person, String code) async {
    final claimed = await sql(
      '''
UPDATE public.invitation
SET invited_id = @joiner, accepted_at = now(), invite_origin = 'existing_account'
WHERE id = @code AND phantom_id = @person AND invited_id IS NULL
RETURNING id
''',
      {'code': code, 'person': person, 'joiner': _joiner},
    );
    expect(claimed.single.single, code);
    await sql(
      '''
INSERT INTO public.phantom_merge_job
  (id, phantom_id, owner_id, user_id, origin, invitation_id, state)
VALUES (@job, @person, @owner, @joiner, 2, @code, 'queued')
''',
      {
        'job': generateId('PM'),
        'person': person,
        'owner': _owner,
        'joiner': _joiner,
        'code': code,
      },
    );
  }

  Future<List<List<Object?>>> pendingForwards() async => [
    for (final row in await sql('''
SELECT sender_id, phantom_id, beacon_id, note, state, parent_forward_edge_id
FROM public.phantom_pending_forward
'''))
      row.toList(),
  ];

  Future<List<Map<String, Object?>>> forwardStates() async => [
    for (final row in await sql('''
SELECT id, phantom_id, beacon_id, sender_id, state, lapse_reason, resolved_at
FROM public.phantom_pending_forward ORDER BY id
'''))
      row.toColumnMap(),
  ];

  Future<void> addForwardHistory(String person, String request, String state) =>
      _writer.executeWithOwnerScopes(
        [_owner],
        Sql.named('''
INSERT INTO public.phantom_pending_forward
  (id, phantom_id, sender_id, beacon_id, note, state, resolved_at)
VALUES (@id, @person, @owner, @request, '', @state, now())
'''),
        parameters: {
          'id': generateId('PF'),
          'person': person,
          'owner': _owner,
          'request': request,
          'state': state,
        },
      );

  Future<List<Map<String, Object?>>> edgeSnapshot(
    String id,
  ) async => [
    for (final row in await sql(
      '''
SELECT id, cancelled_at FROM public.beacon_forward_edge
WHERE beacon_id = @id AND recipient_id = @recipient
ORDER BY id
''',
      {'id': id, 'recipient': _joiner},
    ))
      row.toColumnMap(),
  ];

  Future<List<String>> postNotices(String id) async => [
    for (final row in await sql(
      '''
SELECT 'attention:' || o.id AS notice FROM public.attention_occurrence o
JOIN public.attention_occurrence_recipient r ON r.occurrence_id = o.id
WHERE o.immutable_payload ->> 'beaconId' = @id AND r.account_id = @recipient
UNION ALL
SELECT 'outbox:' || n.id FROM public.notification_outbox n
WHERE n.beacon_id = @id AND n.account_id = @recipient
ORDER BY notice
''',
      {'id': id, 'recipient': _joiner},
    ))
      row.single! as String,
  ];

  Future<Result> forwardEdgesTo(String recipient, List<String> requests) => sql(
    '''
SELECT id FROM public.beacon_forward_edge
WHERE sender_id = @owner AND recipient_id = @recipient
  AND beacon_id = ANY(@requests::text[])
''',
    {'owner': _owner, 'recipient': recipient, 'requests': requests},
  );

  Future<List<Map<String, Object?>>> invitations() async => [
    for (final row in await sql('SELECT * FROM public.invitation ORDER BY id'))
      row.toColumnMap(),
  ];

  Future<List<String>> forwardIds() async => [
    for (final row in await sql(
      'SELECT id FROM public.phantom_pending_forward',
    ))
      row.single! as String,
  ];

  Future<String> onlyLiveInviteCode(String person) async {
    final live = (await invitations()).where(
      (row) => row['phantom_id'] == person && row['invited_id'] == null,
    );
    expect(live, hasLength(1));
    expect(live.single['user_id'], _owner);
    return live.single['id']! as String;
  }
}
