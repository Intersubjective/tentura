@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/user_block_case.dart';
import 'package:tentura_server/utils/id.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/session_database_di_harness.dart';

const _inviter = 'U1a217e000001';
const _caller = 'U1a217e000002';
const _other = 'U1a217e000003';
const _inviterName = 'Morgan Gardener';
const _title = 'Help plant the community garden';
const _excerpt = 'Bring a spare shovel.';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_BLOCKED_REQUEST_INVITE_PREVIEW_TEST_DB',
    defaultNamePrefix: 'tentura_test_blocked_request_invite',
    useDevBindings: true,
  );

  late Connection writer;
  late Handler api;
  late InvitationCase invitations;
  late UserBlockCase blocks;

  group('Request invite previews across a block', () {
    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(target: target);
      writer = session.writer;
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });
      await configureSessionDatabaseTestGraph(target.databaseEnv);
      api = (await getIt.getAsync<RootRouter>()).routeHandler();
      invitations = getIt<InvitationCase>();
      blocks = getIt<UserBlockCase>();
    });

    setUp(() async {
      await writer.execute('''
TRUNCATE public.invitation, public.beacon, public."user" CASCADE
''');
      for (final (index, id) in [_inviter, _caller, _other].indexed) {
        await writer.execute(
          Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @name, @key)
'''),
          parameters: {
            'id': id,
            'name': id == _inviter ? _inviterName : 'Visitor $index',
            'key': pgTestPublicKey('blockedRequestInvitePreview', index + 1),
          },
        );
      }
    });

    Future<({String code, String request})> issueInvite() async {
      final request = generateId('B');
      await writer.execute(
        Sql.named('''
INSERT INTO public.beacon (id, user_id, title, description, status, kind,
  forward_policy, is_discoverable, published_at)
VALUES (@id, @inviter, @title, @excerpt, @status, @kind, @policy, true, now())
'''),
        parameters: {
          'id': request,
          'inviter': _inviter,
          'title': _title,
          'excerpt': _excerpt,
          'status': BeaconStatus.open.smallintValue,
          'kind': BeaconKind.request.value,
          'policy': BeaconForwardPolicyValue.open.value,
        },
      );
      final invite = await invitations.create(
        userId: _inviter,
        addresseeName: 'Guest',
        beaconId: request,
      );
      return (code: invite.id, request: request);
    }

    Future<Map<String, Object?>> preview(String code, {String? caller}) async {
      final response = await api(
        Request(
          'GET',
          Uri.parse('http://127.0.0.1:2080/api/v2/invite/$code/preview'),
          headers: {
            if (caller != null)
              'authorization':
                  'Bearer ${getIt<AuthCase>().issueAccessToken(caller).rawToken}',
          },
        ),
      );
      final body = await response.readAsString();
      expect(response.statusCode, 200, reason: body);
      return jsonDecode(body) as Map<String, Object?>;
    }

    Future<void> block(String blocker, String blocked) => blocks.block(
      blockerId: blocker,
      blockedId: blocked,
      cascadeMode: 0,
    );

    test(
      'only the blocked pair gets the private preview in either direction',
      () async {
        final invite = await issueInvite();
        final unknown = await preview(generateId('I'), caller: _caller);
        expect(unknown, containsPair('codeStatus', 'invalid'));

        await block(_inviter, _caller);
        final blocked = await preview(invite.code, caller: _caller);

        for (final (viewer, status) in [
          (null, 'anonymous'),
          (_other, 'existing-user'),
        ]) {
          final visible = await preview(invite.code, caller: viewer);
          expect(visible, containsPair('codeStatus', 'available'));
          expect(visible, containsPair('callerStatus', status));
          expect(visible['inviter'], containsPair('displayName', _inviterName));
          expect(
            visible['beacon'],
            allOf(
              containsPair('id', invite.request),
              containsPair('title', _title),
              containsPair('description', _excerpt),
              containsPair('lapsed', false),
            ),
          );
        }

        await blocks.unblock(blockerId: _inviter, blockedId: _caller);
        expect(
          await preview(invite.code, caller: _caller),
          containsPair('codeStatus', 'available'),
        );
        await block(_caller, _inviter);
        final reverse = await preview(invite.code, caller: _caller);

        expect(reverse, blocked, reason: 'Block direction must be private');
        _expectPrivatePreview(blocked, unknown);
      },
    );

    for (final state in ['consumed', 'expired', 'closed']) {
      test(
        'a blocked caller cannot learn that the invite or Request is $state',
        () async {
          final open = await issueInvite();
          final sibling = await issueInvite();
          switch (state) {
            case 'consumed':
              await invitations.acceptAsExisting(
                code: sibling.code,
                userId: _other,
              );
            case 'expired':
              await writer.execute(
                Sql.named('''
UPDATE public.invitation SET created_at = @createdAt WHERE id = @code
'''),
                parameters: {
                  'code': sibling.code,
                  'createdAt': DateTime.now().toUtc().subtract(
                    invitations.env.invitationTTL + const Duration(days: 1),
                  ),
                },
              );
            case 'closed':
              await writer.execute(
                Sql.named(
                  'UPDATE public.beacon SET status = @status WHERE id = @id',
                ),
                parameters: {
                  'id': sibling.request,
                  'status': BeaconStatus.closed.smallintValue,
                },
              );
          }
          if (state != 'closed') {
            expect(
              await preview(sibling.code, caller: _other),
              containsPair('codeStatus', state),
            );
          }

          final unknown = await preview(generateId('I'), caller: _caller);
          await block(_inviter, _caller);
          final blockedOpen = await preview(open.code, caller: _caller);
          final blockedSibling = await preview(sibling.code, caller: _caller);

          expect(blockedSibling, blockedOpen);
          _expectPrivatePreview(blockedSibling, unknown);
        },
      );
    }
  }, skip: await pgSkipReason(target));
}

void _expectPrivatePreview(
  Map<String, Object?> blocked,
  Map<String, Object?> unknown,
) {
  expect(blocked['inviter'], isNull);
  expect(blocked, isNot(contains('beacon')));
  for (final privateText in [_inviterName, _title, _excerpt]) {
    expect(jsonEncode(blocked), isNot(contains(privateText)));
  }
  expect(
    blocked,
    isNot(equals(unknown)),
    reason: 'A blocked invite needs its own preview',
  );
  // Wire marker used by the landing and Flutter preview fixtures.
  expect(blocked, containsPair('codeStatus', 'blocked'));
}
