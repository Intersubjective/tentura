@Tags(['pg', 'repo-files'])
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:postgres/postgres.dart' show QueryMode;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';

import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/api/controllers/graphql/query/_queries_all.dart';
import 'package:tentura_server/api/controllers/graphql/schema.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/repository/statement_review_delivery_repository.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/env.dart';

import '../support/statement_consent_fixture.dart';
import 'statement_contract_fixture.dart' show contract, liveOperation, rows;

const _a = authorId;
const _b = subjectId;
const _c = viewerId;

/// A second signed-in session of account [_a], not another account.
const _otherA = 'second session';
const _bName = 'BeatriceJasper';
const _cName = 'CecilyOchre';
const _bImage = '11400000-0000-4000-8000-000000000002';
const _cImage = '11400000-0000-4000-8000-000000000003';
const _title = 'Archive restoration';
const _words = 'Repaired the azurite mosaic.';
const _note = 'Thank you for the cobalt tiles.';
const _unknown = '00000000-0000-4000-8000-000000000000';
const _review = 'statement_review_requested';
const _response = 'statement_response';
const _prompt = 'feedback_prompt';
const _detail = 'feedbackPromptDetail';
const _reply = 'statementResponseDetail';
const _later = 'feedbackPromptLater';
const _dismiss = 'feedbackPromptDismiss';
const _undo = 'feedbackPromptUndo';
const _threeDays = Duration(days: 3);
const _receipt =
    '$consentReceiptFields relatedBeaconTitle eventTotal eventUnseenCount digestCount';
const _docs = {
  'attentionFeed':
      '''
query {
    attentionFeed(view: "all", surface: "activity") {
      summary { unreadTotal needsYouTotal }
      page { nextCursor items { $_receipt eventsPreview { $_receipt } } }
    }
  }''',
  'attentionSurfaceSummary': '''
query { attentionSurfaceSummary {
    unreadTotal needsYouTotal forYouDot myDeskCount myDeskDot
    forYouSweepEligible forYouReceiptSweepEligible
  } }''',
  'attentionMarkSeen':
      r'mutation($ids: [String!]) { attentionMarkSeen(ids: $ids) }',
  'statementSubmit': r'''
mutation($subject: String!, $text: String!, $key: String!, $request: String) {
    statementSubmit(subjectId: $subject, text: $text, submissionKey: $key, requestId: $request) {
      statementId revisionId receipt
    }
  }''',
  'statementEdit': r'''
mutation($statement: String!, $revision: String!) {
    statementEdit(statementId: $statement, baseRevisionId: $revision,
      text: "Restored an ivory cabinet.", submissionKey: "edited") { revisionId }
  }''',
  'statementDecide': r'''
mutation($id: String!, $decision: String!, $note: String) {
    statementDecide(revisionId: $id, decision: $decision, note: $note)
  }''',
  'statementReviewDetail': r'''
query($id: String!) {
    statementReviewDetail(revisionId: $id) { revisionId authorId text }
  }''',
  _reply: r'''
query($id: String!) {
    statementResponseDetail(responseId: $id) { revisionId subjectId text decision note }
  }''',
  _detail: r'''
query($id: String!) {
    feedbackPromptDetail(cardId: $id) { collaborators { userId displayName imageId submitted } }
  }''',
  _later: r'''
mutation($id: String!, $key: String!) {
    feedbackPromptLater(cardId: $id, actionKey: $key)
  }''',
  _dismiss: r'''
mutation($id: String!, $key: String!) {
    feedbackPromptDismiss(cardId: $id, actionKey: $key)
  }''',
  _undo: r'''
mutation($id: String!, $key: String!) {
    feedbackPromptUndo(cardId: $id, actionId: $key)
  }''',
};

String _id(Json item) => item['id']! as String;
String _revision(Json row) => row['revisionId']! as String;
Json _payload(Json item) {
  expect(item['presentationPayloadJson'], isA<String>());
  return jsonDecode(item['presentationPayloadJson']! as String) as Json;
}

// Include optional totals and other exposed metadata, not just the people.
// A stale count in the picker would otherwise escape the redaction check.
String _pickerDocument() {
  final field = queriesAll.where((q) => q.name == _detail).firstOrNull;
  if (field == null) return _docs[_detail]!;
  GraphQLType<dynamic, dynamic> unwrap(GraphQLType<dynamic, dynamic> type) =>
      type is GraphQLNonNullableType ? type.ofType : type;
  final result = unwrap(field.type) as GraphQLObjectType;
  final selection = [
    for (final f in result.fields)
      if (f.name == 'collaborators')
        'collaborators { userId displayName imageId submitted }'
      else if (f.inputs.isEmpty && unwrap(f.type) is GraphQLScalarType)
        f.name,
  ].join(' ');
  return 'query(\$id: String!) { feedbackPromptDetail(cardId: \$id) { $selection } }';
}

void _absent(Object data, Iterable<String> secrets) {
  final raw = jsonEncode(data);
  for (final secret in secrets) {
    expect(raw, isNot(contains(secret)));
  }
}

/// Every exposed total, at any depth, may count at most the one listed card or
/// its one visible collaborator. A second one would reveal the hidden person.
void _countsAtMostOne(Object? data, [String at = '']) {
  if (data is List) {
    for (final entry in data) {
      _countsAtMostOne(entry, at);
    }
  } else if (data is Map) {
    for (final MapEntry(:key, :value) in data.entries) {
      final path = '$at.$key';
      if (value is num &&
          RegExp('count|total|size', caseSensitive: false).hasMatch('$key')) {
        expect(value, lessThanOrEqualTo(1), reason: path);
      }
      _countsAtMostOne(value, path);
    }
  }
}

final class _Activity {
  _Activity(this.f, this.request);
  final StatementConsentFixture f;
  final String request;
  final _tokens = <String, String>{};
  var _key = 0;
  DateTime now = DateTime.timestamp();

  void advance(Duration delta) {
    now = now.add(delta);
    // As in the authoring transport tests, obtain fresh credentials after
    // jumping past the access token lifetime.
    if (delta >= const Duration(hours: 1)) _tokens.clear();
  }

  Future<String> token(String session) async =>
      _tokens[session] ??= await f.signIn(session == _otherA ? _a : session);

  Future<Json> post(
    String? session,
    String op,
    Json variables, {
    String? document,
  }) => withClock(Clock.fixed(now), () async {
    final response = await f.handler(
      Request(
        'POST',
        Uri.parse('http://127.0.0.1:2080/api/v2/graphql'),
        headers: {
          if (session != null)
            'authorization': 'Bearer ${await token(session)}',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'query': document ?? (op == _detail ? _pickerDocument() : _docs[op]!),
          'variables': variables,
        }),
      ),
    );
    final raw = await response.readAsString();
    expect(response.statusCode, 200, reason: '$op: $raw');
    final body = jsonDecode(raw) as Json;
    if (op == 'attentionFeed' || op == 'attentionSurfaceSummary') {
      _absent(body, [
        _note,
        if (op == 'attentionSurfaceSummary') ...[_words, _bName, authorName],
      ]);
    }
    return body;
  });

  Future<T> read<T>(
    String session,
    String op, [
    Json variables = const {},
  ]) async => value<T>(op, await post(session, op, variables));

  T value<T>(String op, Json body) {
    expect(body['errors'], anyOf(isNull, isEmpty), reason: '$op: $body');
    final result = (body['data']! as Json)[op];
    expect(result, isA<T>(), reason: '$op: $body');
    return result as T;
  }

  Future<String> refused(
    String? session,
    String op,
    Json variables, {
    String code = notFoundCode,
  }) async {
    final body = await post(session, op, variables);
    expect(body['errors'], hasLength(1), reason: '$op: $body');
    final error = rows(body, 'errors').single;
    expect((error['extensions'] as Json?)?['code'], code, reason: '$op: $body');
    expect((body['data'] as Json?)?[op], isNull);
    _absent(body, [_words, _note, authorName, _bName, _cName, _cImage, _title]);
    return jsonEncode(error);
  }

  Future<Json> submit({
    String author = _a,
    String subject = _b,
    bool linked = false,
  }) async {
    final result = await read<Json>(author, 'statementSubmit', {
      'subject': subject,
      'text': _words,
      'key': 'mosaic-${++_key}',
      if (linked) 'request': request,
    });
    expect(result['receipt'], 'submitted');
    return result;
  }

  Future<void> decide(
    String revision, {
    String decision = 'approved',
    String? note = _note,
  }) async {
    expect(
      await read<bool>(_b, 'statementDecide', {
        'id': revision,
        'decision': decision,
        'note': note,
      }),
      isTrue,
    );
  }

  Future<Json> feed(String session) => read<Json>(session, 'attentionFeed');
  Future<Json> summary(String session) =>
      read<Json>(session, 'attentionSurfaceSummary');

  Future<List<Json>> items(String session) async =>
      rows((await feed(session))['page']! as Json, 'items');

  Future<Json> one(String session, String kind) async {
    final matches = (await items(
      session,
    )).where((item) => item['presentationKey'] == kind);
    expect(matches, hasLength(1), reason: '$session: $kind');
    expect(_id(matches.single), isNotEmpty);
    return matches.single;
  }

  Future<void> counts(String session, int unread) async {
    final surface = await summary(session);
    expect(surface['unreadTotal'], unread);
    expect(surface['needsYouTotal'], 0);
    expect(surface['forYouDot'], unread != 0);
  }

  Future<void> empty(String session) async {
    final page = await feed(session);
    expect(rows(page['page']! as Json, 'items'), isEmpty);
    expect((page['summary']! as Json)['unreadTotal'], 0);
    _absent(page, [_words, _note, _bName, authorName, _cName, _c, _cImage]);
    await counts(session, 0);
  }

  Future<void> expectReply(
    String id,
    String revision,
    String decision, {
    String text = _words,
    String note = _note,
  }) async {
    expect(await read<Json>(_a, _reply, {'id': id}), {
      'revisionId': revision,
      'subjectId': _b,
      'text': text,
      'decision': decision,
      'note': note,
    });
  }

  Future<void> reconcile() => withClock(
    Clock.fixed(now),
    () => StatementReviewDeliveryRepository(f.db).reconcile([_a, _b, _c]),
  );

  // Real finalization, not a pre-populated Activity result. Only the unrelated
  // closure notice is swept, as in the cooperation tests.
  Future<void> finalize() async {
    await f.pg.execute('''
INSERT INTO public.beacon (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES ('$request', '$_a', '$_title', '', ${BeaconKind.request.value}, ${BeaconStatus.reviewOpen.smallintValue}, false, now());
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES ('$request', '$_b', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted}),
       ('$request', '$_c', ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted});
INSERT INTO public.beacon_closure (beacon_id, epoch, status, opened_at, closes_at)
VALUES ('$request', 1, 0, now() - interval '3 days', now() + interval '4 days');
INSERT INTO public.beacon_closure_member (beacon_id, epoch, user_id, active_at_open)
VALUES ('$request', 1, '$_b', true), ('$request', 1, '$_c', true);
INSERT INTO public.beacon_closure_outcome (beacon_id, helper_id, outcome)
VALUES ('$request', '$_b', 1), ('$request', '$_c', 1)
''', queryMode: QueryMode.simple);
    await getIt<ClosureCase>().closeNow(
      authorId: _a,
      beaconId: request,
      expectedEpoch: 1,
    );
    await f.pg.execute('''
UPDATE public.notification_outbox SET seen_at = now(), cleared_at = now(), clear_reason = 'sweep'
WHERE beacon_id = '$request' AND presentation_key IN ('closure_finalized', 'closure_cancelled')
''');
    await reconcile();
  }

  Future<String> card({bool progress = false}) async {
    await finalize();
    final id = _id(await one(_a, _prompt));
    if (progress) await submit(linked: true);
    return id;
  }

  void people(Json data, {bool submitted = false, bool hidden = false}) {
    expect(
      data['collaborators'],
      unorderedEquals([
        {
          'userId': _b,
          'displayName': _bName,
          'imageId': _bImage,
          'submitted': submitted,
        },
        if (!hidden)
          {
            'userId': _c,
            'displayName': _cName,
            'imageId': _cImage,
            'submitted': false,
          },
      ]),
    );
    if (hidden) {
      _absent(data, [_c, _cName, _cImage]);
      _countsAtMostOne(data);
    }
  }

  Future<void> visible(
    String session,
    String id, {
    bool submitted = false,
    bool hidden = false,
  }) async {
    final item = await one(session, _prompt);
    expect(_id(item), id);
    final payload = _payload(item);
    expect(payload['relatedBeaconId'], request);
    expect(payload['epoch'], 1);
    people(payload, submitted: submitted, hidden: hidden);
    final detail = await read<Json>(session, _detail, {'id': id});
    people(
      detail.containsKey('collaborators') ? detail : _payload(detail),
      submitted: submitted,
      hidden: hidden,
    );
    if (hidden) {
      _absent(detail, [_c, _cName, _cImage]);
      final listed = await feed(session);
      _absent(listed, [_c, _cName, _cImage]);
      _countsAtMostOne(listed);
      // The badges count the one card, never the people on it.
      expect(listed['summary'], {'unreadTotal': 1, 'needsYouTotal': 0});
      _countsAtMostOne(await summary(session));
      await counts(session, 1);
    }
    expect((await summary(session))['forYouDot'], isTrue);
  }

  Future<String> choose(
    String session,
    String op,
    String id,
    String key,
  ) async {
    final action = await read<String>(session, op, {'id': id, 'key': key});
    expect(action, isNotEmpty);
    return action;
  }

  Future<bool> undo(String session, String id, String action) =>
      read<bool>(session, _undo, {'id': id, 'key': action});
}

void main() {
  // Read before any setup of this or another suite changes it.
  final cardsByDefault =
      StatementReviewDeliveryRepository.feedbackPromptCardsEnabled;
  late StatementConsentFixture f;
  late _Activity api;
  var serial = 0;
  setUpAll(() async {
    f = await StatementConsentFixture.provision(realtime: true);
    final before = StatementReviewDeliveryRepository.feedbackPromptCardsEnabled;
    addTearDown(
      () =>
          StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = before,
    );
    StatementReviewDeliveryRepository.feedbackPromptCardsEnabled = true;
  });
  setUp(() async {
    await f.reset();
    await f.trust(_a, _b);
    await f.trust(_a, _c);
    await f.trust(_b, _c);
    await f.pg.execute('''
INSERT INTO public.image (id, author_id, height, width, hash)
VALUES ('$_bImage','$_b',48,64,'blur489'), ('$_cImage','$_c',48,64,'blur489')
''');
    await f.pg.execute('''
UPDATE public."user" SET image_id = i.id,
 display_name = CASE WHEN i.author_id = '$_b' THEN '$_bName' ELSE '$_cName' END
FROM public.image i WHERE i.author_id = public."user".id
''');
    api = _Activity(f, 'Bcard${(++serial).toString().padLeft(8, '0')}');
  });

  for (final decision in ['approved', 'declined']) {
    test(
      'a review marked $decision leaves only its author a private reply about the original wording',
      () async {
        final submission = await api.submit();
        final revision = _revision(submission);
        final review = await api.one(_b, _review);
        expect(review['targetEntityId'], revision);
        await api.counts(_b, 1);
        expect(
          await api.read<Json>(_b, 'statementReviewDetail', {
            'id': review['targetEntityId'],
          }),
          {'revisionId': revision, 'authorId': _a, 'text': _words},
        );
        await api.decide(revision, decision: decision);
        await api.empty(_b);
        final response = await api.one(_a, _response);
        await api.counts(_a, 1);
        for (final id in [_id(response), revision]) {
          await api.expectReply(id, revision, decision);
        }
        if (decision == 'approved') return;
        final edited = await api.read<Json>(_a, 'statementEdit', {
          'statement': submission['statementId'],
          'revision': revision,
        });
        expect(_revision(edited), isNot(revision));
        for (final id in [_id(response), revision]) {
          await api.expectReply(id, revision, decision);
        }
      },
    );

    test(
      'a review marked $decision without a note gives the author a decision and a legacy non-null note',
      () async {
        final revision = _revision(await api.submit());
        await api.decide(revision, decision: decision, note: null);
        final response = await api.one(_a, _response);
        await api.expectReply(_id(response), revision, decision, note: '');
        await api.refused(_c, _reply, {'id': revision});
      },
    );
  }

  test(
    'a finalized Request shows current collaborators and their progress until nobody visible is left to write about',
    () async {
      final id = await api.card();
      await api.visible(_a, id);
      await f.disconnect(_a, _c);
      await api.visible(_a, id, hidden: true);
      await f.trust(_a, _c);
      await api.submit(linked: true);
      await api.visible(_a, id, submitted: true);
      // B has feedback already, so without C nobody is left to write about and
      // the finished card goes, instead of hinting at a hidden person.
      await f.block(_c, _a);
      await api.empty(_a);
      await api.refused(_a, _detail, {'id': id});
      await f.unblock(_c, _a);
      await api.visible(_a, id, submitted: true);
    },
  );

  test(
    'without any setup, a finalized Request gives each participant one card about the others',
    () async {
      final before =
          StatementReviewDeliveryRepository.feedbackPromptCardsEnabled;
      addTearDown(
        () => StatementReviewDeliveryRepository.feedbackPromptCardsEnabled =
            before,
      );
      StatementReviewDeliveryRepository.feedbackPromptCardsEnabled =
          cardsByDefault;
      await api.finalize();
      final cards = <String>{};
      for (final session in [_a, _b, _c]) {
        final card = await api.one(session, _prompt);
        cards.add(_id(card));
        expect(card['relatedBeaconTitle'], _title);
        final payload = _payload(card);
        expect(payload['relatedBeaconId'], api.request);
        expect(
          [
            for (final person in rows(payload, 'collaborators'))
              person['userId'],
          ],
          unorderedEquals([_a, _b, _c]..remove(session)),
          reason: session,
        );
      }
      expect(cards, hasLength(3), reason: 'Each has a card of their own');
    },
  );

  test(
    'Later persists across sessions for exactly three days from the first choice, not a retry',
    () async {
      final id = await api.card(progress: true);
      await api.read<Json>(_a, _detail, {'id': id});
      await api.visible(_otherA, id, submitted: true);
      final action = await api.choose(_a, _later, id, 'later');
      await api.empty(_a);
      await api.empty(_otherA);
      api.advance(const Duration(days: 1));
      expect(await api.choose(_otherA, _later, id, 'later'), action);
      await api.reconcile();
      const tick = Duration(microseconds: 1);
      api.advance(const Duration(days: 2) - tick);
      await api.empty(_a);
      await api.empty(_otherA);
      api.advance(tick);
      await api.visible(_a, id, submitted: true);
      await api.visible(_otherA, id, submitted: true);
    },
  );

  test(
    'Dismiss cannot reuse a Later key and ends only this account’s prompt across reconciliations',
    () async {
      final id = await api.card();
      final other = _id(await api.one(_b, _prompt));
      expect(_id(await api.one(_otherA, _prompt)), id);
      final action = await api.choose(_a, _later, id, 'choice');
      await api.refused(_otherA, _dismiss, {
        'id': id,
        'key': 'choice',
      }, code: '1001');
      await api.empty(_a);
      expect(await api.undo(_otherA, id, action), isTrue);
      await api.visible(_a, id);
      await api.choose(_a, _dismiss, id, 'permanent');
      await api.empty(_a);
      await api.empty(_otherA);
      api.advance(_threeDays);
      await api.reconcile();
      await api.empty(_otherA);
      await api.empty(_a);
      expect(_id(await api.one(_b, _prompt)), other);
    },
  );

  for (final op in [_later, _dismiss]) {
    test(
      '$op can be undone at nine seconds from another session but cannot undo the next choice',
      () async {
        final id = await api.card(progress: true);
        await api.token(_otherA);
        final old = await api.choose(_a, op, id, 'first');
        await api.empty(_otherA);
        api.advance(const Duration(seconds: 9));
        expect(await api.undo(_otherA, id, old), isTrue);
        await api.visible(_a, id, submitted: true);
        final next = await api.choose(
          _otherA,
          op == _later ? _dismiss : _later,
          id,
          'next',
        );
        expect(next, isNot(old));
        expect(await api.undo(_a, id, old), isFalse);
        await api.empty(_otherA);
      },
    );
    test('$op cannot be undone at eleven seconds', () async {
      final id = await api.card();
      final action = await api.choose(_a, op, id, 'first');
      api.advance(const Duration(seconds: 11));
      expect(await api.undo(_otherA, id, action), isFalse);
      await api.empty(_a);
      await api.empty(_otherA);
    });
  }

  test(
    'the archived submission and every recorded Activity kind round trip alongside an unknown receipt',
    () async {
      final fixture = liveOperation('statementSubmit');
      final request = fixture['request']! as Json;
      final variables = {...request['variables']! as Json, 'subjectId': _b};
      final saved = api.value<Json>(
        'statementSubmit',
        await api.post(
          _a,
          'statementSubmit',
          variables,
          document: request['query']! as String,
        ),
      );
      final shape = fixture['responseShape']! as Json;
      expect(saved.keys, unorderedEquals(shape.keys));
      expect(saved['receipt'], shape['receipt']);
      expect(saved['subjectId'], _b);
      await api.decide(_revision(saved));
      final pending = await api.submit(author: _c, subject: _a);
      await api.finalize();
      // Profile and recipient-safe receipts have a closed key allowlist, so the
      // unknown one is an event of A's own live Post. The feed groups such
      // events, and without MeritRank it can only do so for the author.
      const future = 'future_activity_presentation';
      const post = 'Bfuturepost01';
      await f.pg.execute(
        '''
INSERT INTO public.beacon
  (id, user_id, title, description, status, kind, is_discoverable, published_at, expires_at)
VALUES ('$post', '$_a', '', '', 0, 1, false, now(), now() + interval '1 day');
INSERT INTO public.beacon_room_message (id, beacon_id, author_id, body)
VALUES ('M$post', '$post', '$_a', 'Post');
UPDATE public.beacon SET post_root_message_id = 'M$post' WHERE id = '$post'
''',
        queryMode: QueryMode.simple,
      );
      await f.pg.execute('''
INSERT INTO public.notification_outbox (
 id, account_id, category, kind, priority, title, body, action_url, dedup_key,
 beacon_id, source_event_key, destination_kind, presentation_key,
 presentation_payload, suppression_class, access_policy
) VALUES (
 '90000000-0000-4000-8000-000000000001', '$_a', 'coordination', 'coordinationChanged', 'normal',
 'Forwarded', 'Body', '/attention', 'future-key', '$post', 'future-event',
 'beacon', '$future', '{"personal":true,"futureField":"unrecognized value"}'::jsonb, 'standard', 'beacon_content'
)
''');
      final authorized = await f.pg.execute('''
SELECT (r.receipt).id FROM public.visible_attention_receipts('$_a') r
WHERE (r.receipt).presentation_key = '$future'
''');
      expect(
        authorized,
        hasLength(1),
        reason: 'future receipt must already be readable',
      );
      final examples = contract('contracts')['examples']! as Json;
      final activity = (examples['activity']! as Json)['example']! as Json;
      const keys = {
        'review': _review,
        'authorResponseNote': _response,
        'feedbackPrompt': _prompt,
      };
      expect(activity['kinds'], unorderedEquals(keys.keys));
      final items = await api.items(_a);
      Json byKey(String key) {
        final matched = items.where((i) => i['presentationKey'] == key);
        expect(matched, hasLength(1), reason: '$key in $items');
        return matched.single;
      }

      for (final name in activity['kinds']! as List<Object?>) {
        expect(_id(byKey(keys[name]!)), isNotEmpty);
      }
      final all = [
        for (final item in items) ...[item, ...rows(item, 'eventsPreview')],
      ];
      final unrecognized = all.where(
        (item) => item['presentationKey'] == future,
      );
      expect(unrecognized, hasLength(1), reason: '$all');
      expect(_id(unrecognized.single), '90000000-0000-4000-8000-000000000001');
      _absent(items, ['futureField', 'unrecognized value']);
      final summary = await api.summary(_a);
      expect(summary['forYouDot'], isTrue);
      expect(byKey(_review)['targetEntityId'], _revision(pending));
      final review = await api.read<Json>(_a, 'statementReviewDetail', {
        'id': _revision(pending),
      });
      expect(review['text'], _words);
      final payload = _payload(byKey(_prompt));
      expect(payload['relatedBeaconId'], api.request);
      expect(payload['epoch'], 1);
      api.people(payload);
      await api.expectReply(
        _id(byKey(_response)),
        _revision(saved),
        'approved',
        text: variables['text']! as String,
      );
    },
  );

  for (final op in [_reply, _detail, _later, _dismiss, _undo]) {
    test('$op requires a signed-in session', () async {
      await api.refused(null, op, {
        'id': _unknown,
        if (op == _undo) 'key': _unknown,
        if (op == _later || op == _dismiss) 'key': 'anonymous',
      }, code: '1102');
    });
  }

  Future<void> indistinguishable(
    String op,
    String id, {
    String? key,
    String? callersCard,
  }) async {
    final saved = await api.refused(_c, op, {'id': id, 'key': ?key});
    final missing = await api.refused(_c, op, {'id': _unknown, 'key': ?key});
    expect(
      saved.replaceAll(id, '<id>'),
      missing.replaceAll(_unknown, '<id>'),
      reason: op,
    );
    // Someone else's action must look unknown even on a card the caller owns.
    if (callersCard != null) {
      final foreign = await api.refused(_c, op, {
        'id': callersCard,
        'key': key,
      });
      final absent = await api.refused(_c, op, {
        'id': callersCard,
        'key': _unknown,
      });
      expect(
        foreign.replaceAll(key!, '<action>'),
        absent.replaceAll(_unknown, '<action>'),
      );
    }
  }

  test(
    'another account cannot distinguish a real response or its revision from an unknown ID',
    () async {
      final revision = _revision(await api.submit());
      await api.decide(revision);
      final id = _id(await api.one(_a, _response));
      await indistinguishable(_reply, id);
      await indistinguishable(_reply, revision);
      expect(_id(await api.one(_a, _response)), id);
      await api.expectReply(id, revision, 'approved');
      await api.counts(_a, 1);
    },
  );

  for (final op in [_detail, _later, _dismiss, _undo]) {
    test(
      '$op conceals another participant’s real card and leaves its owner in control',
      () async {
        final id = await api.card();
        if (op == _undo) {
          final action = await api.choose(_a, _later, id, 'private');
          await indistinguishable(
            op,
            id,
            key: action,
            callersCard: _id(await api.one(_c, _prompt)),
          );
          await api.empty(_a);
          expect(await api.undo(_a, id, action), isTrue);
        } else {
          await indistinguishable(
            op,
            id,
            key: op == _detail ? null : 'intruder',
          );
        }
        await api.visible(_a, id);
      },
    );
  }

  for (final (loss, hide, restore) in [
    ('loss of trust', () => f.disconnect(_a, _b), () => f.trust(_a, _b)),
    ('author block', () => f.block(_a, _b), () => f.unblock(_a, _b)),
    ('subject block', () => f.block(_b, _a), () => f.unblock(_b, _a)),
  ]) {
    test(
      '$loss invalidates saved review and response links until visibility returns',
      () async {
        final revision = _revision(await api.submit());
        final review = await api.one(_b, _review);
        expect(review['targetEntityId'], revision);
        await hide();
        await api.refused(_b, 'statementReviewDetail', {
          'id': review['targetEntityId'],
        });
        await api.empty(_b);
        await restore();
        expect(_id(await api.one(_b, _review)), _id(review));
        await api.counts(_b, 1);
        await api.decide(revision);
        final id = _id(await api.one(_a, _response));
        await hide();
        await api.refused(_a, _reply, {'id': id});
        await api.refused(_a, _reply, {'id': revision});
        await api.empty(_a);
        await restore();
        expect(_id(await api.one(_a, _response)), id);
        await api.expectReply(id, revision, 'approved');
        await api.counts(_a, 1);
      },
    );
  }

  test(
    'losing every collaborator disables the saved picker and both choices until access returns',
    () async {
      final id = await api.card();
      await f.block(_a, _b);
      await f.block(_c, _a);
      await api.empty(_a);
      await api.refused(_a, _detail, {'id': id});
      for (final op in [_later, _dismiss]) {
        await api.refused(_a, op, {'id': id, 'key': 'stale'});
      }
      await f.unblock(_a, _b);
      await f.unblock(_c, _a);
      await api.visible(_a, id);
    },
  );

  test(
    'a saved Undo cannot change a choice while all collaborators are hidden',
    () async {
      final id = await api.card();
      final action = await api.choose(_a, _dismiss, id, 'private');
      await f.block(_a, _b);
      await f.block(_a, _c);
      await api.refused(_otherA, _undo, {'id': id, 'key': action});
      await f.unblock(_a, _b);
      await f.unblock(_a, _c);
      await api.empty(_a);
      expect(await api.undo(_a, id, action), isTrue);
      await api.visible(_a, id);
    },
  );

  test(
    'blocks racing mark seen invalidate review and reply pages, badges and saved links',
    () async {
      final revision = _revision(await api.submit());
      for (final (account, kind) in [(_b, _review), (_a, _response)]) {
        if (account == _a) await api.decide(revision);
        final id = _id(await api.one(account, kind));
        await api.counts(account, 1);
        await Future.wait([
          api.read<int>(account, 'attentionMarkSeen', {
            'ids': [id],
          }),
          f.block(_b, _a),
        ]);
        for (var i = 0; i < 2; i++) {
          await Future.wait([api.empty(account), api.counts(account, 0)]);
        }
        if (account == _a) {
          await api.refused(_a, _reply, {'id': id});
        } else {
          await api.refused(_b, 'statementReviewDetail', {'id': revision});
        }
        await f.unblock(_b, _a);
      }
    },
  );

  test(
    'concurrent Later and Dismiss leave one reversible choice and restore exactly one card',
    () async {
      final id = await api.card(progress: true);
      expect(_id(await api.one(_otherA, _prompt)), id);
      final results = await Future.wait([
        api.post(_a, _later, {'id': id, 'key': 'later'}),
        api.post(_otherA, _dismiss, {'id': id, 'key': 'dismiss'}),
      ]);
      final actions = <String>[];
      for (final (i, body) in results.indexed) {
        if (body['errors'] != null) {
          // The other session may already have put the card away: its choice
          // then stands, and this one is refused like any unlisted card.
          final error = rows(body, 'errors').single;
          expect(
            (error['extensions'] as Json?)?['code'],
            notFoundCode,
            reason: '$body',
          );
        } else {
          final action = api.value<String>(i == 0 ? _later : _dismiss, body);
          expect(action, isNotEmpty);
          actions.add(action);
        }
      }
      expect(actions, isNotEmpty);
      await api.empty(_a);
      await api.empty(_otherA);
      var restored = 0;
      for (final action in actions) {
        if (await api.undo(_otherA, id, action)) restored++;
      }
      expect(restored, 1);
      await api.visible(_a, id, submitted: true);
      await api.visible(_otherA, id, submitted: true);
      // Only the contest may refuse a choice. Uncontested, both work on this
      // same card, so neither operation can hide behind the other's success.
      for (final (session, op) in [(_a, _later), (_otherA, _dismiss)]) {
        final action = await api.choose(session, op, id, 'uncontested $op');
        expect(actions, isNot(contains(action)));
        await api.empty(_a);
        await api.empty(_otherA);
        expect(await api.undo(session, id, action), isTrue);
        await api.visible(_a, id, submitted: true);
      }
    },
  );

  test(
    'review and reply invalidations let the notified account reopen a restored response privately',
    () async {
      final subject = await _Changes.connect(api, _b);
      final author = await _Changes.connect(api, _a);
      await f.disconnect(_a, _b);
      await subject.untilMarker();
      final saved = await api.submit();
      final revision = _revision(saved);
      final private = [saved['statementId']! as String, revision];
      await api.reconcile();
      expect(
        await subject.untilMarker(),
        isEmpty,
        reason: 'invisible submission',
      );
      await f.trust(_a, _b);
      await api.reconcile();
      await subject.changed(private);
      final review = await api.one(_b, _review);
      await f.block(_a, _b);
      await api.reconcile();
      await subject.changed(private);
      await f.unblock(_a, _b);
      await api.reconcile();
      await subject.changed(private);
      expect(_id(await api.one(_b, _review)), _id(review));
      await author.untilMarker();
      await api.decide(revision);
      await subject.changed(private);
      await author.changed(private);
      final response = await api.one(_a, _response);
      await f.block(_b, _a);
      await api.reconcile();
      await author.changed(private);
      await f.unblock(_b, _a);
      await api.reconcile();
      await author.changed(private);
      await api.expectReply(_id(response), revision, 'approved');
      // A visible submission must notify at once, not only after a visibility sweep.
      await subject.untilMarker();
      final other = await api.submit(author: _c);
      await subject.changed([
        other['statementId']! as String,
        _revision(other),
      ]);
    },
  );

  test(
    'feedback visibility, Later, Dismiss and Undo invalidate another session without naming an actor or the Request',
    () async {
      final watcher = await _Changes.connect(api, _otherA);
      // Finalizing also sends the closure's own notice, which names its actor.
      // Let the card appear on its own, once there is someone to write about.
      await f.block(_a, _b);
      await f.block(_a, _c);
      await api.finalize();
      await api.empty(_a);
      await watcher.untilMarker();
      await f.unblock(_a, _b);
      await f.unblock(_a, _c);
      await api.reconcile();
      await watcher.changed();
      final id = _id(await api.one(_a, _prompt));
      // With feedback already written about B, the card has a statement and a
      // revision behind it that its later changes must not disclose either.
      final saved = await api.submit(linked: true);
      final private = [saved['statementId']! as String, _revision(saved)];
      await watcher.untilMarker();
      await f.block(_a, _b);
      await f.block(_a, _c);
      await api.reconcile();
      await watcher.changed(private);
      await f.unblock(_a, _b);
      await f.unblock(_a, _c);
      await api.reconcile();
      await watcher.changed(private);
      for (final op in [_later, _dismiss]) {
        final action = await api.choose(_a, op, id, op);
        await watcher.changed(private);
        expect(await api.undo(_a, id, action), isTrue);
        await watcher.changed(private);
      }
      await api.choose(_a, _later, id, 'wait');
      await watcher.changed(private);
      api.advance(_threeDays);
      await api.reconcile();
      await watcher.changed(private);
      expect(_id(await api.one(_a, _prompt)), id);
    },
  );
}

/// The authenticated socket receives entity_changes automatically. A distinct
/// PG notification on the same connection stream fences each committed change,
/// including the assertion of silence. No sleeping or polling the outbox.
final class _Changes {
  _Changes(this.api, this.account, this.frames);
  final _Activity api;
  final String account;
  final StreamIterator<Json> frames;
  int serial = 0;
  static const _timeout = Duration(seconds: 5);

  static Future<_Changes> connect(_Activity api, String session) async {
    final server = await shelf_io.serve(
      api.f.handler,
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => server.close(force: true));
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:${server.port}$kPathWebSocketEndpoint',
    ).timeout(_timeout);
    addTearDown(socket.close);
    final frames = StreamIterator(
      socket.map((data) => jsonDecode(data as String) as Json),
    );
    addTearDown(frames.cancel);
    socket.add(
      jsonEncode({
        'type': 'auth',
        'intent': 'sign_in',
        'token': await api.token(session),
        'client_version': getIt<Env>().minClientVersion,
      }),
    );
    expect(await frames.moveNext().timeout(_timeout), isTrue);
    expect(frames.current['result'], 'success', reason: '${frames.current}');
    final changes = _Changes(api, session == _otherA ? _a : session, frames);
    await changes.untilMarker();
    return changes;
  }

  Future<List<Json>> untilMarker() => _collect().timeout(_timeout);

  Future<List<Json>> _collect() async {
    final id = 'boundary-${++serial}';
    final marker = jsonEncode({
      'entity': 'boundary',
      'id': id,
      'event': 'update',
      'user_ids': [account],
    });
    await api.f.pg.execute("SELECT pg_notify('entity_changes', '$marker')");
    final collected = <Json>[];
    while (await frames.moveNext()) {
      final frame = frames.current;
      if (frame['path'] != 'entity_changes') continue;
      final payload = frame['payload']! as Json;
      if (payload['entity'] == 'boundary' && payload['id'] == id) {
        return collected;
      }
      if (payload['entity'] == 'notification') collected.add(frame);
    }
    fail('socket closed before $id');
  }

  /// Requires a change for [account] that identifies nobody else, not even a
  /// person this account may see, and carries none of the [private] IDs.
  Future<void> changed([List<String> private = const []]) async {
    final frames = await untilMarker();
    expect(frames, isNotEmpty, reason: '$account before marker $serial');
    for (final frame in frames) {
      final payload = frame['payload']! as Json;
      expect(frame['type'], 'subscription');
      expect(payload['id'], account);
      expect(payload['actor_user_id'], isNull);
      _absent(frame, [
        ...private,
        _note,
        _words,
        _title,
        for (final person in [_a, _b, _c])
          if (person != account) person,
        authorName,
        _bName,
        _cName,
        _bImage,
        _cImage,
      ]);
    }
  }
}
