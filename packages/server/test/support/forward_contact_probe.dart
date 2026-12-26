import 'package:postgres/postgres.dart';

/// Contact outcome codes as `beacon_forward_edge.contact_outcome` stores them.
/// Spelled out here on purpose: a test must not read its expectation from the
/// production enum it checks.
const outcomeEngaged = 1;
const outcomeCantHelp = 2;
const outcomeIgnored = 3;
const outcomeRemoved = 4;
const outcomeNotForMe = 5;
const outcomeOpenedSilent = 6;
const outcomePassedOver = 7;
const outcomeNoEvidence = 8;

/// How a forward edge behaves towards its recipient's plain dismissal.
const ordinaryForward = 'ordinary forward';
const authorInvitation = 'author invitation';

/// The write `inbox_dismiss.graphql` makes through Hasura: status 2 with an
/// empty rejection message and nothing that names the action.
Future<void> dismissPlainly(
  Session db, {
  required String userId,
  required String beaconId,
  String privateNote = '',
  String rejectionMessage = '',
}) => db.execute(
  Sql.named('''
UPDATE public.inbox_item
SET status = 2, rejection_message = @message, private_note = @note
WHERE user_id = @user AND beacon_id = @beacon
'''),
  parameters: {
    'user': userId,
    'beacon': beaconId,
    'note': privateNote,
    'message': rejectionMessage,
  },
);

/// Puts an edge into the state an earlier decision left it in. A NULL
/// [outcome] makes the contact unresolved; any other one was recorded a day
/// ago, so an overwrite is visible in `contact_resolved_at` too.
Future<void> seedContactOutcome(Session db, String edgeId, int? outcome) =>
    db.execute(
      Sql.named('''
UPDATE public.beacon_forward_edge
SET contact_outcome = @outcome::smallint,
    contact_resolved_at = CASE WHEN @outcome::smallint IS NULL THEN NULL
      ELSE date_trunc('second', now()) - interval '1 day' END
WHERE id = @id
'''),
      parameters: {'id': edgeId, 'outcome': outcome},
    );

typedef ContactState = ({int? outcome, DateTime? resolvedAt, DateTime? readAt});

Future<ContactState> readContact(Session db, String edgeId) async {
  final row = (await db.execute(
    Sql.named('''
SELECT contact_outcome, contact_resolved_at, recipient_read_at
FROM public.beacon_forward_edge WHERE id = @id
'''),
    parameters: {'id': edgeId},
  )).single;
  return (
    outcome: row[0] as int?,
    resolvedAt: row[1] as DateTime?,
    readAt: row[2] as DateTime?,
  );
}

/// Records every value a statement leaves in `contact_outcome`, in order, so a
/// value that is overwritten later in the same transaction is still seen.
Future<void> installContactOutcomeAudit(Connection db) async {
  await db.execute('''
CREATE TABLE IF NOT EXISTS public.test_contact_outcome_audit (
  seq bigserial PRIMARY KEY, edge_id text NOT NULL, outcome smallint
)
''');
  await db.execute(r'''
CREATE OR REPLACE FUNCTION public.test_contact_outcome_audit() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
  INSERT INTO public.test_contact_outcome_audit (edge_id, outcome)
  VALUES (NEW.id, NEW.contact_outcome);
  RETURN NULL;
END
$$
''');
  await db.execute('''
CREATE OR REPLACE TRIGGER aaa_test_contact_outcome_audit
AFTER UPDATE ON public.beacon_forward_edge FOR EACH ROW
WHEN (OLD.contact_outcome IS DISTINCT FROM NEW.contact_outcome)
EXECUTE FUNCTION public.test_contact_outcome_audit()
''');
}

Future<void> clearContactOutcomeAudit(Connection db) =>
    db.execute('TRUNCATE public.test_contact_outcome_audit');

Future<List<int?>> auditedOutcomes(Connection db, String edgeId) async => [
  for (final row in await db.execute(
    Sql.named(
      'SELECT outcome FROM public.test_contact_outcome_audit '
      'WHERE edge_id = @id ORDER BY seq',
    ),
    parameters: {'id': edgeId},
  ))
    row.single as int?,
];

/// Installs `test_forward_kind(edge)`, which asks the database how it treats
/// an edge without naming the column, function or table that decides it: the
/// recipient plainly dismisses the still unanswered Request, and only an
/// ordinary forward is recorded as removed (4). The trial runs in a
/// subtransaction that is always rolled back.
Future<void> installForwardKindProbe(Connection db) => db.execute('''
CREATE OR REPLACE FUNCTION public.test_forward_kind(p_edge text) RETURNS text
LANGUAGE plpgsql AS \$\$
DECLARE
  _e record;
  _outcome smallint;
BEGIN
  SELECT * INTO STRICT _e FROM public.beacon_forward_edge WHERE id = p_edge;
  BEGIN
    UPDATE public.beacon_forward_edge
    SET contact_outcome = NULL, contact_resolved_at = NULL WHERE id = p_edge;
    INSERT INTO public.inbox_item (user_id, beacon_id, status)
    VALUES (_e.recipient_id, _e.beacon_id, 0)
    ON CONFLICT (user_id, beacon_id) DO UPDATE SET status = 0;
    UPDATE public.inbox_item
    SET status = 2, rejection_message = '', private_note = ''
    WHERE user_id = _e.recipient_id AND beacon_id = _e.beacon_id;
    SELECT contact_outcome INTO _outcome
    FROM public.beacon_forward_edge WHERE id = p_edge;
    RAISE EXCEPTION USING ERRCODE = 'ZZ999', MESSAGE = 'undo the trial';
  EXCEPTION WHEN SQLSTATE 'ZZ999' THEN
    NULL;
  END;
  RETURN CASE WHEN _outcome = $outcomeRemoved THEN '$ordinaryForward'
    ELSE '$authorInvitation' END;
END
\$\$
''');

Future<String> forwardKind(Connection db, String edgeId) async =>
    (await db.execute(
          Sql.named('SELECT public.test_forward_kind(@id)'),
          parameters: {'id': edgeId},
        )).single.single!
        as String;

/// Runs the probe at the two moments an author invitation is being made:
/// `edge` when a forward edge is inserted, `invite` just before the
/// `beacon_author_invite` row that links to it exists.
Future<void> installForwardKindTimeline(Connection db) async {
  await installForwardKindProbe(db);
  await db.execute('''
CREATE TABLE IF NOT EXISTS public.test_forward_kind_log (
  seq bigserial PRIMARY KEY, moment text NOT NULL, edge_id text NOT NULL,
  kind text NOT NULL
)
''');
  await db.execute(r'''
CREATE OR REPLACE FUNCTION public.test_log_forward_kind() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
  _edge text;
BEGIN
  _edge := CASE WHEN TG_TABLE_NAME = 'beacon_forward_edge'
    THEN to_jsonb(NEW)->>'id' ELSE to_jsonb(NEW)->>'forward_edge_id' END;
  INSERT INTO public.test_forward_kind_log (moment, edge_id, kind)
  VALUES (TG_ARGV[0], _edge, public.test_forward_kind(_edge));
  RETURN NEW;
END
$$
''');
  // Named to run after the production triggers that create the inbox row.
  await db.execute('''
CREATE OR REPLACE TRIGGER zzz_test_forward_kind_on_edge
AFTER INSERT ON public.beacon_forward_edge FOR EACH ROW
EXECUTE FUNCTION public.test_log_forward_kind('edge')
''');
  await db.execute('''
CREATE OR REPLACE TRIGGER aaa_test_forward_kind_on_invite
BEFORE INSERT ON public.beacon_author_invite FOR EACH ROW
WHEN (NEW.forward_edge_id IS NOT NULL)
EXECUTE FUNCTION public.test_log_forward_kind('invite')
''');
}

Future<void> removeForwardKindTimeline(Connection db) async {
  await db.execute(
    'DROP TRIGGER IF EXISTS zzz_test_forward_kind_on_edge '
    'ON public.beacon_forward_edge',
  );
  await db.execute(
    'DROP TRIGGER IF EXISTS aaa_test_forward_kind_on_invite '
    'ON public.beacon_author_invite',
  );
  await db.execute('DROP TABLE IF EXISTS public.test_forward_kind_log');
}

/// `(moment, kind)` in the order they were observed for one edge.
Future<List<(String, String)>> forwardKindTimeline(
  Connection db,
  String edgeId,
) async => [
  for (final row in await db.execute(
    Sql.named(
      'SELECT moment, kind FROM public.test_forward_kind_log '
      'WHERE edge_id = @id ORDER BY seq',
    ),
    parameters: {'id': edgeId},
  ))
    (row[0]! as String, row[1]! as String),
];
