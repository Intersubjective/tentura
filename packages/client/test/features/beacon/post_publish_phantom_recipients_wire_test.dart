import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/port/post_publish_port.dart';
import 'package:tentura/domain/use_case/post_publish_case.dart';
import 'package:tentura/features/beacon/data/repository/post_publish_repository.dart';

import '../../support/remote_wire_harness.dart';

const _draft = 'Bdraft0000001';
const _published = 'Bpost00000001';
const _root = 'Mroot00000001';
const _account = 'Urecipient001';
const _phantom = 'PHprivate0001';
const _otherPhantom = 'PHprivate0002';
const _firstLink = {
  '__typename': 'v2_PhantomHandoverLink',
  'phantomId': _phantom,
  'inviteUrl': '/invite/alice-code',
};
const _secondLink = {
  '__typename': 'v2_PhantomHandoverLink',
  'phantomId': _otherPhantom,
  'inviteUrl': '/invite/bob-code',
};
const _links = 'phantomHandoverLinks';

void main() {
  for (final (label, accounts) in [
    ('mixed', const {_account}),
    ('phantom-only', const <String>{}),
  ]) {
    test('$label publication sends separate recipient variables', () async {
      final (:request, :mutation, result: _) = await _publish(
        accounts: accounts,
        phantoms: const {_phantom, _otherPhantom},
      );
      _expectRecipients(request, mutation, accounts, {_phantom, _otherPhantom});
    });
  }

  for (final (label, phantoms) in [
    ('omitted', null),
    ('explicitly empty', const <String>{}),
  ]) {
    test(
      'account-only publication accepts $label phantom recipients',
      () async {
        final (:request, :mutation, :result) = await _publish(
          accounts: const {_account},
          phantoms: phantoms,
          handovers: const {_links: []},
        );
        _expectRecipients(request, mutation, {_account}, {});
        expect(result?.beaconId, _published);
        expect(result?.rootMessageId, _root);
        expect(_handoverLinks(result!), isEmpty);
      },
    );
  }

  test(
    'publication returns Post identity, UTC expiry and personal invite URIs',
    () async {
      final (:result, request: _, mutation: _) = await _publish(
        accounts: const {_account},
        phantoms: const {_phantom, _otherPhantom},
      );
      expect(result?.beaconId, _published);
      expect(result?.rootMessageId, _root);
      expect(result?.expiresAt, DateTime.utc(2027, 1, 2, 10, 30));
      final links = _handoverLinks(result!);
      expect(
        links,
        isNotNull,
        reason: 'publish exposes the selected handover links',
      );
      expect(
        links!.map(_linkValues),
        unorderedEquals([
          (_phantom, Uri.parse('$kServerName/invite/alice-code')),
          (_otherPhantom, Uri.parse('$kServerName/invite/bob-code')),
        ]),
      );
    },
  );

  for (final (label, handovers) in <(String, Map<String, Object?>)>[
    ('the link list is missing', {}),
    ('the link list is null', {_links: null}),
    ('no link was returned for the requested recipient', {_links: []}),
    (
      'the invite URL is missing',
      {
        _links: [
          {'__typename': 'v2_PhantomHandoverLink', 'phantomId': _phantom},
        ],
      },
    ),
    (
      'the invite URL is blank',
      {
        _links: [
          {..._firstLink, 'inviteUrl': '   '},
        ],
      },
    ),
    (
      'the invite URL is malformed',
      {
        _links: [
          {..._firstLink, 'inviteUrl': 'https://['},
        ],
      },
    ),
    (
      'the invite URL cannot open a web invitation',
      {
        _links: [
          {..._firstLink, 'inviteUrl': 'javascript:alert(1)'},
        ],
      },
    ),
    (
      'the link has no recipient ID',
      {
        _links: [
          {..._firstLink, 'phantomId': ''},
        ],
      },
    ),
  ]) {
    test('publication reports no handover when $label', () async {
      final (:request, :mutation, :result) = await _publish(
        phantoms: const {_phantom},
        handovers: handovers,
        allowRejectedResponse: true,
      );
      expect(
        _field(mutation, _links),
        isNotNull,
        reason: 'the response field must be requested',
      );
      // Rejecting the invalid response or returning no usable link are both
      // acceptable. Returning a fabricated link is not.
      if (result != null) expect(_handoverLinks(result), isEmpty);
      _expectRecipients(request, mutation, {}, {_phantom});
    });
  }

  for (final (label, rows) in [
    ('missing', const [_secondLink]),
    (
      'invalid',
      [
        _secondLink,
        {..._firstLink, 'inviteUrl': ''},
      ],
    ),
  ]) {
    test(
      'a valid invite does not mask another recipient’s $label link',
      () async {
        final (:request, :mutation, :result) = await _publish(
          phantoms: const {_phantom, _otherPhantom},
          handovers: {_links: rows},
          allowRejectedResponse: true,
        );
        if (result != null) {
          final links = _handoverLinks(result);
          expect(
            links,
            isNotNull,
            reason: 'publish exposes the handover result',
          );
          expect(
            links!.map(_linkValues),
            everyElement(
              (_otherPhantom, Uri.parse('$kServerName/invite/bob-code')),
            ),
          );
        }
        _expectRecipients(request, mutation, {}, {_phantom, _otherPhantom});
      },
    );
  }
}

Future<({WireSent request, FieldNode mutation, PostPublishResult? result})>
_publish({
  Set<String> accounts = const {},
  Set<String>? phantoms,
  Map<String, Object?> handovers = const {
    _links: [_secondLink, _firstLink],
  },
  bool allowRejectedResponse = false,
}) async {
  final sent = <WireSent>[];
  late FieldNode mutation;
  PostPublishResult? result;
  await withRemoteWire(
    {
      'PostPublish': {
        '__typename': 'mutation_root',
        'postPublish': {
          '__typename': 'v2_PostPublishResult',
          'beaconId': _published,
          'rootMessageId': _root,
          'expiresAt': '2027-01-02T13:30:00+03:00',
          ...handovers,
        },
      },
    },
    sent,
    (remote) async {
      final publish = PostPublishCase(PostPublishRepository(remote)).publish;
      try {
        result = await _publishWithRecipients(publish, accounts, phantoms);
      } on Exception {
        if (!allowRejectedResponse) rethrow;
      }
    },
    onOperation: (_, document) {
      final operation = parseString(
        document,
      ).definitions.whereType<OperationDefinitionNode>().single;
      mutation = operation.selectionSet.selections
          .whereType<FieldNode>()
          .singleWhere(
            (field) => field.name.value == 'postPublish',
          );
    },
    selectResponse: (_, data) => {
      '__typename': data['__typename'],
      (mutation.alias ?? mutation.name).value: _select(
        mutation.selectionSet!,
        data['postPublish'] as Map<String, Object?>,
      ),
    },
  );
  expect(sent.map((request) => request.operationName), ['PostPublish']);
  return (request: sent.single, mutation: mutation, result: result);
}

// Keep the test runnable before the new named argument exists. On that
// checkout the real legacy call still reaches HTTP and the wire assertions
// show that phantom recipients were lost. Once supported, use a typed call.
Future<PostPublishResult> _publishWithRecipients(
  Function publish,
  Set<String> accounts,
  Set<String>? phantoms,
) {
  final arguments = <Symbol, Object?>{
    #beaconId: _draft,
    #body: 'Who has a ladder?',
    #mentions: const <Never>[],
    #recipientIds: accounts,
    #notes: const <String, String>{},
    #forwardPolicy: BeaconForwardPolicyValue.open,
  };
  if (phantoms != null) {
    try {
      return Function.apply(publish, const [], {
            ...arguments,
            #phantomRecipientIds: phantoms,
          })
          as Future<PostPublishResult>;
      // A missing parameter on the pre-feature API is a synchronous call error.
      // ignore: avoid_catching_errors
    } on NoSuchMethodError {
      // Fall through to the legacy call.
    }
  }
  return Function.apply(publish, const [], arguments)
      as Future<PostPublishResult>;
}

Iterable<Object?>? _handoverLinks(PostPublishResult result) {
  try {
    return (result as dynamic).handoverLinks as Iterable<Object?>;
    // The legacy result has no getter; the assertions distinguish it from [].
    // ignore: avoid_catching_errors
  } on NoSuchMethodError {
    // Absence of the domain result field is different from an empty list.
    return null;
  }
}

(Object?, Object?) _linkValues(dynamic link) => (
  // Read the public fields without requiring a particular class or record.
  // ignore: avoid_dynamic_calls
  link.phantomId as Object?,
  // Accept either domain link representation while requiring a Uri value.
  // ignore: avoid_dynamic_calls
  link.link as Object?,
);

void _expectRecipients(
  WireSent request,
  FieldNode mutation,
  Set<String> accounts,
  Set<String> phantoms,
) {
  final variables = <String>[];
  for (final (name, ids) in [
    ('recipientIds', accounts),
    ('phantomRecipientIds', phantoms),
  ]) {
    final argument = mutation.arguments
        .where((arg) => arg.name.value == name)
        .firstOrNull;
    final input = argument?.value;
    if (ids.isEmpty &&
        (input == null ||
            input is NullValueNode ||
            input is ListValueNode && input.values.isEmpty)) {
      // The schema treats an omitted argument and an empty collection alike.
      continue;
    }
    expect(
      input,
      isA<VariableNode>(),
      reason: '$name must be bound to its own variable',
    );
    final variable = (input! as VariableNode).name.value;
    variables.add(variable);
    final value = request.variables[variable];
    expect(
      value,
      ids.isEmpty ? anyOf(isNull, isEmpty) : unorderedEquals(ids),
      reason: name,
    );
  }
  expect(variables.toSet(), hasLength(variables.length));
}

FieldNode? _field(FieldNode parent, String name) => parent
    .selectionSet
    ?.selections
    .whereType<FieldNode>()
    .where((field) => field.name.value == name)
    .firstOrNull;

// Mimic GraphQL's selection of fields, including fields within the link list.
Map<String, Object?> _select(
  SelectionSetNode selection,
  Map<String, Object?> row,
) => {
  '__typename': row['__typename'],
  for (final field in selection.selections.whereType<FieldNode>())
    if (row.containsKey(field.name.value))
      (field.alias ?? field.name).value: switch (row[field.name.value]) {
        final List<Map<String, Object?>> rows when field.selectionSet != null =>
          [
            for (final item in rows) _select(field.selectionSet!, item),
          ],
        final value => value,
      },
};
