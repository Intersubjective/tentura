import 'dart:convert';
import 'dart:io';

import 'package:injectable/injectable.dart';

import 'package:tentura_server/consts.dart';
import 'package:tentura_server/domain/capability/capability_evidence_models.dart';
import 'package:tentura_server/domain/entity/account_credential_entity.dart';
import 'package:tentura_server/domain/entity/agent_auth.dart';
import 'package:tentura_server/domain/entity/user_entity.dart';
import 'package:tentura_server/domain/exception.dart';
import 'package:tentura_server/domain/exception_codes.dart';
import 'package:tentura_server/domain/port/closure_repository_port.dart';
import 'package:tentura_server/domain/port/meritrank_repository_port.dart';
import 'package:tentura_server/domain/port/user_repository_port.dart';
import 'package:tentura_server/domain/port/vote_user_friendship_lookup_port.dart';
import 'package:tentura_server/domain/port/witness_window_port.dart';
import 'package:tentura_server/domain/use_case/beacon_case.dart';
import 'package:tentura_server/domain/use_case/closure_expiry_fixture_case.dart';
import 'package:tentura_server/domain/use_case/closure_finalize_sweep_case.dart';
import 'package:tentura_server/domain/use_case/email_auth_case.dart';
import 'package:tentura_server/domain/use_case/invitation_case.dart';
import 'package:tentura_server/domain/use_case/qa_agent_grant_fixture_case.dart';
import 'package:tentura_server/domain/use_case/user_trust_edge_case.dart';
import 'package:tentura_server/domain/util/email_auth_util.dart';

import '_base_controller.dart';
import '../http/cookies.dart';
import '../http/json_body.dart';
import '../http/qa_request_gate.dart';
import 'websocket/session/qa_realtime_socket_gate.dart';

@Injectable(order: 3)
final class QaIntegrationController extends BaseController {
  const QaIntegrationController(
    super.env,
    this._emailAuthCase,
    this._userRepository,
    this._invitationCase,
    this._friendshipLookup,
    this._realtimeSocketGate,
    this._userTrustEdgeCase,
    this._meritrank,
    this._witnessWindow,
    this._closureRepository,
    this._closureFinalizeSweep,
  );

  final EmailAuthCase _emailAuthCase;
  final UserRepositoryPort _userRepository;
  final InvitationCase _invitationCase;
  final VoteUserFriendshipLookupPort _friendshipLookup;
  final QaRealtimeSocketGate _realtimeSocketGate;
  final UserTrustEdgeCase _userTrustEdgeCase;
  final MeritrankRepositoryPort _meritrank;
  final WitnessWindowPort _witnessWindow;
  final ClosureRepositoryPort _closureRepository;
  final ClosureFinalizeSweepCase _closureFinalizeSweep;

  Future<Response> bootstrap(Request request) async {
    if (!isQaRequestAllowed(request, env)) {
      return Response.notFound(null);
    }

    final body = await readJsonObject(request);
    if (body == null) {
      return invalidJsonBodyResponse();
    }

    final runId = (body['runId'] as String? ?? '').trim().toLowerCase();
    if (runId.isEmpty) {
      return Response.badRequest(body: 'runId is required');
    }
    if (!RegExp(r'^[a-z0-9_-]{3,64}$').hasMatch(runId)) {
      return Response.badRequest(body: 'runId must match [a-z0-9_-]{3,64}');
    }

    final authorEmail = _normalizeQaEmail(
      body['authorEmail'] as String? ?? 'it-author-$runId@test.tentura.local',
    );
    final helperEmail = _normalizeQaEmail(
      body['helperEmail'] as String? ?? 'it-helper-$runId@test.tentura.local',
    );
    if (authorEmail == null || helperEmail == null) {
      return Response.badRequest(body: 'invalid QA email');
    }

    final author = await _ensureQaUser(authorEmail);
    final helper = await _ensureQaUser(helperEmail);
    _realtimeSocketGate
      ..registerBootstrappedUser(author.id)
      ..registerBootstrappedUser(helper.id);
    await _ensureFriendship(
      a: author,
      b: helper,
      addresseeName: 'IT helper $runId',
    );

    return Response.ok(
      jsonEncode({
        'authorEmail': authorEmail,
        'authorUserId': author.id,
        'helperEmail': helperEmail,
        'helperUserId': helper.id,
      }),
      headers: _jsonNoStore,
    );
  }

  /// Four-role witness-admission fixture (G3b): Alice/Eve each mutually
  /// befriend Carol (so both see her as an equally visible forward
  /// candidate); Alice alone casts a one-way explicit vouch for Bob (Bob
  /// does not vouch back) — the single controlled variable the resulting
  /// browser test exercises. Distinct from [bootstrap]'s two-role contract;
  /// existing bootstrap-based integration tests are unaffected.
  Future<Response> witnessFixture(Request request) async {
    if (!isQaRequestAllowed(request, env)) {
      return Response.notFound(null);
    }

    final body = await readJsonObject(request);
    if (body == null) {
      return invalidJsonBodyResponse();
    }

    final runId = (body['runId'] as String? ?? '').trim().toLowerCase();
    if (runId.isEmpty) {
      return Response.badRequest(body: 'runId is required');
    }
    if (!RegExp(r'^[a-z0-9_-]{3,64}$').hasMatch(runId)) {
      return Response.badRequest(body: 'runId must match [a-z0-9_-]{3,64}');
    }

    final emails = {
      for (final role in const ['alice', 'bob', 'carol', 'eve'])
        role: _normalizeQaEmail('it-$role-$runId@test.tentura.local'),
    };
    if (emails.values.any((e) => e == null)) {
      return Response.badRequest(body: 'invalid QA email');
    }

    final alice = await _ensureQaUser(emails['alice']!);
    final bob = await _ensureQaUser(emails['bob']!);
    final carol = await _ensureQaUser(emails['carol']!);
    final eve = await _ensureQaUser(emails['eve']!);
    _realtimeSocketGate
      ..registerBootstrappedUser(alice.id)
      ..registerBootstrappedUser(bob.id)
      ..registerBootstrappedUser(carol.id)
      ..registerBootstrappedUser(eve.id);

    // Bob and Carol must be mutually reachable contacts before Bob can
    // select her as a direct forward recipient at all (D8/§16.1 "direct
    // request routing requires mutual visibility") — separate from, and
    // upstream of, the witness-admission graph below.
    await _ensureFriendship(
      a: bob,
      b: carol,
      addresseeName: 'IT carol-bob $runId',
    );
    await _ensureFriendship(
      a: alice,
      b: carol,
      addresseeName: 'IT carol $runId',
    );
    await _ensureFriendship(
      a: eve,
      b: carol,
      addresseeName: 'IT carol-eve $runId',
    );
    await _userTrustEdgeCase.setUserVote(
      subjectUserId: alice.id,
      objectUserId: bob.id,
      amount: 1,
    );
    // Witness-window SQL only considers peers with forward_mr > 0. A one-way
    // vote alone may not yield a usable MR score before G3b probes the band;
    // seed the same Alice→Bob edge G3a uses, then invalidate cached windows.
    await _meritrank.putEdge(
      nodeA: alice.id,
      nodeB: bob.id,
      weight: 0.85,
    );
    await _witnessWindow.invalidateFor(userId: alice.id);
    await _witnessWindow.invalidateFor(userId: bob.id);
    await _witnessWindow.bumpMrEpoch();
    // Fresh close-ack e_out ≈ 1/3; network score is m*e_out vs theta 0.30, so
    // Bob must be admitted with m≈1 or the band stays empty. Pre-seed Alice's
    // window so G3b does not depend on floor/MR ordering races.
    await _witnessWindow.storeWindow(
      egoId: alice.id,
      normalizedContext: '',
      weights: [
        WitnessWeight(
          witnessUserId: bob.id,
          m: 1,
          admitted: true,
        ),
      ],
    );

    return Response.ok(
      jsonEncode({
        'aliceEmail': emails['alice'],
        'aliceUserId': alice.id,
        'bobEmail': emails['bob'],
        'bobUserId': bob.id,
        'carolEmail': emails['carol'],
        'carolUserId': carol.id,
        'eveEmail': emails['eve'],
        'eveUserId': eve.id,
      }),
      headers: _jsonNoStore,
    );
  }

  /// Closure e2e fixture (A25): an author and three helpers, each helper
  /// mutually befriended with the author, plus one published request with an
  /// acknowledged offer from each helper.
  Future<Response> closureFixture(Request request) async {
    if (!isQaRequestAllowed(request, env)) {
      return Response.notFound(null);
    }

    final body = await readJsonObject(request);
    if (body == null) {
      return invalidJsonBodyResponse();
    }

    final runId = (body['runId'] as String? ?? '').trim().toLowerCase();
    if (runId.isEmpty) {
      return Response.badRequest(body: 'runId is required');
    }
    if (!RegExp(r'^[a-z0-9_-]{3,64}$').hasMatch(runId)) {
      return Response.badRequest(body: 'runId must match [a-z0-9_-]{3,64}');
    }

    final authorEmail = _normalizeQaEmail(
      'it-author-$runId@test.tentura.local',
    );
    final helperEmails = [
      for (var i = 1; i <= 3; i++)
        _normalizeQaEmail('it-helper$i-$runId@test.tentura.local'),
    ];
    if (authorEmail == null || helperEmails.any((e) => e == null)) {
      return Response.badRequest(body: 'invalid QA email');
    }

    final author = await _ensureQaUser(authorEmail);
    _realtimeSocketGate.registerBootstrappedUser(author.id);
    final helpers = <UserEntity>[];
    for (final email in helperEmails) {
      final helper = await _ensureQaUser(email!);
      _realtimeSocketGate.registerBootstrappedUser(helper.id);
      await _ensureFriendship(
        a: author,
        b: helper,
        addresseeName: 'IT helper ${helpers.length + 1} $runId',
      );
      helpers.add(helper);
    }

    const beaconTitle = 'Closure e2e request';
    final beaconId = await _closureRepository.seedQaRequestWithHelpers(
      authorId: author.id,
      helperIds: [for (final h in helpers) h.id],
      title: beaconTitle,
    );

    return Response.ok(
      jsonEncode({
        'authorEmail': authorEmail,
        'authorUserId': author.id,
        'authorName': author.displayName,
        'beaconId': beaconId,
        'beaconTitle': beaconTitle,
        'helperEmails': helperEmails,
        'helperUserIds': [for (final h in helpers) h.id],
      }),
      headers: _jsonNoStore,
    );
  }

  /// First-circle fixture (B14): a fresh organizer who owns the published
  /// activity Request of the first-circle eval scenario and whose assistant
  /// holds an agent grant on [resource], with the scenario's 25 synthetic
  /// people. Nothing is created for the people: the assistant does that.
  Future<Response> firstCircleFixture(
    Request request, {
    required BeaconCase beacons,
    required QaAgentGrantFixtureCase grants,
    required Uri resource,
  }) async {
    if (!isQaRequestAllowed(request, env)) {
      return Response.notFound(null);
    }

    final body = await readJsonObject(request);
    if (body == null) {
      return invalidJsonBodyResponse();
    }

    final runId = (body['runId'] as String? ?? '').trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_-]{3,64}$').hasMatch(runId)) {
      return Response.badRequest(body: 'runId must match [a-z0-9_-]{3,64}');
    }
    final organizerEmail = _normalizeQaEmail(
      'it-first-circle-$runId@test.tentura.local',
    );
    if (organizerEmail == null) {
      return Response.badRequest(body: 'invalid QA email');
    }
    final scenario = File(_firstCircleScenarioPath);
    if (!scenario.existsSync()) {
      return Response.internalServerError(
        body: 'Run the server from packages/server: $_firstCircleScenarioPath',
      );
    }
    final fixture = switch (jsonDecode(await scenario.readAsString())) {
      {
        'activity': {'title': final String title, 'body': final String post},
        'run_key': final String runKey,
        'people': final List<Object?> people,
      } =>
        (title: title, post: post, runKey: runKey, people: people),
      _ => throw const FormatException('Invalid first-circle scenario'),
    };

    final organizer = await _ensureQaUser(organizerEmail);
    _realtimeSocketGate.registerBootstrappedUser(organizer.id);
    final activity = await beacons.create(
      userId: organizer.id,
      title: fixture.title,
      description: fixture.post,
    );
    final token = await grants.issue(
      userId: organizer.id,
      resource: resource,
      scopes: _firstCircleScopes,
      policy: (
        confirmMode: AgentConfirmMode.negativeOnly,
        admissionMode: AgentAdmissionMode.off,
        dailyOutwardBudget: kDefaultAgentDailyOutwardBudget,
      ),
      termsVersion: env.agentTermsVersion,
    );
    if (token == null) {
      return Response(503, body: 'Agent client registration is full');
    }

    return Response.ok(
      jsonEncode({
        'organizerEmail': organizerEmail,
        'organizerUserId': organizer.id,
        'mcpToken': token,
        'requestId': activity.id,
        'requestTitle': fixture.title,
        'runKey': '${fixture.runKey}-$runId',
        'postBody': fixture.post,
        'people': [
          for (final person in fixture.people)
            if (person case {
              'item_key': final String itemKey,
              'name': final String name,
              'email': final String email,
              'selected': final bool selected,
            })
              {
                'item_key': itemKey,
                'name': name,
                'email': email,
                'selected': selected,
              },
        ],
      }),
      headers: _jsonNoStore,
    );
  }

  Future<Response> realtimeSocket(Request request) async {
    if (!isQaRequestAllowed(request, env)) {
      return Response.notFound(null);
    }

    final body = await readJsonObject(request);
    if (body == null) {
      return invalidJsonBodyResponse();
    }

    final userId = (body['userId'] as String? ?? '').trim();
    final action = (body['action'] as String? ?? '').trim();
    if (!_realtimeSocketGate.wasBootstrapped(userId)) {
      return Response.forbidden('user was not issued by QA bootstrap');
    }

    final sessionsClosed = switch (action) {
      'suspend' => await _realtimeSocketGate.suspendAndClose(userId),
      'resume' => () {
        _realtimeSocketGate.resume(userId);
        return 0;
      }(),
      _ => -1,
    };
    if (sessionsClosed < 0) {
      return Response.badRequest(body: 'action must be suspend or resume');
    }

    return Response.ok(
      jsonEncode({
        'userId': userId,
        'suspended': _realtimeSocketGate.isAuthenticationSuspended(userId),
        'sessionsClosed': sessionsClosed,
      }),
      headers: _jsonNoStore,
    );
  }

  /// Expires the live closure epoch of a request without waiting for the
  /// window: moves `closes_at` just into the past, then runs one real
  /// [ClosureFinalizeSweepCase] pass (never a direct finalize).
  Future<Response> expireClosure(Request request) async {
    if (!isQaRequestAllowed(request, env)) {
      return Response.notFound(null);
    }

    final body = await readJsonObject(request);
    if (body == null) {
      return invalidJsonBodyResponse();
    }

    final beaconId = (body['beaconId'] as String? ?? '').trim();
    if (beaconId.isEmpty) {
      return Response.badRequest(body: 'beaconId is required');
    }

    try {
      await ClosureExpiryFixtureCase(
        _closureRepository,
        _closureFinalizeSweep,
      ).run(beaconId);
    } on ClosureException catch (error) {
      if (error.closureCode != ClosureExceptionCode.wrongStatus) rethrow;
      return Response(409, body: 'Request must have an evaluating closure');
    }

    return Response.ok(
      jsonEncode({'beaconId': beaconId}),
      headers: _jsonNoStore,
    );
  }

  Future<UserEntity> _ensureQaUser(String normalizedEmail) async {
    await _emailAuthCase.qaTestLogin(normalizedEmail: normalizedEmail);
    return _userRepository.getByCredential(
      type: CredentialType.emailOtp.wire,
      identifier: normalizedEmail,
    );
  }

  Future<void> _ensureFriendship({
    required UserEntity a,
    required UserEntity b,
    required String addresseeName,
  }) async {
    final alreadyFriends = await _friendshipLookup.isReciprocalSubscribe(
      viewerId: a.id,
      peerId: b.id,
    );
    if (alreadyFriends) {
      return;
    }
    // Contact names are capped at 32 chars (ContactCase.normalizeName);
    // runIds carry a microsecond suffix, so clamp instead of embedding it all.
    final invitation = await _invitationCase.create(
      userId: a.id,
      addresseeName: addresseeName.length <= 32
          ? addresseeName
          : addresseeName.substring(0, 32),
    );
    await _invitationCase.acceptAsExisting(
      code: invitation.id,
      userId: b.id,
    );
  }

  String? _normalizeQaEmail(String raw) {
    final normalized = normalizeAuthEmail(raw);
    if (!isValidAuthEmailFormat(normalized) ||
        !env.isQaEmailDomain(normalized)) {
      return null;
    }
    return normalized;
  }

  static const _firstCircleScenarioPath =
      'tool/agent_eval_fixtures/first-circle.json';
  static const _firstCircleScopes = [
    'tentura.read',
    'discussions.read',
    'people.write',
    'field.write',
    'requests.write',
  ];

  Map<String, String> get _jsonNoStore => {
    kHeaderContentType: kContentApplicationJson,
    kHeaderCacheControl: kCacheControlNoStore,
  };

  @override
  Future<Response> handler(Request request) => bootstrap(request);
}
