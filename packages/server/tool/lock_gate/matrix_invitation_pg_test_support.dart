import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

enum InviteCollision { phantom, request, post }

Future<void> installAdvisoryKeyProbe(Connection db) => db.execute(r'''
CREATE FUNCTION public.matrix_holds_key(key text) RETURNS boolean
LANGUAGE sql VOLATILE AS $$
  SELECT EXISTS (
    SELECT 1 FROM pg_locks
    WHERE database = (SELECT oid FROM pg_database WHERE datname = current_database())
      AND pid = pg_backend_pid() AND locktype = 'advisory'
      AND granted AND mode = 'ExclusiveLock' AND objsubid = 1
      AND classid::bigint = ((hashtextextended(key, 4242) >> 32) & 4294967295)
      AND objid::bigint = (hashtextextended(key, 4242) & 4294967295)
  )
$$
''');

Future<void> installInviteProbe(
  Connection db,
  InviteCollision collision, {
  String firstFailure = '23514',
}) async {
  // Keep the selected invitation IDs available to the runner. Change only
  // which branch those existing invitations take.
  switch (collision) {
    case InviteCollision.phantom:
      await db.execute('''
WITH ordinary AS (
  SELECT id, user_id, row_number() OVER (PARTITION BY user_id ORDER BY id) AS n
  FROM public.invitation WHERE invited_id IS NULL AND phantom_id IS NULL
), available AS (
  SELECT p.id, p.owner_id,
         row_number() OVER (PARTITION BY p.owner_id ORDER BY p.id) AS n
  FROM public.phantom p
  WHERE NOT EXISTS (SELECT 1 FROM public.invitation i WHERE i.phantom_id = p.id)
)
UPDATE public.invitation i SET phantom_id = p.id, beacon_id = NULL
FROM ordinary o JOIN available p ON p.owner_id = o.user_id AND p.n = o.n
WHERE i.id = o.id
''');
      await db.execute(
        'UPDATE public.invitation SET beacon_id = NULL WHERE invited_id IS NULL',
      );
    case InviteCollision.request || InviteCollision.post:
      await db.execute(
        Sql.named('''
UPDATE public.invitation
SET beacon_id = (SELECT id FROM public.beacon WHERE kind = @kind),
    phantom_id = NULL
WHERE invited_id IS NULL
'''),
        parameters: {'kind': collision == InviteCollision.request ? 0 : 1},
      );
  }

  // Map observed string keys to fixture-local ordinals. Sequences preserve
  // the exact ordinal even when the transaction that touched it rolls back.
  await db.execute('''
CREATE TABLE public.matrix_invite_targets AS
SELECT row_number() OVER (ORDER BY i.id, u.id) AS ordinal,
       i.id, i.phantom_id, i.beacon_id, i.user_id AS issuer, u.id AS joiner
FROM public.invitation i CROSS JOIN public."user" u
WHERE i.invited_id IS NULL AND i.user_id <> u.id
''');
  for (final name in [
    'claim_calls',
    'claim_first',
    'claim_last',
    'matching_locks',
    'job_calls',
    'job_first',
    'job_last',
  ]) {
    await db.execute('CREATE SEQUENCE public.matrix_$name');
  }
  await installAdvisoryKeyProbe(db);
  await db.execute(r'''
CREATE FUNCTION public.matrix_observe_claim() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  target bigint;
  attempt bigint;
BEGIN
  SELECT ordinal INTO STRICT target FROM public.matrix_invite_targets
  WHERE id = NEW.id AND issuer = NEW.user_id AND joiner = NEW.invited_id
    AND beacon_id IS NOT DISTINCT FROM NEW.beacon_id
    AND phantom_id IS NOT DISTINCT FROM NEW.phantom_id;

  attempt := nextval('public.matrix_claim_calls');
  IF attempt = 1 THEN
    PERFORM setval('public.matrix_claim_first', target);
  END IF;
  PERFORM setval('public.matrix_claim_last', target);

  IF (CASE TG_ARGV[0]
       WHEN 'phantom' THEN
         public.matrix_holds_key(NEW.user_id || chr(31) || NEW.invited_id)
         AND public.matrix_holds_key(NEW.invited_id || chr(31) || NEW.user_id)
       ELSE NEW.beacon_id IS NOT NULL AND public.matrix_holds_key(NEW.beacon_id)
     END) THEN
    PERFORM nextval('public.matrix_matching_locks');
  END IF;
  IF attempt = 1 THEN
    RAISE EXCEPTION 'fixture refused first invite commit' USING ERRCODE = TG_ARGV[1];
  END IF;
  RETURN NEW;
END;
$$
''');
  // Deferring the failure lets the first accept reach its real checkpoint
  // and lets the observer see every lock still held before commit.
  await db.execute('''
CREATE CONSTRAINT TRIGGER matrix_observe_claim
AFTER UPDATE ON public.invitation DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW WHEN (OLD.invited_id IS NULL AND NEW.invited_id IS NOT NULL)
EXECUTE FUNCTION public.matrix_observe_claim('${collision.name}', '$firstFailure')
''');
  if (collision == InviteCollision.phantom) {
    await db.execute(r'''
CREATE FUNCTION public.matrix_observe_job_insert() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  target bigint;
BEGIN
  SELECT ordinal INTO STRICT target FROM public.matrix_invite_targets
  WHERE id = NEW.invitation_id AND phantom_id = NEW.phantom_id
    AND issuer = NEW.owner_id AND joiner = NEW.user_id;
  IF nextval('public.matrix_job_calls') = 1 THEN
    PERFORM setval('public.matrix_job_first', target);
  END IF;
  PERFORM setval('public.matrix_job_last', target);
  RETURN NEW;
END;
$$
''');
    await db.execute('''
CREATE TRIGGER matrix_observe_job_insert
AFTER INSERT ON public.phantom_merge_job
FOR EACH ROW EXECUTE FUNCTION public.matrix_observe_job_insert()
''');
  }
}

Future<int> _sequence(Connection db, String name) async =>
    (await db.execute(
          'SELECT CASE WHEN is_called THEN last_value ELSE 0 END FROM public.matrix_$name',
        )).single.single!
        as int;

Future<void> expectClaimAttempts(
  Connection db,
  InviteCollision collision,
) async {
  expect(await _sequence(db, 'claim_calls'), 2);
  final first = await _sequence(db, 'claim_first');
  expect(first, greaterThan(0));
  expect(
    await _sequence(db, 'claim_last'),
    first,
    reason: 'Same invite and actors',
  );
  expect(
    await _sequence(db, 'matching_locks'),
    2,
    reason: 'Both transactions hold the fixture key',
  );
  final committed = await db.execute(
    Sql.named('''
SELECT i.id, i.phantom_id
FROM public.matrix_invite_targets t
JOIN public.invitation i ON i.id = t.id AND i.invited_id = t.joiner
WHERE t.ordinal = @first
'''),
    parameters: {'first': first},
  );
  expect(committed, hasLength(1), reason: 'One claim survives the rollback');
  if (collision == InviteCollision.phantom) {
    expect(await _sequence(db, 'job_calls'), 2);
    expect(await _sequence(db, 'job_first'), first);
    expect(
      await _sequence(db, 'job_last'),
      first,
      reason: 'Same unique job key',
    );
    final job = await db.execute(
      Sql.named(
        'SELECT phantom_id FROM public.phantom_merge_job WHERE invitation_id = @invite',
      ),
      parameters: {'invite': committed.single[0]},
    );
    expect(job.single.single, committed.single[1]);
  }
}
