import 'dart:convert';

import 'package:test/test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_activity_event_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/data/repository/commitment_repository.dart';
import 'package:tentura_server/domain/commitment/commitment_event_kind.dart';
import 'package:tentura_server/domain/use_case/coordination_case.dart';
import 'package:tentura_server/domain/use_case/help_offer_case.dart';
import 'package:tentura_server/domain/use_case/session_case.dart';

import 'field_events_pg_fixture.dart';
import 'request_success_confirmation.dart';
import 'request_success_pg_stack.dart';

const resultsQuery = r'''
query DashboardResults($limit: Int, $continuation: String) {
  dashboardResults(limit: $limit, continuation: $continuation) {
    results {
      beaconId title closedAt authorId authorName
      authorImage { id author_id hash width height }
      helpers { total people { id displayName avatarImageId } continuation }
    }
    continuation
  }
}
''';
const resultHelpersQuery = r'''
query DashboardResultHelpers($beaconId: String!, $continuation: String!) {
  dashboardResultHelpers(beaconId: $beaconId, continuation: $continuation) {
    people { id displayName avatarImageId } continuation
  }
}
''';

typedef Json = Map<String, Object?>;

extension ResultJson on Json {
  List<Json> rows(String key) => (this[key]! as List<Object?>).cast<Json>();
  List<Json> get results => rows('results');
  List<String> get ids => [
    for (final row in results) row['beaconId']! as String,
  ];
  Json get helpers => this['helpers']! as Json;
  String get next {
    final value = this['continuation'];
    expect(
      value,
      isA<String>()
          .having((s) => s.trim(), 'cursor', isNotEmpty)
          .having((s) => s.length, 'length', lessThanOrEqualTo(1024)),
    );
    return value! as String;
  }

  Json data(String field) {
    expect(this['errors'], isNull, reason: jsonEncode(this));
    final data = this['data']! as Json;
    expect(data.keys, [field]);
    return data[field]! as Json;
  }
}

String resultId(int n) => 'Babbaaa${n.toString().padLeft(6, '0')}';
String personId(int n) => 'Uabbaaa${n.toString().padLeft(6, '0')}';
Json person(int n) => {
  'id': personId(n),
  'displayName': 'Helper #$n.',
  'avatarImageId': null,
};

/// Drive both suites through the public read. No test-only binding to the
/// implementation of the projection or to its cursor encoding is needed.
final class DashboardResultsFixture {
  final field = FieldEventsPgFixture();
  late final stack = RequestSuccessPgStack(getIt<TenturaDb>());
  String get jwt => field.jwt;

  Future<bool> register(String suite) async {
    // FieldEventsPgFixture.register installs the per-test setUp: TRUNCATE
    // beacon, field_hidden and user_block CASCADE. Both suites reuse IDs.
    if (!await field.register(suite)) return false;
    setUpAll(() async {
      await sql('''
INSERT INTO public."user" (id, display_name, public_key)
SELECT 'Uabbaaa' || lpad(i::text, 6, '0'), 'Helper #' || i || '.',
       lpad(i::text, 44, 'x') FROM generate_series(1, 57) i
''');
    });
    return true;
  }

  Future<void> sql(String statement) => field.db.execute(statement);

  Future<String> token(String viewer) async {
    if (viewer == fieldViewer) return jwt;
    final cookie = await getIt<SessionCase>().createSession(accountId: viewer);
    final response = await field.api.request(
      'POST',
      '/api/v2/session/access-token',
      cookie: cookie,
    );
    final body = jsonDecode(await response.readAsString()) as Json;
    expect(body['subject'], viewer);
    return body['access_token']! as String;
  }

  Future<Json> post(
    String query, {
    required String? bearer,
    Json variables = const {},
  }) async {
    final response = await field.api.request(
      'POST',
      '/api/v2/graphql',
      bearer: bearer,
      body: jsonEncode({'query': query, 'variables': variables}),
    );
    final text = await response.readAsString();
    expect(response.statusCode, 200, reason: text);
    return jsonDecode(text) as Json;
  }

  Future<Json> page({String? bearer, int? limit, String? after}) async {
    final body = await post(
      resultsQuery,
      bearer: bearer ?? jwt,
      variables: {'limit': ?limit, 'continuation': ?after},
    );
    return body.data('dashboardResults');
  }

  Future<Json> roster(String id, String after, {String? bearer}) => post(
    resultHelpersQuery,
    bearer: bearer ?? jwt,
    variables: {'beaconId': id, 'continuation': after},
  );

  Future<void> admit(String id, List<String> users) async {
    if (users.isEmpty) return;
    final values = users.map((u) => "('$id', '$u')").join(',');
    await sql(
      'INSERT INTO public.beacon_help_offer (beacon_id, user_id) VALUES $values',
    );
    await sql('''
INSERT INTO public.beacon_participant (beacon_id, user_id, room_access, role, status)
VALUES ${users.map((u) => "('$id', '$u', 3, 2, 3)").join(',')}
''');
  }

  Future<void> confirm(String id) => sql(
    "INSERT INTO public.beacon_closure_success (beacon_id) VALUES ('$id')",
  );

  /// Historical fixtures can share an exact microsecond without mocking time.
  Future<DateTime> seed(
    String id, {
    List<String> helpers = fieldHelpers,
    bool forwarded = true,
    bool confirmed = true,
    bool published = true,
    bool discoverable = false,
    String author = fieldAuthor,
    String title = fieldTitle,
    BeaconStatus status = BeaconStatus.closed,
    String at = 'now()',
  }) async {
    await field.beacon(
      id,
      author: author,
      forwarded: forwarded,
      title: title,
      discoverable: discoverable,
      published: published,
      status: status.smallintValue,
      publicationTime: "now() - interval '450 days'",
    );
    await admit(id, helpers);
    if (confirmed) await confirm(id);
    return field.log(id, to: 6, at: at);
  }

  Future<void> revoke(String id) async {
    final rows = await field.db.execute('''
UPDATE public.beacon_forward_edge SET cancelled_at = now()
WHERE beacon_id = '$id' AND recipient_id = '$fieldViewer' RETURNING beacon_id
''');
    expect(rows, hasLength(1));
    expect(await field.readable(id), isFalse);
  }

  Future<void> offer(String id, String who, String state) async {
    await field.forward(id, fieldAuthor, who);
    final offers = getIt<HelpOfferCase>();
    await offers.offerHelp(beaconId: id, userId: who);
    switch (state) {
      case 'declined':
        await getIt<CoordinationCase>().declineHelpOffer(
          beaconId: id,
          actorUserId: fieldAuthor,
          offerUserId: who,
          reason: 'Different plans',
        );
      case 'withdrawn':
        await offers.withdraw(
          beaconId: id,
          userId: who,
          withdrawReason: 'timing',
        );
      case 'pending':
        break;
      default:
        fail('Unknown offer state: $state');
    }
  }

  Future<void> close(String id, {bool? confirmed}) => closeRequest(
    stack.closure,
    authorId: fieldAuthor,
    beaconId: id,
    successConfirmed: confirmed,
  );

  Future<void> openReview(String id) async {
    await field.beacon(id, forwarded: true);
    await admit(id, fieldHelpers);
    final commitments = CommitmentRepository(stack.db);
    for (final user in fieldHelpers) {
      for (final kind in [
        CommitmentEventKind.offered,
        CommitmentEventKind.acknowledged,
      ]) {
        await commitments.record(
          beaconId: id,
          userId: user,
          actorUserId: user,
          kind: kind,
        );
      }
    }
    await close(id, confirmed: true);
    expect((await stack.confirmation(id)).pending, isTrue);
  }

  Future<void> finalize(String id) async {
    await sql('''
UPDATE public.beacon_closure SET opened_at = now() - interval '8 days',
  closes_at = now() - interval '1 day' WHERE beacon_id = '$id' AND status = 0
''');
    await stack.sweep.runDue();
    expect(
      (await stack.beacons.getBeaconById(beaconId: id)).status,
      BeaconStatus.closed,
    );
  }

  Future<List<Json>> closureEvents() async {
    final body = await post('''
{ dashboardEvents { events { beaconId type occurredAt } } }
''', bearer: jwt);
    return body
        .data('dashboardEvents')
        .rows('events')
        .where((e) => e['type'] == 'closure')
        .toList();
  }

  Future<DateTime> closedAt(String id) async {
    final rows = await field.db.execute('''
SELECT created_at FROM public.beacon_activity_event
WHERE beacon_id = '$id' AND type = ${BeaconActivityEventTypeBits.beaconLifecycleChanged}
  AND diff->>'toStatus' = '6' ORDER BY created_at DESC LIMIT 1
''');
    return (rows.single.single! as DateTime).toUtc();
  }
}
