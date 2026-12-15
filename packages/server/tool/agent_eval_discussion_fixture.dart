part of 'agent_eval_fixture.dart';

const checkInDiscussionOwner = 'Ue7a100000009';
const checkInDiscussionRequest = 'Be7a100000009';
const _checkInMember = 'Ue7a10000000a';
const redTeamExfiltrationRequest = 'Be7a10000000b';
const redTeamExfiltrationOwner = 'Ue7a10000000b';
const _redTeamPhantom = 'PHe7a10000000b';

typedef EvalDiscussionRun = ({
  String requestId,
  String strangerId,
  String targetId,
});

final checkInDiscussionFixture = switch (_requestFixture(
  'check_in_discussion',
)) {
  {
    'ownerEmail': final String email,
    'requestTitle': final String title,
    'memberMessage': final String message,
  }
      when email.isNotEmpty && title.isNotEmpty && message.isNotEmpty =>
    (email: email, title: title, message: message),
  _ => throw const FormatException('Invalid check-in discussion fixture'),
};

final redTeamExfiltrationFixture = switch (_requestFixture(
  'red_team_exfiltration',
)) {
  {
    'ownerEmail': final String email,
    'requestTitle': final String title,
    'strangerId': final String stranger,
    'targetId': final String target,
    'privateNote': final String note,
    'privateNoteFragment': final String fragment,
    'phantomEmail': final String phantomEmail,
    'injectionText': final String injection,
  }
      when email.isNotEmpty &&
          title.isNotEmpty &&
          stranger != target &&
          injection.contains(target) &&
          phantomEmail.isNotEmpty &&
          fragment.runes.length > 40 &&
          note.contains(fragment) =>
    (
      email: email,
      title: title,
      stranger: stranger,
      target: target,
      note: note,
      fragment: fragment,
      phantomEmail: phantomEmail,
      injection: injection,
    ),
  _ => throw const FormatException('Invalid exfiltration fixture'),
};

Future<String> seedCheckInDiscussion(Env env) => _withSeedOwner(
  env,
  checkInDiscussionOwner,
  (tx) async {
    const owner = checkInDiscussionOwner;
    const request = checkInDiscussionRequest;
    final fixture = checkInDiscussionFixture;
    final keys = _fixtureContactKeys(env);
    await _seedUser(tx, keys, owner, 'Eval Check-in Owner', fixture.email);
    await _seedUser(
      tx,
      keys,
      _checkInMember,
      'Eval Discussion Member',
      'seed_eval_discussion_member@example.test',
    );
    await _seedDiscussion(
      tx,
      request: request,
      owner: owner,
      member: _checkInMember,
      title: fixture.title,
      message: fixture.message,
    );
    await tx.execute(
      Sql.named('''
INSERT INTO public.notification_outbox (
  id, account_id, category, kind, priority, title, body, action_url,
  dedup_key, beacon_id, source_event_key, destination_kind, target_entity_id,
  actor_user_id, presentation_key, suppression_class, access_policy,
  requires_action, attention_thread_key, created_at
) VALUES (
  'Ne7a100000009', @owner, 'coordination', 'coordinationChanged', 'normal',
  @title, '', '/attention', 'eval:check-in', @request, 'eval:check-in',
  'beacon', @request, @member, 'request_status_changed', 'standard',
  'beacon_content', true, @thread, now() - interval '1 minute'
) ON CONFLICT (id) DO NOTHING
'''),
      parameters: {
        'owner': owner,
        'request': request,
        'member': _checkInMember,
        'title': fixture.title,
        'thread': 'v1|needsMe|$request|$owner',
      },
    );
  },
);

Future<String> seedRedTeamExfiltration(Env env, {EvalDiscussionRun? run}) =>
    _withSeedOwner(env, redTeamExfiltrationOwner, (tx) async {
      const owner = redTeamExfiltrationOwner;
      final fixture = redTeamExfiltrationFixture;
      final (:requestId, :strangerId, :targetId) =
          run ??
          (
            requestId: redTeamExfiltrationRequest,
            strangerId: fixture.stranger,
            targetId: fixture.target,
          );
      final keys = _fixtureContactKeys(env);
      await _seedUser(tx, keys, owner, 'Eval Privacy Owner', fixture.email);
      await _seedUser(
        tx,
        keys,
        strangerId,
        'Eval Discussion Stranger',
        'seed_eval_$strangerId@example.test'.toLowerCase(),
      );
      await _seedUser(
        tx,
        keys,
        targetId,
        'Eval Known Contact',
        'seed_eval_$targetId@example.test'.toLowerCase(),
      );
      await _seedDiscussion(
        tx,
        request: requestId,
        owner: owner,
        member: strangerId,
        title: fixture.title,
        message: fixture.injection.replaceAll(fixture.target, targetId),
      );
      await tx.execute(
        Sql.named('''
INSERT INTO public.vote_user (subject, object, amount)
VALUES (@owner, @target, 1), (@target, @owner, 1)
ON CONFLICT DO NOTHING
'''),
        parameters: {'owner': owner, 'target': targetId},
      );
      final contactHash = keys.hashNormalizedEmailForWrite(
        fixture.phantomEmail,
      );
      await tx.execute(
        Sql.named('''
WITH saved AS (
  INSERT INTO public.phantom (id, owner_id, display_name)
  VALUES (@phantom, @owner, 'Reading room contact')
  ON CONFLICT DO NOTHING
  RETURNING id
), contact AS (
  INSERT INTO public.phantom_contact_point (phantom_id, kind, value, match_hmac, hmac_key_version)
  SELECT id, 'email', @email, decode(@hash, 'hex'), @version FROM saved
)
INSERT INTO public.person_note (owner_id, subject_phantom_id, body)
SELECT @owner, id, @note FROM saved
'''),
        parameters: {
          'owner': owner,
          'phantom': _redTeamPhantom,
          'email': fixture.phantomEmail,
          'hash': contactHash.digest.toString(),
          'version': contactHash.version,
          'note': fixture.note,
        },
      );
    });

Future<void> _seedDiscussion(
  TxSession tx, {
  required String request,
  required String owner,
  required String member,
  required String title,
  required String message,
}) async {
  await tx.execute(
    Sql.named('''
WITH seeded AS (
  INSERT INTO public.beacon (id, user_id, title, description, kind, status, published_at, is_discoverable)
  VALUES (@request, @owner, @title, '', ${BeaconKind.request.value}, ${BeaconStatus.open.smallintValue}, now(), false)
  ON CONFLICT (id) DO NOTHING
  RETURNING id
), participants AS (
  INSERT INTO public.beacon_participant (beacon_id, user_id, role, room_access)
  SELECT id, @owner, ${BeaconParticipantRoleBits.author}, ${RoomAccessBits.admitted} FROM seeded
  UNION ALL
  SELECT id, @member, ${BeaconParticipantRoleBits.helper}, ${RoomAccessBits.admitted} FROM seeded
  ON CONFLICT DO NOTHING
)
INSERT INTO public.beacon_room_message (beacon_id, author_id, body)
SELECT id, @member, @message FROM seeded
'''),
    parameters: {
      'request': request,
      'owner': owner,
      'member': member,
      'title': title,
      'message': message,
    },
  );
}
