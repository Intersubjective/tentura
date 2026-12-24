import 'package:clock/clock.dart';
import 'package:drift_postgres/drift_postgres.dart';

import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/port/agent_budget_port.dart';

import '../database/tentura_db.dart';

final class AgentBudgetRepository implements AgentBudgetPort {
  const AgentBudgetRepository(this._db);

  final TenturaDb _db;
  static const _minute = Duration(seconds: 60);
  static const _forwardWindow = Duration(minutes: 5);
  static const _forwardThreshold = 20;

  @override
  Future<void> checkBurst(String grantId, DateTime now) async {
    final minute = now.microsecondsSinceEpoch ~/ _minute.inMicroseconds;
    final charged = await _db.customUpdate(
      r'''
INSERT INTO public.agent_call_window AS counter (grant_id, utc_minute, calls)
VALUES ($1::text::uuid, $2, 1)
ON CONFLICT (grant_id) DO UPDATE
SET utc_minute = excluded.utc_minute,
    calls = CASE WHEN counter.utc_minute < excluded.utc_minute
                THEN 1 ELSE counter.calls + 1 END
WHERE counter.utc_minute < excluded.utc_minute
   OR (counter.utc_minute = excluded.utc_minute AND counter.calls < 120)
''',
      variables: [Variable.withString(grantId), Variable.withInt(minute)],
    );
    if (charged == 1) return;
    final retryAt = DateTime.fromMicrosecondsSinceEpoch(
      (minute + 1) * _minute.inMicroseconds,
      isUtc: true,
    );
    throw RateLimitedException(retryAfterSeconds: _secondsUntil(retryAt, now));
  }

  @override
  Future<AgentBudgetOutcome<T>> runOutward<T>({
    required AgentPrincipal principal,
    required DateTime now,
    required int units,
    required bool forward,
    required Future<AgentBudgetEffect<T>> Function() perform,
    required Future<T> Function(int retryAfterSeconds) refuse,
    bool anonymous = false,
  }) => _db.withMutatingUser(anonymous ? '' : principal.userId, () async {
    final grant = principal.grantId;
    final utc = now.toUtc();
    final day = DateTime.utc(utc.year, utc.month, utc.day);
    final key = [Variable.withString(grant), _timestamp(day)];

    final reserved = await _db.customUpdate(
      r'''
INSERT INTO public.agent_budget_usage AS usage (grant_id, utc_day, units)
SELECT $1::text::uuid, ($2::timestamptz AT TIME ZONE 'UTC')::date, $3::bigint
WHERE $4::bigint IS NULL OR $3 <= $4
ON CONFLICT (grant_id, utc_day) DO UPDATE
SET units = usage.units + excluded.units
WHERE $4::bigint IS NULL OR usage.units <= $4 - excluded.units
''',
      variables: [
        ...key,
        Variable.withInt(units),
        Variable<int>(principal.policy.dailyOutwardBudget),
      ],
    );
    if (reserved == 0) {
      final retry = _secondsUntil(day.add(const Duration(days: 1)), utc);
      return (value: await refuse(retry), forwardAlertCount: null);
    }

    final effect = await perform();
    final refund = units - effect.performed;
    if (refund < 0 || effect.performed < 0) {
      throw StateError('MCP tool reported an invalid affected-person count');
    }
    if (refund > 0) {
      await _db.customUpdate(
        r'''
UPDATE public.agent_budget_usage SET units = units - $3
WHERE grant_id = $1::text::uuid
  AND utc_day = ($2::timestamptz AT TIME ZONE 'UTC')::date
''',
        variables: [...key, Variable.withInt(refund)],
      );
    }
    final alert = forward && effect.performed > 0
        ? await _recordForwards(grant, effect.performed)
        : null;
    return (value: effect.value, forwardAlertCount: alert);
  });

  Future<int?> _recordForwards(String grant, int recipients) async {
    final grantKey = Variable.withString(grant);
    // Both sides of UTC midnight share a forward window. The grant's call
    // counter row serializes this fold across its different daily usage rows.
    await _db
        .customSelect(
          'SELECT 1 FROM public.agent_call_window '
          r'WHERE grant_id = $1::text::uuid FOR UPDATE',
          variables: [grantKey],
        )
        .getSingle();
    final now = clock.now().toUtc();
    final recent = [grantKey, _timestamp(now.subtract(_forwardWindow))];
    await _db.customUpdate(
      'DELETE FROM public.agent_forward_window '
      r'WHERE grant_id = $1::text::uuid AND forwarded_at < $2',
      variables: recent,
    );
    final previous = await _db
        .customSelect(
          'SELECT coalesce(sum(recipients), 0)::bigint AS recipients '
          'FROM public.agent_forward_window '
          r'WHERE grant_id = $1::text::uuid AND forwarded_at >= $2',
          variables: recent,
        )
        .getSingle();
    await _db.customUpdate(
      r'''
INSERT INTO public.agent_forward_window AS history (grant_id, forwarded_at, recipients)
VALUES ($1::text::uuid, $2, $3)
ON CONFLICT (grant_id, forwarded_at) DO UPDATE
SET recipients = history.recipients + excluded.recipients
''',
      variables: [grantKey, _timestamp(now), Variable.withInt(recipients)],
    );
    final before = previous.read<int>('recipients');
    final after = before + recipients;
    return before <= _forwardThreshold && after > _forwardThreshold
        ? after
        : null;
  }

  static Variable<PgDateTime> _timestamp(DateTime value) =>
      Variable(PgDateTime(value), PgTypes.timestampWithTimezone);

  static int _secondsUntil(DateTime next, DateTime now) =>
      (next.difference(now).inMicroseconds / Duration.microsecondsPerSecond)
          .ceil();
}
