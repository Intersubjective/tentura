@Tags(['pg'])
@Timeout(Duration(minutes: 3))
library;

import 'package:drift_postgres/drift_postgres.dart';
import 'package:mockito/mockito.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:tentura_server/consts/beacon_room_consts.dart';
import 'package:tentura_server/data/database/tentura_db.dart'
    hide isNotNull, isNull;
import 'package:tentura_server/data/repository/constellation_field_repository.dart';
import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/constellation_anchor_projection.dart';
import 'package:tentura_server/domain/entity/constellation_field.dart';
import 'package:tentura_server/domain/port/user_profile_batch_lookup_port.dart';

import '../../support/disposable_pg_target.dart';
import '../../support/field_activity_eligibility_bindings.dart';
import '../../support/pg_test_public_keys.dart';
import '../../support/query_counter.dart';

/// Eligibility is read for this one person.
const _viewer = 'Ufaeviewer';
const _author = 'Ufaeauthor';
const _blocksViewer = 'Ufaeblocksviewer';
const _blockedByViewer = 'Ufaeblockedbyviewer';

/// Somebody else, whose personal state must not matter to the viewer.
const _other = 'Ufaeother';

/// Only reads the batch of 400.
const _batchViewer = 'Ufaebatchviewer';

const _people = [
  _viewer,
  _author,
  _blocksViewer,
  _blockedByViewer,
  _other,
  _batchViewer,
];

const _request = BeaconKind.request;
const _post = BeaconKind.post;

const _open = 0;
const _deleted = 2;
const _draft = 3;
const _wrappingUp = 5;
const _closed = 6;
const _needsMoreHelp = 7;
const _enoughHelp = 8;

const _unknownId = 'Bfaenosuchbeacon';

/// One object and what the viewer must get for it.
final class _Case {
  const _Case(
    this.label, {
    required this.eligible,
    this.kind = _request,
    this.author = _viewer,
    this.status = _open,
    this.published = true,
    this.expired = false,
    this.readable = true,
    bool? passesFragment,
    this.muted = false,
    this.state,
  }) : passesFragment = passesFragment ?? eligible;

  final String label;
  final BeaconKind kind;
  final String author;
  final int status;
  final bool published;
  final bool expired;

  /// Fixture check: what the existing content access rule says. Most excluded
  /// objects are readable, so that only the rule under test excludes them.
  final bool readable;

  /// Whether the answer without readability and blocks is yes.
  final bool passesFragment;
  final bool muted;

  /// The answer of the repository method.
  final bool eligible;
  final Future<void> Function(_Seeder seeder, String id)? state;
}

Future<void> _forwarded(_Seeder s, String id) => s.forward(id);
Future<void> _admitted(_Seeder s, String id) => s.participant(id);

/// The Post states that a pin or a place on the map can keep.
const _gone = [
  (name: 'expired', status: _open, expired: true),
  (name: 'closed', status: _closed, expired: false),
];

/// The two ways to be a member of a Post.
const _memberships = [
  (name: 'own', author: _viewer),
  (name: 'admitted', author: _author),
];

/// Marks that keep a Post on the map of the person who made them.
final _keepers =
    <
      ({
        String name,
        Future<void> Function(_Seeder s, String id, String by) mark,
      })
    >[
      (name: 'pinned', mark: (s, id, by) => s.pin(id, by: by)),
      (name: 'placed', mark: (s, id, by) => s.place(id, by: by)),
    ];

Future<void> _join(_Seeder s, String id, String author) async {
  if (author != _viewer) await s.participant(id);
}

final _cases = <_Case>[
  // Requests.
  const _Case(
    'open Request forwarded to the viewer',
    author: _author,
    eligible: true,
    state: _forwarded,
  ),
  const _Case('own open Request', eligible: true),
  const _Case('own closed Request', status: _closed, eligible: true),
  const _Case(
    'closed Request of another author',
    author: _author,
    status: _closed,
    eligible: true,
    state: _forwarded,
  ),
  _Case(
    'closed Request pinned by the viewer',
    author: _author,
    status: _closed,
    eligible: true,
    state: (s, id) async {
      await s.forward(id);
      await s.pin(id);
    },
  ),
  for (final status in [_wrappingUp, _needsMoreHelp, _enoughHelp])
    _Case(
      'Request with status $status',
      author: _author,
      status: status,
      eligible: true,
      state: _forwarded,
    ),
  const _Case(
    'Request the viewer cannot read',
    author: _author,
    readable: false,
    passesFragment: true,
    eligible: false,
  ),

  // Posts on the map.
  const _Case('own open Post', kind: _post, eligible: true),
  const _Case(
    'admitted open Post',
    kind: _post,
    author: _author,
    eligible: true,
    state: _admitted,
  ),
  for (final m in _memberships)
    for (final g in _gone) ...[
      _Case(
        '${m.name} ${g.name} Post without pin or place',
        kind: _post,
        author: m.author,
        status: g.status,
        expired: g.expired,
        eligible: false,
        state: (s, id) => _join(s, id, m.author),
      ),
      for (final keeper in _keepers) ...[
        _Case(
          '${m.name} ${g.name} Post ${keeper.name} by the viewer',
          kind: _post,
          author: m.author,
          status: g.status,
          expired: g.expired,
          eligible: true,
          state: (s, id) async {
            await _join(s, id, m.author);
            await keeper.mark(s, id, _viewer);
          },
        ),
        _Case(
          '${m.name} ${g.name} Post ${keeper.name} by someone else',
          kind: _post,
          author: m.author,
          status: g.status,
          expired: g.expired,
          eligible: false,
          state: (s, id) async {
            await _join(s, id, m.author);
            await keeper.mark(s, id, _other);
          },
        ),
      ],
      _Case(
        '${m.name} ${g.name} Post whose place on the map was removed',
        kind: _post,
        author: m.author,
        status: g.status,
        expired: g.expired,
        eligible: false,
        state: (s, id) async {
          await _join(s, id, m.author);
          await s.place(id, removed: true);
        },
      ),
    ],

  // Membership of a Post.
  const _Case(
    'Post of a stranger',
    kind: _post,
    author: _author,
    readable: false,
    eligible: false,
  ),
  for (final (name, role, access) in [
    (
      'removed addressee',
      BeaconParticipantRoleBits.addressee,
      RoomAccessBits.none,
    ),
    (
      'addressee who left',
      BeaconParticipantRoleBits.addressee,
      RoomAccessBits.left,
    ),
    (
      'admitted person who is no addressee',
      BeaconParticipantRoleBits.helper,
      RoomAccessBits.admitted,
    ),
  ]) ...[
    _Case(
      'Post read by a $name',
      kind: _post,
      author: _author,
      eligible: false,
      state: (s, id) async {
        await s.forward(id);
        await s.participant(id, role: role, access: access);
      },
    ),
    for (final keeper in _keepers)
      _Case(
        'Post ${keeper.name} by a $name',
        kind: _post,
        author: _author,
        eligible: false,
        state: (s, id) async {
          await s.forward(id);
          await s.participant(id, role: role, access: access);
          await keeper.mark(s, id, _viewer);
        },
      ),
  ],

  // Publication, personal state and blocks, for both kinds.
  for (final (kind, name) in [(_request, 'Request'), (_post, 'Post')]) ...[
    _Case(
      'own draft $name',
      kind: kind,
      status: _draft,
      published: false,
      eligible: false,
    ),
    _Case(
      'own $name in draft status with a publication time',
      kind: kind,
      status: _draft,
      eligible: false,
    ),
    _Case(
      'own unpublished $name with open status',
      kind: kind,
      published: false,
      eligible: false,
    ),
    _Case(
      'own deleted $name',
      kind: kind,
      status: _deleted,
      readable: false,
      eligible: false,
    ),
    _Case(
      'own deleted $name with a pin',
      kind: kind,
      status: _deleted,
      readable: false,
      eligible: false,
      state: (s, id) => s.pin(id),
    ),
    _Case(
      '$name in the personal archive',
      kind: kind,
      eligible: true,
      state: (s, id) => s.archive(id),
    ),
    _Case(
      '$name hidden on the Field',
      kind: kind,
      eligible: false,
      state: (s, id) => s.hide(id, kind),
    ),
    _Case(
      '$name hidden on the Field although pinned',
      kind: kind,
      eligible: false,
      state: (s, id) async {
        await s.pin(id);
        await s.hide(id, kind);
      },
    ),
    _Case(
      '$name hidden by someone else',
      kind: kind,
      eligible: true,
      state: (s, id) => s.hide(id, kind, by: _other),
    ),
    _Case(
      '$name muted for good',
      kind: kind,
      muted: true,
      eligible: false,
      state: (s, id) => s.mute(id),
    ),
    _Case(
      '$name with a running timed mute',
      kind: kind,
      muted: true,
      eligible: false,
      state: (s, id) => s.mute(id, until: '1 day'),
    ),
    _Case(
      'closed $name muted although pinned',
      kind: kind,
      status: _closed,
      muted: true,
      eligible: false,
      state: (s, id) async {
        await s.pin(id);
        await s.mute(id);
      },
    ),
    _Case(
      '$name whose timed mute has ended',
      kind: kind,
      eligible: true,
      state: (s, id) => s.mute(id, until: '-1 minute'),
    ),
    _Case(
      '$name muted by someone else',
      kind: kind,
      eligible: true,
      state: (s, id) => s.mute(id, by: _other),
    ),
    for (final (author, who) in [
      (_blocksViewer, 'whose author blocks the viewer'),
      (_blockedByViewer, 'whose author the viewer blocks'),
    ])
      _Case(
        '$name $who',
        kind: kind,
        author: author,
        readable: false,
        passesFragment: true,
        eligible: false,
        state: (s, id) async {
          await s.forward(id);
          if (kind == _post) await s.participant(id);
        },
      ),
  ],
  _Case(
    'Request the viewer rejected in For you',
    author: _author,
    eligible: false,
    state: (s, id) async {
      await s.forward(id);
      await s.reject(id);
    },
  ),
  _Case(
    'Request someone else rejected in For you',
    author: _author,
    eligible: true,
    state: (s, id) async {
      await s.forward(id);
      await s.reject(id, by: _other);
    },
  ),
];

String _idOf(int index) => 'Bfaecase$index';

Set<String> _idsWhere(bool Function(_Case c) test) => {
  for (final (i, c) in _cases.indexed)
    if (test(c)) _idOf(i),
};

/// Readable names, so that a failure says which kind of object is wrong.
Set<String> _names(Iterable<String> ids) {
  final labels = {for (final (i, c) in _cases.indexed) _idOf(i): c.label};
  return {for (final id in ids) labels[id] ?? id};
}

Future<void> main() async {
  final target = DisposablePgTarget.fromNamedEnvironment(
    envVarName: 'TENTURA_FIELD_ACTIVITY_ELIGIBILITY_TEST_DB',
    defaultNamePrefix: 'tentura_test_field_activity_elig',
  );
  final unavailable = await pgSkipReason(target);
  if (unavailable != null) {
    test('Field activity eligibility requires reachable Postgres', () {
      fail(unavailable);
    });
    return;
  }

  late DisposablePgWriterSession session;
  late TenturaDb db;
  late QueryCounter counter;
  late _Seeder seeder;

  final allIds = {for (var i = 0; i < _cases.length; i++) _idOf(i), _unknownId};
  final batch = {for (var i = 0; i < 400; i++) 'Bfaebatch$i'};

  setUpAll(() async {
    session = await setUpDisposablePgWriter(target: target);
    counter = QueryCounter();
    db = TenturaDb.forTest(
      database: PgDatabase.opened(
        Pool<dynamic>.withEndpoints(
          [target.databaseEnv.pgEndpoint],
          settings: target.databaseEnv.pgPoolSettings,
        ),
        enableMigrations: false,
      ).interceptWith(counter),
    );
    seeder = _Seeder(session.writer);
    await seeder.people();
    for (final (i, c) in _cases.indexed) {
      await seeder.beacon(_idOf(i), c);
      await c.state?.call(seeder, _idOf(i));
    }
    await seeder.ownRequests(batch, by: _batchViewer);
  });

  tearDownAll(() async {
    await tearDownDisposablePgWriter(session: session, drift: db);
  });

  ReadEligibleIds? reader;
  Future<Set<String>> eligible(
    Set<String> ids, {
    String viewer = _viewer,
  }) async {
    final read = reader ??= await bindEligibleIdsReader(
      db,
      _Profiles(),
      target.databaseEnv,
    );
    return read(viewer, ids);
  }

  /// The fragment alone, without the readability check of the repository.
  Future<Set<String>> fragment(Set<String> ids) async {
    final rows = await session.writer.execute(
      await eligibilityFragmentStatement(),
      parameters: [
        TypedValue(Type.text, _viewer),
        TypedValue(Type.textArray, ids.toList()),
      ],
    );
    return {for (final row in rows) row.first! as String};
  }

  Future<Set<String>> snapshotPosts() async {
    final snapshot = await ConstellationFieldRepository(db, _Profiles())
        .readSnapshot(
          viewerId: _viewer,
          context: '',
          params: (
            filters: ConstellationFieldMembershipFilters.defaults,
            projection: ConstellationProjection.full,
          ),
        );
    return {for (final post in snapshot.posts) post.id};
  }

  group('objects that count for Field activity', () {
    test('a mixed list is reduced to exactly the eligible objects', () async {
      expect(
        _names(await eligible(allIds)),
        _names(_idsWhere((c) => c.eligible)),
      );
    });

    for (final (i, c) in _cases.indexed) {
      test('${c.label}: ${c.eligible ? 'counts' : 'does not count'}', () async {
        final readable = await session.writer.execute(
          Sql.named('SELECT public.beacon_readable_ids(@viewer, @ids)'),
          parameters: {
            'viewer': _viewer,
            'ids': TypedValue(Type.textArray, [_idOf(i)]),
          },
        );
        expect(readable, hasLength(c.readable ? 1 : 0), reason: 'fixture');

        expect(await eligible({_idOf(i)}), c.eligible ? {_idOf(i)} : isEmpty);
      });
    }

    test('an unknown id does not count', () async {
      expect(await eligible({_unknownId}), isEmpty);
    });

    test('no ids in, no ids out', () async {
      expect(await eligible({}), isEmpty);
    });

    test('400 eligible ids all come back', () async {
      expect(batch, hasLength(400));
      expect(await eligible(batch, viewer: _batchViewer), batch);
    });

    test('one statement reads 1 id and 400 ids', () async {
      for (final ids in [
        {batch.first},
        batch,
      ]) {
        counter.reset();
        final result = await eligible(ids, viewer: _batchViewer);
        expect(counter.count, 1, reason: '${ids.length} ids');
        expect(result, isNotEmpty);
      }
    });
  });

  group('the eligibility fragment without the readability check', () {
    test('passes unreadable and blocked objects that the repository withholds, '
        'and nothing else that is excluded', () async {
      final passed = await fragment(allIds);
      expect(_names(passed), _names(_idsWhere((c) => c.passesFragment)));

      final onlyUnreadable = _idsWhere((c) => c.passesFragment && !c.eligible);
      expect(onlyUnreadable, isNotEmpty);
      expect(passed, containsAll(onlyUnreadable));
      expect(await eligible(onlyUnreadable), isEmpty);
    });
  });

  group('the Field snapshot and activity eligibility', () {
    // The snapshot has no rule of its own for a Post that is open but was
    // never published, a state that no use case writes.
    final posts = _idsWhere((c) => c.kind == _post && c.published && !c.muted);

    test('agree on which Posts are on the map', () async {
      final shown = (await snapshotPosts()).intersection(posts);
      expect(
        _names(shown),
        _names(_idsWhere((c) => c.kind == _post && c.eligible)),
      );
      expect(_names(await eligible(posts)), _names(shown));
    });

    test('differ on a muted Post, which stays on the map', () async {
      final id = _idOf(_cases.indexWhere((c) => c.label == 'own open Post'));
      expect(await eligible({id}), {id});
      expect(await snapshotPosts(), contains(id));

      await seeder.mute(id);
      addTearDown(() => seeder.unmute(id));

      expect(await snapshotPosts(), contains(id));
      expect(await eligible({id}), isEmpty);
    });
  });
}

/// Writes the rows behind the cases.
final class _Seeder {
  _Seeder(this._writer);

  final Connection _writer;
  int _anchors = 0;

  Future<void> _run(String sql, Map<String, Object?> parameters) =>
      _writer.execute(Sql.named(sql), parameters: parameters);

  Future<void> people() async {
    for (final (i, id) in _people.indexed) {
      await _run(
        '''
INSERT INTO public."user" (id, display_name, public_key)
VALUES (@id, @id, @key)
''',
        {'id': id, 'key': pgTestPublicKey('fe', i + 1)},
      );
    }
    for (final (blocker, blocked) in [
      (_blocksViewer, _viewer),
      (_viewer, _blockedByViewer),
    ]) {
      await _run(
        '''
INSERT INTO public.user_block (blocker_id, blocked_id, origin_id)
VALUES (@blocker, @blocked, @blocker)
''',
        {'blocker': blocker, 'blocked': blocked},
      );
    }
  }

  Future<void> beacon(String id, _Case c) => _run(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable,
   published_at, expires_at)
VALUES (@id, @author, @title, '', @kind, @status, false,
        CASE WHEN @published::boolean THEN now() - interval '1 day' END,
        now() + @expiresIn::text::interval)
''',
    {
      'id': id,
      'author': c.author,
      'title': c.kind == _post ? '' : 'Field activity',
      'kind': c.kind == _post ? 1 : 0,
      'status': c.status,
      'published': c.published,
      'expiresIn': c.kind == _request
          ? null
          : c.expired
          ? '-1 minute'
          : '1 day',
    },
  );

  Future<void> ownRequests(Set<String> ids, {required String by}) => _run(
    '''
INSERT INTO public.beacon
  (id, user_id, title, description, kind, status, is_discoverable, published_at)
SELECT id, @by, 'Field activity', '', 0, 0, false, now()
FROM unnest(@ids::text[]) AS id
''',
    {'ids': TypedValue(Type.textArray, ids.toList()), 'by': by},
  );

  Future<void> forward(String id) => _run(
    '''
INSERT INTO public.beacon_forward_edge (beacon_id, sender_id, recipient_id)
SELECT b.id, b.user_id, @viewer FROM public.beacon b WHERE b.id = @id
''',
    {'id': id, 'viewer': _viewer},
  );

  Future<void> participant(
    String id, {
    int role = BeaconParticipantRoleBits.addressee,
    int access = RoomAccessBits.admitted,
  }) => _run(
    '''
INSERT INTO public.beacon_participant
  (beacon_id, user_id, role, status, room_access)
VALUES (@id, @viewer, @role, 1, @access)
ON CONFLICT (beacon_id, user_id) DO UPDATE
SET role = EXCLUDED.role, room_access = EXCLUDED.room_access
''',
    {'id': id, 'viewer': _viewer, 'role': role, 'access': access},
  );

  Future<void> pin(String id, {String by = _viewer}) => _run(
    'INSERT INTO public.beacon_pinned (user_id, beacon_id) VALUES (@by, @id)',
    {'id': id, 'by': by},
  );

  Future<void> archive(String id) => _run(
    'INSERT INTO public.beacon_archived (user_id, beacon_id) VALUES (@by, @id)',
    {'id': id, 'by': _viewer},
  );

  Future<void> hide(String id, BeaconKind kind, {String by = _viewer}) => _run(
    '''
INSERT INTO public.field_hidden (viewer_id, target_kind, target_id)
VALUES (@by, @kind, @id)
''',
    {'id': id, 'by': by, 'kind': kind == _post ? 1 : 0},
  );

  Future<void> reject(String id, {String by = _viewer}) => _run(
    '''
INSERT INTO public.inbox_item (user_id, beacon_id, status)
VALUES (@by, @id, 2)
ON CONFLICT (user_id, beacon_id) DO UPDATE SET status = 2
''',
    {'id': id, 'by': by},
  );

  /// Mutes for good, or [until] an interval from now.
  Future<void> mute(String id, {String by = _viewer, String? until}) => _run(
    '''
INSERT INTO public.notification_beacon_mute (account_id, beacon_id, muted_until)
VALUES (@by, @id, now() + @until::text::interval)
''',
    {'id': id, 'by': by, 'until': until},
  );

  Future<void> unmute(String id) => _run(
    '''
DELETE FROM public.notification_beacon_mute
WHERE account_id = @by AND beacon_id = @id
''',
    {'id': id, 'by': _viewer},
  );

  /// The position the person gave the object on their map.
  Future<void> place(
    String id, {
    String by = _viewer,
    bool removed = false,
  }) async {
    await _writer.executeWithOwnerScopes(
      [by],
      '''
INSERT INTO public.constellation_anchor_cursor (viewer_id)
VALUES ('$by') ON CONFLICT (viewer_id) DO NOTHING
''',
    );
    await _writer.executeWithOwnerScopes(
      [by],
      '''
INSERT INTO public.constellation_anchor (
  id, viewer_id, beacon_id, x_units, y_units,
  coordinate_space_version, revision, placed_at
) VALUES (
  'CAfae${_anchors++}', '$by', '$id', 1, 1, 1, 0, 'epoch'::timestamptz
)
''',
    );
    if (!removed) return;
    // Removal keeps the row with its target id, but no longer points at it.
    await _writer.executeWithOwnerScopes(
      [by],
      '''
UPDATE public.constellation_anchor
SET beacon_id = NULL, is_unpinned = true, tombstone_at = now()
WHERE viewer_id = '$by' AND beacon_id = '$id'
''',
    );
  }
}

final class _Profiles extends Fake implements UserProfileBatchLookup {
  @override
  Future<Map<String, ConstellationPeerRecord>> constellationProfilesByIds(
    Iterable<String> ids,
  ) async => {
    for (final id in ids) id: ConstellationPeerRecord(id: id, displayName: id),
  };
}
