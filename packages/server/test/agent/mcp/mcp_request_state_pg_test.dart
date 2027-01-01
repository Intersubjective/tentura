@Tags(['pg', 'repo-files'])
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';
import 'package:uuid/uuid.dart';

import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/main_db_pool.dart';
import 'package:tentura_server/data/database/tentura_db.dart' show TenturaDb;
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/invitation_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/closure_case.dart';
import 'package:tentura_server/domain/use_case/forward_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../data/repository/beacon_hierarchy_pg_helpers.dart';
import '../../support/hasura_pg_jwt_keys.dart';
import '../../support/isolated_hasura_session.dart';
import '../../support/query_counter.dart';
import '../trust/mcp_trust_pg_fixture.dart';
import 'mcp_people_read_pg_fixture.dart';
import 'mcp_pg_fixture.dart';
import 'mcp_tool_error_fixture.dart';
import 'mcp_transport_fixture.dart';

const _tool = 'tentura_request_state';
const _core = ['id', 'status', 'relation'];
const _paged = ['media', 'obligations', 'links'];
const _sections = [..._paged, 'timing', 'permissions'];

Future<void> main() async {
  // Without Docker only the checks against the isolated Hasura engine skip
  // (the CI pg shards require Docker); the rest need only PostgreSQL.
  final dockerReachable = await IsolatedHasuraSession.isDockerAvailable();
  await _suite(dockerReachable ? null : 'Docker not available');
}

Future<void> _suite(
  String? hasuraSkip,
) => McpPgFixture.register('request_state', (fixture) {
  registerActivityDiscovery(fixture);
  group('Request state', () {
    // BeaconFetchById reads beacon_by_pk through Hasura. An isolated engine on
    // this suite's disposable database serves the UI projection each principal
    // sees, with the repository metadata and real user-session JWTs.
    late IsolatedHasuraSession hasura;
    late AuthCase hasuraAuth;
    setUpAll(() async {
      if (hasuraSkip != null) return;
      final keys = loadJwtKeysForHasuraPgTests();
      final base = fixture().oauth.target.databaseEnv;
      hasuraAuth = AuthCase(
        _NoUsers(),
        _NoInvitations(),
        env: Env(
          environment: base.environment,
          pgHost: base.pgHost,
          pgPort: base.pgPort,
          pgDatabase: base.pgDatabase,
          pgUsername: base.pgUsername,
          pgPassword: base.pgPassword,
          printEnv: false,
          isDebugModeOn: false,
          publicKey: keys.publicKey,
          privateKey: keys.privateKey,
        ),
        logger: Logger('RequestStateHasura'),
      );
      hasura = await IsolatedHasuraSession.start(
        databaseEnv: base,
        jwtPublicPem: keys.publicKey,
      );
      await hasura.applyRepoMetadata();
    });
    tearDownAll(() async {
      if (hasuraSkip == null) await hasura.stop();
    });

    late McpPgFixture harness;
    late PeopleReadPgFixture people;
    late String author;
    late String request;

    setUp(() async {
      harness = fixture();
      people = PeopleReadPgFixture(harness);
      author = await people.createUser('Garden organizer');
      request = await people.createRequest(author, 'Plant the school garden');
    });

    Future<String> token(String user) async {
      // Independent consents in the same test reuse the fixture OAuth state.
      await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
      return people.token(user);
    }

    Future<http.Response> call(
      String access, {
      String? id,
      List<String>? expand,
      JsonObject page = const {},
    }) => callPeopleReadTool(harness, access, _tool, {
      'request_id': id ?? request,
      'expand': ?expand,
      ...page,
    });

    Future<JsonObject> read(
      String access, {
      List<String>? expand,
      JsonObject page = const {},
    }) async => readToolOutput(await call(access, expand: expand, page: page));

    Future<void> forward(String recipient, {String? id}) => harness.oauth.query(
      '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
VALUES (@id, @author, @recipient)
''',
      {'id': id ?? request, 'author': author, 'recipient': recipient},
    );

    Future<String> admit() async {
      final member = await people.createUser('Garden helper');
      await harness.oauth.query(
        '''
INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
VALUES (@id, @member, @role, @access)
''',
        {
          'id': request,
          'member': member,
          'role': BeaconParticipantRoleBits.helper,
          'access': RoomAccessBits.admitted,
        },
      );
      return member;
    }

    // Real child Requests are independently authorized components. Distinct
    // publication instants make the UI's newest-first order deterministic.
    Future<String> child(
      int position, {
      String? recipient,
      String? title,
    }) async {
      final id = generateId('B');
      await insertPublishedChildBeacon(
        writer: harness.oauth.writer,
        childId: id,
        parentId: request,
        ownerId: author,
        title: title ?? 'Prepare garden bed $position',
        publishedAt: DateTime.utc(2025, 1, position),
      );
      await harness.oauth.query(
        'UPDATE public.beacon SET is_discoverable = false WHERE id = @id',
        {'id': id},
      );
      if (recipient != null) await forward(recipient, id: id);
      return id;
    }

    Future<String> image(int position) async {
      final id = const Uuid().v4();
      await harness.oauth.query(
        'INSERT INTO public.image (id, author_id, width, height) '
        'VALUES (@image, @author, 640, 480)',
        {'image': id, 'author': author},
      );
      await harness.oauth.query(
        'INSERT INTO public.beacon_image (beacon_id, image_id, position) '
        'VALUES (@request, @image, @position)',
        {'request': request, 'image': id, 'position': position},
      );
      return id;
    }

    Future<JsonObject> read2(
      String access,
      String id,
      List<String> expand,
    ) async => readToolOutput(await call(access, id: id, expand: expand));

    Future<JsonObject> view(String user) => _graphQl(harness, user, request);

    Future<JsonObject> firstLinks(String access) => read(
      access,
      expand: ['links'],
      page: {'links_limit': 1},
    );

    // The BeaconFetchById projection (beacon_by_pk with the BeaconModel
    // scalars) for [viewer]; null when the UI cannot see the Request.
    Future<JsonObject?> fetchById(String viewer) => _beaconFetchById(
      hasura,
      hasuraAuth.issueAccessToken(viewer).rawToken,
      request,
    );

    Future<JsonObject> visible(String viewer) async {
      final projection = await fetchById(viewer);
      expect(projection, isNotNull, reason: 'BeaconFetchById must see it');
      return projection!;
    }

    // The B01 permissions vocabulary, kept in this one place: every action the
    // permissions section may name, paired with the existing domain authority
    // that decides it for a principal. Probes run in this order, the
    // non-mutating one first, because edit and close change the Request.
    final permissionAuthorities = <String, Future<bool> Function(String)>{
      // BeaconForwardPolicy, as BeaconFetchById's viewer_can_forward.
      'forward': (user) async =>
          (await visible(user))['viewer_can_forward']! as bool,
      // BeaconCase.update refuses anyone but the author.
      'edit': (user) async {
        try {
          await getIt<BeaconCase>().update(
            userId: user,
            beaconId: request,
            title: 'Plant the garden this weekend',
            description: 'Bring tools and seedlings for the garden.',
          );
          return true;
        } on IdNotFoundException {
          return false;
        }
      },
      // ClosureCase.close refuses anyone but the author.
      'close': (user) async {
        try {
          await getIt<ClosureCase>().close(authorId: user, beaconId: request);
          return true;
        } on ClosureException catch (e) {
          expect(e.closureCode, const ClosureException.notAuthor().closureCode);
          return false;
        }
      },
    };

    for (final reason in [
      BeaconAccessReason.author,
      BeaconAccessReason.admitted,
      BeaconAccessReason.forwarded,
    ]) {
      test('core status and relation equal BeaconFetchById for the '
          '${reason.name} viewer without any expansions', () async {
        final viewer = switch (reason) {
          BeaconAccessReason.author => author,
          BeaconAccessReason.admitted => await admit(),
          _ => await people.createUser('Forward recipient'),
        };
        if (reason == BeaconAccessReason.forwarded) await forward(viewer);
        final access = await token(viewer);
        final projection = await visible(viewer);
        final reasons = BeaconAccessReason.decode(
          projection['access_reasons']! as int,
        );
        expect(reasons, contains(reason));
        expect(await read(access), {
          'id': projection['id'],
          'status': BeaconStatus.fromSmallint(
            projection['status']! as int,
          ).name,
          'relation': {
            'accessLevel': BeaconAccessLevel.fromInt(
              projection['access_level'] as int?,
            ).name,
            // Bit order of the persisted BeaconAccessReason contract.
            'accessReasons': [
              for (final r in BeaconAccessReason.values)
                if (reasons.contains(r)) r.name,
            ],
          },
        });
      }, skip: hasuraSkip);
    }

    test(
      'Request state advertises selective, bounded read sections',
      () async {
        // Production registration: this suite registers no test tools.
        final tools = listedMcpTools(
          await listMcpTools(harness.probe, await token(author)),
        );
        final get = tools.singleWhere(
          (t) => t['name'] == 'tentura_request_get',
        );
        expect(get['inputSchema'], {
          'type': 'object',
          'properties': {
            'request_id': {
              'type': 'string',
              'description': contains('tentura_request_search'),
            },
          },
          'required': ['request_id'],
        });
        expect(get['outputSchema'], {
          'type': 'object',
          'required': ['id', 'title', 'description'],
        });
        final found = tools.where(
          (t) => t['name'] == 'tentura_request_state',
        );
        expect(found, hasLength(1), reason: 'Missing tentura_request_state');
        final state = found.single;
        expect(state['securitySchemes'], get['securitySchemes']);
        expect(state['annotations'], containsPair('readOnlyHint', true));
        final input = state['inputSchema']! as JsonObject;
        expect(input['required'], ['request_id']);
        final fields = input['properties']! as JsonObject;
        expect(fields['request_id'], containsPair('type', 'string'));
        _expectBoundedExpansions(fields);
      },
    );

    test(
      'returns only selected sections and keeps empty pages explicit',
      () async {
        final access = await token(author);
        final core = await read(access);
        expect(core.keys, unorderedEquals(_core));
        final full = await read(access, expand: _sections);
        expect(full.keys, unorderedEquals([..._core, ..._sections]));
        for (final section in _sections) {
          final single = await read(access, expand: [section]);
          expect(single, {...core, section: full[section]}, reason: section);
          if (_paged.contains(section)) {
            expect(_page(single, section)['items'], isEmpty, reason: section);
            expect(
              _page(single, section)['nextCursor'],
              isNull,
              reason: section,
            );
          } else {
            expect(single[section], isNotNull, reason: section);
          }
        }
      },
    );

    test(
      'a full expansion returns the core and exactly the advertised sections',
      () async {
        const sections = [..._sections, 'activity'];
        final access = await token(author);
        final state = listedMcpTools(
          await listMcpTools(harness.probe, access),
        ).singleWhere((tool) => tool['name'] == _tool);
        final fields =
            (state['inputSchema']! as JsonObject)['properties']! as JsonObject;
        final expand = fields['expand']! as JsonObject;
        expect(
          (expand['items']! as JsonObject)['enum'],
          unorderedEquals(sections),
        );
        final outputs =
            (state['outputSchema']! as JsonObject)['properties']! as JsonObject;
        expect(
          outputs.keys.where((key) => !_core.contains(key)),
          unorderedEquals(sections),
        );
        for (final viewer in [author, await admit()]) {
          final output = await read(await token(viewer), expand: sections);
          expect(output.keys, unorderedEquals([..._core, ...sections]));
          expect(_page(output, 'activity')['nextCursor'], isNull);
        }
      },
    );

    group('permissions predict the outcome of the documented tools', () {
      const tools = {
        'forward': 'tentura_request_share',
        'edit': 'tentura_request_update',
        'close': 'tentura_request_close',
      };
      for (final (label, isAuthor, status, expected) in const [
        ('author', true, BeaconStatus.open, {'edit', 'close', 'forward'}),
        ('admitted helper', false, BeaconStatus.open, {'forward'}),
        (
          'author of a cancelled Request',
          true,
          BeaconStatus.cancelled,
          <String>{},
        ),
      ]) {
        test(label, () async {
          request = generateId('B');
          await harness.oauth.query(
            '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, published_at)
VALUES (@id, @author, 'Plant the garden', 'Bring tools and seedlings.', 0,
        @status, now())
''',
            {
              'id': request,
              'author': author,
              'status': status.smallintValue,
            },
          );
          final helper = await admit();
          final user = isAuthor ? author : helper;
          final recipient = await people.createUser('Another gardener');
          await people.voteFor(user, recipient);
          await people.voteFor(recipient, user);
          await harness.oauth.query('DELETE FROM public.oauth_authorize_tx');
          final access = await people.token(
            user,
            scopes: ['tentura.read', 'requests.write'],
          );
          final permissions =
              (await read(
                    access,
                    expand: ['permissions'],
                  ))['permissions']!
                  as List<Object?>;
          expect(permissions, unorderedEquals(expected));

          Future<List<Object?>> stored() async => (await harness.oauth.query(
            '''
SELECT title, description, status,
       (SELECT count(*) FROM public.beacon_forward_edge WHERE beacon_id = b.id)
FROM public.beacon b WHERE id = @id
''',
            {'id': request},
          )).single.toList();

          // Close last: it ends the state the other two need.
          for (final MapEntry(key: permission, value: tool) in tools.entries) {
            final arguments = <String, Object?>{
              'request_id': request,
              'operation_id': 'probe-$permission',
              if (permission == 'edit') 'title': 'Plant the garden on Sunday',
              if (permission == 'forward') 'recipients': [recipient],
            };
            final before = await stored();
            Future<JsonObject> attempt({bool confirm = false}) async {
              final response = await callPeopleReadTool(harness, access, tool, {
                ...arguments,
                if (confirm) 'confirm': true,
              });
              expect(response.statusCode, 200, reason: response.body);
              return jsonDecode(response.body) as JsonObject;
            }

            var envelope = await attempt();
            if (asksConfirmation(envelope['result'] as JsonObject?)) {
              expect(await stored(), before, reason: '$tool before approval');
              envelope = await attempt(confirm: true);
            }
            final result = envelope['result'] as JsonObject?;
            final after = await stored();
            if (permissions.contains(permission)) {
              expect(result, isNotNull, reason: '$tool: $envelope');
              expect(result!['isError'], isNot(true), reason: '$tool: $result');
              switch (permission) {
                case 'edit':
                  expect(after.first, 'Plant the garden on Sunday');
                case 'forward':
                  expect(after.last, (before.last! as int) + 1);
                case 'close':
                  expect(after[2], isNot(BeaconStatus.open.smallintValue));
              }
            } else {
              expect(
                result == null || result['isError'] == true,
                isTrue,
                reason: '$tool succeeded without `$permission`: $envelope',
              );
              expect(after, before, reason: '$tool changed the Request');
              if (permission == 'forward' && result != null) {
                expect(
                  toolErrorDetails(result),
                  isNot(containsPair('delivered', isNotEmpty)),
                );
              }
            }
          }
        });
      }
    });

    test(
      'refuses unknown expansions without returning partial state',
      () async {
        final access = await token(author);
        _invalid(await call(access, expand: ['requirements']));
        _invalid(await call(access, expand: ['media', 'privateNotes']));
      },
    );

    test('enforces each section limit before returning data', () async {
      final access = await token(author);
      for (final section in _paged) {
        for (final limit in [0, 101]) {
          _invalid(
            await call(
              access,
              expand: [section],
              page: {'${section}_limit': limit},
            ),
          );
        }
      }
    });

    test('timing preserves scheduled instants and calendar deadlines', () async {
      final access = await token(author);
      await harness.oauth.query(
        '''
UPDATE public.beacon SET start_at = '2031-02-01 09:00:00+02',
  end_at = '2031-02-01 13:15:00+02', status_changed_at = now()
WHERE id = @id
''',
        {'id': request},
      );
      for (final deadline in [false, true]) {
        if (deadline) {
          await harness.oauth.query(
            "UPDATE public.beacon SET start_at = NULL, deadline_date = '2031-02-01' WHERE id = @id",
            {'id': request},
          );
        }
        final projection = await visible(author);
        final output = await read(access, expand: ['timing']);
        final timing = output['timing']! as JsonObject;
        for (final (key, field) in const [
          ('createdAt', 'created_at'),
          ('updatedAt', 'updated_at'),
          ('statusChangedAt', 'status_changed_at'),
          ('startAt', 'start_at'),
          ('endAt', 'end_at'),
        ]) {
          final expected = projection[field];
          if (expected == null) {
            expect(timing[key], isNull, reason: key);
          } else {
            expect(
              _instant(timing[key]),
              DateTime.parse(expected as String).toUtc(),
              reason: key,
            );
          }
        }
        expect(timing['deadlineDate'], projection['deadline_date']);
        expect(projection['deadline_date'], deadline ? '2031-02-01' : isNull);
        expect(projection['start_at'], deadline ? isNull : isNotNull);
      }
    }, skip: hasuraSkip);

    test(
      'media returns opaque image references and metadata without URLs',
      () async {
        final id = await image(0);
        final output = await read(await token(author), expand: ['media']);
        final media = _page(output, 'media');
        expect(media['items'], [
          allOf(
            containsPair('id', id),
            containsPair('width', 640),
            containsPair('height', 480),
          ),
        ]);
        expect(media['nextCursor'], isNull);
        expect(
          jsonEncode(media),
          isNot(
            matches(
              RegExp(
                'https?://|bearer |signedUrl|access_token',
                caseSensitive: false,
              ),
            ),
          ),
        );
      },
    );

    test(
      'permissions match the domain authorization for author and helper',
      () async {
        final member = await admit();
        for (final user in [member, author]) {
          final role = user == author ? 'author' : 'helper';
          final access = await token(user);
          final output = await read(access, expand: ['permissions']);
          final returned = (output['permissions']! as List<Object?>)
              .cast<String>();
          expect(returned, hasLength(returned.toSet().length));
          final authorized = <String>{};
          for (final MapEntry(key: action, value: decides)
              in permissionAuthorities.entries) {
            if (await decides(user)) authorized.add(action);
          }
          // The fixture must exercise both outcomes of the author-only actions.
          expect(
            authorized.intersection({'edit', 'close'}),
            user == author ? {'edit', 'close'} : isEmpty,
          );
          for (final action in permissionAuthorities.keys) {
            expect(
              returned.contains(action),
              authorized.contains(action),
              reason: '$action for the $role',
            );
          }
          expect(
            returned.toSet().difference(permissionAuthorities.keys.toSet()),
            isEmpty,
            reason:
                'Each listed action needs its domain authority in the '
                'permissions vocabulary above',
          );
        }
      },
      skip: hasuraSkip,
    );

    test(
      'pages three links in UI order independently of media and other sections',
      () async {
        final access = await token(author);
        final firstImage = await image(0);
        final secondImage = await image(1);
        final ids = [for (var i = 1; i <= 3; i++) await child(i)];
        final expected = _visibleChildren(await view(author));
        expect(expected, orderedEquals(ids.reversed));
        Future<JsonObject> page({String? links, String? media}) => read(
          access,
          expand: _sections,
          page: {
            'links_limit': 1,
            'links_cursor': ?links,
            'media_limit': 1,
            'media_cursor': ?media,
          },
        );
        final first = await page();
        expect(_onlyId(first, 'media'), firstImage);
        final second = await page(links: _cursor(first));
        final last = await page(links: _cursor(second));
        expect([
          for (final p in [first, second, last]) _onlyId(p, 'links'),
        ], expected);
        expect(_page(last, 'links')['nextCursor'], isNull);
        for (final section in _sections.where((s) => s != 'links')) {
          expect(second[section], first[section], reason: section);
          expect(last[section], first[section], reason: section);
        }
        final moreMedia = await page(media: _cursor(first, 'media'));
        expect(_onlyId(moreMedia, 'media'), secondImage);
        expect(moreMedia['links'], first['links']);
      },
    );

    test(
      'replaying a link cursor stays stable across a newer insertion',
      () async {
        final access = await token(author);
        final oldest = await child(1);
        final middle = await child(2);
        final latest = await child(3);
        final first = await firstLinks(access);
        expect(_onlyId(first, 'links'), latest);
        Future<JsonObject> after(String cursor) => read(
          access,
          expand: ['links'],
          page: {'links_limit': 1, 'links_cursor': cursor},
        );
        final cursor = _cursor(first);
        final second = await after(cursor);
        expect(_onlyId(second, 'links'), middle);
        expect(await after(cursor), second);
        final inserted = await child(4);
        expect(_onlyId(await firstLinks(access), 'links'), inserted);
        expect(await after(cursor), second);
        final last = await after(_cursor(second));
        expect(_onlyId(last, 'links'), oldest);
        expect(_page(last, 'links')['nextCursor'], isNull);
      },
    );

    test(
      'rejects link cursors for another Request, principal or section',
      () async {
        final member = await admit();
        final access = await token(author);
        await child(1);
        await child(2);
        final cursor = _cursor(await firstLinks(access));
        final other = await people.createRequest(
          author,
          'Order new garden tools',
        );
        final peer = await token(member);
        // Each caller may read each target without the foreign cursor, so a
        // refusal below comes from the cursor, never from Request access.
        expect(
          _page(await read2(access, other, ['links']), 'links')['items'],
          isEmpty,
        );
        expect(_cursor(await firstLinks(peer)), isNotEmpty);
        expect(
          _page(await read(access, expand: ['media']), 'media')['items'],
          isEmpty,
        );
        for (final (label, refused) in [
          (
            'another Request',
            await call(
              access,
              id: other,
              expand: ['links'],
              page: {'links_cursor': cursor},
            ),
          ),
          (
            'another principal',
            await call(peer, expand: ['links'], page: {'links_cursor': cursor}),
          ),
          (
            'another section',
            await call(
              access,
              expand: ['media'],
              page: {'media_cursor': cursor},
            ),
          ),
        ]) {
          _invalid(refused);
          expect(refused.body, isNot(contains('"result"')), reason: label);
        }
      },
    );

    test('hidden children change neither items, counts nor cursors', () async {
      final viewer = await people.createUser('Garden observer');
      await forward(viewer);
      final access = await token(viewer);
      final oldest = await child(1, recipient: viewer);
      final newest = await child(3, recipient: viewer);
      final before = await read(access, expand: _sections);
      final first = await firstLinks(access);
      expect(_cursor(first), isNotEmpty);
      const title = 'Unannounced greenhouse location';
      final hidden = await child(2, title: title);
      expect(_visibleChildren(await view(author)), [newest, hidden, oldest]);
      expect(_visibleChildren(await view(viewer)), [newest, oldest]);
      final after = await read(access, expand: _sections);
      expect(
        jsonRows(_page(after, 'links')['items']).map((item) => item['id']),
        [newest, oldest],
      );
      expect(after, before);
      expect(await firstLinks(access), first);
      expect(jsonEncode(after), isNot(contains(hidden)));
      expect(jsonEncode(after), isNot(contains(title)));
    });

    test(
      'hidden and missing Requests have the same refusal as Request details',
      () async {
        final stranger = await people.createUser('Unrelated reader');
        final access = await token(stranger);
        final missing = const Uuid().v4();
        final unavailable = _invalid(
          await callPeopleReadTool(
            harness,
            access,
            'tentura_request_get',
            {'request_id': request},
          ),
        );
        expect(_invalid(await call(access, expand: _sections)), unavailable);
        expect(
          _invalid(await call(access, id: missing, expand: _sections)),
          unavailable,
        );
      },
    );

    test('a block hides the Request even from an admitted helper', () async {
      final member = await admit();
      final access = await token(member);
      expect((await read(access))['id'], request);
      await TrustPeoplePgFixture(harness, author).seedBlock(member);
      expect(await fetchById(member), isNull);
      final unavailable = _invalid(
        await callPeopleReadTool(harness, access, 'tentura_request_get', {
          'request_id': request,
        }),
      );
      expect(_invalid(await call(access, expand: _sections)), unavailable);
    }, skip: hasuraSkip);

    test('revoking a share denies both fresh and resumed reads', () async {
      final viewer = await people.createUser('Recipient of a personal share');
      await forward(viewer);
      await child(1, recipient: viewer);
      await child(2, recipient: viewer);
      final access = await token(viewer);
      final cursor = _cursor(await firstLinks(access));
      expect(
        await getIt<ForwardCase>().cancelRequestShare(
          beaconId: request,
          senderId: author,
          recipientId: viewer,
        ),
        isTrue,
      );
      expect(await fetchById(viewer), isNull);
      final unavailable = _invalid(
        await callPeopleReadTool(
          harness,
          access,
          'tentura_request_get',
          {'request_id': request},
        ),
      );
      expect(_invalid(await call(access)), unavailable);
      expect(
        _invalid(
          await call(access, expand: _sections, page: {'links_cursor': cursor}),
        ),
        unavailable,
      );
    }, skip: hasuraSkip);

    test(
      'full expansion uses the same SQL count for one and twenty links',
      () async {
        final access = await token(author);
        await child(1);
        final counter = QueryCounter();
        // Repositories on the same main pool share the current scoped executor.
        // Keep fixture writes and first-use initialization outside each sample.
        final db = TenturaDb.scoped(
          getIt<MainDbPool>(),
          scopeInterceptor: () => counter,
        );
        addTearDown(db.close);
        Future<JsonObject> full() =>
            read(access, expand: _sections, page: {'links_limit': 20});
        Future<int> measure(int expected) async {
          counter.reset();
          final output = await db.withConnectionScope(full);
          final statements = counter.count;
          expect(output.keys, unorderedEquals([..._core, ..._sections]));
          expect(_page(output, 'links')['items'], hasLength(expected));
          expect(statements, greaterThan(0), reason: 'Must observe real SQL');
          return statements;
        }

        await full();
        final one = await measure(1);
        for (var i = 2; i <= 20; i++) {
          await child(i);
        }
        expect(await measure(20), one);
      },
    );
  });
});

// The HTTP dispatcher collapses every tool FormatException ('Invalid cursor',
// 'Request is unavailable') to Invalid params, so the message text is not
// observable over HTTP. Unknown tool also uses -32602 but has a different
// message; checking just the code would let an absent tool pass.
JsonObject _invalid(http.Response response) {
  expectMcpError(response, -32602);
  final error =
      (jsonDecode(response.body) as JsonObject)['error']! as JsonObject;
  expect(error, {'code': -32602, 'message': 'Invalid params'});
  return error;
}

DateTime _instant(Object? value) {
  expect(value, isA<String>());
  final time = DateTime.parse(value! as String);
  expect(time.isUtc, isTrue);
  return time;
}

JsonObject _page(JsonObject output, String section) {
  final page = output[section]! as JsonObject;
  expect(page['items'], isA<List<Object?>>());
  expect(page, contains('nextCursor'));
  return page;
}

String _onlyId(JsonObject output, String section) =>
    jsonRows(_page(output, section)['items']).single['id']! as String;

String _cursor(JsonObject output, [String section = 'links']) {
  final cursor = _page(output, section)['nextCursor'];
  expect(cursor, allOf(isA<String>(), isNotEmpty));
  return cursor! as String;
}

List<Object?> _visibleChildren(JsonObject view) => jsonRows(
  (view['children']! as JsonObject)['summaries'],
).map((item) => item['id']).toList();

Future<JsonObject> _graphQl(
  McpPgFixture harness,
  String viewer,
  String id,
) async {
  final jwt = getIt<AuthCase>().issueAccessToken(viewer).rawToken;
  final oauth = harness.oauth;
  final response = await oauth.api(
    Request(
      'POST',
      Uri.parse(oauth.origin).resolve('/api/v2/graphql'),
      headers: {
        'content-type': 'application/json',
        'authorization': 'Bearer $jwt',
      },
      body: jsonEncode({
        'query': r'''
query RequestStateChildren($id: String!) {
  children: beaconChildren(parentBeaconId: $id, group: "active", first: 20) {
    summaries { id: beaconId }
  }
}
''',
        'variables': {'id': id},
      }),
    ),
  );
  final body = await response.readAsString();
  expect(response.statusCode, 200, reason: body);
  final decoded = jsonDecode(body) as JsonObject;
  expect(decoded, isNot(contains('errors')), reason: body);
  return decoded['data']! as JsonObject;
}

/// BeaconFetchById's beacon_by_pk with the BeaconModel scalar fields this
/// read mirrors (client: features/beacon/data/gql/beacon_fetch_by_id.graphql).
Future<JsonObject?> _beaconFetchById(
  IsolatedHasuraSession hasura,
  String jwt,
  String id,
) async {
  final response = await http.post(
    Uri.parse('${hasura.baseUrl}/v1/graphql'),
    headers: {
      'content-type': 'application/json',
      'authorization': 'Bearer $jwt',
    },
    body: jsonEncode({
      'query': r'''
query BeaconFetchById($id: String!) {
  beacon_by_pk(id: $id) {
    id status status_changed_at created_at updated_at start_at end_at
    deadline_date access_level access_reasons viewer_can_forward
  }
}
''',
      'variables': {'id': id},
    }),
  );
  final body = jsonDecode(response.body) as JsonObject;
  expect(body, isNot(contains('errors')), reason: response.body);
  return (body['data']! as JsonObject)['beacon_by_pk'] as JsonObject?;
}

final class _NoUsers implements UserRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _NoInvitations implements InvitationRepositoryPort {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void _expectBoundedExpansions(JsonObject fields) {
  final expand = fields['expand']! as JsonObject;
  expect(expand['type'], 'array');
  const paged = [..._paged, 'activity'];
  expect(
    expand['items'],
    containsPair(
      'enum',
      unorderedEquals([...paged, 'timing', 'permissions']),
    ),
  );
  for (final section in paged) {
    expect(fields['${section}_cursor'], containsPair('type', 'string'));
    expect(
      fields['${section}_limit'],
      allOf(
        containsPair('type', 'integer'),
        containsPair('minimum', 1),
        containsPair('maximum', 100),
      ),
      reason: section,
    );
  }
}

void registerActivityDiscovery(McpPgFixture Function() fixture) {
  test(
    'discovery offers activity alongside every existing state expansion',
    () async {
      final api = fixture();
      final token = (await api.issue(scopes: ['tentura.read'])).access;
      final tools = listedMcpTools(await listMcpTools(api.probe, token));
      final state = tools.singleWhere((t) => t['name'] == _tool);
      final fields =
          (state['inputSchema']! as JsonObject)['properties']! as JsonObject;
      _expectBoundedExpansions(fields);
      expect(
        (state['outputSchema']! as JsonObject)['properties'],
        contains('activity'),
      );
    },
  );
}
