@Tags(['repo-files'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'mcp_cooperation_tools.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';

const _actions = {
  'gql.BeaconPinById': pin,
  'gql.BeaconUnpinById': unpin,
  'gql.BlockInherited': inherited,
  'gql.BlockPreview': preview,
  'gql.EmailDiscoverability': settings,
  'gql.EmailDiscoverabilitySet': profile,
  'gql.MyBlocks': blocks,
  'gql.NoisyWallEnabled': settings,
  'gql.NotificationPreferencesFetch': settings,
  'gql.NotificationPreferencesUpdate': notifications,
  'gql.SetNoisyWallEnabled': wall,
  'gql.UserAvailabilityPause': availability,
  'gql.UserAvailabilityResume': availability,
  'gql.UserAvailabilitySetLimited': availability,
  'gql.UserBlockPromote': promote,
  'gql.UserVote': 'tentura_connect',
};
const _excluded = {
  'gql.BeaconFetchPinned': 'dormant feature',
  'gql.LikeBeaconById': 'dormant feature',
  'gql.UserSubscribe': 'dormant feature',
  'route.get.email-unsubscribe': 'credentials',
  'route.post.email-unsubscribe': 'credentials',
};
const _scopes = {
  ...writeScopes,
  profile: 'profile.write',
  'tentura_connect': 'trust.write',
  'tentura_disconnect': 'trust.write',
};

InventoryJson _tools() =>
    (jsonDecode(File(legacySchemaSnapshot).readAsStringSync())
            as InventoryJson)['tools']!
        as InventoryJson;

void main() {
  test(
    'the committed client schema declares the forward-quieting setting under '
    'its one query and one mutation name',
    () {
      // Notification quiet hours are a different setting.
      final declaration = RegExp(
        r'^\s+(?!quietHours)\w*(noisy|quiet)\w*[(:]',
        caseSensitive: false,
      );
      // Not the setting: the list of what it has kept quiet.
      const quietList =
          'activityQuietForwards(cursor: String, limit: Int): '
          'v2_ActivityQuietForwardPage!';
      final declared = File('../client/lib/data/gql/schema.graphql')
          .readAsLinesSync()
          .where(declaration.hasMatch)
          .map((line) => line.trim());
      expect(
        declared,
        unorderedEquals([
          'noisyWallEnabled: Boolean!',
          'setNoisyWallEnabled(enabled: Boolean!): Boolean!',
          quietList,
        ]),
      );
    },
  );

  test(
    'the personal controls audit records live tools, scope, evidence and explicit exclusions',
    () {
      final inventory = readInventory();
      final rows = inventoryRows(inventory).where((r) => r['owner'] == 'N05');
      expect(
        rows.map((r) => r['id']),
        containsAll([
          ..._actions.keys,
          ..._excluded.keys,
          'gql.EmailDiscoverabilityExplainerDismiss',
          'gql.EmailDiscoverabilityExplainerDismissed',
          'gql.ProfileUpdate',
          'route.get.api-v2-accounts-me-profile',
          'route.patch.api-v2-accounts-me-profile',
          'screen.BlockedUsersScreen',
          'screen.NotificationSettingsScreen',
          'screen.ProfileEditScreen',
          'screen.ProfileScreen',
          'screen.SettingsScreen',
        ]),
      );
      final report = coverageArtifact('md');
      for (final row in rows) {
        final id = row['id']! as String;
        final status = row['status'];
        expect(status, isIn(['full', 'partial', 'excluded']), reason: id);
        expect(report, contains('- `$id` $status:'), reason: id);
        if (_excluded.containsKey(id)) {
          expect(status, 'excluded', reason: id);
          expect(row['exclusion'], _excluded[id], reason: id);
        }
        if (_actions.containsKey(id)) expect(status, 'full', reason: id);
        if (status == 'excluded') {
          expect(
            row['exclusion'],
            isIn([
              'credentials',
              'sessions',
              'account deletion',
              'grant management',
              'complaints',
              'internal/dev',
              'dormant feature',
              'device-only',
            ]),
            reason: id,
          );
          final reason = (row['exclusionReason'] as String?)?.trim();
          expect(
            reason,
            allOf(isNotNull, isNotEmpty, isNot(row['exclusion'])),
            reason: id,
          );
          continue;
        }
        if (status == 'partial') {
          final reason =
              row['partialReason'] ?? row['reviewedReason'] ?? row['reason'];
          expect((reason as String?)?.trim(), isNotEmpty, reason: id);
          if (id == 'gql.ProfileUpdate' || id == 'screen.ProfileEditScreen') {
            expect(
              reason,
              matches(
                RegExp('image|picture|photo|avatar', caseSensitive: false),
              ),
            );
          }
        }
        final tools = names(row, 'tools');
        if (status == 'full') {
          expect(tools, isNotEmpty, reason: id);
          expect(
            File('$repoRoot/${row['testPath']}').existsSync(),
            isTrue,
            reason: id,
          );
          expect(
            names(row, 'visibleUnder').where((scope) => scope != 'full'),
            isNotEmpty,
            reason: id,
          );
        }
        if (_actions[id] case final String tool) {
          expect(tools, contains(tool), reason: id);
        }
        if (id == 'gql.UserVote') expect(tools, contains('tentura_disconnect'));
        if (id == 'gql.ProfileUpdate') expect(tools, contains(profile));
        for (final tool in tools) {
          final scope = personalReads.contains(tool)
              ? 'tentura.read'
              : _scopes[tool];
          if (scope != null) {
            expect(
              names(row, 'visibleUnder'),
              containsAll(['full', scope]),
              reason: id,
            );
          }
        }
      }
    },
  );

  test(
    'the published report names the regression entrypoint and matches every total',
    () {
      final report = coverageArtifact('md');
      expect(report, contains('n05_pg_test.dart'));
      final rows = inventoryRows(readInventory());
      expect(report, contains('Total rows: ${rows.length}.'));
      for (final entry in statusCounts(rows).entries) {
        expect(report, contains('| ${entry.key} | ${entry.value} |'));
      }
      for (final surface in ['GraphQL', 'REST/media', 'non-GQL', 'MCP-only']) {
        final counts = statusCounts(
          rows.where((r) => r['surface'] == surface).toList(),
        );
        expect(
          report,
          contains(
            '- $surface: ${counts.entries.map((e) => '${e.key} ${e.value}').join(', ')}',
          ),
        );
      }
    },
  );

  test(
    'each personal tool has a frozen input, output and replayable example',
    () {
      final tools = _tools();
      for (final name in [...personalReads, ...writeScopes.keys]) {
        expect(tools, contains(name));
        final schema = tools[name]! as InventoryJson;
        expect(schema['inputSchema'], isA<InventoryJson>());
        expect(schema['outputSchema'], isA<InventoryJson>());
        final calls = (schema['legacyCalls']! as List).cast<InventoryJson>();
        expect(calls, isNotEmpty, reason: name);
        final input = schema['inputSchema']! as InventoryJson;
        for (final call in calls) {
          expect(
            call.keys,
            containsAll((input['required'] as List?) ?? const []),
            reason: name,
          );
          if (name == settings) expect(call, isEmpty);
        }
      }
    },
  );

  test(
    'legacy calls and schemas survive optional block cascade and Post pin metadata',
    () async {
      // Pin to the pre-change baseline rather than comparing the tree to itself.
      final original = await Process.run('git', [
        'show',
        'cfe7134c4986:docs/plans/mcp-legacy-schemas.json',
      ], workingDirectory: repoRoot);
      expect(original.exitCode, 0, reason: '${original.stderr}');
      final before =
          (jsonDecode(original.stdout as String) as InventoryJson)['tools']!
              as InventoryJson;
      final after = beforeTaxonomyRetirement(_tools());
      const close = 'tentura_request_close';
      after[close] = beforeCloseConfirmation(after[close]! as InventoryJson);
      final block = after[blockPerson]! as InventoryJson;
      final input = block['inputSchema']! as InventoryJson;
      expect(
        (input['properties']! as InventoryJson).remove('cascade'),
        allOf(isA<InventoryJson>(), containsPair('type', 'boolean')),
      );
      final post = after['tentura_post_get']! as InventoryJson;
      final output = post['outputSchema']! as InventoryJson;
      if (output['properties'] case final InventoryJson fields) {
        expect(fields.remove('pinnedAt'), isA<InventoryJson>());
        if (fields.isEmpty) output.remove('properties');
      }
      // A removal names its decision, an optional output added later.
      final status = after['tentura_inbox_set_status']! as InventoryJson;
      final decided = status['outputSchema']! as InventoryJson;
      expect(decided['required'], isNot(contains('decisionId')));
      expect(
        (decided['properties']! as InventoryJson).remove('decisionId'),
        {'type': 'string', 'minLength': 1},
      );
      for (final entry in before.entries) {
        expect(
          beforeStatementSearch(
            entry.key,
            beforeOptionalSeedSlugs(
              entry.key,
              after[entry.key]! as InventoryJson,
            ),
          ),
          entry.value,
          reason: entry.key,
        );
      }
    },
    skip: shallowCiHistorySkip,
  );

  for (final language in ['en', 'ru']) {
    test(
      '$language guidance asks before blocking or changing discovery or availability and previews blocks',
      () {
        final guide = Directory('assets/agent_guide/$language')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.md'))
            .map((f) => f.readAsStringSync())
            .join('\n\n')
            .toLowerCase();
        for (final tool in [...personalReads, ...writeScopes.keys]) {
          expect(guide, contains(tool), reason: language);
        }
        final en = language == 'en';
        final ask = RegExp(
          en
              ? 'ask|confirm|approval|permission|consent'
              : 'спрос|соглас|подтверд|подтверж|разрешен|уточн',
        );
        final passages = guide.split(RegExp(r'\n\s*\n')).where(ask.hasMatch);
        for (final topic
            in en
                ? [
                    'block',
                    'discoverab|discovery|find.*email',
                    'availability|pause',
                  ]
                : [
                    'блокир|заблок',
                    'наход|поиск|видим|обнаруж',
                    'доступност|пауз',
                  ]) {
          expect(
            passages.any(RegExp(topic).hasMatch),
            isTrue,
            reason: '$language: $topic',
          );
        }
        expect(
          guide
              .split(RegExp(r'\n\s*\n'))
              .where((p) => p.contains(preview))
              .any(
                RegExp(
                  en
                      ? 'before|first|preview the|start with'
                      : 'сначала|перед|предваритель|сперва|до блок',
                ).hasMatch,
              ),
          isTrue,
        );
      },
    );
  }
}
