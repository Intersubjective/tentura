// Each statement operation as a caller uses it: the request that reaches the
// server and the value that comes back, through the production client.

// The operations are reached through `StatementApp`'s run-time contract.
// ignore_for_file: avoid_dynamic_calls

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:tentura/consts.dart';

import '../support/statement_app_harness.dart';

const _text = 'Alex helped me set up PostgreSQL.';
const _submitted = '2026-12-20T10:00:00.000Z';
const _expires = '2027-01-19T10:00:00.000Z';

/// One operation: what the caller passes, what the server answers, and the
/// expected domain values are the same data in wire form.
typedef _Operation = ({
  String field,
  Map<String, Object?> args,
  Object answer,
  Future<Object?> Function(dynamic operations) call,
});

Map<String, Object?> _visible({required bool linked}) => {
  'statementId': 'S-1',
  'revisionId': 'R-1',
  'authorId': maria.id,
  'subjectId': alex.id,
  'text': _text,
  'requestId': linked ? 'Brequest00001' : null,
  'requestTitle': linked ? 'Move the database' : null,
};

Map<String, Object?> _own({required bool full}) => {
  'statementId': 'S-1',
  'revisionId': 'R-1',
  'subjectId': alex.id,
  'text': _text,
  'status': full ? 'published' : 'submitted',
  'submittedAt': _submitted,
  'expiresAt': full ? _expires : null,
  'requestId': full ? 'Brequest00001' : null,
  'requestTitle': full ? 'Move the database' : null,
};

const _receiptOf = {
  'statementId': 'S-1',
  'revisionId': 'R-2',
  'subjectId': 'Ualex00000001',
  'receipt': 'submitted',
  'submittedAt': _submitted,
};

final _reads = <_Operation>[
  (
    field: 'statementProfileList',
    args: {'subjectId': alex.id},
    answer: [_visible(linked: true), _visible(linked: false)],
    call: (it) async => await it.profileList(subjectId: alex.id),
  ),
  (
    field: 'statementProfileDetail',
    args: {'revisionId': 'R-1'},
    answer: _visible(linked: false),
    call: (it) async => await it.profileDetail(revisionId: 'R-1'),
  ),
  (
    field: 'statementOwnList',
    args: {},
    answer: [_own(full: true), _own(full: false)],
    call: (it) async => await it.ownList(),
  ),
  (
    field: 'statementSharedRequests',
    args: {'subjectId': alex.id},
    answer: [
      {'id': 'Bzebra0000001', 'title': 'Zebra crossing'},
      {'id': 'Bapple0000001', 'title': 'Apple harvest'},
    ],
    call: (it) async => await it.sharedRequests(subjectId: alex.id),
  ),
  (
    field: 'statementReviewList',
    args: {},
    answer: [
      {..._visible(linked: true), 'decision': 'approved'},
      {..._visible(linked: false), 'decision': null},
    ],
    call: (it) async => await it.reviewList(),
  ),
  (
    field: 'statementReviewDetail',
    args: {'revisionId': 'R-1'},
    answer: {..._visible(linked: true), 'decision': null},
    call: (it) async => await it.reviewDetail(revisionId: 'R-1'),
  ),
  (
    field: 'statementResponseDetail',
    args: {'responseId': 'response-1'},
    answer: {
      'revisionId': 'R-1',
      'subjectId': alex.id,
      'text': _text,
      'decision': 'declined',
      'note': 'It was Maria, not me.',
    },
    call: (it) async => await it.responseDetail(responseId: 'response-1'),
  ),
];

final _writes = <_Operation>[
  (
    field: 'statementSubmit',
    args: {
      'subjectId': alex.id,
      'text': _text,
      'submissionKey': 'key-1',
      'requestId': 'Brequest00001',
    },
    answer: {..._receiptOf, 'expiresAt': _expires},
    call: (it) async => await it.submit(
      subjectId: alex.id,
      text: _text,
      submissionKey: 'key-1',
      requestId: 'Brequest00001',
    ),
  ),
  (
    field: 'statementPublish',
    args: {
      'text': _text,
      'submissionKey': 'key-2',
      'statementId': 'S-1',
      'baseRevisionId': 'R-1',
      'requestId': 'Brequest00001',
    },
    answer: {..._receiptOf, 'expiresAt': null},
    call: (it) async => await it.publish(
      text: _text,
      submissionKey: 'key-2',
      statementId: 'S-1',
      baseRevisionId: 'R-1',
      requestId: 'Brequest00001',
    ),
  ),
  (
    field: 'statementEdit',
    args: {
      'statementId': 'S-1',
      'baseRevisionId': 'R-1',
      'text': _text,
      'submissionKey': 'key-3',
      'requestId': 'Brequest00001',
    },
    answer: {..._receiptOf, 'expiresAt': null},
    call: (it) async => await it.edit(
      statementId: 'S-1',
      baseRevisionId: 'R-1',
      text: _text,
      submissionKey: 'key-3',
      requestId: 'Brequest00001',
    ),
  ),
  (
    field: 'statementWithdraw',
    args: {'statementId': 'S-1'},
    answer: true,
    call: (it) async => await it.withdraw(statementId: 'S-1'),
  ),
  (
    field: 'statementDecide',
    args: {
      'revisionId': 'R-1',
      'decision': 'approved',
      'note': 'Thank you!',
    },
    answer: true,
    call: (it) async => await it.decide(
      revisionId: 'R-1',
      decision: 'approved',
      note: 'Thank you!',
    ),
  ),
  (
    field: 'statementRemove',
    args: {'revisionId': 'R-1'},
    answer: true,
    call: (it) async => await it.remove(revisionId: 'R-1'),
  ),
  (
    field: 'statementReport',
    args: {'revisionId': 'R-1'},
    answer: true,
    call: (it) async => await it.report(revisionId: 'R-1'),
  ),
  (
    field: 'statementResponseReport',
    args: {'revisionId': 'R-1'},
    answer: true,
    call: (it) async => await it.responseReport(revisionId: 'R-1'),
  ),
];

Object? _wire(String field, Object? value) =>
    value is String && field.endsWith('At')
    ? DateTime.parse(value).toUtc()
    : value;

void _expectMapped(Object? actual, Map<String, Object?> wire) {
  expect(actual, isNotNull);
  expect(
    {for (final field in wire.keys) field: wireField(actual, field)},
    {
      for (final MapEntry(:key, :value) in wire.entries) key: _wire(key, value),
    },
  );
}

/// The arguments that carry a value; an omitted one and null are the same.
Map<String, Object?> _given(StatementCall call) => {
  for (final MapEntry(:key, :value) in call.args.entries) key: ?value,
};

void main() {
  group('A typed statement call goes straight to the V2 endpoint with the '
      'declared arguments and returns the mapped answer', () {
    for (final operation in [..._reads, ..._writes]) {
      statementTest(operation.field, (tester, app) async {
        app.peer.answers[operation.field] = (_) => operation.answer;

        final operations = app.operations;
        final result = await app.valueOf(() => operation.call(operations));

        final call = app.peer.callsTo(operation.field).single;
        expect(call.path, kPathGraphQLEndpointV2);
        expect(call.args, operation.args);
        expect(call.account, accountA.id);
        expect(
          call.body,
          isNot(contains(accountA.id)),
          reason: 'The server takes the actor from the session',
        );
        switch (operation.answer) {
          case final List<Map<String, Object?>> rows:
            final values = (result! as Iterable<Object?>).toList();
            expect(values, hasLength(rows.length));
            for (final (index, row) in rows.indexed) {
              _expectMapped(values[index], row);
            }
          case final Map<String, Object?> row:
            _expectMapped(result, row);
          default:
            // A plain acknowledgement: nothing more to read from it.
            expect(result, anyOf(isNull, isTrue));
        }
      });
    }
  });

  statementTest(
    'the shared Request picker is empty, not failed, when nothing is shared',
    (tester, app) async {
      app.peer.answers['statementSharedRequests'] = (_) => <Object?>[];
      final operations = app.operations;
      final result = await app.valueOf(
        () async => await operations.sharedRequests(subjectId: alex.id),
      );
      expect(result, isEmpty);
      expect(app.peer.callsTo('statementSharedRequests'), hasLength(1));
    },
  );

  statementTest(
    'a submission sends the chosen Request, and no link when none is chosen',
    (tester, app) async {
      app.peer.answers['statementSubmit'] = (_) => receiptRow('1');
      final session = app.session;
      for (final requestId in ['Bapple0000001', null]) {
        await app.valueOf(
          () async => await session.submit(
            await session.newSubmission(
              subjectId: alex.id,
              text: _text,
              requestId: requestId,
            ),
          ),
        );
      }
      final [linked, unlinked] = app.peer.callsTo('statementSubmit');
      expect(linked.args['requestId'], 'Bapple0000001');
      expect(unlinked.args['requestId'], isNull);
      expect(unlinked.args['subjectId'], alex.id);
      expect(unlinked.args['text'], _text);
    },
  );

  for (final (failure, fail) in <(String, Never Function())>[
    ('a lost connection', () => throw http.ClientException('Reset by peer')),
    ('a timeout', () => throw TimeoutException('No answer')),
  ]) {
    statementTest(
      'after $failure a submission is repeated only on request, as the same '
      'submission',
      (tester, app) async {
        final session = app.session;
        app.peer.answers['statementSubmit'] = (_) => fail();
        final submission = await app.valueOf(
          () async => await session.newSubmission(
            subjectId: alex.id,
            text: _text,
            requestId: 'Bapple0000001',
          ),
        );

        await app.failureOf(() async => await session.submit(submission));
        await app.settle();
        expect(
          app.peer.callsTo('statementSubmit'),
          hasLength(1),
          reason: 'Nothing may be resent automatically',
        );

        app.peer.answers['statementSubmit'] = (_) => receiptRow('1');
        await app.valueOf(() async => await session.submit(submission));
        final [first, retry] = app.peer.callsTo('statementSubmit');
        expect(_given(first), {
          'subjectId': alex.id,
          'text': _text,
          'requestId': 'Bapple0000001',
          'submissionKey': isA<String>().having(
            (key) => key.trim(),
            'key',
            isNotEmpty,
          ),
        });
        expect(retry.args, first.args);

        await app.valueOf(
          () async => await session.submit(
            await session.newSubmission(
              subjectId: alex.id,
              text: _text,
              requestId: 'Bapple0000001',
            ),
          ),
        );
        expect(
          app.peer.callsTo('statementSubmit').last.args['submissionKey'],
          isNot(first.args['submissionKey']),
          reason: 'The same words written again are another submission',
        );
      },
    );
  }
}
