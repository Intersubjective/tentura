@Tags(['pg'])
library;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/invite_acceptance.dart';
import 'package:tentura_server/domain/port/vote_user_friendship_lookup_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/env.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';

const _author = 'U1c10de0d0001';
const _relay = 'U1c10de0d0002';
const _issuer = 'U1c10de0d0003';
const _member = 'U1c10de0d0004';
const _otherMember = 'U1c10de0d0005';
const _request = 'B1c10de0d0001';
const _ancestor = 'F1c10de0d0001';
const _parent = 'F1c10de0d0002';
const _origin = 'http://127.0.0.1:2080';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_REQUEST_INVITE_LAPSED_DIALOG_PG_TEST_DB',
    defaultNamePrefix: 'tentura_test_request_invite_lapsed_dialog',
  );
  final skip = await pgSkipReason(target);
  if (skip != null) {
    test('Postgres unavailable', () {}, skip: skip);
    return;
  }

  late Connection writer;
  late InvitationCase invitations;
  late Handler api;

  setUpAll(() async {
    final warnSetting = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(() {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = warnSetting;
    });
    final session = await setUpDisposablePgWriter(target: target);
    addTearDown(() async {
      try {
        await getIt.reset();
      } finally {
        await tearDownDisposablePgWriter(session: session);
      }
    });
    writer = session.writer;
    final db = target.databaseEnv;
    await configureDependencies(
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
        workersCount: 1,
        printEnv: false,
        isDebugModeOn: false,
        isNeedInvite: true,
        genealogyNodeKeySecret: 'test-genealogy-secret',
      ),
    );
    await getIt.allReady(ignorePendingAsyncCreation: true);
    invitations = getIt<InvitationCase>();
    api = (await getIt.getAsync<RootRouter>()).routeHandler();
  });

  Future<Result> query(String sql, Map<String, Object?> args) =>
      writer.execute(Sql.named(sql), parameters: args);

  setUp(() async {
    await writer.execute('''
TRUNCATE public.attention_occurrence, public.invitation,
  public.beacon, public."user" CASCADE
''');
    const people = {
      _author: 'Request author',
      _relay: 'First recipient',
      _issuer: 'Invite issuer',
      _member: 'Existing member',
      _otherMember: 'Another member',
    };
    for (final (slot, person) in people.entries.indexed) {
      await query(
        'INSERT INTO public."user" (id, display_name, public_key) '
        'VALUES (@id, @name, @key)',
        {
          'id': person.key,
          'name': person.value,
          'key': pgTestPublicKey('requestInviteLapsedDialog', slot + 1),
        },
      );
    }
  });

  /// Issues a Request invite, then makes the Request unavailable.
  Future<String> issueInviteToLapsedRequest(BeaconStatus lapsed) async {
    await query(
      '''
INSERT INTO public.beacon (id, user_id, title, description, status, kind,
  forward_policy, is_discoverable, published_at)
VALUES (@request, @author, 'Community garden', 'Help planting seedlings',
  @status, @kind, @policy, false, now())
''',
      {
        'request': _request,
        'author': _author,
        'status': BeaconStatus.open.smallintValue,
        'kind': BeaconKind.request.value,
        'policy': BeaconForwardPolicyValue.open.value,
      },
    );
    await query(
      '''
INSERT INTO public.beacon_forward_edge
  (id, beacon_id, sender_id, recipient_id, parent_edge_id)
VALUES (@ancestor, @request, @author, @relay, NULL),
       (@parent, @request, @relay, @issuer, @ancestor)
''',
      {
        'ancestor': _ancestor,
        'parent': _parent,
        'request': _request,
        'author': _author,
        'relay': _relay,
        'issuer': _issuer,
      },
    );
    final invite = await invitations.create(
      userId: _issuer,
      addresseeName: 'Existing member',
      beaconId: _request,
    );
    await query(
      'UPDATE public.beacon SET status = @status WHERE id = @request',
      {'status': lapsed.smallintValue, 'request': _request},
    );
    expect(
      await query('SELECT status FROM public.beacon WHERE id = @request', {
        'request': _request,
      }),
      [
        [lapsed.smallintValue],
      ],
      reason: 'The Request row stays and carries the $lapsed status',
    );
    return invite.id;
  }

  Future<String> codeStatus(String invite, {String? caller}) async =>
      (await invitations.preview(
            code: invite,
            callerUserId: caller,
          )).toJson()['codeStatus']!
          as String;

  Future<void> expectNothingWritten(String invite) async {
    expect(
      await query(
        'SELECT invited_id FROM public.invitation WHERE id = @invite',
        {'invite': invite},
      ),
      [
        [null],
      ],
      reason: 'The invite stays unused',
    );
    expect(
      await query('SELECT count(*) FROM public.beacon_forward_edge', {}),
      [
        [2],
      ],
      reason: 'No Request forward was added for the member',
    );
    expect(
      await query(
        '''
  SELECT subject, object FROM public.vote_user
  WHERE subject IN (@member, @issuer) OR object IN (@member, @issuer)
  ''',
        {'member': _member, 'issuer': _issuer},
      ),
      isEmpty,
      reason: 'No friendship between the member and the issuer',
    );
  }

  group('Request reopens while the closed-Request dialog is being opened', () {
    Future<void> setStatus(BeaconStatus status) => query(
      'UPDATE public.beacon SET status = @status WHERE id = @request',
      {'status': status.smallintValue, 'request': _request},
    );

    var scoped = false;
    tearDown(() async {
      if (scoped) {
        await getIt.popScope();
        scoped = false;
      }
    });

    /// An [InvitationCase] resolved from DI, with only the friendship lookup
    /// decorated: the preview calls it after it has read the Request status,
    /// and [afterStatusRead] runs once at that moment.
    InvitationCase racing(Future<void> Function() afterStatusRead) {
      var fired = false;
      final real = getIt<VoteUserFriendshipLookupPort>();
      getIt.pushNewScope();
      scoped = true;
      getIt.registerSingleton<VoteUserFriendshipLookupPort>(
        _RacingFriendshipLookup(real, () async {
          if (fired) return;
          fired = true;
          await afterStatusRead();
        }),
      );
      return getIt<InvitationCase>();
    }

    test('opening the dialog does not consume the invite when the Request '
        'reopened after the preview read it as closed', () async {
      final invite = await issueInviteToLapsedRequest(BeaconStatus.closed);
      final racer = racing(() => setStatus(BeaconStatus.open));

      final shown = (await racer.preview(
        code: invite,
        callerUserId: _member,
        opened: true,
      )).toJson();

      expect(
        await query('SELECT status FROM public.beacon WHERE id = @request', {
          'request': _request,
        }),
        [
          [BeaconStatus.open.smallintValue],
        ],
        reason: 'Control: the race hook reopened the Request',
      );
      expect(shown, containsPair('codeStatus', 'available'));
      await expectNothingWritten(invite);
    });

    test('the user can re-confirm after the Request reopened and the invite '
        'then admits them to the live Request', () async {
      final invite = await issueInviteToLapsedRequest(BeaconStatus.closed);
      await racing(
        () => setStatus(BeaconStatus.open),
      ).preview(code: invite, callerUserId: _member, opened: true);

      final again = (await invitations.preview(
        code: invite,
        callerUserId: _member,
      )).toJson();
      expect(again, containsPair('codeStatus', 'available'));
      expect(again, containsPair('beacon', containsPair('lapsed', false)));

      expect(
        await invitations.acceptAsExisting(code: invite, userId: _member),
        InviteAcceptance.accepted,
      );
      expect(
        await query(
          'SELECT invited_id FROM public.invitation WHERE id = @invite',
          {'invite': invite},
        ),
        [
          [_member],
        ],
      );
      expect(
        await query(
          '''
SELECT count(*) FROM public.beacon_forward_edge
WHERE sender_id = @issuer AND recipient_id = @member AND beacon_id = @request
''',
          {'issuer': _issuer, 'member': _member, 'request': _request},
        ),
        [
          [1],
        ],
      );
    });

    test(
      'still consumes when the Request was reopened and closed again '
      'before the accept (state unchanged from what the preview showed)',
      () async {
        final invite = await issueInviteToLapsedRequest(BeaconStatus.closed);
        final racer = racing(() async {
          await setStatus(BeaconStatus.open);
          await setStatus(BeaconStatus.closed);
        });

        final shown = (await racer.preview(
          code: invite,
          callerUserId: _member,
          opened: true,
        )).toJson();

        expect(shown, containsPair('codeStatus', 'consumed'));
        expect(
          await query(
            'SELECT invited_id FROM public.invitation WHERE id = @invite',
            {'invite': invite},
          ),
          [
            [_member],
          ],
        );
        expect(
          await query('SELECT count(*) FROM public.beacon_forward_edge', {}),
          [
            [2],
          ],
        );
      },
    );
  });

  group('Accept with the lapsed state the invite preview showed', () {
    Future<void> reopen() => query(
      'UPDATE public.beacon SET status = @status WHERE id = @request',
      {'status': BeaconStatus.open.smallintValue, 'request': _request},
    );

    test(
      'does not consume the invite when the Request is open again',
      () async {
        final invite = await issueInviteToLapsedRequest(BeaconStatus.closed);
        await reopen();

        InviteAcceptance? result;
        try {
          result = await invitations.acceptAsExisting(
            code: invite,
            userId: _member,
            previewedLapsed: true,
          );
        } on Object {
          result = null; // refusing by throwing is allowed
        }

        if (result != null) {
          expect(result.isConsumed, isFalse);
        }
        await expectNothingWritten(invite);
      },
    );

    for (final (lapsed, label) in [
      (BeaconStatus.closed, 'closed'),
      (BeaconStatus.deleted, 'deleted'),
    ]) {
      test(
        'still consumes the invite when the Request is still $label',
        () async {
          final invite = await issueInviteToLapsedRequest(lapsed);

          final result = await invitations.acceptAsExisting(
            code: invite,
            userId: _member,
            previewedLapsed: true,
          );

          expect(result, InviteAcceptance.requestLapsed);
          expect(
            await query(
              'SELECT invited_id FROM public.invitation WHERE id = @invite',
              {'invite': invite},
            ),
            [
              [_member],
            ],
          );
          expect(
            await query('SELECT count(*) FROM public.beacon_forward_edge', {}),
            [
              [2],
            ],
          );
          expect(
            await query(
              '''
SELECT subject, object FROM public.vote_user
WHERE subject IN (@member, @issuer) OR object IN (@member, @issuer)
''',
              {'member': _member, 'issuer': _issuer},
            ),
            isEmpty,
          );
        },
      );
    }
  });

  group('Accept without a preview state', () {
    test('still admits the member to an open Request', () async {
      final invite = await issueInviteToLapsedRequest(BeaconStatus.closed);
      await query(
        'UPDATE public.beacon SET status = @status WHERE id = @request',
        {'status': BeaconStatus.open.smallintValue, 'request': _request},
      );

      expect(
        await invitations.acceptAsExisting(code: invite, userId: _member),
        InviteAcceptance.accepted,
      );
    });
  });

  for (final (lapsed, label) in [
    (BeaconStatus.closed, 'a closed Request'),
    (BeaconStatus.deleted, 'a deleted Request'),
  ]) {
    group('Existing account opens the invite to $label', () {
      test(
        'reports the Request as closed while the invite is still unused',
        () async {
          final invite = await issueInviteToLapsedRequest(lapsed);

          final preview = (await invitations.preview(
            code: invite,
            callerUserId: _member,
            opened: true,
          )).toJson();

          expect(preview, containsPair('callerStatus', 'existing-user'));
          expect(preview, containsPair('beacon', containsPair('lapsed', true)));
        },
      );

      test(
        'consumes the invite once the closed-Request dialog is opened',
        () async {
          final invite = await issueInviteToLapsedRequest(lapsed);

          await invitations.preview(
            code: invite,
            callerUserId: _member,
            opened: true,
          );

          expect(await codeStatus(invite, caller: _member), 'consumed');
          expect(await codeStatus(invite), 'consumed');
          expect(
            await query(
              'SELECT invited_id FROM public.invitation WHERE id = @invite',
              {'invite': invite},
            ),
            [
              [_member],
            ],
          );
        },
      );

      test(
        'creates no friendship and no Request forward when consuming',
        () async {
          final invite = await issueInviteToLapsedRequest(lapsed);
          expect(
            await query('SELECT count(*) FROM public.beacon_forward_edge', {}),
            [
              [2],
            ],
            reason: 'Control: only the two fixture forwards exist before',
          );

          await invitations.preview(
            code: invite,
            callerUserId: _member,
            opened: true,
          );

          expect(
            await codeStatus(invite),
            'consumed',
            reason: 'Control: the consume path ran',
          );
          expect(
            await query(
              '''
SELECT subject, object FROM public.vote_user
WHERE subject IN (@member, @issuer) OR object IN (@member, @issuer)
''',
              {'member': _member, 'issuer': _issuer},
            ),
            isEmpty,
            reason: 'No friendship between the member and the issuer',
          );
          expect(
            await query('SELECT count(*) FROM public.beacon_forward_edge', {}),
            [
              [2],
            ],
            reason: 'No Request forward was added for the member',
          );
        },
      );

      test(
        'POST of the invite preview route, as the dialog sends it, consumes',
        () async {
          final invite = await issueInviteToLapsedRequest(lapsed);
          final token = getIt<AuthCase>().issueAccessToken(_member).rawToken;
          Future<Response> call(String method) async => api(
            Request(
              method,
              Uri.parse('$_origin/api/v2/invite/$invite/preview'),
              headers: {'authorization': 'Bearer $token'},
            ),
          );

          expect((await call('GET')).statusCode, 200);
          expect(
            await codeStatus(invite, caller: _member),
            'available',
            reason: 'A GET only reads the preview',
          );

          expect((await call('POST')).statusCode, 200);
          expect(await codeStatus(invite, caller: _member), 'consumed');
        },
      );

      test(
        'does not let a different account claim the consumed invite',
        () async {
          final invite = await issueInviteToLapsedRequest(lapsed);
          await invitations.preview(
            code: invite,
            callerUserId: _member,
            opened: true,
          );

          await invitations.preview(
            code: invite,
            callerUserId: _otherMember,
            opened: true,
          );

          expect(
            await query(
              'SELECT invited_id FROM public.invitation WHERE id = @invite',
              {'invite': invite},
            ),
            [
              [_member],
            ],
          );
        },
      );

      test(
        'keeps the invite available when it is only read, not opened',
        () async {
          final invite = await issueInviteToLapsedRequest(lapsed);

          expect(await codeStatus(invite, caller: _member), 'available');
          expect(await codeStatus(invite), 'available');
          expect(
            await query(
              'SELECT invited_id FROM public.invitation WHERE id = @invite',
              {'invite': invite},
            ),
            [
              [null],
            ],
          );
        },
      );
    });
  }
}

/// Delegates to the real lookup after running [_beforeRead] once per call.
final class _RacingFriendshipLookup implements VoteUserFriendshipLookupPort {
  _RacingFriendshipLookup(this._real, this._beforeRead);

  final VoteUserFriendshipLookupPort _real;
  final Future<void> Function() _beforeRead;

  @override
  Future<bool> isReciprocalSubscribe({
    required String viewerId,
    required String peerId,
  }) async {
    await _beforeRead();
    return _real.isReciprocalSubscribe(viewerId: viewerId, peerId: peerId);
  }

  @override
  Future<Set<String>> reciprocalPositivePeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
  }) => _real.reciprocalPositivePeerIds(viewerId: viewerId, peerIds: peerIds);

  @override
  Future<({Set<String> viewerTrusts, Set<String> trustsViewer})>
  directionalPositiveTrustPeerIds({
    required String viewerId,
    required Iterable<String> peerIds,
  }) => _real.directionalPositiveTrustPeerIds(
    viewerId: viewerId,
    peerIds: peerIds,
  );

  @override
  Future<bool> isSubscribedTo({
    required String viewerId,
    required String peerId,
  }) => _real.isSubscribedTo(viewerId: viewerId, peerId: peerId);
}
