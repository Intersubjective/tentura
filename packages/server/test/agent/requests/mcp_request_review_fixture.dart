import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';

import '../authorize/oauth_authorize_pg_fixture.dart' show authorizeScopes;
import '../grants/agent_grants_pg_fixture.dart' show AgentGrantsPgFixture;
import '../mcp/mcp_confirmation_pg_fixture.dart' show requireJsonMap;
import 'mcp_request_lifecycle_fixture.dart';

export 'mcp_request_lifecycle_fixture.dart';

const reviewTool = 'tentura_request_review';
const actTool = 'tentura_request_review_act';
const revokeTool = 'tentura_request_review_revoke';
const story = 'We moved the desks';
const reviewActions = [
  'outcome',
  'story',
  'split',
  'acknowledge',
  'mark',
  'support',
  'done',
  'skip',
];
const voteActions = ['support', 'done', 'skip'];

/// Ballots are private even when nested in a member or result. A voter can
/// see only their own top-level draft and its submission status.
void expectNoOtherBallots(JsonObject review) {
  final fields = {...review};
  if (review['role'] == 'voter') {
    fields
      ..remove('mySupport')
      ..remove('inCalcText');
  }
  expect(
    jsonEncode(fields),
    isNot(
      matches(
        RegExp(
          r'"\w*(?:support|ballot|votes|in_?calc_?text)\w*":',
          caseSensitive: false,
        ),
      ),
    ),
    reason: '${review['role']} must not see another person’s ballot',
  );
}

/// The same Request and principals on both public transports. Only fixture
/// setup uses the domain cases; assertions read app GraphQL or persisted rows.
final class Review {
  Review._(this.f, this.id, this.epoch, this.a, this.b, this.c);
  final Lifecycle f;
  final String id;
  final int epoch;
  final KnowledgeViewer a;
  final KnowledgeViewer b;
  final KnowledgeViewer c;
  KnowledgeViewer get author => f.author;
  List<KnowledgeViewer> get helpers => [a, b, c];

  static Future<Review> open(
    Lifecycle f, {
    String? departure,
    bool joiners = false,
  }) async {
    final id = await f.seed();
    final db = f.api.oauth;
    await db.query(
      '''
UPDATE public.beacon SET needs='transport,storage,tools', primary_need_slug='transport'
WHERE id=@id
''',
      {'id': id},
    );
    final ids = await f.data.admitCommitters(id);
    // A offers a capability outside the Request's needs. B and C do not.
    await db.query(
      '''
UPDATE public.beacon_help_offer SET help_type='["repair"]'
WHERE beacon_id=@id AND user_id=@user
''',
      {'id': id, 'user': ids.first},
    );
    if (departure == 'voluntary') {
      // A withdrawal inside the grace period would void membership entirely.
      await db.query(
        '''
UPDATE public.beacon_commitment_event SET created_at=created_at-interval '3 days'
WHERE beacon_id=@id AND user_id=@user
''',
        {'id': id, 'user': ids.last},
      );
      await getIt<HelpOfferCase>().withdraw(
        beaconId: id,
        userId: ids.last,
        withdrawReason: 'timing',
      );
    } else if (departure == 'removed') {
      await getIt<CoordinationCase>().removeFromRoom(
        beaconId: id,
        offerUserId: ids.last,
        actorUserId: f.author.id,
        reason: 'Moved away',
      );
    }
    await getIt<ClosureCase>().close(authorId: f.author.id, beaconId: id);
    expect((await f.app(id)).status, BeaconStatus.reviewOpen);
    final people = [
      for (final user in ids)
        if (joiners)
          await writer(f.api, user, scopes: authorizeScopes)
        else
          await writer(f.api, user),
    ];
    return Review._(f, id, await f.epoch(id), people[0], people[1], people[2]);
  }

  Future<JsonObject> state(KnowledgeViewer who) async =>
      (await who.graph('closureState', '''
closureState(beaconId: "$id") {
  epoch status role closesAt myMarks mySupport inCalcText story canCloseNow canReopen
  members { id displayName avatarId offerText notInRequest departure }
  outcomes { helperId outcome } split { helperId pct }
}
'''))!
          as JsonObject;

  // closureResultForViewer is a member-only app query (not for the author).
  Future<JsonObject?> result(KnowledgeViewer member) async =>
      (await member.graph('closureResultForViewer', '''
closureResultForViewer(beaconId: "$id") { outcome band draftFlag marks story unjudgedLeaver }
'''))
          as JsonObject?;

  Future<Object?> mutate(
    KnowledgeViewer who,
    String field,
    String args, [
    String selection = '',
  ]) => f.api.graphqlSuccess(
    who.jwt,
    'mutation { $field(beaconId: "$id", expectedEpoch: $epoch, $args) $selection }',
    field,
  );

  Future<JsonObject> read(KnowledgeViewer who) =>
      who.read(reviewTool, {'request_id': id});

  List<JsonObject> shares([int first = 60, int second = 20, int? third = 20]) =>
      [
        {'user_id': a.id, 'pct': first},
        {'user_id': b.id, 'pct': second},
        if (third != null) {'user_id': c.id, 'pct': third},
      ];

  JsonObject fields(String action, [JsonObject overrides = const {}]) => {
    'action': action,
    'expected_epoch': epoch,
    ...switch (action) {
      'outcome' => {'user_id': a.id, 'outcome': 'done'},
      'story' => {'body': story},
      'split' => {'split': shares()},
      'acknowledge' => {
        'user_id': a.id,
        'attribution': 'named',
      },
      'mark' || 'support' => {'user_id': b.id, 'on': true},
      'skip' || 'done' => <String, Object?>{},
      _ => throw ArgumentError(action),
    },
    ...overrides,
  };

  KnowledgeViewer actor(String action) =>
      voteActions.contains(action) ? a : author;
  Future<http.Response> send(
    String action, {
    KnowledgeViewer? who,
    JsonObject args = const {},
    String? key,
    String? request,
  }) => f.send(
    actTool,
    request ?? id,
    caller: who ?? actor(action),
    fields: fields(action, args),
    key: key,
  );

  Future<JsonObject> act(
    String action, {
    KnowledgeViewer? who,
    JsonObject args = const {},
  }) async {
    final reply = expectApplied(await send(action, who: who, args: args));
    return requireJsonMap(reply['structuredContent']);
  }

  Future<void> invalid(
    String action,
    JsonObject args, {
    KnowledgeViewer? who,
  }) async {
    final caller = who ?? actor(action);
    final before = await snapshot(caller);
    final response = await send(action, who: caller, args: args);
    if (jsonDecode(response.body) case {'error': final JsonObject error}) {
      expect(error, containsPair('code', -32602));
      expect(error, containsPair('message', 'Invalid params'));
    } else {
      expectRequestRefused(response);
    }
    expect(await snapshot(caller), before, reason: '$action: $args');
  }

  Future<void> finish() async {
    final answered = jsonRows(
      (await state(author))['outcomes'],
    ).map((row) => row['helperId']).toSet();
    for (final helper in helpers) {
      if (!answered.contains(helper.id)) {
        expect(
          await mutate(
            author,
            'closureSaveOutcome',
            'helperId: "${helper.id}", outcome: done',
          ),
          isTrue,
        );
      }
      expect(await mutate(helper, 'closureSkip', ''), isTrue);
    }
    await f.apply(closeNowTool, id, fields: {'expected_epoch': epoch});
    expect((await f.app(id)).status, BeaconStatus.closed);
  }

  /// Test refusal against evidence recorded before closure stopped
  /// issuing credits. Seed that history independently of the current review.
  Future<void> seedCredit(
    KnowledgeViewer observer, {
    String tag = 'transport',
  }) async {
    await f.api.oauth.query(
      '''
INSERT INTO public.person_capability_event
  (id, observer_user_id, subject_user_id, tag_slug, source_type, beacon_id)
VALUES (@id, @observer, @subject, @tag, 3, @request)
''',
      {
        'id': generateId('CE'),
        'observer': observer.id,
        'subject': a.id,
        'tag': tag,
        'request': id,
      },
    );
  }

  Future<List<Object?>> credits(
    KnowledgeViewer viewer, {
    bool aboutMe = false,
  }) async {
    final rows = await f.api.oauth.query(
      '''
SELECT tag_slug FROM public.person_capability_event
WHERE beacon_id = @request AND source_type = 3
  AND subject_user_id = @subject AND (@aboutMe OR observer_user_id = @viewer)
ORDER BY tag_slug
''',
      {'request': id, 'subject': a.id, 'viewer': viewer.id, 'aboutMe': aboutMe},
    );
    return [for (final row in rows) row.single];
  }

  JsonObject get revocation => {'user_id': a.id, 'tag': 'transport'};

  static const _tables = [
    'beacon_closure',
    'beacon_closure_member',
    'beacon_closure_outcome',
    'beacon_closure_author_split',
    'beacon_closure_story',
    'beacon_closure_mark',
    'beacon_closure_commit',
    'beacon_closure_support',
    'beacon_closure_acknowledgement',
    'beacon_closure_result',
    'trust_evidence',
    'person_capability_event',
  ];

  /// Include row contents (not just counts), so overwrites and soft deletes
  /// are visible. Restrict the comparison to this episode across shared tests.
  Future<JsonObject> snapshot(KnowledgeViewer caller) async {
    final selects = [
      for (final table in _tables)
        "SELECT '$table', to_jsonb(t)::text FROM public.$table t WHERE beacon_id=@id",
    ];
    final rows = await f.api.oauth.query(
      "${selects.join(' UNION ALL ')} ORDER BY 1,2",
      {'id': id},
    );
    return {
      'units': await caller.usage(),
      'rows': [for (final row in rows) row.toList()],
    };
  }
}
