@Tags(['lock-gate', 'pg'])
library;

import 'dart:convert';

import 'package:tentura_server/domain/port/lock_step_hook.dart';
import 'package:test/test.dart';

import 'ci_selection_probe.dart';
import 'matrix_cli_test_support.dart';

typedef _Pair = ({List<String> paths, List<String> resources});

Future<ToolResult> _check(Iterable<List<String>> pairs) =>
    runLockGate(['check'], input: {'scenarios': pairs.toList()});

Future<List<_Pair>> _requiredPairs() async {
  final result = await _check([]);
  expect(result.code, 1, reason: result.err);
  final report = jsonDecode(result.out) as Map<String, Object?>;
  final entries = (report['pairs']! as List<Object?>)
      .cast<Map<String, Object?>>();
  expect(entries, isNotEmpty);
  return [
    for (final entry in entries)
      (
        paths: (entry['paths']! as List<Object?>).cast<String>(),
        resources: (entry['sharedResources']! as List<Object?>).cast<String>(),
      ),
  ];
}

Future<List<Map<String, Object?>>> _list() async => scenarios(
  readReport(await runLockGate(['matrix', '--list']), 'matrix --list'),
);

(String, String) _pairKey(String first, String second) =>
    first.compareTo(second) <= 0 ? (first, second) : (second, first);

Iterable<Interleaving> _atEveryPoint(
  String first,
  String second,
  Map<String, List<String>> pointsByPath,
) sync* {
  Iterable<String> points(String path) {
    final named = pointsByPath[path]!;
    return named.isEmpty ? [transactionStart] : named;
  }

  for (final firstPoint in points(first)) {
    for (final secondPoint in points(second)) {
      yield (
        first: (path: first, point: firstPoint),
        second: (path: second, point: secondPoint),
      );
    }
  }
}

void main() {
  test(
    'Phantom share pre-approval: delivery and offer help have a named collision in both orders',
    () async {
      const delivery = (
        path: 'delivery',
        point: LockStepHook.deliveryAfterPostLock,
      );
      const offer = (path: 'offer help', point: transactionStart);
      final pair = (await _requiredPairs()).singleWhere(
        (pair) =>
            _pairKey(pair.paths.first, pair.paths.last) ==
            _pairKey(delivery.path, offer.path),
      );
      expect(pair.resources, containsAll(['Post', 'Request']));
      final rows = await _list();
      final labels = <String>{};
      for (final (first, second) in [(delivery, offer), (offer, delivery)]) {
        final matches = rows.where(
          (row) => interleaving(row) == (first: first, second: second),
        );
        expect(matches, hasLength(1));
        final name = matches.single['name']! as String;
        final order =
            '${first.path}@${first.point} → ${second.path}@${second.point}';
        expect(
          name,
          endsWith(': $order'),
          reason: 'Distinguish the claimed author share from ordinary delivery',
        );
        labels.add(name.split(': ').first);
      }
      expect(labels, hasLength(1));
      expect(labels.single, isNotEmpty);
    },
  );

  test(
    'Request offer pre-approval: the gate requires and registers both approval writers against offer help',
    () async {
      final required = {
        for (final pair in await _requiredPairs())
          _pairKey(pair.paths.first, pair.paths.last),
      };
      final registered = {
        for (final row in await _list())
          (side(row, 'first').path, side(row, 'second').path),
      };
      for (final writer in ['pre-approval set', 'pre-approval revoke']) {
        expect(required, contains(_pairKey('offer help', writer)));
        expect(
          registered,
          containsAll([('offer help', writer), (writer, 'offer help')]),
        );
      }
      final report = readReport(
        await _check(registered.map((pair) => [pair.$1, pair.$2])),
        'check with offer help scenarios',
      );
      expect(report['missingPairs'], isEmpty);
    },
  );

  test(
    'pre-approval set and revoke have scenarios for every shared resource pair',
    () async {
      const writers = {'pre-approval set', 'pre-approval revoke'};
      final pairs = await _requiredPairs();
      final required = {
        for (final pair in pairs)
          if (pair.paths.any(writers.contains))
            _pairKey(pair.paths.first, pair.paths.last),
      };
      expect(
        required,
        containsAll([
          for (final writer in writers) (writer, writer),
          _pairKey('pre-approval set', 'pre-approval revoke'),
        ]),
      );
      final registered = {
        for (final row in await _list())
          _pairKey(side(row, 'first').path, side(row, 'second').path),
      };
      expect(registered, containsAll(required));
      final report = readReport(
        await _check(registered.map((pair) => [pair.$1, pair.$2])),
        'check with pre-approval scenarios',
      );
      expect(report['missingPairs'], isEmpty);
    },
  );

  test(
    'the Request pin and account erasure collision is named in both orders',
    () async {
      const batch = (
        path: 'anchor batch',
        point: LockStepHook.anchorAfterCursor,
      );
      const erasure = (
        path: 'account erasure',
        point: LockStepHook.erasureAfterHierarchy,
      );
      final rows = await _list();
      final names = <String, String>{};
      for (final (first, second) in [(batch, erasure), (erasure, batch)]) {
        final matches = rows.where(
          (row) => interleaving(row) == (first: first, second: second),
        );
        expect(matches, hasLength(1));
        final name = matches.single['name']! as String;
        final orderedName =
            '${first.path}@${first.point} → ${second.path}@${second.point}';
        names[orderedName] = name;
      }
      expect(names, {
        for (final orderedName in names.keys)
          orderedName: matches(RegExp('^.+: ${RegExp.escape(orderedName)}\$')),
      });
      expect(
        names.values.map((name) => name.split(': ').first).toSet(),
        hasLength(1),
      );
    },
  );

  test(
    'the opt-in scenario registry covers every built-in resource pair',
    () async {
      await expectExcludedFromDefaultCi();
      final pairs = await _requiredPairs();
      final registered = {
        for (final row in await _list())
          _pairKey(side(row, 'first').path, side(row, 'second').path),
      };
      final result = await _check(registered.map((pair) => [pair.$1, pair.$2]));
      final report = readReport(
        result,
        'check with the registered scenario pairs',
      );
      expect(report['missingPairs'], isEmpty);
      expect(
        registered,
        unorderedEquals(
          pairs.map((pair) => _pairKey(pair.paths.first, pair.paths.last)),
        ),
      );

      final removed = pairs.firstWhere(
        (pair) => pair.paths.first != pair.paths.last,
      );
      final key = _pairKey(removed.paths.first, removed.paths.last);
      final incomplete = await _check(
        registered
            .where((pair) => pair != key)
            .map((pair) => [pair.$1, pair.$2]),
      );
      expect(incomplete.code, 1, reason: incomplete.err);
      final missing = jsonDecode(incomplete.out) as Map<String, Object?>;
      expect(missing['missingPairs'], [
        {'paths': removed.paths, 'sharedResources': removed.resources},
      ]);
      expect(
        const LineSplitter().convert(incomplete.err),
        contains(
          allOf([
            for (final part in [...removed.paths, ...removed.resources])
              contains(part),
          ]),
        ),
      );
    },
  );

  test(
    'every pair has every combination of pause points in both orders',
    () async {
      final required = await _requiredPairs();
      final pointsByPath = await readPathPoints();
      expect(
        pointsByPath.keys,
        unorderedEquals(required.expand((pair) => pair.paths).toSet()),
      );
      final registered = (await _list()).map(interleaving).toList();
      final expected = [
        for (final pair in required) ...[
          ..._atEveryPoint(pair.paths.first, pair.paths.last, pointsByPath),
          if (pair.paths.first != pair.paths.last)
            ..._atEveryPoint(pair.paths.last, pair.paths.first, pointsByPath),
        ],
      ];
      expect(registered, unorderedEquals(expected));
    },
  );

  test(
    'scenario names encode the two ordered paths and points and stay stable',
    () async {
      final first = await _list();
      final second = await _list();
      final names = first.map((row) => row['name']! as String).toList();
      expect(names, isNotEmpty);
      expect(names.toSet(), hasLength(names.length));
      expect(second.map((row) => row['name']), orderedEquals(names));
      for (final row in first) {
        final (:first, :second) = interleaving(row);
        final pattern = [
          first.path,
          first.point,
          second.path,
          second.point,
        ].map(RegExp.escape).join('.*');
        expect(
          row['name'],
          matches(pattern),
          reason: 'Scenario identity for ${interleaving(row)}',
        );
      }
    },
  );

  test(
    'an unknown scenario is rejected by name before opening a database',
    () async {
      const unknown = 'no such interleaving';
      final result = await runLockGate(
        ['matrix', '--scenario=$unknown'],
        environment: {'POSTGRES_PORT': 'invalid port for a rejected scenario'},
      );
      expect(result.code, 64, reason: result.err);
      expect(result.err, contains(unknown));
      expect(result.out, isEmpty, reason: 'No scenario should run');
    },
  );
}
