@Tags(['pg'])
library;

import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:injectable/injectable.dart' show Environment;
import 'package:postgres/postgres.dart';
import 'package:shelf_plus/shelf_plus.dart' show Handler, Request;
import 'package:test/test.dart';

import 'package:tentura_server/api/root_router.dart';
import 'package:tentura_server/app/di.dart';
import 'package:tentura_server/domain/port/owner_graph_transaction_port.dart';
import 'package:tentura_server/domain/use_case/auth_case.dart';
import 'package:tentura_server/domain/use_case/phantom_merge_case.dart';
import 'package:tentura_server/env.dart';
import 'package:tentura_server/utils/id.dart';

import '../../../support/disposable_pg_target.dart';
import '../../../support/link_proposal_confirm.dart';
import '../../../support/owner_graph_contention.dart';
import '../../../support/pg_test_public_keys.dart';
import '../../../support/pg_wait.dart';
import '../../../support/session_database_di_harness.dart';

const _author = 'U71e000000001';
const _peer = 'U71e000000002';
const _outsider = 'U71e000000003';
const _ownEntry = 'PH71e000000001';
const _otherOwnEntry = 'PH71e000000002';
const _peerEntry = 'PH71e000000003';
const _outsiderEntry = 'PH71e000000004';
const _knowEachOther = 'know_each_other';
const _fromVouchesTo = 'from_vouches_to';
const _toVouchesFrom = 'to_vouches_from';
const _origin = 'http://127.0.0.1:2080';
const _tieWriteGate = 78103481;
const _mergeWriteGate = 78103482;

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_SUGGESTED_TIES_TEST_DB',
    defaultNamePrefix: 'tentura_test_suggested_ties',
  );
  final skip = await pgSkipReason(target);

  group('Private suggested ties through V2 GraphQL', () {
    late _TieFixtures fixtures;
    late _TieApi api;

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
      fixtures = _TieFixtures(session.writer);
      final pg = target.databaseEnv;
      await configureSessionDatabaseTestGraph(
        Env(
          environment: Environment.dev,
          serverUri: Uri.parse(_origin),
          publicOrigin: _origin,
          publicKey: Env.kJwtPublicKey,
          privateKey: Env.kJwtPrivateKey,
          pgHost: pg.pgHost,
          pgPort: pg.pgPort,
          pgDatabase: pg.pgDatabase,
          pgUsername: pg.pgUsername,
          pgPassword: pg.pgPassword,
          workersCount: 1,
          printEnv: false,
          isDebugModeOn: false,
        ),
      );
      api = _TieApi((await getIt.getAsync<RootRouter>()).routeHandler());
    });

    setUp(() => fixtures.reset());

    group('Suggested ties in the Field snapshot', () {
      test(
        'visible authors share ties and an unconfirmed link changes none of '
        'them',
        () async {
          const p1 = _ownEntry;
          final p2 = generateId('PH');
          // P2 is a separate entry on A's Field. B can suggest a tie to it
          // because A is visible to B, while B is also visible to A.
          await fixtures.seedEntry(_author, p2);
          final ownId = await api.create(_author, p1);
          final foreignId = await api.create(
            _peer,
            p2,
            actor: _peer,
          );
          final linkTieId = await api.create(_peerEntry, p2, actor: _peer);
          final ownTie = _listedTie(ownId, _author, p1);
          final foreignTie = _listedTie(foreignId, _peer, p2);
          final linkTie = _listedTie(linkTieId, _peerEntry, p2);
          expect(
            await api.list(actor: _peer),
            unorderedEquals([foreignTie, linkTie]),
          );
          final field = _snapshotData(
            await api.fieldSnapshot(includeTies: false),
          );
          expect(field['peers'], contains(containsPair('id', _peer)));
          expect(
            field['phantoms'],
            allOf(
              contains(containsPair('id', p1)),
              contains(containsPair('id', p2)),
            ),
          );

          expect(
            _snapshotTies(await api.fieldSnapshot()),
            unorderedEquals([ownTie, foreignTie, linkTie]),
          );

          expect(
            _success(
              await api.linkResponse(_peerEntry, _author, actor: _peer),
              'phantomLink',
            ),
            isTrue,
          );

          // The link only proposes the merge, so the peer's entry and its
          // tie stay as they were until the author answers.
          expect(
            await api.list(actor: _peer),
            unorderedEquals([foreignTie, linkTie]),
          );
          expect(
            _snapshotTies(await api.fieldSnapshot()),
            unorderedEquals([ownTie, foreignTie, linkTie]),
          );
        },
      );

      test('a linked destination resolves to the account with the same tie ID '
          'and kind', () async {
        final id = await api.create(
          _ownEntry,
          _otherOwnEntry,
          kind: _fromVouchesTo,
        );
        final before = await api.fieldSnapshot();
        await api.linkEntry(_otherOwnEntry, _peer);
        await fixtures.cacheVisiblePeers(_author, [_peer]);
        final after = await api.fieldSnapshot();

        expect(_snapshotTies(after), [
          _listedTie(id, _ownEntry, _peer, kind: _fromVouchesTo),
        ]);
        expect(_snapshotTies(before), [
          _listedTie(id, _ownEntry, _otherOwnEntry, kind: _fromVouchesTo),
        ]);
      });

      test('removing an endpoint omits its tie and preserves the rest of '
          'the Field', () async {
        await fixtures.trustPeer();
        await fixtures.cacheVisiblePeers(_author, [_peer]);
        final removedTie = await api.create(_ownEntry, _otherOwnEntry);
        final survivingTie = await api.create(_author, _otherOwnEntry);
        final before = _snapshotData(
          await api.fieldSnapshot(includeTies: false),
        );
        expect(before['peers'], contains(containsPair('id', _peer)));
        expect(before['edges'], isNotEmpty);
        final beforePhantoms = before['phantoms'];
        if (beforePhantoms is! List<Object?>) {
          fail('The Field must return a list of people without accounts');
        }
        expect(
          beforePhantoms,
          unorderedEquals([
            containsPair('id', _ownEntry),
            containsPair('id', _otherOwnEntry),
          ]),
        );
        final withBothTies = await api.fieldSnapshot();

        await api.deleteEntry(_ownEntry);
        await fixtures.cacheVisiblePeers(_author, [_peer]);
        final after = await api.fieldSnapshot();

        expect(_snapshotTies(after), [
          _listedTie(survivingTie, _author, _otherOwnEntry),
        ]);
        expect(
          _snapshotTies(withBothTies),
          unorderedEquals([
            _listedTie(removedTie, _ownEntry, _otherOwnEntry),
            _listedTie(survivingTie, _author, _otherOwnEntry),
          ]),
        );
        final remaining = _snapshotData(after);
        expect(remaining['peers'], before['peers']);
        expect(remaining['edges'], before['edges']);
        expect(
          remaining['phantoms'],
          beforePhantoms.where(
            (entry) =>
                entry is Map<String, Object?> && entry['id'] == _otherOwnEntry,
          ),
        );
      });

      test('a tie with an erased linked account is omitted while its row '
          'still exists', () async {
        final unresolvedId = await api.create(_ownEntry, _otherOwnEntry);
        final survivingId = await api.create(_author, _otherOwnEntry);
        final survivingTie = _listedTie(survivingId, _author, _otherOwnEntry);
        await api.linkEntry(_ownEntry, _peer);
        expect(
          await api.list(),
          unorderedEquals([
            _listedTie(unresolvedId, _peer, _otherOwnEntry),
            survivingTie,
          ]),
        );
        await fixtures.erasePeer();
        expect(await fixtures.tieRow(unresolvedId), isNotNull);
        expect(await fixtures.entryLink(_ownEntry), {
          'linked': true,
          'merged_user_id': null,
        });
        await fixtures.cacheVisiblePeers(_author, const []);

        expect(_snapshotTies(await api.fieldSnapshot()), [survivingTie]);
      });

      test(
        'create and delete mutations are reflected by the next snapshot',
        () async {
          final before = await api.fieldSnapshot();
          final id = await api.create(_author, _ownEntry);
          final created = await api.fieldSnapshot();
          expect(_success(await api.delete(id), 'phantomTieDelete'), isTrue);
          final deleted = await api.fieldSnapshot();

          expect(_snapshotTies(created), [_listedTie(id, _author, _ownEntry)]);
          expect(_snapshotTies(before), isEmpty);
          expect(_snapshotTies(deleted), isEmpty);
        },
      );
    });

    test(
      'an exact duplicate returns a duplicate error but another kind saves',
      () async {
        final first = await api.create(_ownEntry, _peer);
        final duplicate = await api.createResponse(
          _ownEntry,
          _peer,
          kind: _knowEachOther,
        );
        final second = await api.create(_ownEntry, _peer, kind: _fromVouchesTo);
        expect(second, isNot(first));
        expect(
          _snapshotTies(await api.fieldSnapshot()),
          unorderedEquals([
            _listedTie(first, _ownEntry, _peer),
            _listedTie(second, _ownEntry, _peer, kind: _fromVouchesTo),
          ]),
        );
        _expectRefusal(duplicate, 'phantomTieCreate');
        expect(
          duplicate['errors'],
          [
            containsPair(
              'message',
              matches(
                RegExp(
                  r'\bduplicate\b|already (?:have|exists?|suggested|saved|added)|existing tie',
                  caseSensitive: false,
                ),
              ),
            ),
          ],
          reason:
              'The refusal identifies a duplicate, not a generic save failure',
        );
      },
    );

    test(
      'the author can store and read all three kinds of suggested tie',
      () async {
        final trustBefore = await fixtures.trustCounts();
        final stored = <Map<String, Object?>>[];
        final listed = <Map<String, Object?>>[];
        for (final kind in [_knowEachOther, _fromVouchesTo, _toVouchesFrom]) {
          final id = await api.create(_author, _ownEntry, kind: kind);

          stored.add(
            _storedTie(id, fromUser: _author, toEntry: _ownEntry, kind: kind),
          );
          listed.add(_listedTie(id, _author, _ownEntry, kind: kind));
          expect(await fixtures.ties(), unorderedEquals(stored));
          expect(await fixtures.trustCounts(), trustBefore);
        }

        expect(listed.map((row) => row['id']).toSet(), hasLength(3));
        expect(await api.list(), unorderedEquals(listed));
        expect(await fixtures.trustCounts(), trustBefore);
      },
    );

    test(
      'a tie can go from the author’s own map entry to a visible account',
      () async {
        expect(await fixtures.visiblePeers(_author), contains(_peer));

        final id = await api.create(_ownEntry, _peer);

        expect(await fixtures.ties(), [
          _storedTie(id, fromEntry: _ownEntry, toUser: _peer),
        ]);
        expect(await api.list(), [_listedTie(id, _ownEntry, _peer)]);
      },
    );

    test('a visible peer’s active map entry can be the destination', () async {
      expect(await fixtures.visiblePeers(_author), contains(_peer));
      expect(await fixtures.blockHides(_author, _peer), isFalse);

      final id = await api.create(_author, _peerEntry);

      expect(await fixtures.ties(), [
        _storedTie(id, fromUser: _author, toEntry: _peerEntry),
      ]);
      expect(await api.list(), [_listedTie(id, _author, _peerEntry)]);
    });

    Future<void> expectCreateRefused(
      String from,
      String to, {
      String kind = _knowEachOther,
    }) async {
      _expectRefusal(
        await api.createResponse(from, to, kind: kind),
        'phantomTieCreate',
      );
      expect(await fixtures.ties(), isEmpty);
    }

    test('two visible registered accounts cannot be tied together', () async {
      expect(await fixtures.visiblePeers(_author), contains(_peer));

      await expectCreateRefused(_author, _peer);
    });

    test(
      'another account cannot be the source even when it is visible',
      () async {
        expect(await fixtures.visiblePeers(_author), contains(_peer));

        await expectCreateRefused(_peer, _ownEntry);
      },
    );

    test(
      'another owner’s map entry cannot be the source even when it is visible',
      () async {
        expect(await fixtures.visiblePeers(_author), contains(_peer));
        expect(await fixtures.blockHides(_author, _peer), isFalse);

        await expectCreateRefused(_peerEntry, _ownEntry);
      },
    );

    test(
      'a registered account outside the author’s visibility cannot be the destination',
      () async {
        expect(
          await fixtures.visiblePeers(_author),
          isNot(contains(_outsider)),
        );

        await expectCreateRefused(_ownEntry, _outsider);
      },
    );

    test(
      'a map entry owned by someone outside the author’s visibility cannot be the destination',
      () async {
        expect(
          await fixtures.visiblePeers(_author),
          isNot(contains(_outsider)),
        );
        expect(await fixtures.blockHides(_author, _outsider), isFalse);

        await expectCreateRefused(_author, _outsiderEntry);
      },
    );

    test(
      'blocking a visible owner prevents ties to their map entries',
      () async {
        await fixtures.blockPeer();
        expect(await fixtures.visiblePeers(_author), contains(_peer));
        expect(await fixtures.blockHides(_author, _peer), isTrue);

        await expectCreateRefused(_author, _peerEntry);
      },
    );

    group('Suggested ties to personally hidden destinations', () {
      setUp(() => fixtures.cacheVisiblePeers(_outsider, [_author, _peer]));

      Future<Matcher> blockedDestinationError(String source) async {
        await fixtures.blockPeer();
        final reply = await api.createResponse(
          source,
          _peerEntry,
          kind: _knowEachOther,
        );
        _expectRefusal(reply, 'phantomTieCreate');
        const description = 'Suggested tie endpoint is unavailable';
        final errors = reply['errors']! as List<Object?>;
        final error = errors.single! as Map<String, Object?>;
        expect(error['message'], description);
        final extensions = error['extensions']! as Map<String, Object?>;
        return allOf(
          containsPair('message', description),
          containsPair('extensions', containsPair('code', extensions['code'])),
        );
      }

      test(
        'a stale Field cannot submit an account tie after the author hides its destination',
        () async {
          expect(await fixtures.visiblePeers(_author), contains(_peer));
          expect(await fixtures.blockHides(_author, _peer), isFalse);
          expect(await fixtures.authorHides(), isEmpty);

          final visibleTie = await api.create(_author, _peerEntry);
          expect(await fixtures.ties(), [
            _storedTie(visibleTie, fromUser: _author, toEntry: _peerEntry),
          ]);
          expect(await api.list(), [
            _listedTie(visibleTie, _author, _peerEntry),
          ]);
          expect(
            _success(await api.delete(visibleTie), 'phantomTieDelete'),
            isTrue,
          );
          expect(await fixtures.ties(), isEmpty);

          final staleField = _snapshotData(await api.fieldSnapshot());
          final destination = contains(containsPair('id', _peerEntry));
          expect(staleField['foreignPhantoms'], destination);

          await api.hideEntry(_peerEntry);
          // Submit the destination from the open Field without refreshing it.
          final reply = await api.createResponse(
            _author,
            _peerEntry,
            kind: _knowEachOther,
          );
          expect(await fixtures.authorHides(), [
            [_author, _peerEntry],
          ]);
          expect(
            _snapshotData(await api.fieldSnapshot())['foreignPhantoms'],
            allOf(isA<List<Object?>>(), isNot(destination)),
          );

          final ownerField = _snapshotData(
            await api.fieldSnapshot(actor: _peer),
          );
          final otherField = _snapshotData(
            await api.fieldSnapshot(actor: _outsider),
          );
          for (final field in [ownerField, otherField]) {
            expect(field['peers'], contains(containsPair('id', _author)));
          }
          expect(ownerField['phantoms'], destination);
          expect(otherField['foreignPhantoms'], destination);

          final observed = {
            'errors': reply['errors'],
            'returned tie ID': _field(reply, 'phantomTieCreate'),
            'stored ties': await fixtures.ties(),
            'author’s list': await api.list(),
            'owner’s list': await api.list(actor: _peer),
            'other viewer’s list': await api.list(actor: _outsider),
            'owner’s Field ties': ownerField['ties'],
            'other viewer’s Field ties': otherField['ties'],
          };
          expect(observed, {
            'errors': [await blockedDestinationError(_author)],
            'returned tie ID': isNull,
            'stored ties': isEmpty,
            'author’s list': isEmpty,
            'owner’s list': isEmpty,
            'other viewer’s list': isEmpty,
            'owner’s Field ties': isEmpty,
            'other viewer’s Field ties': isEmpty,
          });
        },
      );

      test(
        'a personal hide refuses a tie from the author’s map entry and preserves another author’s ties',
        () async {
          final beforeHide = await api.create(
            _outsider,
            _peerEntry,
            actor: _outsider,
          );
          final existingTie = _listedTie(beforeHide, _outsider, _peerEntry);
          final existingRow = _storedTie(
            beforeHide,
            author: _outsider,
            fromUser: _outsider,
            toEntry: _peerEntry,
          );
          expect(await api.list(actor: _outsider), [existingTie]);
          expect(await fixtures.ties(), [existingRow]);

          await api.hideEntry(_peerEntry);
          final reply = await api.createResponse(
            _ownEntry,
            _peerEntry,
            kind: _knowEachOther,
          );
          expect(await api.list(actor: _outsider), [existingTie]);

          final afterHide = await api.create(
            _outsider,
            _peerEntry,
            kind: _fromVouchesTo,
            actor: _outsider,
          );
          expect(
            await api.list(actor: _outsider),
            unorderedEquals([
              existingTie,
              _listedTie(
                afterHide,
                _outsider,
                _peerEntry,
                kind: _fromVouchesTo,
              ),
            ]),
          );

          final observed = {
            'errors': reply['errors'],
            'returned tie ID': _field(reply, 'phantomTieCreate'),
            'stored ties': await fixtures.ties(),
          };
          expect(observed, {
            'errors': [await blockedDestinationError(_ownEntry)],
            'returned tie ID': isNull,
            'stored ties': unorderedEquals([
              existingRow,
              _storedTie(
                afterHide,
                author: _outsider,
                fromUser: _outsider,
                toEntry: _peerEntry,
                kind: _fromVouchesTo,
              ),
            ]),
          });
        },
      );
    });

    test(
      'a map entry already linked to an account cannot be the source',
      () async {
        await api.linkEntry(_ownEntry, _peer);

        await expectCreateRefused(_ownEntry, _otherOwnEntry);
      },
    );

    test(
      'a map entry already linked to an account cannot be the destination',
      () async {
        await api.linkEntry(_ownEntry, _peer);

        await expectCreateRefused(_author, _ownEntry);
      },
    );

    test('a deleted map entry cannot be the destination', () async {
      await api.deleteEntry(_ownEntry);

      await expectCreateRefused(_author, _ownEntry);
    });

    test(
      'an entry whose linked account was erased cannot be the destination',
      () async {
        await api.linkEntry(_ownEntry, _peer);
        await fixtures.erasePeer();
        expect(await fixtures.entryLink(_ownEntry), {
          'linked': true,
          'merged_user_id': null,
        });

        await expectCreateRefused(_author, _ownEntry);
      },
    );

    test('an unsupported kind is refused without storing a tie', () async {
      await expectCreateRefused(_author, _ownEntry, kind: 'follows');
    });

    test(
      'the author can delete a tie and it disappears from storage and reads',
      () async {
        final id = await api.create(_author, _ownEntry);
        final otherId = await api.create(_author, _otherOwnEntry);
        expect(
          await api.list(),
          unorderedEquals([
            _listedTie(id, _author, _ownEntry),
            _listedTie(otherId, _author, _otherOwnEntry),
          ]),
        );

        expect(_success(await api.delete(id), 'phantomTieDelete'), isTrue);

        expect(await fixtures.ties(), [
          _storedTie(otherId, fromUser: _author, toEntry: _otherOwnEntry),
        ]);
        expect(await api.list(), [
          _listedTie(otherId, _author, _otherOwnEntry),
        ]);
      },
    );

    test('another user cannot delete the author’s tie', () async {
      final id = await api.create(_author, _ownEntry);

      _expectRefusal(await api.delete(id, actor: _peer), 'phantomTieDelete');

      expect(await fixtures.ties(), [
        _storedTie(id, fromUser: _author, toEntry: _ownEntry),
      ]);
      expect(await api.list(), [_listedTie(id, _author, _ownEntry)]);
    });

    test(
      'another viewer cannot read the tie even if they can see both ends',
      () async {
        expect(await fixtures.visiblePeers(_peer), contains(_author));
        expect(await fixtures.blockHides(_peer, _author), isFalse);
        final id = await api.create(_author, _ownEntry);

        expect(await api.list(actor: _peer), isEmpty);
        expect(await api.list(), [_listedTie(id, _author, _ownEntry)]);
      },
    );

    for (final (end, from, to, resolvedFrom, resolvedTo) in [
      ('source', _ownEntry, _otherOwnEntry, _peer, _otherOwnEntry),
      ('destination', _otherOwnEntry, _ownEntry, _otherOwnEntry, _peer),
    ]) {
      test(
        'reads resolve a linked $end and omit the tie after account erasure',
        () async {
          final id = await api.create(from, to);
          final otherId = await api.create(_author, _otherOwnEntry);
          final storedTies = unorderedEquals([
            _storedTie(id, fromEntry: from, toEntry: to),
            _storedTie(otherId, fromUser: _author, toEntry: _otherOwnEntry),
          ]);
          final unaffected = _listedTie(otherId, _author, _otherOwnEntry);
          expect(
            await api.list(),
            unorderedEquals([
              _listedTie(id, from, to),
              unaffected,
            ]),
          );

          await api.linkEntry(_ownEntry, _peer);

          expect(await fixtures.ties(), storedTies);
          expect(
            await api.list(),
            unorderedEquals([
              _listedTie(id, resolvedFrom, resolvedTo),
              unaffected,
            ]),
          );

          await fixtures.erasePeer();

          expect(await fixtures.entryLink(_ownEntry), {
            'linked': true,
            'merged_user_id': null,
          });
          expect(await fixtures.ties(), storedTies);
          expect(await api.list(), [unaffected]);
        },
      );
    }

    test(
      'creating, reading, linking and deleting a tie leaves trust tables unchanged',
      () async {
        final trustBefore = await fixtures.trustCounts();
        final id = await api.create(
          _ownEntry,
          _otherOwnEntry,
          kind: _fromVouchesTo,
        );
        expect(await fixtures.trustCounts(), trustBefore);

        expect(await api.list(), [
          _listedTie(id, _ownEntry, _otherOwnEntry, kind: _fromVouchesTo),
        ]);
        expect(await fixtures.trustCounts(), trustBefore);

        await api.linkEntry(_otherOwnEntry, _peer);
        expect(await fixtures.trustCounts(), trustBefore);
        expect(await api.list(), [
          _listedTie(id, _ownEntry, _peer, kind: _fromVouchesTo),
        ]);
        expect(await fixtures.trustCounts(), trustBefore);

        expect(_success(await api.delete(id), 'phantomTieDelete'), isTrue);
        expect(await fixtures.trustCounts(), trustBefore);
        expect(await api.list(), isEmpty);
        expect(await fixtures.ties(), isEmpty);
        expect(await fixtures.trustCounts(), trustBefore);
      },
    );

    group('Suggested ties across account links', () {
      setUp(() async {
        await fixtures.cacheVisiblePeers(_author, [_peer, _outsider]);
        await fixtures.cacheVisiblePeers(_peer, [_author, _outsider]);
      });

      Future<Map<String, Object?>> readTie(String id) async => {
        'stored row': await fixtures.tieRow(id),
        'listed ties': await api.list(),
      };
      const absentTie = {'stored row': isNull, 'listed ties': isEmpty};

      for (final (end, from, to) in [
        ('destination', _author, _ownEntry),
        ('source', _ownEntry, _author),
      ]) {
        test('linking the only private $end removes the tie', () async {
          final id = await api.create(from, to);
          expect(await api.list(), [_listedTie(id, from, to)]);

          await api.linkEntry(_ownEntry, _peer);

          expect(await readTie(id), absentTie);
        });
      }

      test(
        'undoing a link restores the entry without restoring its tie',
        () async {
          final id = await api.create(_author, _ownEntry);
          expect(await api.list(), [_listedTie(id, _author, _ownEntry)]);

          await api.linkEntry(_ownEntry, _peer);
          final afterLink = await readTie(id);
          await api.unmergeEntry(_ownEntry, await fixtures.mergeId(_ownEntry));
          expect(await fixtures.entryLink(_ownEntry), {
            'linked': false,
            'merged_user_id': null,
          });

          expect(
            {'after link': afterLink, 'after undo': await readTie(id)},
            {'after link': absentTie, 'after undo': absentTie},
          );
        },
      );

      test(
        'the first link resolves one end and the second removes the tie',
        () async {
          final id = await api.create(_ownEntry, _otherOwnEntry);
          final row = await fixtures.tieRow(id);
          expect(
            row,
            allOf(
              containsPair('from_phantom_id', _ownEntry),
              containsPair('to_phantom_id', _otherOwnEntry),
            ),
          );

          await api.linkEntry(_ownEntry, _peer);
          expect(await fixtures.tieRow(id), row);
          expect(await api.list(), [_listedTie(id, _peer, _otherOwnEntry)]);

          await api.linkEntry(_otherOwnEntry, _outsider);

          expect(await readTie(id), absentTie);
        },
      );

      test(
        'a peer linking the only private end removes the author’s tie',
        () async {
          final id = await api.create(_author, _peerEntry);
          expect(await api.list(), [_listedTie(id, _author, _peerEntry)]);

          await whileOwnerGraphScopeHeld(
            getIt<OwnerGraphTransactionPort>(),
            _author,
            () => api.linkEntry(_peerEntry, _outsider, actor: _peer),
          );

          expect(await readTie(id), absentTie);
        },
        tags: ['multi-connection'],
      );

      test(
        'a peer’s linked destination stays private until confirmed',
        () async {
          final id = await api.create(_ownEntry, _peerEntry);
          final row = await fixtures.tieRow(id);
          expect(
            row,
            allOf(
              containsPair('from_phantom_id', _ownEntry),
              containsPair('to_phantom_id', _peerEntry),
            ),
          );

          final original = [_listedTie(id, _ownEntry, _peerEntry)];
          expect(await api.list(), original);
          expect(_snapshotTies(await api.fieldSnapshot()), original);

          expect(
            _success(
              await api.linkResponse(_peerEntry, _outsider, actor: _peer),
              'phantomLink',
            ),
            isTrue,
          );
          expect(await fixtures.tieRow(id), row);
          final pendingReads = {
            'tie list': await api.list(),
            'Field ties': _snapshotTies(await api.fieldSnapshot()),
          };

          await confirmPendingLink(api.asAccount(_outsider));

          final resolved = [_listedTie(id, _ownEntry, _outsider)];
          expect(await api.list(), resolved);
          expect(_snapshotTies(await api.fieldSnapshot()), resolved);

          await api.linkEntry(_ownEntry, _peer);

          expect(await readTie(id), absentTie);
          // Until the account confirms, the peer's entry is still a
          // placeholder, so the tie keeps pointing at it.
          expect(pendingReads, {'tie list': original, 'Field ties': original});
        },
      );

      test(
        'an end linked to an erased account cannot keep a tie alive',
        () async {
          final id = await api.create(_ownEntry, _otherOwnEntry);
          final row = await fixtures.tieRow(id);
          expect(row, isNotNull);
          await api.linkEntry(_ownEntry, _peer);
          await fixtures.erasePeer();
          await fixtures.cacheVisiblePeers(_author, [_outsider]);
          expect(await fixtures.entryLink(_ownEntry), {
            'linked': true,
            'merged_user_id': null,
          });
          expect(await fixtures.tieRow(id), row);

          await api.linkEntry(_otherOwnEntry, _outsider);

          expect(await readTie(id), absentTie);
        },
      );

      test(
        'an accepted invite removes the tie permanently when its link job completes',
        () async {
          final id = await api.create(_author, _ownEntry);
          expect(await api.list(), [_listedTie(id, _author, _ownEntry)]);
          final invite = await api.createInvite(_ownEntry);
          await api.acceptInvite(invite, actor: _peer);
          await getIt<PhantomMergeCase>()
              .runDue(
                leaseOwner: 'suggested-ties-test',
                clock: DateTime.timestamp,
              )
              .timeout(kCompletionWait);
          expect(await fixtures.inviteLinkJob(invite), {
            'state': 'done',
            'phantom_id': _ownEntry,
            'user_id': _peer,
          });
          expect(await fixtures.entryLink(_ownEntry), {
            'linked': true,
            'merged_user_id': _peer,
          });
          final afterLink = await readTie(id);

          await api.unmergeEntry(_ownEntry, await fixtures.mergeId(_ownEntry));
          expect(await fixtures.entryLink(_ownEntry), {
            'linked': false,
            'merged_user_id': null,
          });

          expect(
            {'after invite link': afterLink, 'after undo': await readTie(id)},
            {'after invite link': absentTie, 'after undo': absentTie},
          );
        },
      );

      test(
        'a link removes every affected tie and preserves unrelated ties for both authors',
        () async {
          final removed = [
            await api.create(_author, _ownEntry),
            await api.create(_author, _ownEntry, kind: _fromVouchesTo),
          ];
          final kept = await api.create(_author, _otherOwnEntry);
          final otherAuthor = await api.create(
            _outsider,
            _outsiderEntry,
            actor: _outsider,
          );
          final keptRow = await fixtures.tieRow(kept);
          final otherAuthorRow = await fixtures.tieRow(otherAuthor);
          expect(keptRow, isNotNull);
          expect(otherAuthorRow, isNotNull);

          await api.linkEntry(_ownEntry, _peer);

          expect(
            {
              'removed ties': [
                for (final id in removed) await fixtures.tieRow(id),
              ],
              'kept tie': await fixtures.tieRow(kept),
              'other author’s tie': await fixtures.tieRow(otherAuthor),
              'author’s list': await api.list(),
              'other author’s list': await api.list(actor: _outsider),
            },
            {
              'removed ties': [isNull, isNull],
              'kept tie': keptRow,
              'other author’s tie': otherAuthorRow,
              'author’s list': [_listedTie(kept, _author, _otherOwnEntry)],
              'other author’s list': [
                _listedTie(otherAuthor, _outsider, _outsiderEntry),
              ],
            },
          );
        },
      );

      test(
        'linking and creating concurrently cannot leave a tie between accounts',
        () async {
          // Check the settled link too, in both endpoint positions.
          await api.linkEntry(_ownEntry, _peer);
          for (final (from, to) in [
            (_author, _ownEntry),
            (_ownEntry, _otherOwnEntry),
          ]) {
            _expectRefusal(
              await api.createResponse(from, to, kind: _knowEachOther),
              'phantomTieCreate',
            );
          }
          expect(await fixtures.ties(), isEmpty);

          await fixtures.gateTieAndMergeWrites();
          final db = target.databaseEnv;
          final gate = await Connection.open(
            db.pgEndpoint,
            settings: db.pgEndpointSettings,
          );
          addTearDown(gate.close);
          final gatePid =
              (await gate.execute('SELECT pg_backend_pid()')).single.single!
                  as int;

          final remainingTies = <String>[];
          for (final (owner, account, createFirst) in [
            (_author, _peer, true),
            (_author, _peer, false),
            (_peer, _outsider, true),
            (_peer, _outsider, false),
          ]) {
            for (var iteration = 0; iteration < 5; iteration++) {
              final entry = generateId('PH');
              await fixtures.seedEntry(owner, entry);
              Future<Map<String, Object?>> create() =>
                  api.createResponse(_author, entry, kind: _knowEachOther);
              // The merge, and so the tie cleanup, happens when the
              // account confirms the owner's link.
              expect(
                _success(
                  await api.linkResponse(entry, account, actor: owner),
                  'phantomLink',
                ),
                isTrue,
              );
              final proposal = await api.pendingProposalId(account);
              Future<Map<String, Object?>> confirm() =>
                  api.confirmResponse(proposal, account);
              final (first, second) = await fixtures.raceWrites(
                gate,
                gatePid: gatePid,
                key: createFirst ? _tieWriteGate : _mergeWriteGate,
                first: createFirst ? create : confirm,
                second: createFirst ? confirm : create,
              );
              final (created, confirmed) = createFirst
                  ? (first, second)
                  : (second, first);

              expect(_success(confirmed, 'phantomLinkProposalAnswer'), isTrue);
              if (createFirst) {
                expect(
                  _success(created, 'phantomTieCreate'),
                  allOf(isA<String>(), isNotEmpty),
                );
              } else {
                _expectRefusal(created, 'phantomTieCreate');
              }
              remainingTies.addAll(await fixtures.tieIdsTouching(entry));
            }
          }

          expect(
            {
              'ties left after each race': remainingTies,
              'stored tie IDs': (await fixtures.ties()).map((tie) => tie['id']),
              'listed ties': await api.list(),
            },
            {
              'ties left after each race': isEmpty,
              'stored tie IDs': isEmpty,
              'listed ties': isEmpty,
            },
          );
        },
        tags: ['multi-connection'],
      );
    });
  }, skip: skip);
}

Map<String, Object?> _storedTie(
  String id, {
  String author = _author,
  String? fromUser,
  String? fromEntry,
  String? toUser,
  String? toEntry,
  String kind = _knowEachOther,
}) => {
  'id': id,
  'author_id': author,
  'from_user_id': fromUser,
  'from_phantom_id': fromEntry,
  'to_user_id': toUser,
  'to_phantom_id': toEntry,
  'kind': kind,
};

Map<String, Object?> _listedTie(
  String id,
  String from,
  String to, {
  String kind = _knowEachOther,
}) => {'id': id, 'fromId': from, 'toId': to, 'kind': kind};

Object? _field(Map<String, Object?> reply, String operation) =>
    (reply['data'] as Map<String, Object?>?)?[operation];

Object? _success(Map<String, Object?> reply, String operation) {
  expect(reply['errors'], isNull, reason: jsonEncode(reply));
  return _field(reply, operation);
}

Map<String, Object?> _snapshotData(Map<String, Object?> reply) =>
    _success(reply, 'constellationField')! as Map<String, Object?>;

Object? _snapshotTies(Map<String, Object?> reply) =>
    _snapshotData(reply)['ties'];

void _expectRefusal(Map<String, Object?> reply, String operation) {
  // Schema validation and internal errors cannot satisfy a policy refusal.
  expect(reply['errors'], [
    containsPair(
      'extensions',
      containsPair('code', allOf(matches(RegExp(r'^\d+$')), isNot('1000'))),
    ),
  ], reason: jsonEncode(reply));
  expect(_field(reply, operation), isNull);
}

final class _TieApi {
  const _TieApi(this._handler);

  final Handler _handler;

  Future<Map<String, Object?>> fieldSnapshot({
    bool includeTies = true,
    String actor = _author,
  }) => _post(
    '''
{
  constellationField(projection: FULL) {
    peers { id displayName }
    phantoms { id displayName }
    foreignPhantoms { id }
    edges { src dst tier }
    ${includeTies ? 'ties { id fromId toId kind }' : ''}
  }
}
''',
    const {},
    actor: actor,
  );

  Future<void> hideEntry(String id) async {
    final reply = await _post(
      r'mutation HideEntry($id: String!) { phantomHide(id: $id) }',
      {'id': id},
    );
    expect(_success(reply, 'phantomHide'), isTrue);
  }

  Future<Map<String, Object?>> createResponse(
    String from,
    String to, {
    required String kind,
    String actor = _author,
  }) => _post(
    r'mutation CreateTie($from: String!, $to: String!, $kind: String!) {'
    r' phantomTieCreate(fromId: $from, toId: $to, kind: $kind) }',
    {'from': from, 'to': to, 'kind': kind},
    actor: actor,
  );

  Future<String> create(
    String from,
    String to, {
    String kind = _knowEachOther,
    String actor = _author,
  }) async {
    final id = _success(
      await createResponse(from, to, kind: kind, actor: actor),
      'phantomTieCreate',
    );
    expect(id, allOf(isA<String>(), isNotEmpty));
    return id! as String;
  }

  Future<Map<String, Object?>> delete(String id, {String actor = _author}) =>
      _post(
        r'mutation DeleteTie($id: String!) { phantomTieDelete(id: $id) }',
        {'id': id},
        actor: actor,
      );

  Future<Object?> list({String actor = _author}) async => _success(
    await _post(
      '{ phantomTies { id fromId toId kind } }',
      const {},
      actor: actor,
    ),
    'phantomTies',
  );

  Future<Map<String, Object?>> linkResponse(
    String id,
    String user, {
    String actor = _author,
  }) => _post(
    r'mutation LinkEntry($id: String!, $user: String!) {'
    r' phantomLink(phantomId: $id, userId: $user) }',
    {'id': id, 'user': user},
    actor: actor,
  );

  Future<void> linkEntry(
    String id,
    String user, {
    String actor = _author,
  }) async {
    final reply = await linkResponse(id, user, actor: actor);
    expect(_success(reply, 'phantomLink'), isTrue);
    await confirmPendingLink(asAccount(user));
  }

  AccountGraphql asAccount(String actor) =>
      (query, variables) => _post(query, variables, actor: actor);

  Future<String> pendingProposalId(String actor) async {
    final reply = await _post(
      '{ phantomLinkProposals { id } }',
      const {},
      actor: actor,
    );
    final pending = _success(reply, 'phantomLinkProposals')! as List<Object?>;
    return (pending.single! as Map<String, Object?>)['id']! as String;
  }

  Future<Map<String, Object?>> confirmResponse(String id, String actor) =>
      _post(
        r'mutation ConfirmLink($id: String!) {'
        r' phantomLinkProposalAnswer(id: $id, confirm: true) }',
        {'id': id},
        actor: actor,
      );

  Future<void> unmergeEntry(String id, String mergeId) async {
    final reply = await _post(
      r'mutation UndoLink($id: String!, $merge: String!) {'
      r' phantomUnmerge(phantomId: $id, mergeId: $merge) }',
      {'id': id, 'merge': mergeId},
    );
    expect(_success(reply, 'phantomUnmerge'), isTrue);
  }

  Future<String> createInvite(String entry) async {
    final reply = await _post(
      r'mutation Invite($id: String!) { phantomInviteEnsure(id: $id) }',
      {'id': entry},
    );
    final id = _success(reply, 'phantomInviteEnsure');
    expect(id, allOf(isA<String>(), isNotEmpty));
    return id! as String;
  }

  Future<void> acceptInvite(String code, {required String actor}) async {
    final reply = await _post(
      r'mutation Accept($id: String!) { invitationAccept(id: $id) }',
      {'id': code},
      actor: actor,
    );
    expect(_success(reply, 'invitationAccept'), isTrue);
  }

  Future<void> deleteEntry(String id) async {
    final reply = await _post(
      r'mutation DeleteEntry($id: String!) { phantomDelete(id: $id) }',
      {'id': id},
    );
    expect(_success(reply, 'phantomDelete'), isTrue);
  }

  Future<Map<String, Object?>> _post(
    String query,
    Map<String, Object?> variables, {
    String actor = _author,
  }) async {
    final token = getIt<AuthCase>().issueAccessToken(actor).rawToken;
    final response = await _handler(
      Request(
        'POST',
        Uri.parse('$_origin/api/v2/graphql'),
        headers: {
          'content-type': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: jsonEncode({'query': query, 'variables': variables}),
      ),
    );
    final body = await response.readAsString();
    expect(response.statusCode, 200, reason: body);
    return jsonDecode(body) as Map<String, Object?>;
  }
}

final class _TieFixtures {
  const _TieFixtures(this._writer);

  final Connection _writer;

  Future<void> trustPeer() => _writer.execute(
    Sql.named('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@author, @peer, 1)
'''),
    parameters: {'author': _author, 'peer': _peer},
  );

  Future<void> reset() async {
    await _writer.execute(
      'TRUNCATE public."user", public.person_visible_set_cache CASCADE',
    );
    for (final (index, id) in [_author, _peer, _outsider].indexed) {
      await _writer.execute(
        Sql.named('''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
'''),
        parameters: {
          'id': id,
          'key': pgTestPublicKey('suggested-ties', index + 1),
        },
      );
    }
    for (final (owner, id) in [
      (_author, _ownEntry),
      (_author, _otherOwnEntry),
      (_peer, _peerEntry),
      (_outsider, _outsiderEntry),
    ]) {
      await seedEntry(owner, id);
    }
    await cacheVisiblePeers(_author, [_peer]);
    await cacheVisiblePeers(_peer, [_author]);
  }

  Future<void> seedEntry(String owner, String id) =>
      _writer.executeWithOwnerScopes(
        [owner],
        Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @owner, 'Acquaintance')
'''),
        parameters: {'id': id, 'owner': owner},
      );

  // Seed the production cache at its current generation so the visibility
  // policy uses real PostgreSQL reads without involving the shared MR service.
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

  Future<Iterable<Object?>> visiblePeers(String viewer) async =>
      (await _writer.execute(
        Sql.named(
          "SELECT unnest(public.person_visible_peer_ids_tx(@viewer, ''))",
        ),
        parameters: {'viewer': viewer},
      )).map((row) => row.single);

  Future<Object?> blockHides(String viewer, String peer) async =>
      (await _writer.execute(
        Sql.named('SELECT public.block_hides(@viewer, @peer)'),
        parameters: {'viewer': viewer, 'peer': peer},
      )).single.single;

  Future<void> blockPeer() async {
    await _writer.execute(
      Sql.named('''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@author, @peer, @author)
'''),
      parameters: {'author': _author, 'peer': _peer},
    );
    // A block advances the generation. Keep the peer in the cached visible
    // set so this case exercises the explicit D2 block check.
    await cacheVisiblePeers(_author, [_peer]);
  }

  Future<void> erasePeer() async {
    final result = await _writer.execute(
      Sql.named('DELETE FROM public."user" WHERE id = @id RETURNING id'),
      parameters: {'id': _peer},
    );
    expect(result.single.single, _peer);
  }

  Future<Map<String, Object?>> entryLink(String id) async =>
      (await _writer.execute(
        Sql.named('''
SELECT merged_at IS NOT NULL AS linked, merged_user_id
FROM public.phantom WHERE id = @id
'''),
        parameters: {'id': id},
      )).single.toColumnMap();

  Future<List<Map<String, Object?>>> ties() async => [
    for (final row in await _writer.execute('''
SELECT id::text AS id, author_id, from_user_id, from_phantom_id,
       to_user_id, to_phantom_id, kind
FROM public.phantom_tie
'''))
      row.toColumnMap(),
  ];

  Future<Result> authorHides() => _writer.executeWithOwnerScopes(
    [_author],
    'SELECT viewer_id, phantom_id FROM public.phantom_viewer_hide',
  );

  Future<Map<String, Object?>?> tieRow(String id) async =>
      (await _writer.execute(
        Sql.named('SELECT * FROM public.phantom_tie WHERE id = @id'),
        parameters: {'id': id},
      )).singleOrNull?.toColumnMap();

  Future<Iterable<String>> tieIdsTouching(String entry) async =>
      (await _writer.execute(
        Sql.named('''
SELECT id FROM public.phantom_tie
WHERE from_phantom_id = @id OR to_phantom_id = @id
'''),
        parameters: {'id': entry},
      )).map((row) => row.single! as String);

  Future<String> mergeId(String entry) async =>
      (await _writer.execute(
            Sql.named(
              'SELECT current_merge_id FROM public.phantom WHERE id = @id',
            ),
            parameters: {'id': entry},
          )).single.single!
          as String;

  Future<Map<String, Object?>> inviteLinkJob(String invite) async =>
      (await _writer.execute(
        Sql.named('''
SELECT state, phantom_id, user_id FROM public.phantom_merge_job
WHERE invitation_id = @invite
'''),
        parameters: {'invite': invite},
      )).single.toColumnMap();

  Future<void> gateTieAndMergeWrites() async {
    // Pause the first writer after it has entered its transaction and taken
    // the owner scope. Each trigger has a separate gate for the two orders.
    await _writer.execute('''
CREATE FUNCTION public.test_pause_tie_or_merge() RETURNS trigger
LANGUAGE plpgsql AS \$\$
BEGIN
  PERFORM pg_advisory_xact_lock(TG_ARGV[0]::bigint);
  RETURN NEW;
END;
\$\$;
CREATE TRIGGER test_pause_tie AFTER INSERT ON public.phantom_tie
FOR EACH ROW EXECUTE FUNCTION public.test_pause_tie_or_merge('$_tieWriteGate');
CREATE TRIGGER test_pause_merge AFTER INSERT ON public.phantom_merge
FOR EACH ROW EXECUTE FUNCTION public.test_pause_tie_or_merge('$_mergeWriteGate');
''', queryMode: QueryMode.simple);
    addTearDown(
      () => _writer.execute(
        'DROP FUNCTION public.test_pause_tie_or_merge() CASCADE',
      ),
    );
  }

  Future<(Map<String, Object?>, Map<String, Object?>)> raceWrites(
    Connection gate, {
    required int gatePid,
    required int key,
    required Future<Map<String, Object?>> Function() first,
    required Future<Map<String, Object?>> Function() second,
  }) async {
    Future<Map<String, Object?>>? firstReply;
    Future<Map<String, Object?>>? secondReply;
    try {
      await gate.runTx((tx) async {
        await tx.execute('SELECT pg_advisory_xact_lock($key)');
        firstReply = first()..ignore();
        final firstPid = await _waitUntilBlockedBy(gatePid, firstReply!);
        secondReply = second()..ignore();
        await _waitUntilBlockedBy(firstPid, secondReply!);
      });
    } finally {
      await Future.wait([?firstReply, ?secondReply]).timeout(kCompletionWait);
    }
    return (await firstReply!, await secondReply!);
  }

  Future<int> _waitUntilBlockedBy(
    int blocker,
    Future<Map<String, Object?>> request,
  ) async {
    var finished = false;
    request.whenComplete(() => finished = true).ignore();
    final clock = Stopwatch()..start();
    while (!finished && clock.elapsed < kStableStateWait) {
      final waiting = await _writer.execute(
        Sql.named('''
SELECT pid FROM pg_stat_activity
WHERE datname = current_database() AND @blocker = ANY(pg_blocking_pids(pid))
'''),
        parameters: {'blocker': blocker},
      );
      if (waiting.isNotEmpty) return waiting.single.single! as int;
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
    if (finished) {
      fail(
        'Request completed without waiting for backend $blocker: ${await request}',
      );
    }
    fail('Request did not wait for backend $blocker');
  }

  Future<Map<String, Object?>> trustCounts() async => (await _writer.execute('''
SELECT (SELECT count(*) FROM public.vote_user) AS votes,
       (SELECT count(*) FROM public.user_trust_edge) AS edges,
       (SELECT count(*) FROM public.trust_evidence) AS evidence
''')).single.toColumnMap();
}
