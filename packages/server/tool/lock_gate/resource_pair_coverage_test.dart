@Tags(['lock-gate'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
// Match the test runner's interpretation of dart_test.yaml.
// ignore: depend_on_referenced_packages
import 'package:yaml/yaml.dart';

import 'ci_selection_probe.dart';

const _tool = 'tool/lock_gate/lock_gate.dart';

const _kinds = {
  'owner',
  'pair',
  'Request',
  'Post',
  'invitation',
  'phantom',
  'job',
  'user',
  'anchor cursor',
  'tag magnet',
  'layout snapshot',
  'agent_operation',
};

typedef _Lock = (String kind, String target, String? when);

const _viewer = ('owner', 'viewer', null);
const _actor = ('owner', 'actor', null);
const _owner = ('owner', 'owner', null);
const _sender = ('owner', 'sender', null);
const _tieOwners = (
  'owner',
  'author and every phantom end owner in id order',
  null,
);
const _phantom = ('phantom', 'target phantom', null);
const _invites = ('invitation', 'target phantom invitations', null);
const _hierarchy = ('Post', 'hierarchy', null);
const _claim = ('invitation', 'invite being accepted', null);
const _chain = ('Request', 'parent forward chain', 'has parent forward edge');
const _contact = ('pair', 'owner and linked account contact', null);
const _inviteContact = (
  'pair',
  'inviter and invitee contact',
  'ordinary invite',
);
const _queueMerge = (
  'job',
  'merge job for claimed invitation',
  'phantom invite',
);
const _forwardTrust = (
  'pair',
  'contact engagement trust pair',
  'forward engages an inbound contact',
);
const _acceptVote = (
  'pair',
  'both subject vote counters in id order',
  'reciprocal votes are written',
);
const _acceptGeneration = (
  'pair',
  'trust generation',
  'reciprocal votes are written',
);
const _acceptPair = (
  'pair',
  'inviter and invitee trust pair',
  'reciprocal votes are written',
);

// Ordered first acquisitions of the collision resources from §5.2a and its
// named paths. The queue lease is a separate transaction from running a job
// under the owner scope. "when" records branch-specific acquisitions in their
// transaction order, including mutually exclusive contact and merge writes.
const _sequences = <String, List<_Lock>>{
  'anchor batch': [
    _viewer,
    ('Request', 'pinned Request rows', 'batch pins a Request'),
    ('user', 'PERSON target accounts in id order', 'batch names a PERSON'),
    ('anchor cursor', 'viewer cursor', null),
  ],
  'field arrange apply': [
    _viewer,
    ('user', 'PERSON target accounts in id order', null),
    ('anchor cursor', 'viewer cursor', null),
    ('tag magnet', 'viewer magnets in tag order', null),
    ('layout snapshot', 'rebuild history', null),
    ('agent_operation', 'apply claim', null),
  ],
  'layout snapshot save': [_viewer],
  'layout snapshot restore': [_viewer],
  'tag ops': [
    _actor,
    ('phantom', 'tagged phantom', 'adds a phantom tag member'),
    ('user', 'restored member parent', 'restores a real tag member'),
  ],
  'tag magnet': [_actor],
  'auto-tag prefs': [_actor],
  'phantom create': [_actor, ('phantom', 'new phantom', null)],
  'phantom batch create': [_actor, ('phantom', 'new phantoms', null)],
  'phantom capability label set': [_actor, _phantom],
  'phantom delete': [_actor, _invites, _phantom],
  'phantom rename': [
    _actor,
    _phantom,
    ('invitation', 'target phantom invitations', 'name changes'),
  ],
  'Copy link': [
    _actor,
    _invites,
    ('phantom', 'target phantom', 'no live invitation'),
  ],
  'New link': [_actor, _invites, _phantom],
  'notes': [_actor],
  'avatars': [_actor],
  'first-seen writes': [_actor],
  'hint dismissal': [_actor],
  'import': [_actor, ('phantom', 'new phantoms in chunk', null)],
  'merge job': [
    _owner,
    ('job', 'leased merge job', null),
    _phantom,
    _contact,
    ('invitation', 'live invite for target phantom', 'has live invitation'),
  ],
  'manual link': [
    _owner,
    ('user', 'phantom owner parent', null),
    _invites,
    _phantom,
    _contact,
  ],
  'unmerge': [
    _owner,
    _phantom,
    ('pair', 'owner and linked account contact', 'merge changed contact'),
    ('pair', 'owner and linked account vote counter', 'invite-origin merge'),
    ('pair', 'trust generation', 'invite-origin merge'),
    ('pair', 'owner and linked account trust pair', 'invite-origin merge'),
  ],
  'pending-forward recording': [
    _sender,
    _hierarchy,
    ('Post', 'delivery advisory lock for forwarded Request', null),
    ('Request', 'forwarded Request row', null),
    _invites,
    _chain,
    _phantom,
  ],
  'delivery': [
    _sender,
    ('Post', 'hierarchy', 'pre-approved delivery'),
    ('Request', 'Request closure lock', 'pre-approved delivery'),
    ('Post', 'delivery advisory lock for forwarded Request', null),
    ('Request', 'forwarded Request row', null),
    ('user', 'pending forward recipient', 'recipient still exists'),
    _chain,
    ('Request', 'pending forward row', null),
    ('Request', 'forward edge', 'pre-approved delivery'),
    _forwardTrust,
    ('Request', 'help offer rows', 'pre-approved delivery'),
  ],
  'tie creation': [
    _tieOwners,
    ('phantom', 'active phantom ends in id order', null),
  ],
  'tie deletion by author': [_tieOwners],
  'signup': [
    ('Post', 'hierarchy', 'invited signup'),
    ('Post', 'invited Post row', 'Post invite'),
    ('invitation', 'invite being accepted', 'invited signup'),
    _chain,
    _inviteContact,
    _queueMerge,
    _forwardTrust,
    _acceptVote,
    _acceptGeneration,
    _acceptPair,
  ],
  'invite accept': [
    ('Post', 'hierarchy', 'Post invite'),
    ('Post', 'invited Post row', 'Post invite'),
    ('Request', 'Request closure lock', 'Request admission'),
    _claim,
    _chain,
    _inviteContact,
    _queueMerge,
    _forwardTrust,
    _acceptVote,
    _acceptGeneration,
    _acceptPair,
  ],
  'block': [
    _hierarchy,
    ('Request', 'forward edges between the pair', 'direct block'),
    ('pair', 'contact rows between the pair', 'direct block'),
    ('pair', 'trust generation', null),
    ('pair', 'blocked trust pair', null),
  ],
  'unblock': [
    _hierarchy,
    ('pair', 'trust generation', null),
    ('pair', 'unblocked trust pair', null),
  ],
  'account erasure': [
    _hierarchy,
    ('Request', 'owned Request closure lock', 'erasing active Request'),
    ('Request', 'owned Request row', 'has owned Request'),
    ('Post', 'owned Post row', 'has owned Post'),
    ('user', 'erased account', null),
    ('Request', 'pending forward row', 'erased account is recipient'),
    ('anchor cursor', 'affected viewer cursor', 'erases a pinned person'),
  ],
  'draft deletion': [
    _hierarchy,
    ('Request', 'author draft row', 'Request draft'),
    ('Post', 'author draft row', 'Post draft'),
  ],
  'votes': [
    ('pair', 'subject vote counter', null),
    ('pair', 'trust generation', null),
    ('pair', 'vote trust pair', null),
  ],
  'ledger': [
    ('pair', 'ledger trust pairs in subject and object id order', null),
  ],
  'closure review': [
    ('Request', 'reviewed Request closure lock', null),
    ('pair', 'ledger trust pair', 'review writes trust evidence'),
  ],
};

const _syntheticPaths = [
  {
    'name': 'A',
    'locks': [
      {'kind': 'owner', 'target': 'actor'},
    ],
  },
  {
    'name': 'B',
    'locks': [
      {'kind': 'owner', 'target': 'viewer'},
    ],
  },
  {
    'name': 'C',
    'locks': [
      {'kind': 'Post', 'target': 'post'},
    ],
  },
];

const _selfScenarios = [
  ['A', 'A'],
  ['B', 'B'],
  ['C', 'C'],
];

Matcher _pair(String first, String second, String kind) => allOf(
  containsPair('paths', unorderedEquals([first, second])),
  containsPair('sharedResources', [kind]),
);

// Developer-facing commands return the path table or computed pairs as JSON.
// The check command reads {paths?, scenarios} from stdin. With paths omitted
// it checks the built-in table, reporting pairs and missingPairs as JSON.
Future<({int code, String out, String err})> _run(
  String command, {
  List<Map<String, Object>>? paths = _syntheticPaths,
  List<List<String>> scenarios = _selfScenarios,
}) async {
  expect(
    File(_tool).existsSync(),
    isTrue,
    reason: 'The lock-gate tool must provide the "$command" command.',
  );
  final process = await Process.start('timeout', [
    '--kill-after=3s',
    '20s',
    Platform.resolvedExecutable,
    _tool,
    command,
  ]);
  final out = utf8.decoder.bind(process.stdout).join();
  final err = utf8.decoder.bind(process.stderr).join();
  if (command == 'check') {
    process.stdin.writeln(
      jsonEncode({
        'paths': ?paths,
        'scenarios': scenarios,
      }),
    );
  }
  await process.stdin.close();
  return (code: await process.exitCode, out: await out, err: await err);
}

Future<List<Map<String, Object?>>> _readPaths() async {
  final result = await _run('paths');
  expect(result.code, 0, reason: result.err);
  return (jsonDecode(result.out) as List<Object?>).cast<Map<String, Object?>>();
}

List<Map<String, Object?>> _locks(Map<String, Object?> entry) =>
    (entry['locks']! as List<Object?>).cast<Map<String, Object?>>();

typedef _PairKey = (String, String);

_PairKey _pairKey(String first, String second) =>
    first.compareTo(second) <= 0 ? (first, second) : (second, first);

Map<_PairKey, Set<String>> _expectedPairs(List<Map<String, Object?>> table) {
  final byPath = {
    for (final entry in table)
      entry['name']! as String: {
        for (final lock in _locks(entry)) lock['kind']! as String,
      },
  };
  final names = byPath.keys.toList();
  final pairs = <_PairKey, Set<String>>{};
  for (var i = 0; i < names.length; i++) {
    for (final other in names.skip(i)) {
      final shared = byPath[names[i]]!.intersection(byPath[other]!);
      if (shared.isNotEmpty) pairs[_pairKey(names[i], other)] = shared;
    }
  }
  return pairs;
}

Map<_PairKey, Set<String>> _reportedPairs(Object? value) {
  final report = value! as List<Object?>;
  final pairs = <_PairKey, Set<String>>{};
  for (final item in report.cast<Map<String, Object?>>()) {
    final names = (item['paths']! as List<Object?>).cast<String>();
    expect(names, hasLength(2));
    final key = _pairKey(names.first, names.last);
    expect(pairs, isNot(contains(key)), reason: 'Duplicate pair $key');
    pairs[key] = (item['sharedResources']! as List<Object?>)
        .cast<String>()
        .toSet();
  }
  return pairs;
}

void _expectMissing(
  ({int code, String out, String err}) result,
  String first,
  String second,
  String resource,
) {
  final output = '${result.out}\n${result.err}';
  expect(
    result.code,
    allOf(isNot(0), isNot(124), isNot(137)),
    reason: 'The check must report the missing scenario for $first and $second',
  );
  expect(
    const LineSplitter().convert(output),
    contains(
      allOf([
        matches(RegExp('\\b${RegExp.escape(first)}\\b')),
        matches(RegExp('\\b${RegExp.escape(second)}\\b')),
        matches(RegExp('\\b${RegExp.escape(resource)}\\b')),
      ]),
    ),
    reason: 'Name both paths and their shared resource in the gap: $output',
  );
}

void main() {
  test(
    'lock-gate suites are opt-in and excluded by the default CI selections',
    () async {
      await expectExcludedFromDefaultCi();
      final config =
          loadYaml(File('dart_test.yaml').readAsStringSync()) as YamlMap;
      expect(config['tags'], contains('lock-gate'));
    },
  );

  group('Write paths and their ordered locks', () {
    test(
      'Phantom share pre-approval: delivery locks hierarchy and closure before the advisory lock, then the Request, edge and offers',
      () async {
        final paths = await _readPaths();
        final delivery = _locks(
          paths.singleWhere((p) => p['name'] == 'delivery'),
        );
        final offer = _locks(
          paths.singleWhere((p) => p['name'] == 'offer help'),
        );
        expect(
          [
            for (final lock in delivery)
              (lock['kind'], lock['target'], lock['when']),
          ],
          orderedEquals(_sequences['delivery']!),
        );
        final targets = offer.map((lock) => lock['target']).toList();
        expect(
          delivery.map((lock) => lock['target']).where(targets.contains),
          orderedEquals(targets),
          reason: 'Delivery must not invert a shared lock against offer help',
        );
      },
    );

    test(
      'Request offer pre-approval: offer help always locks the hierarchy, Request, edge and offers in order',
      () async {
        final paths = (await _readPaths()).where(
          (path) => path['name'] == 'offer help',
        );
        expect(paths, hasLength(1), reason: 'Missing Request offer path');
        final locks = _locks(paths.single);
        expect(
          [
            for (final lock in locks)
              if (lock['kind'] == 'Post' || lock['kind'] == 'Request')
                (lock['kind'], lock['target'], lock['when']),
          ],
          orderedEquals([
            ('Post', 'hierarchy', null),
            ('Request', 'Request closure lock', null),
            ('Request', 'forwarded Request row', null),
            ('Request', 'forward edge', null),
            ('Request', 'help offer rows', null),
          ]),
          reason:
              'These locks must not depend on a budded invite or an earlier approval read',
        );
      },
    );

    for (final action in ['set', 'revoke']) {
      test(
        'pre-approval $action locks the hierarchy, Request, edge and offers in order',
        () async {
          final paths = await _readPaths();
          final name = 'pre-approval $action';
          final writers = paths.where((entry) => entry['name'] == name);
          expect(writers, hasLength(1), reason: 'Missing writer: $name');
          final locks = _locks(writers.single);
          final order = [
            for (final lock in locks)
              if (lock['kind'] == 'Post' || lock['kind'] == 'Request')
                (lock['kind'], lock['target']),
          ];
          expect(
            order,
            orderedEquals([
              ('Post', 'hierarchy'),
              ('Request', 'Request closure lock'),
              ('Request', 'forwarded Request row'),
              ('Request', 'forward edge'),
              ('Request', 'help offer rows'),
            ]),
            reason: name,
          );
        },
      );
    }

    test('list each documented graph and trust writer once', () async {
      final names = (await _readPaths()).map((entry) => entry['name']).toList();
      expect(names, containsAll(_sequences.keys));
      expect(names.toSet(), hasLength(names.length));
    });

    test(
      'declare each path’s locks in the documented acquisition order',
      () async {
        final paths = {
          for (final entry in await _readPaths())
            entry['name']! as String: _locks(entry),
        };
        expect(paths.keys, containsAll(_sequences.keys));
        for (final MapEntry(key: name, value: locks) in paths.entries) {
          expect(locks, isNotEmpty, reason: '$name needs its lock sequence');
          final reported = <_Lock>[];
          for (final lock in locks) {
            expect(_kinds, contains(lock['kind']), reason: '$name lock $lock');
            expect(
              lock['target'],
              isA<String>().having(
                (value) => value.isNotEmpty,
                'describes the target',
                isTrue,
              ),
              reason: name,
            );
            expect(lock['when'], anyOf(isNull, isA<String>()), reason: name);
            reported.add((
              lock['kind']! as String,
              lock['target']! as String,
              lock['when'] as String?,
            ));
          }
          expect(
            reported
                .skipWhile((lock) => lock.$1 == 'owner')
                .map((lock) => lock.$1),
            isNot(contains('owner')),
            reason: '$name takes all owner scopes before any other lock',
          );
          if (_sequences[name] case final expected?) {
            expect(
              reported,
              orderedEquals(expected),
              reason:
                  '$name must list every documented acquisition, target, and condition in order',
            );
          }
        }
      },
    );
  });

  group('Scenarios for resource-sharing paths', () {
    test(
      'batch invite preparation locks the owner before invitations and overlaps link rotation',
      () async {
        final batches = (await _readPaths()).where((entry) {
          final name = (entry['name']! as String).toLowerCase();
          return name.contains('phantom') &&
              name.contains('invit') &&
              name.contains('batch');
        });
        expect(
          batches,
          hasLength(1),
          reason: 'Register the phantom batch invite path',
        );
        final batch = batches.single;
        final name = batch['name']! as String;
        final locks = _locks(batch);
        expect(locks.first['kind'], 'owner');
        expect(
          locks.map((lock) => lock['kind']),
          containsAllInOrder([
            'owner',
            'invitation',
            'phantom',
          ]),
        );

        final result = await _run('check', paths: null, scenarios: []);
        final report = jsonDecode(result.out) as Map<String, Object?>;
        final missing = _reportedPairs(report['missingPairs']);
        expect(missing[_pairKey(name, 'New link')], {
          'owner',
          'invitation',
          'phantom',
        });
        expect(
          missing[_pairKey(name, 'invite accept')],
          contains('invitation'),
        );
      },
    );

    test(
      'phantom capability label writes share owner and phantom locks with deletion',
      () async {
        const name = 'phantom capability label set';
        final entries = (await _readPaths()).where(
          (entry) => entry['name'] == name,
        );
        expect(
          entries,
          hasLength(1),
          reason: 'Missing or duplicate path: $name',
        );
        expect(
          _locks(
            entries.single,
          ).map((lock) => (lock['kind'], lock['target'], lock['when'])),
          orderedEquals(_sequences[name]!),
        );
        final result = await _run('check', paths: null, scenarios: []);
        final report = jsonDecode(result.out) as Map<String, Object?>;
        final missing = _reportedPairs(report['missingPairs']);
        expect(missing[_pairKey(name, 'phantom delete')], {'owner', 'phantom'});
      },
    );

    test(
      'the default gate lists and rejects every uncovered pair from its write table',
      () async {
        final table = await _readPaths();
        expect(
          table.map((entry) => entry['name']),
          containsAll(_sequences.keys),
        );
        final expected = _expectedPairs(table);
        expect(expected.keys.any((pair) => pair.$1 != pair.$2), isTrue);

        final result = await _run('check', paths: null, scenarios: []);
        expect(
          result.code,
          allOf(isNot(0), isNot(124), isNot(137)),
          reason: 'An empty registry leaves the real paths uncovered',
        );
        final report = jsonDecode(result.out) as Map<String, Object?>;
        expect(_reportedPairs(report['pairs']), expected);
        expect(_reportedPairs(report['missingPairs']), expected);
      },
    );

    test(
      'cover same-kind pairs and self-pairs when scenarios are registered in reverse order',
      () async {
        final result = await _run(
          'check',
          scenarios: [
            ..._selfScenarios,
            ['B', 'A'],
          ],
        );
        expect(result.code, 0, reason: '${result.out}\n${result.err}');
        final report = jsonDecode(result.out) as Map<String, Object?>;
        expect(
          report['pairs'],
          unorderedEquals([
            _pair('A', 'A', 'owner'),
            _pair('A', 'B', 'owner'),
            _pair('B', 'B', 'owner'),
            _pair('C', 'C', 'Post'),
          ]),
        );
      },
    );

    test('reject an uncovered pair and identify the shared kind', () async {
      _expectMissing(await _run('check'), 'A', 'B', 'owner');
    });

    test(
      'require scenarios for a newly listed path even when every self-pair is covered',
      () async {
        final result = await _run(
          'check',
          paths: [
            ..._syntheticPaths,
            {
              'name': 'new publisher',
              'locks': [
                {'kind': 'invitation', 'target': 'link'},
                {'kind': 'Post', 'target': 'post'},
              ],
            },
          ],
          scenarios: [
            ..._selfScenarios,
            ['B', 'A'],
            ['new publisher', 'new publisher'],
          ],
        );
        _expectMissing(result, 'C', 'new publisher', 'Post');
      },
    );
  });
}
