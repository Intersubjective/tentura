part of 'agent_eval_fixture.dart';

const arrangeByCirclesOwner = 'Ue7a100000004';
const arrangeByCirclesEmail = 'seed_eval_arrange@example.test';

final List<({String name, EvalCirclePerson person})> arrangeByCirclesPeople =
    _readCircleFixture();

List<({String name, EvalCirclePerson person})> _readCircleFixture() {
  final Object? data = jsonDecode(
    File('tool/agent_eval_fixtures/arrange-by-circles.json').readAsStringSync(),
  );
  if (data is! List<Object?>) {
    throw const FormatException('Expected an array of circle contacts');
  }
  final people = [
    for (final (index, row) in data.indexed)
      switch (row) {
        {'name': final String name, 'circle': final String circle}
            when name.trim().isNotEmpty && circle.trim().isNotEmpty =>
          (
            name: name.trim(),
            person: (
              personId:
                  'PHe7a4${(index + 1).toRadixString(16).padLeft(8, '0')}',
              circle: circle.trim(),
              pin: _readPin(row),
            ),
          ),
        _ => throw const FormatException('Invalid circle contact'),
      },
  ];
  if (people.map((p) => p.person.circle).toSet().length < 3 ||
      !people.any((p) => p.person.pin != null)) {
    throw const FormatException('Expected at least three circles and a pin');
  }
  return List.unmodifiable(people);
}

EvalPin? _readPin(Object? row) => switch (row) {
  {'pinned': true, 'xUnits': final num x, 'yUnits': final num y}
      when x.abs() <= kConstellationCoordinateMaxUnits &&
          y.abs() <= kConstellationCoordinateMaxUnits =>
    (
      xUnits: x.toDouble(),
      yUnits: y.toDouble(),
    ),
  Map<Object?, Object?>()
      when !row.containsKey('pinned') || row['pinned'] == false =>
    null,
  _ => throw const FormatException('Invalid pinned circle contact'),
};

Future<String> seedArrangeByCircles(Env env) =>
    _withSeedOwner(env, arrangeByCirclesOwner, (tx) async {
      const owner = arrangeByCirclesOwner;
      await _seedUser(
        tx,
        _fixtureContactKeys(env),
        owner,
        'Eval Circle Owner',
        arrangeByCirclesEmail,
      );
      await tx.execute(
        Sql.named('''
INSERT INTO public.constellation_anchor_cursor (viewer_id) VALUES (@owner)
ON CONFLICT DO NOTHING
'''),
        parameters: {'owner': owner},
      );
      for (final (:name, person: (:personId, circle: _, :pin))
          in arrangeByCirclesPeople) {
        await tx.execute(
          Sql.named('''
INSERT INTO public.phantom (id, owner_id, display_name)
VALUES (@id, @owner, @name) ON CONFLICT (id) DO NOTHING
'''),
          parameters: {'id': personId, 'owner': owner, 'name': name},
        );
        if (pin == null) continue;
        // Field preview reads live pins through their revision watermarks.
        // Insert both together and leave existing anchors unchanged on retry.
        await tx.execute(
          Sql.named('''
WITH pin AS (
  INSERT INTO public.constellation_anchor
    (id, viewer_id, phantom_id, x_units, y_units, coordinate_space_version,
     revision, placed_at)
  SELECT @anchor, @owner, @person, @x, @y, @space, 0, 'epoch'
  WHERE NOT EXISTS (
    SELECT 1 FROM public.constellation_anchor
    WHERE viewer_id = @owner AND target_kind = 'PHANTOM' AND target_id = @person
  )
  RETURNING viewer_id, target_kind, target_id, revision
)
INSERT INTO public.constellation_anchor_target_watermark
  (viewer_id, target_kind, target_id, revision)
SELECT viewer_id, target_kind, target_id, revision FROM pin
ON CONFLICT (viewer_id, target_kind, target_id)
DO UPDATE SET revision = EXCLUDED.revision
'''),
          parameters: {
            'anchor': 'CA${personId.substring(2)}',
            'owner': owner,
            'person': personId,
            'x': pin.xUnits,
            'y': pin.yUnits,
            'space': kConstellationCoordinateSpaceVersionV1,
          },
        );
      }
    });

Future<ArrangeOutcome> readArrangeByCirclesOutcome(
  Connection connection, {
  required String ownerId,
}) => connection.runTx(
  (tx) async {
    final parameters = {'owner': ownerId};
    final memberships = await tx.execute(
      Sql.named('''
SELECT p.id, t.name, t.id
FROM public.phantom_tag_member m
JOIN public.phantom p ON p.id = m.phantom_id AND p.owner_id = m.owner_id
JOIN public.person_tag t ON t.id = m.tag_id AND t.owner_id = m.owner_id
WHERE m.owner_id = @owner AND p.merged_at IS NULL
'''),
      parameters: parameters,
    );
    final anchors = await tx.execute(
      Sql.named('''
SELECT target_id, x_units, y_units FROM public.constellation_anchor
WHERE viewer_id = @owner AND target_kind = 'PHANTOM' AND tombstone_at IS NULL
'''),
      parameters: parameters,
    );
    final snapshots = await tx.execute(
      Sql.named('''
SELECT created_at FROM public.constellation_layout_snapshot
WHERE viewer_id = @owner AND reason = @rebuild
'''),
      parameters: {
        ...parameters,
        'rebuild': ConstellationLayoutSnapshotReason.rebuild.index,
      },
    );
    return (
      memberships: [
        for (final row in memberships)
          if (row.toList() case [
            final String id,
            final String tag,
            final String tagId,
          ])
            (personId: id, tagName: tag, tagId: tagId),
      ],
      anchors: {
        for (final row in anchors)
          if (row.toList() case [
            final String id,
            final double x,
            final double y,
          ])
            id: (xUnits: x, yUnits: y),
      },
      snapshots: [
        for (final row in snapshots)
          if (row.toList() case [final DateTime createdAt])
            (
              reason: ConstellationLayoutSnapshotReason.rebuild.name,
              createdAt: createdAt,
            ),
      ],
    );
  },
  settings: TransactionSettings(
    isolationLevel: IsolationLevel.repeatableRead,
    accessMode: AccessMode.readOnly,
  ),
);
