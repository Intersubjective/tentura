import 'package:injectable/injectable.dart';
import 'package:postgres/postgres.dart' show Type, TypedValue;

import 'package:tentura_server/domain/port/effective_limits_service.dart';
import 'package:tentura_server/domain/port/email_discoverability_port.dart';
import 'package:tentura_server/domain/util/contact_match_key_ring.dart';
import 'package:tentura_server/env.dart';

import '../database/contact_match_storage.dart';
import '../database/postgres_advisory_lock.dart';
import '../database/tentura_db.dart';

enum _CheckCache { none, read, readWrite }

@Injectable(as: EmailDiscoverabilityPort)
class EmailDiscoverabilityRepository implements EmailDiscoverabilityPort {
  EmailDiscoverabilityRepository(this._database, Env env, this._limits)
    : _keys = env.contactMatchKeyRing;

  final TenturaDb _database;
  final EffectiveLimitsService _limits;
  final ContactMatchKeyRing _keys;

  static String _enabledFor(String accountIdSql) =>
      '''
COALESCE(
  (SELECT enabled FROM public.user_privacy_setting WHERE user_id = $accountIdSql),
  true
)
''';

  @override
  Future<bool> getForAccount(String userId) async {
    final row = await _database
        .customSelect(
          'SELECT ${_enabledFor(r'$1')} AS enabled',
          variables: [Variable.withString(userId)],
        )
        .getSingle();
    return row.read<bool>('enabled');
  }

  @override
  Future<bool> setForAccount({
    required String userId,
    required bool enabled,
  }) async {
    final rows = await _database.customWriteReturning(
      r'''
INSERT INTO public.user_privacy_setting (user_id, enabled, explainer_dismissed)
VALUES ($1, $2, true)
ON CONFLICT (user_id) DO UPDATE
SET enabled = EXCLUDED.enabled, explainer_dismissed = true
RETURNING enabled
''',
      variables: [Variable.withString(userId), Variable.withBool(enabled)],
    );
    return rows.single.read<bool>('enabled');
  }

  @override
  Future<bool> isExplainerDismissedForAccount(String userId) async {
    final row = await _database
        .customSelect(
          r'''
SELECT COALESCE(
  (SELECT explainer_dismissed FROM public.user_privacy_setting WHERE user_id = $1),
  false
) AS dismissed
''',
          variables: [Variable.withString(userId)],
        )
        .getSingle();
    return row.read<bool>('dismissed');
  }

  @override
  Future<void> dismissExplainerForAccount(String userId) =>
      _database.customStatement(
        r'''
INSERT INTO public.user_privacy_setting (user_id, enabled, explainer_dismissed)
VALUES ($1, true, true)
ON CONFLICT (user_id) DO UPDATE SET explainer_dismissed = true
''',
        [userId],
      );

  @override
  Future<ContactCheckAnswer?> checkEmail(
    String callerId,
    String normalizedEmail, {
    bool useCache = false,
  }) async {
    final batch = await _check(
      callerId,
      {normalizedEmail},
      useCache ? _CheckCache.read : _CheckCache.none,
    );
    final answer = batch.answers[normalizedEmail];
    return answer == null
        ? null
        : (
            alreadyOnTentura: answer,
            reachedDailyLimit: batch.reachedDailyLimit,
          );
  }

  @override
  Future<ContactCheckBatch> checkEmailsBatch(
    String callerId,
    Set<String> normalizedEmails,
  ) => _check(callerId, normalizedEmails, _CheckCache.readWrite);

  Future<ContactCheckBatch> _check(
    String callerId,
    Set<String> emails,
    _CheckCache cache,
  ) async {
    if (emails.isEmpty) {
      return (answers: const <String, bool>{}, reachedDailyLimit: false);
    }
    return _database.withMutatingUser(callerId, () async {
      // Serialize cache lookup and charge for the same owner across batches
      // and import chunks. This lock never acquires an owner-graph lock.
      await lockAdvisoryScope(_database, 'contact-check:$callerId');
      final hashes = {
        if (cache != _CheckCache.none && _keys.newestVersion != null)
          for (final email in emails)
            email: _keys.hashNormalizedEmailForWrite(email).digest,
      };
      final cached = hashes.isEmpty
          ? const <String, bool>{}
          : await _readCache(callerId, [
              for (final hash in hashes.values) hash.bytes,
            ]);
      final answers = <String, bool>{};
      for (final MapEntry(key: email, value: hash) in hashes.entries) {
        final answer = cached[hash.toString()];
        if (answer != null) {
          // A cached match cannot outlive a block or a discoverability change.
          answers[email] =
              answer && await hasVisibleEmailMatch(callerId, [email]);
        }
      }

      final uncached = emails.difference(answers.keys.toSet());
      if (uncached.isEmpty) return (answers: answers, reachedDailyLimit: false);
      final limit = (await _limits.forOwner(callerId)).contactCheckDaily;
      final debit = await _debit(callerId, uncached.length, limit);
      final newAnswers = <String, bool>{
        for (final email in uncached.take(debit.charged))
          email: await hasVisibleEmailMatch(callerId, [email]),
      };
      if (cache == _CheckCache.readWrite &&
          hashes.isNotEmpty &&
          newAnswers.isNotEmpty) {
        await _writeCache(
          callerId,
          [
            for (final MapEntry(key: email, value: hash) in hashes.entries)
              if (newAnswers[email] case final answer?)
                (digest: hash.bytes, result: answer),
          ],
        );
      }
      return (
        answers: {...answers, ...newAnswers},
        reachedDailyLimit: debit.reachedLimit,
      );
    });
  }

  Future<({int charged, bool reachedLimit})> _debit(
    String callerId,
    int requested,
    int limit,
  ) async {
    if (limit == 0) return (charged: 0, reachedLimit: false);
    final inserted = await _database.customWriteReturning(
      r'''
INSERT INTO public.contact_check_usage (user_id, day, count)
VALUES ($1, public.utc_today(), least($2, $3))
ON CONFLICT (user_id, day) DO NOTHING
RETURNING count AS charged, count = $3 AS reached_limit
''',
      variables: [
        Variable.withString(callerId),
        Variable.withInt(requested),
        Variable.withInt(limit),
      ],
    );
    // Lock the existing row before computing the delta. This also serializes
    // with an older server that updates quota without the advisory lock.
    final rows = inserted.isNotEmpty
        ? inserted
        : await _database.customWriteReturning(
            r'''
WITH debit AS (
  SELECT day, least($2::integer, $3::integer - count) AS amount
  FROM public.contact_check_usage
  WHERE user_id = $1 AND day = public.utc_today() AND count < $3
  FOR UPDATE
)
UPDATE public.contact_check_usage AS usage
SET count = usage.count + debit.amount
FROM debit
WHERE usage.user_id = $1 AND usage.day = debit.day
RETURNING debit.amount AS charged, usage.count = $3 AS reached_limit
''',
            variables: [
              Variable.withString(callerId),
              Variable.withInt(requested),
              Variable.withInt(limit),
            ],
          );
    if (rows.isEmpty) return (charged: 0, reachedLimit: false);
    final row = rows.single;
    return (
      charged: row.read<int>('charged'),
      reachedLimit: row.read<bool>('reached_limit'),
    );
  }

  Future<Map<String, bool>> _readCache(
    String callerId,
    List<List<int>> digests,
  ) async {
    final rows = await _database
        .customSelect(
          r'''
SELECT encode(match_hmac, 'hex') AS digest, result
FROM public.contact_check_cache
WHERE owner_id = $1 AND match_hmac = ANY($2::bytea[])
  AND checked_at > statement_timestamp() - interval '24 hours'
''',
          variables: [
            Variable.withString(callerId),
            Variable(TypedValue(Type.byteArrayArray, digests)),
          ],
        )
        .get();
    return {
      for (final row in rows)
        row.read<String>('digest'): row.read<bool>('result'),
    };
  }

  Future<void> _writeCache(
    String callerId,
    List<({List<int> digest, bool result})> entries,
  ) => _database.customStatement(
    r'''
INSERT INTO public.contact_check_cache (owner_id, match_hmac, result)
SELECT $1, digest, result
FROM unnest($2::bytea[], $3::boolean[]) AS checked(digest, result)
ON CONFLICT (owner_id, match_hmac) DO UPDATE
SET result = excluded.result, checked_at = excluded.checked_at
''',
    [
      callerId,
      TypedValue(Type.byteArrayArray, [
        for (final entry in entries) entry.digest,
      ]),
      TypedValue(Type.booleanArray, [
        for (final entry in entries) entry.result,
      ]),
    ],
  );

  @override
  Future<bool> hasVisibleEmailMatch(
    String callerId,
    List<String> normalizedEmails,
  ) async {
    final versions = _keys.versions;
    final hashes = normalizedEmails
        .expand(
          (email) => _keys.candidateHashesForNormalizedEmail(email, versions),
        )
        .toList();
    final matches = await _database
        .customSelect(
          '''
SELECT EXISTS (
  SELECT 1
  $verifiedEmailMatchRowsSql
  WHERE ${_enabledFor('contact.account_id')}
'''
          r'''
    AND NOT public.block_hides($3, contact.account_id)
) AS matched
''',
          variables: [
            for (final parameter in emailMatchParameters(hashes))
              Variable(parameter),
            Variable.withString(callerId),
          ],
        )
        .getSingle();
    return matches.read<bool>('matched');
  }
}
