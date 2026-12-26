import 'package:injectable/injectable.dart';

import 'package:tentura_server/domain/entity/beacon_kind.dart';
import 'package:tentura_server/domain/entity/quiet_forwards.dart';
import 'package:tentura_server/domain/port/quiet_forwards_port.dart';

import '../database/tentura_db.dart';

@Injectable(as: QuietForwardsPort)
final class QuietForwardsRepository implements QuietForwardsPort {
  const QuietForwardsRepository(this._database);

  final TenturaDb _database;

  /// The quiets of viewer `$1`, as [_quiet] reads them. One whose time is over
  /// is no longer shown, though the worker has yet to end it.
  static const _quietsSql = r'''
SELECT offer_id, sender_id, kind, started_at, ends_at
FROM public.quiet_forward_timed t
WHERE viewer_id = $1 AND ends_at > now()
  AND NOT EXISTS (
    SELECT 1 FROM public.quiet_forward_manual m
    WHERE m.viewer_id = t.viewer_id AND m.sender_id = t.sender_id)
UNION ALL
SELECT NULL, sender_id, NULL, started_at, NULL
FROM public.quiet_forward_manual WHERE viewer_id = $1
''';

  @override
  Future<QuietForwards> of(String viewerId) async {
    // One statement, so that an answered question and its quiet never show
    // together.
    final rows = await _database
        .customSelect(
          '''
SELECT false AS is_offer, q.* FROM ($_quietsSql) q
UNION ALL
SELECT true, id, sender_id, kind, NULL, NULL
FROM public.quiet_forward_offer WHERE viewer_id = \$1
ORDER BY sender_id, kind
''',
          variables: [Variable<String>(viewerId)],
        )
        .get();
    return (
      offers: [
        for (final row in rows)
          if (row.read<bool>('is_offer'))
            (
              id: row.read<String>('offer_id'),
              senderId: row.read<String>('sender_id'),
              kind: BeaconKind.fromValue(row.read<int>('kind')),
            ),
      ],
      quiets: [
        for (final row in rows)
          if (!row.read<bool>('is_offer')) _quiet(row),
      ],
    );
  }

  @override
  Future<ActiveQuiet?> acceptOffer({
    required String viewerId,
    required String offerId,
  }) => _change(viewerId, () async {
    await _database
        .customSelect(
          r'''
WITH accepted AS (
  DELETE FROM public.quiet_forward_offer WHERE viewer_id = $1 AND id = $2
  RETURNING *
)
SELECT public.quiet_forward_begin(viewer_id, sender_id, kind, id)::text
FROM accepted
''',
          variables: [Variable<String>(viewerId), Variable<String>(offerId)],
        )
        .get();
    final row = await _database
        .customSelect(
          'SELECT * FROM ($_quietsSql) q WHERE offer_id = \$2',
          variables: [Variable<String>(viewerId), Variable<String>(offerId)],
        )
        .getSingleOrNull();
    return row == null ? null : _quiet(row);
  });

  /// The misses that led to the question are used up with it: "quiet
  /// automatically", switched on later, must not act on them.
  @override
  Future<bool> declineOffer({
    required String viewerId,
    required String offerId,
  }) => _change(viewerId, () async {
    final withdrawn = await _database
        .customSelect(
          r'''
WITH withdrawn AS (
  DELETE FROM public.quiet_forward_offer o
  USING public.quiet_forward_offer declined
  WHERE declined.viewer_id = $1 AND declined.id = $2
    AND o.viewer_id = declined.viewer_id AND o.sender_id = declined.sender_id
  RETURNING o.*
), refused AS (
  INSERT INTO public.quiet_forward_refusal (viewer_id, sender_id)
  SELECT DISTINCT viewer_id, sender_id FROM withdrawn
  ON CONFLICT (viewer_id, sender_id) DO NOTHING
)
SELECT public.quiet_forward_clear(viewer_id, sender_id, kind, now())::text
FROM withdrawn
''',
          variables: [Variable<String>(viewerId), Variable<String>(offerId)],
        )
        .get();
    return withdrawn.isNotEmpty;
  });

  @override
  Future<String> quietSender({
    required String viewerId,
    required String senderId,
  }) => _change(viewerId, () async {
    await _database.customUpdate(
      r'''
WITH withdrawn AS (
  DELETE FROM public.quiet_forward_offer
  WHERE viewer_id = $1 AND sender_id = $2
)
INSERT INTO public.quiet_forward_manual (viewer_id, sender_id)
VALUES ($1, $2)
ON CONFLICT (viewer_id, sender_id) DO NOTHING
''',
      variables: [Variable<String>(viewerId), Variable<String>(senderId)],
    );
    final row = await _database
        .customSelect(
          'SELECT change_id FROM public.quiet_forward_manual '
          r'WHERE viewer_id = $1 AND sender_id = $2',
          variables: [Variable<String>(viewerId), Variable<String>(senderId)],
        )
        .getSingle();
    return row.read<String>('change_id');
  });

  @override
  Future<bool> undoQuietSender({
    required String viewerId,
    required String changeId,
  }) => _change(viewerId, () async {
    final undone = await _database.customUpdate(
      'DELETE FROM public.quiet_forward_manual '
      r'WHERE viewer_id = $1 AND change_id = $2',
      variables: [Variable<String>(viewerId), Variable<String>(changeId)],
    );
    return undone > 0;
  });

  @override
  Future<void> showAsUsual({
    required String viewerId,
    required String senderId,
  }) => _change(viewerId, () async {
    await _database
        .customSelect(
          r'''
WITH manual AS (
  DELETE FROM public.quiet_forward_manual
  WHERE viewer_id = $1 AND sender_id = $2 RETURNING viewer_id, sender_id
), timed AS (
  DELETE FROM public.quiet_forward_timed
  WHERE viewer_id = $1 AND sender_id = $2 RETURNING viewer_id, sender_id, kind
), ended AS (
  SELECT viewer_id, sender_id, kind FROM timed
  UNION
  SELECT viewer_id, sender_id, kind::smallint
  FROM manual CROSS JOIN string_to_table($3, ',') AS kind
)
SELECT public.quiet_forward_clear(viewer_id, sender_id, kind, now())::text
FROM ended
''',
          variables: [
            Variable<String>(viewerId),
            Variable<String>(senderId),
            Variable<String>(BeaconKind.values.map((k) => k.value).join(',')),
          ],
        )
        .get();
  });

  @override
  Future<int> expireDue({required int limit}) async {
    final row = await _database
        .customSelect(
          r'SELECT public.quiet_forward_expire($1::integer) AS viewers',
          variables: [Variable<int>(limit)],
        )
        .getSingle();
    return row.read<int>('viewers');
  }

  /// Runs [action] alone among everything that changes [viewerId]'s quiets.
  Future<T> _change<T>(String viewerId, Future<T> Function() action) =>
      _database.withMutatingUser(viewerId, () async {
        await _database
            .customSelect(
              r'SELECT public.quiet_forward_lock($1)::text',
              variables: [Variable<String>(viewerId)],
            )
            .get();
        return action();
      });

  static ActiveQuiet _quiet(QueryRow row) {
    final kind = row.readNullable<int>('kind');
    return (
      senderId: row.read<String>('sender_id'),
      kind: kind == null ? null : BeaconKind.fromValue(kind),
      source: kind == null
          ? QuietSource.manual
          : row.readNullable<String>('offer_id') == null
          ? QuietSource.automatic
          : QuietSource.acceptedOffer,
      // Drift cannot read<DateTime> a customSelect timestamptz.
      startedAt: (row.data['started_at']! as DateTime).toUtc(),
      endsAt: (row.data['ends_at'] as DateTime?)?.toUtc(),
    );
  }
}
