/// Focused regression entrypoint for MCP parity as a CI requirement: the live
/// audit against the production `/mcp` tools/list, removed tools, frozen
/// legacy schemas replayed through the real dispatcher, blind exclusions and
/// the committed negative fixture.
@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/domain/port/remote_storage_port.dart';

import '../../../tool/mcp_conformance/probe.dart';
import '../../support/room_message_storage_fixture.dart'
    show RoomMediaMemoryStorage;
import '../authorize/oauth_authorize_pg_fixture.dart';
import 'mcp_coverage_fixture.dart';
import 'mcp_parity_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

const _liveTimeout = Timeout(Duration(minutes: 4));

Map<String, Object?> _readSnapshot() {
  final file = File(legacySchemaSnapshot);
  expect(
    file.existsSync(),
    isTrue,
    reason: 'No frozen legacy schema snapshot at $legacySchemaSnapshot',
  );
  final snapshot = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  expect(snapshot['revision'], legacyRevision);
  expect(snapshot['tools'], isA<Map<String, Object?>>());
  return snapshot;
}

Map<String, Object?> _frozenTools(Map<String, Object?> snapshot) =>
    (snapshot['tools']! as Map).cast<String, Object?>();

Future<void> main() => McpPgFixture.register('parity', (fixture) {
  // No test registrations or developer principal: the normal /mcp route.
  Future<Map<String, Map<String, Object?>>> liveLegacyTools() async {
    final harness = fixture();
    final token = (await harness.issue(scopes: authorizeScopes)).access;
    // listMcpTools defaults to the legacy revision, 2025-11-25.
    final response = await listMcpTools(harness.probe, token);
    return {
      for (final tool in listedMcpTools(response))
        tool['name']! as String: tool,
    };
  }

  test(
    'the documented checkout audit passes with no unlisted operations, routes, tools, screens or device calls',
    () async {
      expect(
        coverageArtifact('md'),
        contains('check_mcp_coverage'),
        reason: 'mcp-coverage.md does not document the audit command',
      );
      // Verbatim, from the repo root; the nested wrapper shares our lock.
      final result = await Process.run('bash', [
        '-c',
        documentedAudit,
      ], workingDirectory: repoRoot).timeout(const Duration(minutes: 4));
      expectAccepted(result, 'the checkout');
      expect(summaryCount(result, 'problems'), 0);
      for (final kind in [
        'operations',
        'routes',
        'tools',
        'screens',
        'device calls',
      ]) {
        expect(summaryCount(result, 'unlisted $kind'), 0, reason: kind);
      }
      final counts = statusCounts(inventoryRows(readInventory()));
      for (final MapEntry(:key, :value) in counts.entries) {
        expect(summaryCount(result, 'status $key'), value, reason: key);
      }
    },
    timeout: _liveTimeout,
  );

  test(
    'the frozen snapshot holds exactly the advertised production tools with their live legacy schemas',
    () async {
      final live = await liveLegacyTools();
      final frozen = _frozenTools(_readSnapshot());
      expect(frozen.keys.toSet(), equals(live.keys.toSet()));
      for (final MapEntry(key: name, value: entry) in frozen.entries) {
        final schemas = entry! as Map<String, Object?>;
        for (final key in ['inputSchema', 'outputSchema']) {
          expect(
            schemas[key],
            equals(live[name]![key]),
            reason: '$name $key at $legacyRevision',
          );
        }
      }
    },
  );

  test(
    'a frozen tool that tools/list no longer advertises fails the audit by name, though no manifest row lists it',
    () async {
      const retired = 'tentura_retired_parity_probe';
      final snapshot = _readSnapshot();
      final tools = _frozenTools(snapshot);
      tools[retired] = jsonDecode(jsonEncode(tools['tentura_guide']));
      final manifest = readInventory();
      expect(
        inventoryRows(manifest).expand((r) => names(r, 'tools')),
        isNot(contains(retired)),
      );
      expectRejectedOnStderr(
        await runChecker([
          '$schemaSnapshotFlag=${writeScratchJson('snapshot.json', snapshot)}',
          '--manifest=${writeScratchJson('manifest.json', manifest)}',
        ]),
        [retired],
      );
    },
    timeout: _liveTimeout,
  );

  test(
    'dropping the manifest row of an advertised tool without a reviewed removal fails the audit by name',
    () async {
      const tool = 'tentura_offer_help';
      final manifest = readInventory();
      final rows = inventoryRows(manifest);
      final listing = rows
          .where((r) => names(r, 'tools').contains(tool))
          .toList();
      expect(listing, isNotEmpty, reason: 'No manifest row lists $tool');
      rows.removeWhere(listing.contains);
      expectRejectedOnStderr(
        await runChecker([
          '--manifest=${writeScratchJson('manifest.json', manifest)}',
        ]),
        [tool],
      );
    },
    timeout: _liveTimeout,
  );

  test(
    'a live legacy input or output schema that differs from the frozen one fails the audit naming the tool and revision',
    () async {
      final frozen = _frozenTools(_readSnapshot());
      String toolWithProperties(String key) {
        final candidates = [
          for (final MapEntry(key: name, value: entry) in frozen.entries)
            if (((entry! as Map)[key] as Map?)?['properties']
                case final Map<Object?, Object?> props when props.isNotEmpty)
              name,
        ];
        expect(
          candidates,
          isNotEmpty,
          reason: 'No frozen tool has $key properties',
        );
        return candidates.first;
      }

      final variants = <String, void Function(Map<String, Object?>)>{
        'removed property': (schema) {
          (schema['properties']! as Map).remove(
            (schema['properties']! as Map).keys.first,
          );
        },
        'renamed property': (schema) {
          final props = (schema['properties']! as Map).cast<String, Object?>();
          final first = props.keys.first;
          props['${first}_frozen'] = props.remove(first);
        },
        'new required property': (schema) {
          (schema['properties']! as Map)['frozen_only'] = {'type': 'string'};
          schema['required'] = [
            ...?(schema['required'] as List?),
            'frozen_only',
          ];
        },
        'changed type': (schema) {
          final props = (schema['properties']! as Map).cast<String, Object?>();
          final first = props.keys.first;
          final type = (props[first]! as Map)['type'];
          props[first] = {'type': type == 'boolean' ? 'integer' : 'boolean'};
        },
      };
      for (final key in ['inputSchema', 'outputSchema']) {
        final name = toolWithProperties(key);
        for (final MapEntry(key: change, value: apply) in variants.entries) {
          final snapshot = _readSnapshot();
          final entry = _frozenTools(snapshot)[name]! as Map<String, Object?>;
          apply((entry[key]! as Map).cast<String, Object?>());
          final result = await runChecker([
            '$schemaSnapshotFlag=${writeScratchJson('snapshot.json', snapshot)}',
          ]);
          expect(result.exitCode, 1, reason: '$key $change accepted');
          expectRejectedOnStderr(result, [name, legacyRevision]);
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 20)),
  );

  test(
    'snapshot drift compares the working copy with a live refresh without writing',
    () async {
      final canonical = File(legacySchemaSnapshot).readAsStringSync();
      final snapshot = scratchFile('working copy.json');
      Future<ProcessResult> check(String contents) async {
        snapshot.writeAsStringSync(contents);
        final result = await runChecker([
          '--check-schema-snapshot',
          '$schemaSnapshotFlag=${snapshot.path}',
        ]);
        expect(snapshot.readAsStringSync(), contents);
        return result;
      }

      // Valid JSON and unchanged schemas: only comparing the rendered refresh
      // detects this drift. The scratch file has no Git index entry at all.
      final drift = await check('$canonical\n');
      expect(drift.exitCode, 1, reason: '${drift.stdout}\n${drift.stderr}');
      expect(drift.stderr, contains('schema snapshot drift'));
      expectAccepted(await check(canonical), 'the current snapshot');
    },
    timeout: _liveTimeout,
  );

  test(
    'the documented refresh command rewrites the frozen snapshot from the live tools/list, keeping the recorded legacy calls',
    () async {
      // Refresh a scratch copy: other suites read the checkout's snapshot
      // while this one runs.
      final committed = _frozenTools(_readSnapshot());
      // Blank one tool's schemas so the refresh has something to restore.
      final stale = _readSnapshot();
      final probe = _frozenTools(stale).keys.first;
      (_frozenTools(stale)[probe]! as Map)
        ..['inputSchema'] = <String, Object?>{'type': 'object'}
        ..['outputSchema'] = <String, Object?>{'type': 'object'};
      final copy = File(writeScratchJson('snapshot.json', stale));

      const writeFlag = '--write-schema-snapshot';
      final documented = documentedSnapshotRefresh();
      expect(documented, contains(writeFlag));
      final command = documented.replaceFirst(
        writeFlag,
        '$writeFlag $schemaSnapshotFlag=${copy.path}',
      );
      final result = await Process.run(
        'bash',
        [
          '-c',
          command,
        ],
        workingDirectory: command.startsWith('dart tool/') ? '.' : repoRoot,
      ).timeout(const Duration(minutes: 4));
      expectAccepted(result, 'the documented refresh: $command');
      final refreshed =
          jsonDecode(copy.readAsStringSync()) as Map<String, Object?>;
      expect(refreshed['revision'], legacyRevision);
      final tools = _frozenTools(refreshed);
      expect(tools.keys.toSet(), committed.keys.toSet());
      for (final MapEntry(key: name, value: entry) in committed.entries) {
        for (final key in ['inputSchema', 'outputSchema', 'legacyCalls']) {
          expect(
            (tools[name]! as Map)[key],
            equals((entry! as Map)[key]),
            reason: '$name $key after $command',
          );
        }
      }
    },
    timeout: _liveTimeout,
  );

  test(
    'recorded legacy calls of every frozen tool dispatch through production /mcp at 2025-11-25 and match the frozen output schema',
    () async {
      final harness = fixture();
      final frozen = _frozenTools(_readSnapshot());
      expect(frozen, isNotEmpty);
      await _seedLegacyCallSubjects(harness);
      const brokenCodes = {
        'invalid_arguments',
        'invalid_params',
        'invalid_argument',
        'unknown_tool',
      };
      // Protocol-level wording only; a domain denial may name fields.
      final brokenText = RegExp(
        'unknown tool|tool not found|no such tool|'
        'invalid params|-3260[12]|method not found',
        caseSensitive: false,
      );
      for (final MapEntry(key: name, value: entry) in frozen.entries) {
        final schemas = entry! as Map<String, Object?>;
        final outputSchema = schemas['outputSchema'];
        expect(
          outputSchema,
          isA<Map<String, Object?>>(),
          reason: '$name has no frozen outputSchema',
        );
        final calls = schemas['legacyCalls'];
        expect(
          calls,
          isA<List<Object?>>().having((l) => l, 'calls', isNotEmpty),
          reason: '$name records no legacy-shaped call',
        );
        for (final arguments in (calls! as List).cast<Map<String, Object?>>()) {
          final label = '$name $arguments';
          // A fresh grant per call: the burst limit is per grant. Clearing the
          // authorize rate limit, as setUp does, lets one test issue them all.
          await harness.oauth.reset();
          final token = (await harness.issue(scopes: authorizeScopes)).access;
          final response = await harness.probe.post(
            'tools/call',
            token: token,
            revision: legacyRevision,
            params: {'name': name, 'arguments': arguments},
          );
          expect(response.statusCode, 200, reason: '$label: ${response.body}');
          final body = jsonDecode(response.body) as Map<String, Object?>;
          expect(
            body,
            isNot(contains('error')),
            reason: '$label broke at the protocol level: ${response.body}',
          );
          final result = body['result']! as Map<String, Object?>;
          final structured = result['structuredContent'];
          if (result['isError'] == true) {
            final code = structured is Map ? structured['code'] : null;
            expect(
              code,
              isNot(isIn(brokenCodes)),
              reason: '$label rejected the legacy payload: ${response.body}',
            );
            final text = [
              for (final part in (result['content'] as List?) ?? const [])
                if (part is Map && part['text'] is String) part['text'],
              if (structured != null) jsonEncode(structured),
            ].join('\n');
            expect(
              text,
              isNot(matches(brokenText)),
              reason: '$label rejected the legacy payload: ${response.body}',
            );
            continue;
          }
          expect(
            structured,
            isA<Map<String, Object?>>(),
            reason: '$label returned no structuredContent: ${response.body}',
          );
          expect(
            _schemaErrors(
              structured,
              outputSchema! as Map<String, Object?>,
              r'$',
            ),
            isEmpty,
            reason: '$label result does not match the frozen outputSchema',
          );
        }
      }
    },
    timeout: const Timeout(Duration(minutes: 6)),
  );

  test(
    'a machine-only tool passes only with an authorization, a documented provenance entry and visibleUnder matching tools/list',
    () async {
      const tool = 'tentura_contacts_check';
      const id = 'mcp.$tool';
      expectAccepted(
        await runChecker(['$coverageDocFlag=$coverageReport']),
        'the committed machine-only row',
      );
      // Which grants advertise the tool, per live tools/list.
      final harness = fixture();
      final grants = names(readInventory(), 'grants');
      final advertising = <String>{};
      for (final grant in grants) {
        final scopes = grant == 'full' ? authorizeScopes : [grant];
        final token = (await harness.issue(scopes: scopes)).access;
        final listed = listedMcpTools(await listMcpTools(harness.probe, token));
        if (listed.any((t) => t['name'] == tool)) advertising.add(grant);
      }
      final silent = grants.where((g) => !advertising.contains(g)).toList();
      final narrow = advertising.where((g) => g != 'full').toList();
      expect(silent, isNotEmpty, reason: 'Every grant advertises $tool');
      expect(narrow, isNotEmpty, reason: 'Only full advertises $tool');
      final variants = <String, void Function(InventoryJson)>{
        'no visibleUnder': (row) => row.remove('visibleUnder'),
        'empty visibleUnder': (row) => row['visibleUnder'] = <String>[],
        'a grant that does not advertise it': (row) => row['visibleUnder'] = [
          ...names(row, 'visibleUnder'),
          silent.first,
        ],
        'a grant that advertises it left out': (row) =>
            row['visibleUnder'] = names(
              row,
              'visibleUnder',
            ).where((g) => g != narrow.first).toList(),
        'no authorization': (row) => row.remove('authorization'),
      };
      for (final MapEntry(key: change, value: apply) in variants.entries) {
        final manifest = readInventory();
        final row = rowById(manifest, id);
        expect(row['surface'], 'MCP-only');
        apply(row);
        final result = await runChecker([
          '--manifest=${writeScratchJson('manifest.json', manifest)}',
        ]);
        expect(result.exitCode, 1, reason: '$change accepted');
        expectRejectedOnStderr(result, [tool]);
      }
      final undocumented = File(
        coverageReport,
      ).readAsLinesSync().where((line) => !line.contains(tool)).join('\n');
      expectRejectedOnStderr(
        await runChecker([
          '$coverageDocFlag=${writeScratchText('mcp-coverage.md', undocumented)}',
        ]),
        [tool],
      );
    },
    timeout: const Timeout(Duration(minutes: 16)),
  );

  test(
    'an exclusion that hides an advertised production tool fails the audit naming the tool',
    () async {
      const tool = 'tentura_offer_help';
      final live = (await liveLegacyTools()).keys.toSet();
      expect(live, contains(tool), reason: 'tools/list no longer has $tool');
      final manifest = readInventory();
      final row = rowById(manifest, 'gql.BeaconOfferHelp');
      expect(names(row, 'tools'), [tool]);
      row
        ..['status'] = 'excluded'
        ..['exclusion'] = 'internal/dev'
        ..['exclusionReason'] = 'Probe: an exclusion naming a live tool';
      final result = await runChecker([
        '--manifest=${writeScratchJson('manifest.json', manifest)}',
      ]);
      expectRejectedOnStderr(result, [tool]);
    },
    timeout: _liveTimeout,
  );

  test(
    'the committed negative fixture fails the audit and names its omitted tool, unevidenced row and blind exclusion',
    () async {
      final file = File(negativeManifest);
      expect(
        file.existsSync(),
        isTrue,
        reason: 'No committed negative fixture at $negativeManifest',
      );
      final fixtureManifest =
          jsonDecode(file.readAsStringSync()) as InventoryJson;
      final rows = inventoryRows(fixtureManifest);
      // The fixture omits the machine-only tool: no row lists it.
      const omitted = 'tentura_contacts_check';
      final live = (await liveLegacyTools()).keys.toSet();
      expect(live, contains(omitted));
      expect(
        rows.expand((r) => names(r, 'tools')),
        isNot(contains(omitted)),
        reason: 'The negative fixture still lists $omitted',
      );
      final committed = {
        for (final row in inventoryRows(readInventory())) row['id'],
      };
      final unevidenced = [
        for (final row in rows)
          if (!committed.contains(row['id']) &&
              !File('$repoRoot/${row['testPath']}').existsSync() &&
              '${row['reviewedReason'] ?? ''}'.trim().isEmpty)
            row['id']! as String,
      ];
      final blind = [
        for (final row in rows)
          if (row['status'] == 'excluded' &&
              '${row['exclusionReason'] ?? ''}'.trim().isEmpty)
            row['id']! as String,
      ];
      expect(unevidenced, isNotEmpty, reason: 'Fixture adds no bare row');
      expect(blind, isNotEmpty, reason: 'Fixture has no blind exclusion');

      final result = await runChecker(['--manifest=$negativeManifest']);
      expectRejectedOnStderr(result, [
        omitted,
        for (final id in unevidenced) 'row $id: no evidence or reviewed reason',
        ...blind,
      ]);
    },
    timeout: _liveTimeout,
  );
}, beforeStart: _installLegacyCallStorage);

/// Seeds what [legacyCallPerson], [legacyCallRequest], [legacyCallPhantom] and
/// [legacyCallAttachment] name, for the fixture's browser user (the caller of
/// every replayed call).
const _legacyCallMessage = 'M0a1b2c3d4e5a';
const _legacyCallFileKey = 'room_attachments/legacy-call-file';

/// Holds the seeded attachment's bytes; replaces the S3 client before the
/// server's dependency graph is built.
Future<void> _installLegacyCallStorage() async {
  final storage = RoomMediaMemoryStorage();
  storage.objects[_legacyCallFileKey] = Uint8List.fromList(
    utf8.encode('Legacy-shaped file'),
  );
  getIt
    ..skipDoubleRegistration = true
    ..registerSingleton<RemoteStoragePort>(storage);
  addTearDown(() => getIt.skipDoubleRegistration = false);
}

Future<void> _seedLegacyCallSubjects(McpPgFixture harness) async {
  const caller = 'Uoauthbrowser';
  final oauth = harness.oauth;
  await oauth.query(
    'INSERT INTO public."user" (id, display_name, public_key) '
    'VALUES (@id, @id, @key) ON CONFLICT DO NOTHING',
    {
      'id': legacyCallPerson,
      'key': base64Encode(utf8.encode(legacyCallPerson.padRight(32, '0'))),
    },
  );
  await oauth.query(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at)
VALUES (@id, @author, 'Legacy-shaped request', '', 0, 0, false, now())
ON CONFLICT DO NOTHING
''',
    {'id': legacyCallRequest, 'author': caller},
  );
  await oauth.query(
    '''
INSERT INTO public.beacon_help_offer
  (beacon_id, user_id, message, help_type, status, offer_kind)
VALUES (@request, @person, 'Legacy-shaped offer', '[]', 0, 0)
ON CONFLICT DO NOTHING
''',
    {'request': legacyCallRequest, 'person': legacyCallPerson},
  );
  await oauth.query(
    '''
INSERT INTO public.beacon_room_message
  (id, beacon_id, author_id, body, mention_spans)
VALUES (@id, @request, @author, 'Legacy-shaped file', '[]'::jsonb)
ON CONFLICT DO NOTHING
''',
    {'id': _legacyCallMessage, 'request': legacyCallRequest, 'author': caller},
  );
  await oauth.query(
    '''
INSERT INTO public.beacon_room_message_attachment
  (id, message_id, kind, file_url, mime, size_bytes, position, file_name)
VALUES (@id, @message, @kind, @key, 'text/plain', 18, 0, 'legacy.txt')
ON CONFLICT DO NOTHING
''',
    {
      'id': legacyCallAttachment,
      'message': _legacyCallMessage,
      'kind': BeaconRoomMessageAttachmentKind.file,
      'key': _legacyCallFileKey,
    },
  );
  final people = PeopleReadPgFixture(harness);
  await people.installForwardGraph();
  await people.ownerWrite(
    caller,
    'INSERT INTO public.phantom (id, owner_id, display_name) '
    "VALUES (@id, @owner, 'Legacy contact') ON CONFLICT DO NOTHING",
    {'id': legacyCallPhantom, 'owner': caller},
  );
}

/// Minimal JSON Schema check for the keywords tools/list output schemas use.
List<String> _schemaErrors(
  Object? value,
  Map<String, Object?> schema,
  String at,
) {
  final errors = <String>[];
  bool isType(String type) => switch (type) {
    'object' => value is Map,
    'array' => value is List,
    'string' => value is String,
    'integer' => value is int || (value is double && value == value.truncate()),
    'number' => value is num,
    'boolean' => value is bool,
    'null' => value == null,
    _ => true,
  };
  final type = schema['type'];
  final types = type is List ? type.cast<String>() : [if (type is String) type];
  if (types.isNotEmpty && !types.any(isType)) {
    return ['$at: expected $types, got ${value.runtimeType}'];
  }
  if (schema['enum'] case final List<Object?> allowed
      when !allowed.contains(value)) {
    errors.add('$at: $value not in $allowed');
  }
  if (schema.containsKey('const') && schema['const'] != value) {
    errors.add('$at: expected const ${schema['const']}');
  }
  for (final key in ['anyOf', 'oneOf']) {
    if (schema[key] case final List<Object?> options
        when !options.any(
          (o) => _schemaErrors(value, (o! as Map).cast(), at).isEmpty,
        )) {
      errors.add('$at: matches none of $key');
    }
  }
  if (schema['allOf'] case final List<Object?> all) {
    for (final o in all) {
      errors.addAll(_schemaErrors(value, (o! as Map).cast(), at));
    }
  }
  if (value is Map) {
    final props =
        (schema['properties'] as Map?)?.cast<String, Object?>() ?? const {};
    for (final name in (schema['required'] as List?) ?? const []) {
      if (!value.containsKey(name)) errors.add('$at: missing $name');
    }
    for (final MapEntry(:key, value: child) in value.entries) {
      final childSchema = props[key];
      if (childSchema is Map) {
        errors.addAll(_schemaErrors(child, childSchema.cast(), '$at.$key'));
      } else if (schema['additionalProperties'] == false) {
        errors.add('$at: unexpected $key');
      } else if (schema['additionalProperties']
          case final Map<Object?, Object?> extra) {
        errors.addAll(_schemaErrors(child, extra.cast(), '$at.$key'));
      }
    }
  }
  if (schema['items'] case final Map<Object?, Object?> items
      when value is List<Object?>) {
    for (var i = 0; i < value.length; i++) {
      errors.addAll(_schemaErrors(value[i], items.cast(), '$at[$i]'));
    }
  }
  return errors;
}
