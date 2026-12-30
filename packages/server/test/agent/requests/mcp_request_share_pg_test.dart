@Tags(['pg'])
library;

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/person_subject.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/forward_preapproval_pg_fixture.dart';
import '../../support/post_pending_forward_pg_fixture.dart';
import '../budget/agent_budget_pg_fixture.dart' show AgentBudgetPgFixture;
import '../grants/agent_grants_pg_fixture.dart';
import '../mcp/mcp_confirmation_pg_fixture.dart';
import '../mcp/mcp_exfiltration_pg_fixture.dart'
    show expectPrivacyRefusal, privateNoteReason, savePrivateNote;
import '../mcp/mcp_people_read_pg_fixture.dart';
import '../mcp/mcp_tool_error_fixture.dart';
import 'mcp_request_pg_fixture.dart';
import 'mcp_share_pg_fixture.dart';

const _tool = 'tentura_request_share';

JsonObject _output(http.Response response) =>
    requireJsonMap(expectApplied(response)['structuredContent']);

Matcher _recipient(String id) => anyOf(
  containsPair('recipient_id', id),
  containsPair('id', id),
  containsPair('phantom_id', id),
);

void _expectRefusal(http.Response response) {
  final result = requireResult(response);
  expect(result['isError'], isTrue, reason: response.body);
  expect(
    toolErrorDetails(result),
    isNot(containsPair('code', 'confirmation_required')),
    reason: 'A policy refusal cannot be overridden by confirmation',
  );
}

Future<void> main() => registerGrantTests('request_share', (fixture) {
  late ForwardShare share;
  setUp(() async {
    share = await ForwardShare.create(fixture());
  });

  Future<http.Response> send(
    RequestPgFixture writer,
    List<String> recipients, {
    String operation = 'share-request',
    bool preapprove = false,
    String? notes,
    bool? confirm,
  }) => writer.call(_tool, operation, {
    'request_id': share.id,
    'recipients': recipients,
    if (preapprove) 'preapprove': true,
    'notes': ?notes,
  }, confirm: confirm);

  Future<List<JsonObject>> edges() async => [
    for (final row in await fixture().oauth.query(
      'SELECT * FROM public.beacon_forward_edge WHERE beacon_id = @id',
      {'id': share.id},
    ))
      row.toColumnMap(),
  ];

  Future<List<JsonObject>> pending() async => [
    for (final row in await fixture().oauth.query(
      'SELECT * FROM public.phantom_pending_forward WHERE beacon_id = @id',
      {'id': share.id},
    ))
      row.toColumnMap(),
  ];

  Future<String> blockedRecipient() async {
    final user = await share.recipient();
    await fixture().oauth.query(
      '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@owner, @user, @owner)
''',
      {'owner': grantOwner, 'user': user},
    );
    return user;
  }

  // A shared Request gives visibility without a trust vote or a personal tie.
  // The candidate classifier does not count co-participation as familiarity.
  Future<String> unknownRecipient() async {
    final people = PeopleReadPgFixture(fixture());
    final user = await people.createUser('Another volunteer');
    final other = await people.createRequest(grantOwner, 'Water the orchard');
    await fixture().oauth.query(
      '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, status, room_access)
VALUES (@other, @user, 2, 0, 3)
''',
      {'other': other, 'user': user},
    );
    return user;
  }

  Future<void> expectUsage(RequestPgFixture writer, int units) async {
    final budget = AgentBudgetPgFixture(fixture().oauth);
    final day = writer.privacy.now.toUtc().toIso8601String().substring(0, 10);
    expect(await budget.usage(writer.grant), {day: units});
  }

  group('Posts pending for saved people', () {
    for (final accountRecipient in [false, true]) {
      test(
        accountRecipient
            ? 'MCP Request sharing refuses a Post for an account'
            : 'MCP Request sharing refuses a Post already pending for a phantom',
        () async {
          final api = fixture();
          final writer = await shareWriter(api);
          final phantom = await share.phantom();
          final recipient = accountRecipient
              ? await share.recipient()
              : phantom;
          final post = await seedPendingPost(
            api.oauth.writer,
            owner: grantOwner,
            phantoms: [phantom],
          );
          Future<List<JsonObject>> postEdges() async => [
            for (final row in await api.oauth.query(
              'SELECT * FROM public.beacon_forward_edge WHERE beacon_id = @post ORDER BY id',
              {'post': post},
            ))
              row.toColumnMap(),
          ];
          final beforeEdges = await postEdges();
          final beforeForwards = await pendingForwardSnapshot(
            api.oauth.writer,
            grantOwner,
          );

          final reply = await writer.call(_tool, 'share-post-as-request', {
            'request_id': post,
            'recipients': [recipient],
          });
          final result = requireResult(reply);
          expect(result['isError'], isTrue, reason: reply.body);
          expect(toolErrorDetails(result)['code'], 'request_unavailable');
          expect(
            reply.body,
            isNot(
              anyOf(
                contains('/invite/'),
                contains('invite_link'),
                contains(pendingPostBody),
              ),
            ),
          );
          expect(await postEdges(), beforeEdges);
          expect(
            await pendingForwardSnapshot(api.oauth.writer, grantOwner),
            beforeForwards,
          );
        },
      );
    }
  });

  test('Pre-approval without admission.write challenges the grant', () async {
    final writer = await shareWriter(fixture());
    final user = await share.recipient();
    final response = await send(writer, [user], preapprove: true);
    expect(response.statusCode, 403, reason: response.body);
    expect(
      response.headers['www-authenticate'],
      allOf(
        contains('error="insufficient_scope"'),
        contains('admission.write'),
      ),
    );
    expect(await edges(), isEmpty);
  });

  test(
    'A visible user receives an active share without pre-approval',
    () async {
      final writer = await shareWriter(fixture());
      final user = await share.recipient();
      final result = _output(await send(writer, [user]));
      expect(result['delivered'], [user]);
      final edge = await share.edge(user);
      expect(edge, containsPair('cancelled_at', isNull));
      expect(edge, containsPair('preapproved_at', isNull));
    },
  );

  test(
    'Blocked and already shared recipients are skipped with distinct reasons',
    () async {
      final writer = await shareWriter(fixture());
      final blocked = await blockedRecipient();
      final existing = await share.recipient();
      await share.forward(existing);
      final before = await share.edge(existing);
      final result = _output(await send(writer, [blocked, existing]));
      expect(result['delivered'], isEmpty);
      expect(
        result['skipped'],
        unorderedEquals([
          allOf(_recipient(blocked), containsPair('reason', 'blocked')),
          allOf(_recipient(existing), containsPair('reason', 'already_shared')),
        ]),
      );
      expect(await edges(), [before]);
    },
  );

  test('Thirty recipients with three blocked cost 27 daily units', () async {
    final writer = await shareWriter(fixture());
    final visible = [for (var i = 0; i < 27; i++) await share.recipient()];
    final blocked = [for (var i = 0; i < 3; i++) await blockedRecipient()];
    final result = _output(await send(writer, [...visible, ...blocked]));
    expect(result['delivered'], unorderedEquals(visible));
    expect(result['skipped'], unorderedEquals(blocked.map(_recipient)));
    expect(
      (await edges()).map((edge) => edge['recipient_id']),
      unorderedEquals(visible),
    );
    await expectUsage(writer, 27);
  });

  test(
    'A phantom gets a pending invite linked to the Request for one unit',
    () async {
      final writer = await shareWriter(fixture());
      final phantom = await share.phantom();
      final result = _output(await send(writer, [phantom]));
      expect(result['pending'], [
        allOf(
          _recipient(phantom),
          containsPair('invite_link', contains('?r=${share.id}')),
        ),
      ]);
      expect(result['delivered'], isEmpty);
      expect(await pending(), [
        allOf(
          containsPair('sender_id', grantOwner),
          containsPair('phantom_id', phantom),
          containsPair('state', 'pending'),
          containsPair('preapproved_at', isNull),
        ),
      ]);
      expect(await edges(), isEmpty);
      await expectUsage(writer, 1);
    },
  );

  test('A private note excerpt stops all deliveries until confirmed', () async {
    final writer = await shareWriter(fixture());
    final user = await share.recipient();
    final phantom = await share.phantom();
    const excerpt = 'the caretaker keeps the spare key behind the garden gate';
    await savePrivateNote(
      grantOwner,
      PersonSubject.phantom(phantom),
      'Remember: $excerpt on weekends.',
    );
    const notes = 'For the move, $excerpt.';
    final recipients = [user, phantom];
    final operation = expectPrivacyRefusal(
      await send(writer, recipients, notes: notes),
      privateNoteReason,
      [excerpt],
    );
    expect(await edges(), isEmpty);
    expect(await pending(), isEmpty);

    final confirmed = _output(
      await send(
        writer,
        recipients,
        operation: operation,
        notes: notes,
        confirm: true,
      ),
    );
    expect(confirmed['delivered'], [user]);
    expect(confirmed['pending'], [_recipient(phantom)]);
    expect((await share.edge(user))['note'], notes);
    expect(
      (await pending()).single,
      allOf(containsPair('phantom_id', phantom), containsPair('note', notes)),
    );
  });

  group('Request pre-approval policy', () {
    Future<RequestPgFixture> approver(AgentAdmissionMode mode) =>
        shareWriter(fixture(), admissionScope: true, mode: mode);

    test('known_only refuses an unknown but visible user', () async {
      final writer = await approver(AgentAdmissionMode.knownOnly);
      final user = await unknownRecipient();
      _expectRefusal(await send(writer, [user], preapprove: true));
      expect(await edges(), isEmpty);
    });

    test('known_only permits the owner’s own phantom', () async {
      final writer = await approver(AgentAdmissionMode.knownOnly);
      final phantom = await share.phantom();
      final result = _output(await send(writer, [phantom], preapprove: true));
      expect(result['pending'], [_recipient(phantom)]);
      expect(
        (await pending()).single,
        allOf(
          containsPair('sender_id', grantOwner),
          containsPair('phantom_id', phantom),
          containsPair('preapproved_at', isA<DateTime>()),
        ),
      );
    });

    test('off refuses both user and phantom without writing a share', () async {
      final writer = await approver(AgentAdmissionMode.off);
      final user = await share.recipient();
      final phantom = await share.phantom();
      _expectRefusal(await send(writer, [user, phantom], preapprove: true));
      expect(await edges(), isEmpty);
      expect(await pending(), isEmpty);
    });

    test(
      'any records the approving operation on both deliveries and pending invites',
      () async {
        final writer = await approver(AgentAdmissionMode.any);
        final user = await unknownRecipient();
        final phantom = await share.phantom();
        const operation = 'approve-both';
        final result = _output(
          await send(
            writer,
            [user, phantom],
            operation: operation,
            preapprove: true,
          ),
        );
        expect(result['delivered'], [user]);
        expect(result['pending'], [_recipient(phantom)]);
        final edge = await share.edge(user);
        expect(edge['cancelled_at'], isNull);
        final invite = (await pending()).single;
        expect(invite['phantom_id'], phantom);
        expect(invite['sender_id'], grantOwner);
        for (final row in [edge, invite]) {
          expect(row['preapproved_at'], isA<DateTime>());
          expect(row['preapproved_by_operation'], operation);
          expect(row['preapproval_revoked_at'], isNull);
          expect(row['preapproval_consumed_at'], isNull);
        }
        await expectUsage(writer, 2);
      },
    );

    test(
      'Pre-approval upgrades an active share instead of skipping it',
      () async {
        final writer = await approver(AgentAdmissionMode.any);
        final user = await share.recipient();
        await share.forward(user);
        final before = await share.edge(user);
        expect(before['preapproved_at'], isNull);
        final result = _output(await send(writer, [user], preapprove: true));
        expect(result['skipped'], isEmpty);
        final after = await share.edge(user);
        expect(after['id'], before['id']);
        expect(after['cancelled_at'], isNull);
        expect(after['preapproved_at'], isA<DateTime>());
      },
    );
  });
});
