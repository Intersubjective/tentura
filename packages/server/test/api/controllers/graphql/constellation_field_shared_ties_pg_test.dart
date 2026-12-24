@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Request;
import 'package:test/test.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura_server/api/controllers/graphql/input/_input_types.dart'
    show kGlobalInputQueryJwt;
import 'package:tentura_server/api/controllers/graphql_controller.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/entity/jwt_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/session_database_di_harness.dart';

const _viewer = 'Ufieldtie0001';
const _author = 'Ufieldtie0002';
const _peer = 'Ufieldtie0003';
const _otherOwner = 'Ufieldtie0004';
const _secondAuthor = 'Ufieldtie0005';
const _known = 'know_each_other';
const _vouches = 'from_vouches_to';

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_CONSTELLATION_FIELD_SHARED_TIES_TEST_DB',
    defaultNamePrefix: 'tentura_test_field_shared_ties',
  );
  final skip = await pgSkipReason(target);

  group('Suggested ties shared on the Field', () {
    late _FieldFixture fixture;

    setUpAll(() async {
      final previousWarning =
          driftRuntimeOptions.dontWarnAboutMultipleDatabases;
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      addTearDown(() {
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = previousWarning;
      });
      final session = await setUpDisposablePgWriter(target: target);
      addTearDown(() => tearDownDisposablePgWriter(session: session));
      addTearDown(() async {
        getIt.skipDoubleRegistration = false;
        await getIt.reset();
      });

      const origin = 'http://127.0.0.1:2080';
      final db = target.databaseEnv;
      final env = Env(
        environment: Environment.dev,
        serverUri: Uri.parse(origin),
        publicOrigin: origin,
        publicKey: Env.kJwtPublicKey,
        privateKey: Env.kJwtPrivateKey,
        pgHost: db.pgHost,
        pgPort: db.pgPort,
        pgDatabase: db.pgDatabase,
        pgUsername: db.pgUsername,
        pgPassword: db.pgPassword,
        maxConnectionCount: 1,
        workersCount: 1,
        printEnv: false,
        isDebugModeOn: false,
      );
      await configureSessionDatabaseTestGraph(env);
      fixture = _FieldFixture(session.writer, GraphqlController(env));
    });

    setUp(() => fixture.reset());

    test(
      'Field peer automatic tags belong only to the requesting viewer',
      () async {
        await fixture._writer.execute(
          Sql.named('''
INSERT INTO public.vote_user (subject, object, amount, created_at, updated_at)
VALUES (@viewer, @peer, 1, now(), now()), (@peer, @viewer, 1, now(), now())
'''),
          parameters: {'viewer': _viewer, 'peer': _peer},
        );
        // Both viewers can see the same profile. Only one trusts it. Seed the
        // visibility cache after voting, since a vote advances its generation.
        await fixture.cacheVisiblePeers(_peer, [_viewer, _otherOwner]);
        Future<Object?> kindsFor(String viewer) async {
          await fixture.cacheVisiblePeers(viewer, [_peer]);
          final data = await fixture._graphql(viewer, '''
query FieldPeerTags {
  constellationField(projection: FULL) { peers { id autoTagKinds } }
}
''');
          final field = data['constellationField']! as Map<String, Object?>;
          final peers = (field['peers']! as List).cast<Map<String, Object?>>();
          return peers.singleWhere((p) => p['id'] == _peer)['autoTagKinds'];
        }

        final mutual = await kindsFor(_viewer);
        final unrelated = await kindsFor(_otherOwner);
        expect(mutual, [0, 1, 2]);
        expect(unrelated, <int>[]);
      },
    );

    group('Reporting and hiding shared Field entries', () {
      test(
        'a visible shared entry and existing complaint targets can be reported',
        () async {
          final entry = await fixture.addEntry(_author);
          final field = await fixture.field([_author]);
          expect(field['foreignPhantoms'], _hasId(entry));

          const reportType = ComplaintType.violatesPlatformRules;
          final legacyComplaints = [
            (generateId('B'), reportType, _complaintDetails),
            (_author, reportType, _complaintDetails),
            (_viewer, ComplaintType.accountDeletionRequest, 'x'),
          ];
          for (final (id, type, details) in legacyComplaints) {
            expect(
              await fixture.report(id, type: type, details: details),
              {
                'data': {'complaintCreate': true},
              },
            );
          }

          final shortDetails = await fixture.report(
            generateId('B'),
            details: 'x',
          );
          expect(shortDetails['errors'], [
            containsPair('extensions', containsPair('path', 'details')),
          ]);
          for (final malformed in [
            'B123456789ab',
            'PH123456789abcd',
            'PH123456789abz',
          ]) {
            final invalid = await fixture.report(malformed);
            expect((invalid['data'] as Map?)?['complaintCreate'], isNull);
            expect(
              invalid['errors'],
              contains(
                anyOf(
                  // GraphQL input validation or the public wrong-id response.
                  containsPair(
                    'message',
                    matches(
                      RegExp(
                        r'(coercion|invalid|argument|variable).*\bid\b',
                        caseSensitive: false,
                      ),
                    ),
                  ),
                  _hasErrorCode(const IdWrongException().code.codeNumber),
                ),
              ),
              reason: 'Invalid complaint target $malformed',
            );
          }
          final existing = [
            for (final (id, type, details) in legacyComplaints)
              [id, _viewer, type.index, _complaintEmail, details],
          ];
          expect(await fixture.complaints(), unorderedEquals(existing));

          expect(await fixture.report(entry), {
            'data': {'complaintCreate': true},
          });
          expect(
            await fixture.complaints(),
            unorderedEquals([
              ...existing,
              [
                entry,
                _viewer,
                reportType.index,
                _complaintEmail,
                _complaintDetails,
              ],
            ]),
          );
        },
      );

      for (final scenario in [
        'owner outside my Field',
        'owner blocks me',
        'missing entry',
      ]) {
        test('reporting a shared entry is not-found with $scenario', () async {
          final exists = scenario != 'missing entry';
          final entry = exists
              ? await fixture.addEntry(_author)
              : generateId('PH');
          if (scenario == 'owner blocks me') {
            final before = await fixture.field([_author]);
            expect(before['foreignPhantoms'], _hasId(entry));
            await fixture.block(_author, _viewer);
          }
          final field = await fixture.field(
            scenario == 'owner outside my Field' ? [] : [_author],
          );
          expect(field['foreignPhantoms'], isNot(_hasId(entry)));

          final result = await fixture.report(entry);
          expect(await fixture.complaints(), isEmpty);
          expect((result['data'] as Map?)?['complaintCreate'], isNull);
          expect(result['errors'], [
            _hasErrorCode(const IdNotFoundException().code.codeNumber),
          ]);
        });
      }

      test(
        'hiding a shared entry removes it and its ties only from my Field',
        () async {
          final entry = await fixture.addEntry(_author);
          final tie = await fixture.suggest(entry, _peer);
          const visiblePeers = [_author, _peer];
          final before = await fixture.field(visiblePeers);
          expect(before['foreignPhantoms'], _hasId(entry));
          expect(before['ties'], [tie]);
          expect(
            (await fixture.field(
              visiblePeers,
              viewer: _otherOwner,
            ))['foreignPhantoms'],
            _hasId(entry),
          );
          expect(
            (await fixture.field([_peer], viewer: _author))['phantoms'],
            _hasId(entry),
          );

          expect(await fixture.hideSharedEntry(entry), {
            'data': {'phantomHide': true},
          });
          expect(await fixture.viewerHides(), [
            [_viewer, entry],
          ]);

          final mine = await fixture.field(visiblePeers);
          final theirs = await fixture.field(visiblePeers, viewer: _otherOwner);
          final owners = await fixture.field([_peer], viewer: _author);
          expect(mine['foreignPhantoms'], isNot(_hasId(entry)));
          expect(mine['ties'], isEmpty);
          expect(theirs['foreignPhantoms'], _hasId(entry));
          expect(theirs['ties'], [tie]);
          expect(owners['phantoms'], _hasId(entry));
          expect(owners['ties'], [tie]);
        },
      );

      test('unhiding a shared entry brings it back to my Field', () async {
        final entry = await fixture.addEntry(_author);
        final before = await fixture.field([_author]);
        expect(before['foreignPhantoms'], _hasId(entry));

        expect(await fixture.hideSharedEntry(entry), {
          'data': {'phantomHide': true},
        });
        expect(await fixture.viewerHides(), [
          [_viewer, entry],
        ]);
        final hidden = await fixture.field([_author]);
        expect(hidden['foreignPhantoms'], isNot(_hasId(entry)));

        expect(await fixture.unhideSharedEntry(entry), {
          'data': {'phantomUnhide': true},
        });
        expect(await fixture.viewerHides(), isEmpty);
        final restored = await fixture.field([_author]);
        expect(restored['foreignPhantoms'], _hasId(entry));
      });
    });

    group('Unhiding shared Field entries', () {
      test('clears my hide even after the author blocks me', () async {
        final entry = await fixture.addEntry(_author);
        final before = await fixture.field([_author]);
        expect(before['foreignPhantoms'], _hasId(entry));
        expect(await fixture.hideSharedEntry(entry), {
          'data': {'phantomHide': true},
        });
        expect(await fixture.viewerHides(), [
          [_viewer, entry],
        ]);

        await fixture.block(_author, _viewer);
        final blocked = await fixture.field([_author]);
        expect(blocked['peers'], isNot(_hasId(_author)));
        expect(blocked['foreignPhantoms'], isNot(_hasId(entry)));

        expect(await fixture.unhideSharedEntry(entry), {
          'data': {'phantomUnhide': true},
        });
        expect(await fixture.viewerHides(), isEmpty);
      });

      test('requires a personal hide for the requested entry', () async {
        final hidden = await fixture.addEntry(_author);
        final visible = await fixture.addEntry(_author);
        final own = await fixture.addEntry(_viewer);
        final missing = generateId('PH');
        final before = await fixture.field([_author]);
        expect(before['foreignPhantoms'], _hasId(hidden));
        expect(before['foreignPhantoms'], _hasId(visible));
        expect(before['phantoms'], _hasId(own));
        expect(await fixture.hideSharedEntry(hidden), {
          'data': {'phantomHide': true},
        });
        final hideRows = [
          [_viewer, hidden],
        ];
        expect(await fixture.viewerHides(), hideRows);
        final otherField = await fixture.field([_author], viewer: _otherOwner);
        expect(otherField['foreignPhantoms'], _hasId(hidden));

        final responses = <String, Map<String, Object?>>{};
        for (final (label, id, caller) in [
          ('visible foreign entry', visible, _viewer),
          ('unknown id', missing, _viewer),
          ('own entry', own, _viewer),
          ('entry hidden only by another viewer', hidden, _otherOwner),
        ]) {
          responses[label] = await fixture.unhideSharedEntry(
            id,
            viewer: caller,
          );
          expect(await fixture.viewerHides(), hideRows, reason: label);
        }
        final after = await fixture.field([_author]);
        expect(after['foreignPhantoms'], isNot(_hasId(hidden)));
        expect(after['foreignPhantoms'], _hasId(visible));
        expect(responses, {
          for (final label in responses.keys) label: _unhideNotFound,
        });
      });

      test('restores a hidden entry to my Field only once', () async {
        final entry = await fixture.addEntry(_author);
        final before = await fixture.field([_author]);
        expect(before['foreignPhantoms'], _hasId(entry));
        expect(await fixture.hideSharedEntry(entry), {
          'data': {'phantomHide': true},
        });
        expect(await fixture.viewerHides(), [
          [_viewer, entry],
        ]);
        final hidden = await fixture.field([_author]);
        expect(hidden['foreignPhantoms'], isNot(_hasId(entry)));

        expect(await fixture.unhideSharedEntry(entry), {
          'data': {'phantomUnhide': true},
        });
        expect(await fixture.viewerHides(), isEmpty);
        final restored = await fixture.field([_author]);
        expect(restored['foreignPhantoms'], _hasId(entry));

        expect(await fixture.unhideSharedEntry(entry), _unhideNotFound);
        expect(await fixture.viewerHides(), isEmpty);
      });
    });

    test('returns a visible author’s tie between people on my Field', () async {
      final entry = await fixture.addEntry(_author);
      final tie = await fixture.suggest(entry, _peer, kind: _vouches);

      final field = await fixture.field([_author, _peer]);

      expect(field['peers'], _hasId(_author));
      expect(field['peers'], _hasId(_peer));
      expect(field['foreignPhantoms'], _hasId(entry));
      expect(field['ties'], [tie]);
    });

    test('drops a tie when its author leaves my visible set', () async {
      final entry = await fixture.addEntry(_author);
      final tie = await fixture.suggest(entry, _peer);
      final withAuthor = await fixture.field([_author, _peer]);
      final withoutAuthor = await fixture.field([_peer]);
      final authorField = await fixture.field([
        _viewer,
        _peer,
      ], viewer: _author);

      expect(withoutAuthor['peers'], _hasId(_peer));
      expect(withoutAuthor['peers'], isNot(_hasId(_author)));
      expect(authorField['ties'], [tie]);
      expect(
        [withAuthor['ties'], withoutAuthor['ties']],
        [
          [tie],
          isEmpty,
        ],
      );
    });

    test('drops a tie when its registered endpoint leaves my Field', () async {
      final entry = await fixture.addEntry(_author);
      final tie = await fixture.suggest(entry, _peer);
      final withPeer = await fixture.field([_author, _peer]);
      final withoutPeer = await fixture.field([_author]);

      expect(withoutPeer['peers'], _hasId(_author));
      expect(withoutPeer['peers'], isNot(_hasId(_peer)));
      expect(withoutPeer['foreignPhantoms'], _hasId(entry));
      expect(
        [withPeer['ties'], withoutPeer['ties']],
        [
          [tie],
          isEmpty,
        ],
      );
    });

    test('drops a tie when its destination’s owner leaves my Field', () async {
      final source = await fixture.addEntry(_author);
      final destination = await fixture.addEntry(_otherOwner);
      final tie = await fixture.suggest(source, destination);
      final withOwner = await fixture.field([_author, _otherOwner]);
      final withoutOwner = await fixture.field([_author]);

      expect(withOwner['foreignPhantoms'], _hasId(destination));
      expect(withoutOwner['peers'], _hasId(_author));
      expect(withoutOwner['foreignPhantoms'], _hasId(source));
      expect(withoutOwner['foreignPhantoms'], isNot(_hasId(destination)));
      expect(
        [withOwner['ties'], withoutOwner['ties']],
        [
          [tie],
          isEmpty,
        ],
      );
    });

    for (final (label, blocker, blocked) in [
      ('I block the author', _viewer, _author),
      ('the author blocks me', _author, _viewer),
    ]) {
      test('drops all of an author’s ties when $label', () async {
        final entry = await fixture.addEntry(_author);
        final first = await fixture.suggest(entry, _peer);
        final second = await fixture.suggest(_author, entry, kind: _vouches);
        const visiblePeers = [_author, _peer];
        final before = await fixture.field(visiblePeers);
        await fixture.block(blocker, blocked);
        final after = await fixture.field(visiblePeers);

        expect(after['peers'], _hasId(_peer));
        expect(after['peers'], isNot(_hasId(_author)));
        expect(
          [before['ties'], after['ties']],
          [
            unorderedEquals([first, second]),
            isEmpty,
          ],
        );
      });
    }

    for (final (label, blocker, blocked) in [
      ('I block a tied person', _viewer, _peer),
      ('a tied person blocks me', _peer, _viewer),
    ]) {
      test('keeps the author’s other ties when $label', () async {
        final entry = await fixture.addEntry(_author);
        final removed = await fixture.suggest(entry, _peer);
        final kept = await fixture.suggest(_author, entry, kind: _vouches);
        const visiblePeers = [_author, _peer];
        final before = await fixture.field(visiblePeers);
        await fixture.block(blocker, blocked);
        final after = await fixture.field(visiblePeers);

        expect(before['peers'], _hasId(_peer));
        expect(after['peers'], _hasId(_author));
        expect(after['peers'], isNot(_hasId(_peer)));
        expect(after['foreignPhantoms'], _hasId(entry));
        expect(
          [before['ties'], after['ties']],
          [
            unorderedEquals([removed, kept]),
            [kept],
          ],
        );
      });
    }

    test(
      'a personal hide removes ties touching that entry only for me',
      () async {
        final hidden = await fixture.addEntry(_author);
        final other = await fixture.addEntry(_author);
        final fromHidden = await fixture.suggest(hidden, _peer);
        final toHidden = await fixture.suggest(other, hidden);
        final kept = await fixture.suggest(other, _peer, kind: _vouches);
        const visiblePeers = [_author, _peer];
        const authorPeers = [_viewer, _peer];
        final before = await fixture.field(visiblePeers);
        final authorBefore = await fixture.field(authorPeers, viewer: _author);
        await fixture.hideEntry(hidden);
        final after = await fixture.field(visiblePeers);
        final authorAfter = await fixture.field(authorPeers, viewer: _author);

        expect(before['foreignPhantoms'], _hasId(hidden));
        expect(after['foreignPhantoms'], isNot(_hasId(hidden)));
        expect(after['foreignPhantoms'], _hasId(other));
        final allTies = unorderedEquals([fromHidden, toHidden, kept]);
        expect(authorBefore['ties'], allTies);
        expect(authorAfter['ties'], allTies);
        expect(
          [before['ties'], after['ties']],
          [
            allTies,
            [kept],
          ],
        );
      },
    );

    test(
      'returns a linked endpoint only while its account is on my Field',
      () async {
        final source = await fixture.addEntry(_author);
        final destination = await fixture.addEntry(_author);
        final tie = await fixture.suggest(source, destination, kind: _vouches);
        final before = await fixture.field([_author, _peer]);
        await fixture.linkAndConfirm(source, _peer);
        final withAccount = await fixture.field([_author, _peer]);
        final withoutAccount = await fixture.field([_author]);
        final resolved = {...tie, 'fromId': _peer};

        expect(withAccount['peers'], _hasId(_peer));
        expect(withAccount['foreignPhantoms'], isNot(_hasId(source)));
        expect(withAccount['foreignPhantoms'], _hasId(destination));
        expect(withoutAccount['peers'], isNot(_hasId(_peer)));
        expect(withoutAccount['foreignPhantoms'], _hasId(destination));
        expect(
          [before['ties'], withAccount['ties'], withoutAccount['ties']],
          [
            [tie],
            [resolved],
            isEmpty,
          ],
        );
      },
    );

    test('keeps a visible author’s tie when an endpoint links to me', () async {
      final source = await fixture.addEntry(_author);
      final destination = await fixture.addEntry(_author);
      final tie = await fixture.suggest(source, destination, kind: _vouches);
      await fixture.linkAndConfirm(source, _viewer);

      final field = await fixture.field([_author]);

      expect(field['foreignPhantoms'], isNot(_hasId(source)));
      expect(field['foreignPhantoms'], _hasId(destination));
      expect(field['ties'], [
        {...tie, 'fromId': _viewer},
      ]);
    });

    test(
      'counts only permitted authors’ ties for the same resolved pair',
      () async {
        final firstSource = await fixture.addEntry(_author);
        final secondSource = await fixture.addEntry(_secondAuthor);
        final destination = await fixture.addEntry(_viewer);
        final first = await fixture.suggest(firstSource, destination);
        final second = await fixture.suggest(
          secondSource,
          destination,
          author: _secondAuthor,
        );
        // Each author ties from their own entry. Linking both entries gives the
        // ties the same endpoints while keeping the viewer’s entry active.
        await fixture.linkAndConfirm(firstSource, _peer);
        await fixture.linkAndConfirm(
          secondSource,
          _peer,
          author: _secondAuthor,
        );
        final firstResolved = {...first, 'fromId': _peer};
        final secondResolved = {...second, 'fromId': _peer};

        const visiblePeers = [_author, _secondAuthor, _peer];
        await fixture.block(_viewer, _secondAuthor);
        final blocked = await fixture.field(visiblePeers);
        final neitherAuthor = await fixture.field([_secondAuthor, _peer]);
        await fixture.unblock(_viewer, _secondAuthor);
        final unblocked = await fixture.field(visiblePeers);
        final onlySecondAuthor = await fixture.field([_secondAuthor, _peer]);

        for (final field in [
          blocked,
          neitherAuthor,
          unblocked,
          onlySecondAuthor,
        ]) {
          expect(field['peers'], _hasId(_peer));
          expect(field['phantoms'], _hasId(destination));
        }
        expect(unblocked['peers'], _hasId(_secondAuthor));
        // Isolate the second author's contribution after unblocking, even if
        // the Field groups tied pairs when both authors are visible.
        expect(
          {
            'second author blocked': blocked['ties'],
            'first author also out of view': neitherAuthor['ties'],
            'both authors visible': unblocked['ties'],
            'only second author visible after unblock':
                onlySecondAuthor['ties'],
          },
          {
            'second author blocked': [firstResolved],
            'first author also out of view': isEmpty,
            'both authors visible': anyOf(
              equals([firstResolved]),
              equals([secondResolved]),
              unorderedEquals([firstResolved, secondResolved]),
            ),
            'only second author visible after unblock': [secondResolved],
          },
        );
      },
    );

    test('returns a visible author’s tie whose destination is me', () async {
      final entry = await fixture.addEntry(_author);
      final tie = await fixture.suggest(entry, _viewer);

      final field = await fixture.field([_author]);

      expect(field['foreignPhantoms'], _hasId(entry));
      expect(field['ties'], [tie]);
    });

    test(
      'adding shared ties preserves my ties and their resolved ends',
      () async {
        final own = await fixture.addEntry(_viewer);
        final linked = await fixture.addEntry(_viewer);
        final fromMe = await fixture.suggest(_viewer, own, author: _viewer);
        final fromOwnEntry = await fixture.suggest(
          own,
          linked,
          author: _viewer,
          kind: _vouches,
        );
        const visiblePeers = [_author, _peer];
        await fixture.cacheVisiblePeers(_viewer, visiblePeers);
        await fixture.linkAndConfirm(linked, _peer, author: _viewer);
        final resolved = {...fromOwnEntry, 'toId': _peer};
        final before = await fixture.field(visiblePeers);
        expect(before['ties'], unorderedEquals([fromMe, resolved]));

        final foreign = await fixture.addEntry(_author);
        final shared = await fixture.suggest(foreign, _peer);
        final after = await fixture.field(visiblePeers);

        expect(after['ties'], unorderedEquals([fromMe, resolved, shared]));
      },
    );
  }, skip: skip);
}

Matcher _hasId(String id) => contains(containsPair('id', id));

Matcher _hasErrorCode(int code) =>
    containsPair('extensions', containsPair('code', '$code'));

final _unhideNotFound = allOf(
  isA<Map<String, Object?>>().having(
    (payload) => (payload['data'] as Map?)?['phantomUnhide'],
    'phantomUnhide data',
    isNull,
  ),
  containsPair('errors', [
    _hasErrorCode(const IdNotFoundException().code.codeNumber),
  ]),
);

final _complaintDetails = 'x' * kComplaintDetailsMinLength;
const _complaintEmail = 'reporter@example.com';

final class _FieldFixture {
  const _FieldFixture(this._writer, this._controller);

  final Connection _writer;
  final GraphqlController _controller;

  Future<void> reset() async {
    await _writer.execute(
      'TRUNCATE public."user", public.person_visible_set_cache CASCADE',
    );
    const accounts = [_viewer, _author, _peer, _otherOwner, _secondAuthor];
    for (final (index, id) in accounts.indexed) {
      await _writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
        parameters: {'id': id, 'key': pgTestPublicKey('field-ties', index + 1)},
      );
    }
    await cacheVisiblePeers(_author, [_viewer, _peer, _otherOwner]);
    await cacheVisiblePeers(_secondAuthor, [_viewer, _peer]);
  }

  // Use the real PostgreSQL visibility policy with deterministic MR inputs.
  Future<void> cacheVisiblePeers(String viewer, List<String> peers) =>
      _writer.execute(
        Sql.named('''
INSERT INTO public.person_visible_set_cache
  (viewer_id, ctx, mr_epoch, trust_gen, peer_ids)
VALUES (
  @viewer, '',
  coalesce((SELECT epoch FROM public.mr_publish_epoch WHERE id = true), 0),
  (SELECT generation FROM public.visibility_trust_generation WHERE id = true),
  @peers::text[]
)
ON CONFLICT (viewer_id, ctx) DO UPDATE
SET mr_epoch = EXCLUDED.mr_epoch,
    trust_gen = EXCLUDED.trust_gen,
    peer_ids = EXCLUDED.peer_ids
'''),
        parameters: {
          'viewer': viewer,
          'peers': TypedValue(Type.textArray, peers),
        },
      );

  Future<String> addEntry(String owner) async {
    final id = generateId('PH');
    await _writer.executeWithOwnerScopes(
      [owner],
      Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @owner, 'Acquaintance')
'''),
      parameters: {'id': id, 'owner': owner},
    );
    return id;
  }

  Future<void> block(String blocker, String blocked) => _writer.execute(
    Sql.named('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocker)
'''),
    parameters: {'blocker': blocker, 'blocked': blocked},
  );

  Future<void> unblock(String blocker, String blocked) => _writer.execute(
    Sql.named('''
DELETE FROM public.user_block
WHERE blocker_id = @blocker AND blocked_id = @blocked
'''),
    parameters: {'blocker': blocker, 'blocked': blocked},
  );

  Future<void> hideEntry(String id) => _writer.executeWithOwnerScopes(
    [_viewer],
    Sql.named('''
INSERT INTO public.phantom_viewer_hide (viewer_id, phantom_id)
VALUES (@viewer, @id)
'''),
    parameters: {'viewer': _viewer, 'id': id},
  );

  Future<Map<String, Object?>> report(
    String id, {
    ComplaintType type = ComplaintType.violatesPlatformRules,
    String? details,
  }) => _payload(
    _viewer,
    r'''
mutation Report($id: String!, $type: String!, $email: String!, $details: String!) {
  complaintCreate(id: $id, type: $type, email: $email, details: $details)
}
''',
    {
      'id': id,
      'type': type.name,
      'email': _complaintEmail,
      'details': details ?? _complaintDetails,
    },
  );

  Future<Result> complaints() => _writer.execute(
    'SELECT id, user_id, type, email, details FROM public.complaint',
  );

  Future<Map<String, Object?>> hideSharedEntry(String id) => _payload(
    _viewer,
    r'mutation Hide($id: String!) { phantomHide(id: $id) }',
    {'id': id},
  );

  Future<Map<String, Object?>> unhideSharedEntry(
    String id, {
    String viewer = _viewer,
  }) => _payload(
    viewer,
    r'mutation Unhide($id: String!) { phantomUnhide(id: $id) }',
    {'id': id},
  );

  Future<Result> viewerHides() => _writer.executeWithOwnerScopes(
    [_viewer],
    'SELECT viewer_id, phantom_id FROM public.phantom_viewer_hide',
  );

  Future<Map<String, Object?>> field(
    List<String> peers, {
    String viewer = _viewer,
  }) async {
    await cacheVisiblePeers(viewer, peers);
    final data = await _graphql(viewer, '''
query ConstellationFieldFetch {
  constellationField(projection: FULL) {
    peers { id }
    phantoms { id }
    foreignPhantoms { id }
    ties { id fromId toId kind }
  }
}
''');
    return data['constellationField']! as Map<String, Object?>;
  }

  Future<Map<String, Object?>> suggest(
    String from,
    String to, {
    String kind = _known,
    String author = _author,
  }) async {
    final data = await _graphql(
      author,
      r'mutation Suggest($from: String!, $to: String!, $kind: String!) {'
      r' phantomTieCreate(fromId: $from, toId: $to, kind: $kind) }',
      {'from': from, 'to': to, 'kind': kind},
    );
    final id = data['phantomTieCreate'];
    expect(id, allOf(isA<String>(), isNotEmpty));
    return {'id': id, 'fromId': from, 'toId': to, 'kind': kind};
  }

  Future<void> linkAndConfirm(
    String entry,
    String account, {
    String author = _author,
  }) async {
    final linked = await _graphql(
      author,
      r'mutation Link($entry: String!, $account: String!) {'
      r' phantomLink(phantomId: $entry, userId: $account) }',
      {'entry': entry, 'account': account},
    );
    expect(linked['phantomLink'], isTrue);
    final pending = await _graphql(account, '{ phantomLinkProposals { id } }');
    final proposals = pending['phantomLinkProposals']! as List<Object?>;
    expect(proposals, hasLength(1));
    final proposal = proposals.single! as Map<String, Object?>;
    final answered = await _graphql(
      account,
      r'mutation Confirm($id: String!) {'
      r' phantomLinkProposalAnswer(id: $id, confirm: true) }',
      {'id': proposal['id']},
    );
    expect(answered['phantomLinkProposalAnswer'], isTrue);
  }

  Future<Map<String, Object?>> _graphql(
    String viewer,
    String query, [
    Map<String, Object?> variables = const {},
  ]) async {
    final payload = await _payload(viewer, query, variables);
    expect(payload['errors'], isNull, reason: jsonEncode(payload));
    return payload['data']! as Map<String, Object?>;
  }

  Future<Map<String, Object?>> _payload(
    String viewer,
    String query, [
    Map<String, Object?> variables = const {},
  ]) async {
    final response = await _controller.handler(
      Request(
        'POST',
        Uri.parse('http://localhost/api/v2/graphql'),
        headers: {'content-type': 'application/json'},
        context: {kGlobalInputQueryJwt: JwtEntity(sub: viewer)},
        body: jsonEncode({'query': query, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }
}
