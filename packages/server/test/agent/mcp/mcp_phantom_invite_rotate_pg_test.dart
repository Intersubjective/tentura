@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/invite_preview_result.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';

import 'mcp_phantom_lifecycle_fixture.dart';

final actor = LifecycleActors();

Future<void> main() => McpPgFixture.register('personal_codes', (fixture) {
  late KnowledgeViewer owner;
  late KnowledgeViewer guest;
  setUp(() async {
    owner = await actor(fixture(), 'Organizer');
    guest = await actor(fixture(), 'Guest', allScopes: true);
  });

  // The clock jumps beyond the lifetime of the app access token too.
  Future<JsonObject> preview(String code) async {
    final jwt = await fixture().humanJwt(user: guest.id);
    final response = await fixture().oauth.api(
      Request(
        'GET',
        fixture().probe.baseUrl.resolve(
          '/api/v2/invite/${Uri.encodeComponent(code)}/preview',
        ),
        headers: {'authorization': 'Bearer $jwt'},
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as JsonObject;
  }

  Future<void> unusable(String id, InviteCodeStatus status) async {
    final before = await owner.snapshot([
      ...claimTables,
      'beacon_forward_edge',
      'phantom_pending_forward',
    ]);
    final opened = await preview(id);
    expect(opened['codeStatus'], status.name);
    expect(
      opened['suggestedAction'],
      isNot(isIn(['accept-as-existing', 'accept-as-new'])),
    );
    final error = await guest.denied(invitationAccept, 'reject-old', {
      'id': id,
    });
    expect(
      error['code'],
      isIn(['expired', 'not_found', 'invitation_unavailable']),
    );
    final response = await fixture().graphqlBody(
      await fixture().humanJwt(user: guest.id),
      'mutation { invitationAccept(id: "$id") }',
    );
    expect(response['errors'], isNotEmpty);
    expect((response['data'] as JsonObject?)?['invitationAccept'], isNot(true));
    expect(await owner.snapshot(before.keys), before);
  }

  test(
    'rotating once replaces the prepared link, rejects the old code and preserves the new one past ordinary TTL',
    () async {
      final person = await owner.people.createPhantom(
        owner.id,
        'Market helper',
      );
      final old = await owner.personalCode(person);
      Future<String> rotate() async =>
          (await owner.apply(inviteRotate, 'replace-link', {
                'phantom_id': person,
              }))['code']!
              as String;
      final fresh = await rotate();
      expect(fresh, isNotEmpty);
      expect(fresh, isNot(old));
      final afterRotation = await owner.rows('invitation');
      expect(await rotate(), fresh);
      expect(await owner.rows('invitation'), afterRotation);
      final row = (await owner.sql(
        'SELECT id, created_at FROM public.invitation WHERE phantom_id = @id',
        {'id': person},
      )).single;
      final prepared = await owner.apply(invitesPrepare, 'reuse', {
        'person_ids': [person],
      });
      expect(
        jsonRows(prepared['results']).single,
        allOf(
          containsPair('person_id', person),
          containsPair('link', '${fixture().oauth.origin}/invite/$fresh'),
        ),
      );
      await unusable(old, InviteCodeStatus.invalid);
      await pastExpiry(row['created_at']! as DateTime, () async {
        final opened = await preview(fresh);
        expect(opened['codeStatus'], InviteCodeStatus.available.name);
        expect(opened['phantomInvite'], isTrue);
        expect(opened['suggestedAction'], 'accept-as-existing');
        expect(
          await fixture().graphqlSuccess(
            await fixture().humanJwt(user: owner.id),
            '{ invitationById(id: "${row['id']}") { phantom_id } }',
            'invitationById',
          ),
          {'phantom_id': person},
        );
      });
    },
  );

  test(
    'an invitation cancelled in the app cannot be redeemed on either transport',
    () async {
      final id = (await owner.appInvite())['id']! as String;
      expect((await preview(id))['suggestedAction'], 'accept-as-existing');
      expect(await owner.mutate('invitationDelete', 'id: "$id"'), isTrue);
      await unusable(id, InviteCodeStatus.invalid);
    },
  );

  test(
    'expired invitation preview and redemption agree without binding a friend',
    () async {
      final invite = await owner.appInvite();
      await pastExpiry(
        DateTime.parse(invite['created_at']! as String),
        () => unusable(invite['id']! as String, InviteCodeStatus.expired),
      );
    },
  );

  for (final personal in [false, true]) {
    test(
      'accepting a ${personal ? 'personal' : 'plain'} link has the same friendship and merge effects as the app',
      () async {
        for (final viaMcp in [true, false]) {
          final recipient = viaMcp
              ? guest
              : await actor(fixture(), 'App guest');
          final person = personal
              ? await owner.people.createPhantom(owner.id, 'Helper')
              : null;
          final id = person == null
              ? (await owner.appInvite())['id']! as String
              : await owner.personalCode(person);
          if (viaMcp) {
            await recipient.apply(invitationAccept, 'accept', {'id': id});
          } else {
            expect(
              await recipient.mutate('invitationAccept', 'id: "$id"'),
              isTrue,
            );
          }
          await getIt<PhantomMergeCase>().runDue(
            leaseOwner: 'redemption',
            clock: DateTime.timestamp,
          );
          final pair = {'owner': owner.id, 'guest': recipient.id};
          expect(
            await owner.sql(
              'SELECT invited_id FROM public.invitation WHERE user_id = @owner AND invited_id = @guest AND accepted_at IS NOT NULL',
              pair,
            ),
            [
              {'invited_id': recipient.id},
            ],
          );
          expect(
            await owner.sql(
              '''
SELECT subject, object FROM public.vote_user WHERE amount > 0 AND
          ((subject = @owner AND object = @guest) OR (subject = @guest AND object = @owner))''',
              pair,
            ),
            unorderedEquals([
              {'subject': owner.id, 'object': recipient.id},
              {'subject': recipient.id, 'object': owner.id},
            ]),
          );
          expect(
            await owner.sql(
              'SELECT id FROM public.phantom WHERE owner_id = @owner AND merged_user_id = @guest',
              pair,
            ),
            [
              if (personal) {'id': person},
            ],
          );
        }
      },
    );
  }
});
