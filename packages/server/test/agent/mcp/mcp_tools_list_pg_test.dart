@Tags(['pg'])
library;

import 'package:test/test.dart';

import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_transport_fixture.dart';

Future<void> main() {
  final guide = McpTestTool('tentura_test_guide');
  final read = McpTestTool(
    'tentura_test_discussion_read',
    requiredScopes: ['discussions.read'],
  );
  final write = McpTestTool(
    'tentura_test_discussion_write',
    requiredScopes: ['discussions.write'],
    readOnlyHint: false,
    openWorldHint: true,
  );

  return McpPgFixture.register(
    'tools_list',
    (fixture) {
      test('advertises discussion actions only to discussion writers', () async {
        const name = 'tentura_discussion_act';
        final harness = fixture();
        final writer = (await harness.issue(
          scopes: ['discussions.write'],
        )).access;
        final reader = (await harness.issue(
          scopes: ['discussions.read'],
        )).access;
        final probe = createMcpProbe(
          harness.oauth.api,
          Uri.parse(harness.oauth.origin),
          requestContext: const {},
        );
        expect(
          listedMcpToolNames(await listMcpTools(probe, reader)),
          isNot(contains(name)),
        );
        final tools = listedMcpTools(await listMcpTools(probe, writer));
        expect(
          tools.where((tool) => tool['name'] == name),
          [
            containsPair(
              'annotations',
              allOf(
                containsPair('readOnlyHint', false),
                containsPair('openWorldHint', true),
                containsPair('destructiveHint', false),
              ),
            ),
          ],
          reason:
              'Missing discussion action tool or incorrect hints for discussions.write',
        );
      });

      test(
        'the forward-quieting setting is titled as automatic quiet and keeps '
        'its one name, input and scope',
        () async {
          const name = 'tentura_noisy_wall_set';
          final harness = fixture();
          final token = (await harness.issue(
            scopes: ['trust.write', 'tentura.read'],
          )).access;
          final probe = createMcpProbe(
            harness.oauth.api,
            Uri.parse(harness.oauth.origin),
            requestContext: const {},
          );
          final tools = listedMcpTools(await listMcpTools(probe, token));
          final setting = RegExp('noisy|quiet', caseSensitive: false);
          expect(
            tools
                .map((tool) => tool['name']! as String)
                .where(setting.hasMatch),
            [name],
          );
          final tool = tools.singleWhere((tool) => tool['name'] == name);
          final titles = [
            tool['title'],
            (tool['annotations'] as Map?)?['title'],
          ].nonNulls.cast<String>().map((title) => title.toLowerCase());
          expect(titles, isNotEmpty);
          for (final title in titles) {
            expect(title, contains('quiet'));
            expect(title, contains('forward'));
            expect(title, isNot(contains('wall')));
            expect(title, isNot(contains('noisy')));
          }
          final input = tool['inputSchema']! as Map<String, Object?>;
          expect(
            input['required'],
            unorderedEquals(['enabled', 'operation_id']),
          );
          final properties = input['properties']! as Map<String, Object?>;
          expect(properties.keys, unorderedEquals(['enabled', 'operation_id']));
          expect(properties['enabled'], containsPair('type', 'boolean'));
          expect(
            tool['securitySchemes'],
            contains(
              allOf(
                containsPair('type', 'oauth2'),
                containsPair('scopes', ['trust.write']),
              ),
            ),
          );

          final read = tools.singleWhere(
            (tool) => tool['name'] == 'tentura_personal_settings',
          );
          final output = read['outputSchema']! as Map<String, Object?>;
          expect(
            (output['properties']! as Map<String, Object?>).keys.where(
              setting.hasMatch,
            ),
            ['noisyWallEnabled'],
          );
        },
      );

      group('Trust tool action hints', () {
        for (final (name, destructive) in [
          (connectTool, false),
          (disconnectTool, true),
          (blockTool, true),
          (unblockTool, false),
        ]) {
          test('$name advertises its trust action hints', () async {
            final harness = fixture();
            final writer = (await harness.issue(
              scopes: ['trust.write'],
            )).access;
            final probe = createMcpProbe(
              harness.oauth.api,
              Uri.parse(harness.oauth.origin),
              requestContext: const {},
            );
            final tools = listedMcpTools(await listMcpTools(probe, writer));
            final matches = tools.where((tool) => tool['name'] == name);
            expect(
              matches,
              hasLength(1),
              reason: 'Missing $name for trust.write',
            );
            final hints = matches.single['annotations'];
            expect(hints, containsPair('readOnlyHint', false));
            expect(hints, containsPair('destructiveHint', destructive));
            if (!destructive) {
              expect(hints, containsPair('openWorldHint', true));
            }
          });
        }
      });

      group('Discovering Request response tools', () {
        final cases = [
          ('tentura_offer_help', true, false),
          ('tentura_offer_withdraw', null, true),
          ('tentura_cant_help', null, true),
          ('tentura_request_share', true, false),
          ('tentura_share_cancel', null, true),
        ];
        for (final (name, outward, destructive) in cases) {
          test('$name advertises its action hints and write scope', () async {
            final harness = fixture();
            final writer = (await harness.issue(
              scopes: ['requests.write'],
            )).access;
            final probe = createMcpProbe(
              harness.oauth.api,
              Uri.parse(harness.oauth.origin),
              requestContext: const {},
            );
            final tools = listedMcpTools(await listMcpTools(probe, writer));
            final matches = tools.where((tool) => tool['name'] == name);
            expect(
              matches,
              hasLength(1),
              reason: 'Missing $name for requests.write',
            );
            final tool = matches.single;
            expect(tool['annotations'], containsPair('readOnlyHint', false));
            expect(
              tool['annotations'],
              containsPair('destructiveHint', destructive),
            );
            if (outward != null) {
              expect(
                tool['annotations'],
                containsPair('openWorldHint', outward),
              );
            }
            expect(
              tool['securitySchemes'],
              contains(
                allOf(
                  containsPair('type', 'oauth2'),
                  containsPair('scopes', ['requests.write']),
                ),
              ),
            );
          });
        }
      });

      group('Editing your profile through MCP', () {
        const name = 'tentura_profile_update';

        Future<JsonObject> profileTool() async {
          final harness = fixture();
          final writer = (await harness.issue(
            scopes: ['profile.write'],
          )).access;
          final productionProbe = createMcpProbe(
            harness.oauth.api,
            Uri.parse(harness.oauth.origin),
            requestContext: const {},
          );
          final tools = listedMcpTools(
            await listMcpTools(productionProbe, writer),
          );
          final matches = tools.where((tool) => tool['name'] == name);
          expect(
            matches,
            hasLength(1),
            reason: 'Missing $name for profile.write',
          );
          return matches.single;
        }

        test(
          'advertises only supported profile fields and operation controls',
          () async {
            final tool = await profileTool();
            final schema = tool['inputSchema']! as JsonObject;
            expect(schema['additionalProperties'], isFalse);
            final fields = schema['properties']! as JsonObject;
            for (final field in ['display_name', 'bio', 'handle']) {
              expect(
                fields[field],
                containsPair('type', 'string'),
                reason: field,
              );
            }
            expect(fields['discoverability'], containsPair('type', 'boolean'));
            expect(
              fields.keys.where(
                RegExp(
                  'email|password|credential|delete',
                  caseSensitive: false,
                ).hasMatch,
              ),
              isEmpty,
            );
            expect(
              fields.keys,
              everyElement(
                isIn([
                  'display_name',
                  'bio',
                  'handle',
                  'discoverability',
                  'operation_id',
                  'confirm',
                ]),
              ),
            );
          },
        );

        test(
          'advertises a non-destructive outward write requiring profile.write',
          () async {
            final tool = await profileTool();
            expect(
              tool['annotations'],
              allOf(
                containsPair('readOnlyHint', false),
                containsPair('openWorldHint', true),
                containsPair('destructiveHint', false),
              ),
            );
            expect(
              tool['securitySchemes'],
              contains(
                allOf(
                  containsPair('type', 'oauth2'),
                  containsPair('scopes', ['profile.write']),
                ),
              ),
            );
          },
        );
      });

      group('Adding people through MCP', () {
        const name = 'tentura_people_add';

        test(
          'people.write discovers a private batch write without photos or invites',
          () async {
            final harness = fixture();
            final token = (await harness.issue(
              scopes: ['people.write'],
            )).access;
            final probe = createMcpProbe(
              harness.oauth.api,
              Uri.parse(harness.oauth.origin),
              requestContext: const {},
            );
            final tools = listedMcpTools(await listMcpTools(probe, token));
            final matches = tools.where((tool) => tool['name'] == name);
            expect(
              matches,
              hasLength(1),
              reason: 'Missing $name for people.write',
            );
            final tool = matches.single;
            expect(
              tool['annotations'],
              allOf(
                containsPair('readOnlyHint', false),
                containsPair('openWorldHint', false),
                containsPair('destructiveHint', false),
              ),
            );
            final schema = tool['inputSchema']! as JsonObject;
            expect(schema['type'], 'object');
            expect(
              schema['required'],
              unorderedEquals(['operation_id', 'rows']),
            );
            final fields = schema['properties']! as JsonObject;
            final string = containsPair('type', 'string');
            final strings = allOf(
              containsPair('type', 'array'),
              containsPair('items', string),
            );
            expect(fields['operation_id'], string);
            final rows = fields['rows']! as JsonObject;
            expect(rows['type'], 'array');
            final item = rows['items']! as JsonObject;
            expect(item['type'], 'object');
            expect(item['required'], ['name']);
            final row = item['properties']! as JsonObject;
            for (final field in ['name', 'emoji', 'note']) {
              expect(row[field], string, reason: field);
            }
            expect(row['emails'], strings);
            expect(row['tagIds'] ?? row['tag_ids'], strings);
            expect(row['capabilities'] ?? row['capability_slugs'], strings);
            final excluded = RegExp('photo|avatar|invit', caseSensitive: false);
            expect(
              [...fields.keys, ...row.keys].where(excluded.hasMatch),
              isEmpty,
            );
          },
        );

        test(
          'a read grant cannot discover the write and is challenged for exactly people.write',
          () async {
            final harness = fixture();
            final token = (await harness.issue(
              scopes: ['tentura.read'],
            )).access;
            final probe = createMcpProbe(
              harness.oauth.api,
              Uri.parse(harness.oauth.origin),
              requestContext: const {},
            );
            expect(
              listedMcpToolNames(await listMcpTools(probe, token)),
              isNot(contains(name)),
            );
            final denied = await probe.post(
              'tools/call',
              token: token,
              revision: '2025-11-25',
              params: const {'name': name, 'arguments': <String, Object?>{}},
            );
            expect(denied.statusCode, 403, reason: denied.body);
            expect(
              denied.headers['www-authenticate'],
              contains('scope="people.write"'),
            );
          },
        );
      });

      test(
        'People removal and suggested ties are listed with people.write and their action hints',
        () async {
          final harness = fixture();
          final writer = (await harness.issue(scopes: ['people.write'])).access;
          final reader = (await harness.issue(scopes: ['tentura.read'])).access;
          final probe = createMcpProbe(
            harness.oauth.api,
            Uri.parse(harness.oauth.origin),
            requestContext: const {},
          );
          final writable = listedMcpTools(await listMcpTools(probe, writer));
          final readOnlyNames = listedMcpToolNames(
            await listMcpTools(probe, reader),
          );
          final peopleWriteSecurity = containsPair(
            'securitySchemes',
            contains(
              allOf(
                containsPair('type', 'oauth2'),
                containsPair('scopes', ['people.write']),
              ),
            ),
          );
          expect(
            writable.where(
              (tool) => const {
                'tentura_person_remove',
                'tentura_ties_set',
              }.contains(tool['name']),
            ),
            unorderedEquals([
              allOf(
                containsPair('name', 'tentura_person_remove'),
                peopleWriteSecurity,
                containsPair(
                  'annotations',
                  containsPair('destructiveHint', true),
                ),
              ),
              allOf(
                containsPair('name', 'tentura_ties_set'),
                peopleWriteSecurity,
                containsPair(
                  'annotations',
                  allOf(
                    containsPair('destructiveHint', false),
                    containsPair('openWorldHint', false),
                  ),
                ),
              ),
            ]),
          );
          expect(readOnlyNames, isNot(contains('tentura_person_remove')));
          expect(readOnlyNames, isNot(contains('tentura_ties_set')));
        },
      );

      test('advertises tag editing only with people.write', () async {
        const name = 'tentura_tags_apply';
        final harness = fixture();
        final writer = (await harness.issue(scopes: ['people.write'])).access;
        final reader = (await harness.issue(scopes: ['tentura.read'])).access;
        final probe = createMcpProbe(
          harness.oauth.api,
          Uri.parse(harness.oauth.origin),
          requestContext: const {},
        );
        final tools = listedMcpTools(await listMcpTools(probe, writer));
        expect(tools.where((tool) => tool['name'] == name), [
          containsPair(
            'securitySchemes',
            contains(
              allOf(
                containsPair('type', 'oauth2'),
                containsPair('scopes', ['people.write']),
              ),
            ),
          ),
        ]);
        expect(
          listedMcpToolNames(await listMcpTools(probe, reader)),
          isNot(contains(name)),
        );
      });

      group('People and Field tool discovery', () {
        test(
          'tentura.read advertises paged person tag evidence as read-only',
          () async {
            const name = 'tentura_person_tag_evidence';
            final harness = fixture();
            final token = (await harness.issue(
              scopes: ['tentura.read'],
            )).access;
            final probe = createMcpProbe(
              harness.oauth.api,
              Uri.parse(harness.oauth.origin),
              requestContext: const {},
            );
            final tools = listedMcpTools(await listMcpTools(probe, token));
            final matches = tools.where((tool) => tool['name'] == name);
            expect(
              matches,
              hasLength(1),
              reason: 'Missing $name for tentura.read',
            );
            final tool = matches.single;
            expect(
              tool['annotations'],
              allOf(
                containsPair('readOnlyHint', true),
                containsPair('openWorldHint', false),
                containsPair('destructiveHint', false),
              ),
            );
            final input = tool['inputSchema']! as JsonObject;
            expect(input['required'], unorderedEquals(['person_id', 'tag']));
            final fields = input['properties']! as JsonObject;
            for (final field in ['person_id', 'tag', 'cursor']) {
              expect(
                fields[field],
                containsPair('type', 'string'),
                reason: field,
              );
            }
            final output = tool['outputSchema']! as JsonObject;
            expect(output['required'], containsAll(['events', 'nextCursor']));
          },
        );

        test(
          'tentura.read requires help_tags for dossiers and only names and ID for shared entries',
          () async {
            final harness = fixture();
            final token = (await harness.issue(
              scopes: ['tentura.read'],
            )).access;
            final probe = createMcpProbe(
              harness.oauth.api,
              Uri.parse(harness.oauth.origin),
              requestContext: const {},
            );
            final tools = listedMcpTools(await listMcpTools(probe, token));
            final tool = tools.singleWhere((t) => t['name'] == personGetTool);
            final schema = tool['outputSchema']! as JsonObject;
            expect(schema['required'], ['id', 'displayName']);
            expect(schema['oneOf'], [
              {
                'required': ['ties', 'help_tags'],
              },
              {
                'required': ['ownerDisplayName'],
                'maxProperties': 3,
              },
            ]);
          },
        );

        test(
          'advertises People and Field tools as private read-only operations',
          () async {
            final harness = fixture();
            final token = (await harness.issue(
              scopes: ['tentura.read'],
            )).access;
            final probe = createMcpProbe(
              harness.oauth.api,
              Uri.parse(harness.oauth.origin),
              requestContext: const {},
            );
            final tools = listedMcpTools(await listMcpTools(probe, token));
            expect(
              tools.where((tool) => peopleReadTools.contains(tool['name'])),
              unorderedEquals([
                for (final name in peopleReadTools)
                  allOf(
                    containsPair('name', name),
                    containsPair(
                      'annotations',
                      allOf(
                        containsPair('readOnlyHint', true),
                        containsPair('openWorldHint', false),
                        containsPair('destructiveHint', false),
                      ),
                    ),
                  ),
              ]),
            );
          },
        );
      });

      test('advertises candidate assessment to a Tentura read grant', () async {
        final harness = fixture();
        final token = (await harness.issue(scopes: ['tentura.read'])).access;
        final probe = createMcpProbe(
          harness.oauth.api,
          Uri.parse(harness.oauth.origin),
          requestContext: const {},
        );
        expect(
          listedMcpToolNames(await listMcpTools(probe, token)),
          contains('tentura_candidate_assess'),
        );
      });

      for (final (label, scopes, visible, hidden) in [
        (
          'lists discussion writes for a grant with only the discussion write scope',
          ['discussions.write'],
          [guide.name, write.name],
          [read.name],
        ),
        (
          'lists discussion reads for a grant with only the discussion read scope',
          ['discussions.read'],
          [guide.name, read.name],
          [write.name],
        ),
        (
          'omits both discussion tools for a grant without discussion scopes',
          ['tentura.read'],
          [guide.name],
          [read.name, write.name],
        ),
      ]) {
        test(label, () async {
          final harness = fixture();
          final token = (await harness.issue(scopes: scopes)).access;
          final names = listedMcpToolNames(
            await listMcpTools(harness.probe, token),
          );
          expect(names, containsAll(visible));
          expect(names.where(hidden.contains), isEmpty);
        });
      }

      test('keeps the tool order across consecutive requests', () async {
        final harness = fixture();
        final token = (await harness.issue(
          scopes: ['discussions.read', 'discussions.write'],
        )).access;
        final first = await listMcpTools(harness.probe, token);
        final second = await listMcpTools(harness.probe, token);
        final names = listedMcpToolNames(first).toList();
        expect(names, containsAll([guide.name, read.name, write.name]));
        expect(listedMcpToolNames(second), orderedEquals(names));
      });

      test(
        'advertises batch contact checking as a read-only email tool',
        () async {
          final harness = fixture();
          final token = (await harness.issue(scopes: ['tentura.read'])).access;
          final probe = createMcpProbe(
            harness.oauth.api,
            Uri.parse(harness.oauth.origin),
            requestContext: const {},
          );
          final tools = listedMcpTools(await listMcpTools(probe, token));
          expect(
            tools.where((tool) => tool['name'] == 'tentura_contacts_check'),
            [
              allOf(
                containsPair(
                  'annotations',
                  allOf(
                    containsPair('readOnlyHint', true),
                    containsPair('destructiveHint', false),
                  ),
                ),
                containsPair(
                  'inputSchema',
                  allOf(
                    containsPair('type', 'object'),
                    containsPair(
                      'properties',
                      containsPair(
                        'emails',
                        allOf(
                          containsPair('type', 'array'),
                          containsPair('items', containsPair('type', 'string')),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );

      test(
        'serves the same JSON tool list on both revisions without a session',
        () async {
          final harness = fixture();
          final token = (await harness.issue(
            scopes: ['discussions.read', 'discussions.write'],
          )).access;
          final legacy = await listMcpTools(harness.probe, token);
          final current = await listMcpTools(
            harness.probe,
            token,
            revision: '2026-07-28',
          );
          for (final response in [legacy, current]) {
            expect(
              response.headers['content-type'],
              startsWith('application/json'),
            );
            expect(response.headers, isNot(contains('mcp-session-id')));
          }
          final tools = listedMcpTools(legacy);
          expect(
            tools.map((tool) => tool['name']),
            containsAll([guide.name, read.name, write.name]),
          );
          expect(listedMcpTools(current), tools);
        },
      );
    },
    requestContext: mcpRegistryContext(tools: [guide, read, write]),
  );
}
