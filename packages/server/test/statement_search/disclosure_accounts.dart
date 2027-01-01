import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/statement_repository_port.dart'
    show StatementIds;
import 'package:tentura_server/env.dart' show Env, kPathWebSocketEndpoint;

import '../agent/authorize/oauth_authorize_pg_fixture.dart';
import '../agent/client/agent_client_pg_fixture.dart';
import '../agent/mcp/mcp_people_read_pg_fixture.dart';
import '../agent/mcp/mcp_pg_fixture.dart';
import '../support/field_search_api.dart';
import '../support/forward_suggestions_api.dart';
import '../support/statement_consent_fixture.dart';
import '../support/statement_consent_runner.dart';
import '../support/statement_disclosure_probe.dart';
import 'search_mcp_fixture.dart';
import 'statement_mcp_fixture.dart';

const a = authorId;
const b = subjectId;
const c = viewerId;
const d = secondViewerId;
const field = 'fieldSearch';
const forward = 'forwardSuggestions';
const profile = 'statementProfileList';
const reviews = 'statementReviewList';
const attention = 'tentura_attention';
typedef Snapshot = Map<String, Capture>;

/// Both protocols use the same users, visibility graph, clock and statement
/// rows. Only the test controls which evidence can match the fixed query.
final class DisclosureAccounts {
  DisclosureAccounts._(this.f, this.mcp, this.encoder);
  final StatementConsentFixture f;
  final McpPgFixture mcp;
  final SwitchableEncoder encoder;
  late final api = FieldSearchApi(f);
  late final suggestions = ForwardSuggestionsApi(api);
  late StatementMcpFixture agent;
  late SearchMcpFixture search;
  late Retrieval mode;
  late String request;
  late StatementIds middle;
  late StatementIds weak;
  late StatementIds best;
  late DisclosureProbe probe;
  String get middleText =>
      mode.byMeaningAlone ? 'Repaired a bicycle' : bothTerms;
  String get weakText =>
      mode.byMeaningAlone ? 'Planned the garden party' : oneTerm;
  String get bestText => mode.byMeaningAlone
      ? 'Tuned a slow database'
      : 'PostgreSQL setup for a museum';

  static Future<DisclosureAccounts> start({bool scores = false}) async {
    final encoder = SwitchableEncoder();
    final f = await StatementConsentFixture.provision(
      scores: scores,
      realtime: true,
      register: encoder.register,
      serverEnvironment: (db) => Env(
        environment: db.environment,
        serverUri: agentClientTestOrigin,
        publicOrigin: agentClientTestOrigin.origin,
        agentApiEnabled: true,
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        pgHost: db.pgHost,
        pgPort: db.pgPort,
        pgDatabase: db.pgDatabase,
        pgUsername: db.pgUsername,
        pgPassword: db.pgPassword,
        printEnv: false,
        isDebugModeOn: false,
        workersCount: 1,
        genealogyNodeKeySecret: 'agent-client-test',
        semanticSearchTimeout: const Duration(seconds: 10),
      ),
    );
    final oauth = await OAuthAuthorizeFixture.start(
      f.session.target,
      setUpDatabase: (_) async => f.pg,
    );
    final suite = DisclosureAccounts._(
      f,
      McpPgFixture(oauth, requestContext: const {}),
      encoder,
    );
    if (!scores) await suite.api.installEmptyScores();
    return suite;
  }

  Future<void> reset() async {
    await api.reset();
    await mcp.oauth.reset();
    newAgentSession();
    Retrieval.keywords.select(encoder);
  }

  void newAgentSession() {
    agent = StatementMcpFixture(mcp)
      ..author = a
      ..subject = b
      ..viewer = c
      ..stranger = d;
    search = SearchMcpFixture(agent);
  }

  Future<void> seed(Retrieval retrieval, {bool alternative = true}) async {
    mode = retrieval;
    mode.select(encoder);
    await api.trustAll([(b, a), (c, b), (c, d), (b, d)]);
    request = await suggestions.request();
    middle = await api.approved(middleText, by: b, about: d);
    if (alternative) weak = await api.approved(weakText, by: d);
    if (mode.usesVectors) {
      await api.embed(middle.statementId, .8);
      if (alternative) await api.embed(weak.statementId, .75);
      await api.embedRemaining();
    }
  }

  Future<void> approve({String? text}) async {
    final receipt = await f.submitStatement(text: text ?? bestText);
    best = (statementId: statementOf(receipt), revisionId: revisionOf(receipt));
    await agent.appDecide(receipt);
    expect(
      await decisions(),
      contains(
        allOf(
          containsPair('revision_id', best.revisionId),
          containsPair('decision', 'approved'),
        ),
      ),
    );
    if (mode.usesVectors) await api.embed(best.statementId, .9);
    probe = disclosureProbe(receipt, text ?? bestText);
  }

  Future<List<Object?>> decisions() async => [
    for (final row in await f.pg.execute(
      'SELECT to_jsonb(x) FROM public.statement_decision x ORDER BY statement_id',
    ))
      row.single,
  ];

  Future<Capture> gql(
    String actor,
    String operation, [
    Json args = const {},
  ]) async {
    if (operation == field || operation == forward) expect(actor, c);
    final body = switch (operation) {
      field => await api.send(rankedQuery, cursor: args['cursor'] as String?),
      forward => await suggestions.send(request),
      _ => jsonDecode((await f.send(actor, operation, args)).raw) as Json,
    };
    expect(body['errors'], anyOf(isNull, isEmpty), reason: '$operation: $body');
    expect(body['data'], contains(operation));
    return graphql(operation, body);
  }

  Future<Capture> call(
    String actor,
    String operation, [
    Json args = const {},
  ]) async {
    final response = await agent.send(actor, operation, args);
    readToolOutput(response);
    final capture = tool(operation, jsonDecode(response.body) as Json);
    if (operation == attention) {
      final window = payload(capture);
      final row = (await f.pg.execute(
        "SELECT upper FROM public.agent_attention_window WHERE id::text = '${window['window_id']}'",
      )).single;
      expect(DateTime.parse(window['upper']! as String), row.single);
    }
    return capture;
  }

  Future<Snapshot> read({bool activity = false, String? reviewer}) async {
    final replies = [
      await gql(c, field),
      await call(c, searchTool, const {'query': rankedQuery, 'context': ''}),
      await gql(c, forward),
      await call(c, candidatesTool, {'request_id': request, 'suggest': true}),
      await gql(c, profile, const {'subjectId': b}),
      await call(c, personStatementsTool, const {'person_id': b}),
      if (activity) ...[
        await gql(c, 'attentionFeed', const {'view': 'all'}),
        await gql(c, 'attentionSurfaceSummary'),
        await call(c, attention),
      ],
      if (reviewer != null) ...[
        await gql(reviewer, reviews),
        await call(reviewer, reviewsTool),
      ],
    ];
    final result = {for (final reply in replies) reply.operation: reply};
    if (activity) {
      expect(
        payload(result[attention]!),
        allOf(
          containsPair('outstanding', isEmpty),
          containsPair('changes', isEmpty),
          containsPair('next_cursor', isNull),
        ),
      );
    }
    for (final (app, mcp) in [(field, searchTool), (forward, candidatesTool)]) {
      final left = ranked(result[app]!);
      final right = ranked(result[mcp]!);
      search.expectSamePeople(right['people'], left['people']);
      expect(
        left['availability'],
        mode.usesVectors ? 'ready' : 'disabled',
        reason: app,
      );
      expect(right['availability'], left['availability']);
      if (app == field) expect(right['emptyReason'], left['emptyReason']);
    }
    expect(plain(ranked(result[candidatesTool]!)['query']), rankedQuery);
    expect(payload(result[forward]!)['query'], rankedQuery);
    expectSameRows(
      payload(result[personStatementsTool]!),
      list(result, profile),
    );
    if (reviewer != null) {
      expectSameRows(payload(result[reviewsTool]!), list(result, reviews));
    }
    return result;
  }

  void expectRank(
    Snapshot snapshot, {
    bool winning = false,
    bool alternative = true,
  }) {
    final reason = mode.byMeaningAlone ? 'semantic' : 'keyword';
    for (final name in [field, forward]) {
      expect(hits(payload(snapshot[name]!), peopleGroup), [
        if (winning)
          isQuoted(
            b,
            mode.byMeaningAlone ? 'semantic' : 'wholeQuery',
            isQuote(best, by: a, text: bestText),
          ),
        isQuoted(d, reason, isQuote(middle, by: b, text: middleText)),
        if (!winning && alternative)
          isQuoted(b, reason, isQuote(weak, by: d, text: weakText)),
      ], reason: name);
    }
    expect(
      list(snapshot, profile).map(revisionOf),
      unorderedEquals([
        if (winning) best.revisionId,
        if (alternative) weak.revisionId,
      ]),
    );
    if (winning) {
      expect(
        list(snapshot, profile),
        contains(
          allOf(
            containsPair('authorId', a),
            containsPair('text', bestText),
            containsPair('revisionId', best.revisionId),
          ),
        ),
      );
    }
  }

  void same(Snapshot absence, Snapshot hidden) {
    expect(hidden.keys, unorderedEquals(absence.keys));
    for (final entry in absence.entries) {
      final actual = hidden[entry.key]!;
      // tentura_attention allocates a fresh acknowledgement window per
      // call. Validate the handle and compare all occurrences (including
      // the embedded tools/call text) modulo its UUID and verified DB cutoff.
      Json windowIndependent(Capture reply) {
        if (reply.operation != attention) return reply.body;
        final id = payload(reply)['window_id']! as String;
        expect(id, matches(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$'));
        return jsonDecode(
              jsonEncode(reply.body)
                  .replaceAll(id, '<window>')
                  .replaceAll(payload(reply)['upper']! as String, '<upper>'),
            )
            as Json;
      }

      DisclosureProbe.compare(
        (
          transport: entry.value.transport,
          operation: entry.key,
          body: windowIndependent(entry.value),
        ),
        windowIndependent(actual),
      );
    }
  }

  // A change in the relationship graph can independently change manual
  // forwarding candidates. Compare the entire suggestion, not that list.
  void sameDiscovery(Snapshot first, Snapshot next) {
    for (final name in [field, searchTool, forward, candidatesTool]) {
      expect(ranked(next[name]!), ranked(first[name]!), reason: name);
    }
    for (final name in [profile, personStatementsTool]) {
      expect(next[name]!.body, first[name]!.body, reason: name);
    }
  }
}

List<Json> list(Snapshot snapshot, String key) =>
    jsonRows((snapshot[key]!.body['data']! as Json)[key]);
DisclosureProbe disclosureProbe(Json receipt, String text) => DisclosureProbe(
  StatementLeakDetector(
    authorId: a,
    authorName: authorName,
    text: text,
    statementId: statementOf(receipt),
    revisionId: revisionOf(receipt),
  ),
);

/// Unlike the review-only activity probe, retain *all* frames, including
/// generic profile invalidations. A LISTEN marker fences each transition.
final class DisclosureEvents {
  DisclosureEvents(this.f, this.actor, this.messages);
  final StatementConsentFixture f;
  final String actor;
  final StreamIterator<Json> messages;
  int serial = 0;
  static const timeout = Duration(seconds: 5);
  static Future<DisclosureEvents> listen(
    StatementConsentFixture f,
    String actor,
  ) async {
    final server = await shelf_io.serve(
      f.handler,
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => server.close(force: true));
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:${server.port}$kPathWebSocketEndpoint',
    ).timeout(timeout);
    addTearDown(socket.close);
    final messages = StreamIterator(
      socket.map((data) => jsonDecode(data as String) as Json),
    );
    addTearDown(messages.cancel);
    socket.add(
      jsonEncode({
        'type': 'auth',
        'intent': 'sign_in',
        'token': await f.signIn(actor),
        'client_version': getIt<Env>().minClientVersion,
      }),
    );
    expect(await messages.moveNext().timeout(timeout), isTrue);
    expect(messages.current['result'], 'success');
    final stream = DisclosureEvents(f, actor, messages);
    await stream.drain();
    return stream;
  }

  // Check all messages between the two markers, not just notification frames.
  // Return every failure so the journey continues through restoration.
  Iterable<String> disclosures(DisclosureProbe probe, List<Json> batch) sync* {
    for (final message in batch) {
      final captured = frame(message);
      final data = payload(captured);
      try {
        expect(jsonEncode(message), isNot(contains('"actor_user_id":"')));
        expect(data['actor_user_id'], isNull);
        probe.check(captured, message, recipient: actor);
      } on TestFailure catch (error) {
        yield '${actor == b ? 'B' : 'C'} ${data['entity']} ${data['event']}: $error';
      }
    }
  }

  Future<List<Json>> drain() => _collect().timeout(timeout);
  Future<List<Json>> _collect() async {
    final id = 'boundary-$actor-${++serial}';
    final marker = jsonEncode({
      'entity': 'boundary',
      'event': 'update',
      'id': id,
      'user_ids': [actor],
    });
    await f.pg.execute("SELECT pg_notify('entity_changes', '$marker')");
    final batch = <Json>[];
    while (await messages.moveNext()) {
      final message = messages.current;
      if (message['payload'] case {
        'entity': 'boundary',
        'id': final value,
      } when value == id) {
        return batch;
      }
      batch.add(message);
    }
    fail('socket closed before $id');
  }
}
