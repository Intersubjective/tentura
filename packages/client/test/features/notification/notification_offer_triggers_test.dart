// When the app offers to turn notifications on, observed through the real
// repositories and widgets. Only the HTTP transport, the device push adapter
// and the signed-in account are faked.

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/data/database/database.dart' show Database;
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/port/post_publish_port.dart';
import 'package:tentura/domain/use_case/author_invite_case.dart';
import 'package:tentura/domain/use_case/post_publish_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/port/auth_local_repository_port.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/beacon/data/repository/author_invite_repository.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon/data/repository/post_publish_repository.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_my_invite_banner.dart';
import 'package:tentura/features/forward/data/repository/forward_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/forward_target_profile.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/inbox/domain/entity/inbox_item.dart';
import 'package:tentura/features/inbox/domain/use_case/inbox_case.dart';
import 'package:tentura/features/inbox/ui/bloc/activity_offers_cubit.dart';
import 'package:tentura/features/inbox/ui/widget/inbox_card_actions.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/invitation/domain/port/invitation_accept_port.dart';
import 'package:tentura/features/invitation/ui/bloc/accept_invite_cubit.dart';
import 'package:tentura/features/notification/domain/entity/notification_offer_history.dart';
import 'package:tentura/features/notification/domain/entity/notification_permission_status.dart';
import 'package:tentura/features/notification/domain/use_case/fcm_case.dart';
import 'package:tentura/features/notification/domain/use_case/notification_offer_case.dart';
import 'package:tentura/features/notification/ui/bloc/fcm_cubit.dart';
import 'package:tentura/features/notification/ui/widget/notification_offer_host.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_banner.dart';
import 'package:tentura/features/notification/ui/widget/notification_permission_device_tile.dart';
import 'package:tentura/features/settings/data/repository/settings_repository.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/attention_case_factory.dart';
import '../../support/beacon_create_case_factory.dart';
import '../../support/test_forward_case.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../auth/auth_test_helpers.dart';
import '../inbox/activity_offers_test_support.dart';
import '../inbox/activity_stream_test_support.dart'
    show ActivityTestAttentionRepo;
import '../inbox/author_invite_test_support.dart' show buildActorProfiles;
import '../inbox/inbox_case_test.dart'
    show FakeInboxRepository, buildTestBeaconThreadsCase, buildTestInboxCase;
import 'fcm_case_test.dart' show FakeFcmLocal, FakeFcmRemote;

const _account = 'Utest0000001';
const _otherAccount = 'Utest0000002';
const _requestId = 'Brequest0001';
const _helper = 'Uhelper000001';
const _code = 'Iabcdef012345';
const _authorInvite = 'Ainvite000001';
const _week = Duration(days: 7);

class _SignedIn extends EmptyAuthLocal {
  var _current = _account;
  final _changes = StreamController<String>.broadcast();

  void switchTo(String accountId) => _changes.add(_current = accountId);

  @override
  Stream<String> currentAccountChanges() => Stream.multi((listener) {
    listener.add(_current);
    final changes = _changes.stream.listen(listener.add);
    listener.onCancel = changes.cancel;
  });

  @override
  Future<String> getCurrentAccountId() async => _current;
}

/// What the server answers; flip a flag to make a command fail.
class _Server {
  bool failPublish = false;
  bool failForward = false;
  bool failOfferHelp = false;
  bool failAccept = false;
  final operations = <String>[];
  var _status = BeaconStatus.draft;
  var _kind = BeaconKind.request;

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (path.endsWith('/session/access-token')) {
      return _json({
        'subject': _account,
        'access_token': 'test-token',
        'expires_in': 3600,
      });
    }
    if (path.endsWith('/preview')) {
      return _json({
        'codeStatus': 'available',
        'callerStatus': 'existing-user',
        'inviter': {'id': 'Uinviter00001', 'displayName': 'Bob'},
      });
    }
    if (path.endsWith('/accept-as-existing')) {
      operations.add('accept');
      return failAccept ? http.Response('down', 500) : _json({'ok': true});
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final name = body['operationName'] as String;
    final variables = (body['variables'] as Map?) ?? const {};
    operations.add(name);
    switch (name) {
      case 'BeaconCreate':
        _status = BeaconStatus.draft;
        _kind = BeaconKind.fromValue(variables['kind'] as int? ?? 0);
        return _data({
          'beaconCreate': {'__typename': 'v2_Beacon', 'id': _requestId},
        });
      case 'BeaconUpdateDraft':
        return _data({
          'beaconUpdateDraft': {'__typename': 'v2_Beacon', 'id': _requestId},
        });
      case 'BeaconSetMedia':
        return _data({
          'beaconSetMedia': {
            '__typename': 'v2_Beacon',
            'id': _requestId,
            'primaryNeedSlug': null,
            'coverImageId': null,
            'coverThumbImageId': null,
            'coverSource': 0,
          },
        });
      case 'BeaconPublish':
        if (failPublish) return _error();
        _status = BeaconStatus.open;
        return _data({
          'beaconPublish': {'__typename': 'v2_Beacon', 'id': _requestId},
        });
      case 'PostUpdateDraft':
        return _data({
          'postUpdateDraft': {'__typename': 'v2_Beacon', 'id': _requestId},
        });
      case 'PostPublish':
        return _data({
          'postPublish': {
            '__typename': 'v2_PostPublishResult',
            'phantomHandoverLinks': <Object>[],
            'beaconId': _requestId,
            'rootMessageId': 'Mroot0000001',
            'expiresAt': null,
          },
        });
      case 'BeaconFetchById':
        return _data({
          '__typename': 'query_root',
          'blocked_request_author': <Object>[],
          'beacon_by_pk': _beacon(),
        });
      case 'ForwardBeacon':
        if (failForward) return _error();
        return _data({
          'beaconForward': {
            '__typename': 'v2_ForwardDeliveryResult',
            'batchId': 'batch1',
            'deliveredRecipientIds': [_helper],
            'availabilitySkippedRecipientIds': <String>[],
            'alreadyForwardedRecipientIds': <String>[],
            'blockedSkippedRecipientIds': <String>[],
          },
        });
      case 'MyPendingAuthorInvites':
        return _data({
          'myPendingAuthorInvites': [
            {
              '__typename': 'v2_PendingAuthorInvite',
              'inviteId': _authorInvite,
              'beaconId': _requestId,
              'beaconTitle': 'Need a ladder',
              'inviterId': 'Uinviter00001',
              'sourcePostId': null,
              'note': null,
              'createdAt': '2027-03-01T12:00:00Z',
            },
          ],
        });
      case 'AuthorInviteAccept':
        if (failAccept) return _error();
        return _data({
          'beaconAuthorInviteAccept': {
            '__typename': 'v2_AuthorInviteTransition',
            'inviteId': _authorInvite,
            'beaconId': _requestId,
            'status': 'accepted',
          },
        });
      case 'BeaconOfferHelp':
        if (failOfferHelp) return _error();
        return _data({'beaconOfferHelp': true});
      default:
        return _error();
    }
  }

  Map<String, dynamic> _beacon() {
    const none = {
      '__typename': 'beacon_help_offer_aggregate',
      'aggregate': null,
    };
    return {
      '__typename': 'beacon',
      'id': _requestId,
      'title': 'Need a ladder',
      'description': 'For an afternoon in the park.',
      'needs': '',
      'tags': '',
      'created_at': '2027-03-01T12:00:00Z',
      'updated_at': '2027-03-01T12:00:00Z',
      'status': _status.smallintValue,
      'kind': _kind.value,
      'forward_policy': 1,
      'cover_source': 0,
      'viewer_can_forward': true,
      'is_discoverable': true,
      'author': {
        '__typename': 'user',
        'id': _account,
        'display_name': 'Alice',
        'description': '',
      },
      'beacon_images': <Object>[],
      'post_draft_attachments': <Object>[],
      'active_help_offers': <Object>[],
      'participant_help_offers': <Object>[],
      'admitted_helpers': <Object>[],
      'help_offers_aggregate': none,
      'unanswered_help_offers': none,
      'admitted_helpers_aggregate': none,
    };
  }

  http.Response _json(Map<String, dynamic> json) => http.Response(
    jsonEncode(json),
    200,
    headers: {'content-type': 'application/json'},
  );

  http.Response _data(Map<String, dynamic> data) => _json({'data': data});

  http.Response _error() => _json({
    'data': null,
    'errors': [
      {'message': 'refused'},
    ],
  });
}

/// One device: its database and permission outlive an app start.
class _Device {
  final database = Database(
    const Env(),
    Logger('test'),
    NativeDatabase.memory(),
  );
  final local = FakeFcmLocal()
    ..status = NotificationPermissionStatus.notDetermined
    ..token = 'token';
  final server = _Server();
  DateTime now = DateTime.utc(2027, 3, 1, 12);
}

/// One app start on [device].
class _App {
  _App(this.device);

  final _Device device;
  final auth = _SignedIn();
  final effects = FakeUiEffectPort();
  final navigator = GlobalKey<NavigatorState>();
  late final RemoteApiService remote;
  late final BeaconRepository beacons;
  late final ForwardRepository forwards;
  late final InvitationRepository invitations;
  late final PostPublishRepository posts;
  late final FcmCubit fcm;
  late final L10n l10n;
  late BuildContext pageContext;

  Finder get offer => find.text(l10n.notificationPromptTitle);

  List<T> emitted<T>() => effects.emitted.whereType<T>().toList();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Runs a command while pumping, and returns what it produced.
Future<T> _run<T>(WidgetTester tester, Future<T> command) async {
  late T result;
  Object? failure;
  var done = false;
  unawaited(
    command.then(
      (value) {
        result = value;
        done = true;
      },
      onError: (Object e) {
        failure = e;
        done = true;
      },
    ),
  );
  for (var i = 0; i < 100 && !done; i++) {
    // Stream cancellation completes outside the fake clock; without this a
    // repeated query never reaches the wire.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(done, isTrue, reason: 'the command did not finish');

  if (failure != null) throw StateError('command failed: $failure');
  await _settle(tester);
  return result;
}

/// Starts the app on [device] and runs [body] with it, then quits.
Future<void> _withApp(
  WidgetTester tester,
  _Device device,
  Future<void> Function(_App app) body, {
  Widget Function(FcmCubit fcm)? page,
}) => http.runWithClient(
  () async {
    final app = _App(device);
    FcmCubit.debugAsksOnLoad = false;
    final sync = buildTestRealtimeSync();
    final settings = SettingsRepository(device.database);
    final authLocal = app.auth;
    final authCase = buildTestAuthCase(authLocal, EmptyAuthRemote());
    app.remote = RemoteApiService(
      const Env(),
      const WebSocketClientRealtimeSocketFactory(),
    );
    await _run(tester, app.remote.setSessionAuth());
    app.beacons = BeaconRepository(app.remote, sync.port);
    app.forwards = ForwardRepository(app.remote, app.beacons, sync.port);
    app.invitations = InvitationRepository(app.remote);
    app.posts = PostPublishRepository(app.remote);
    GetIt.I.registerSingleton<NotificationOfferCase>(
      NotificationOfferCase(device.local, settings, clock: () => device.now),
    );
    app.fcm = FcmCubit(
      FcmCase(device.local, FakeFcmRemote(), settings),
      authCase,
    );
    GetIt.I
      ..registerSingleton<Env>(const Env())
      ..registerSingleton<SettingsRepositoryPort>(settings)
      ..registerSingleton<AuthLocalRepositoryPort>(authLocal)
      ..registerSingleton<AuthCase>(authCase)
      ..registerSingleton<RemoteApiService>(app.remote)
      ..registerSingleton<BeaconRepository>(app.beacons)
      ..registerSingleton<ForwardRepository>(app.forwards)
      ..registerSingleton<InvitationRepository>(app.invitations)
      ..registerSingleton<InvitationAcceptPort>(app.invitations)
      ..registerSingleton<PostPublishPort>(app.posts)
      ..registerSingleton<UiEffectPort>(app.effects)
      ..registerSingleton<AuthorInviteCase>(
        AuthorInviteCase(AuthorInviteRepository(app.remote)),
      )
      ..registerSingleton<InboxCase>(
        buildTestInboxCase(
          FakeInboxRepository(),
          buildTestBeaconThreadsCase(),
        ),
      )
      ..registerSingleton<FcmCubit>(app.fcm);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: app.navigator,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        builder: (_, child) => TenturaResponsiveScope(
          child: NotificationOfferHost(
            navigatorKey: app.navigator,
            child: child!,
          ),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              app
                ..pageContext = context
                ..l10n = L10n.of(context)!;
              return SingleChildScrollView(
                child: page?.call(app.fcm) ?? const SizedBox.shrink(),
              );
            },
          ),
        ),
      ),
    );
    await _settle(tester);
    try {
      await body(app);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester);
      unawaited(app.fcm.close());
      unawaited(app.remote.close());
      unawaited(sync.port.dispose());
      await GetIt.I.reset();
      FcmCubit.debugAsksOnLoad = null;
      await _settle(tester);
    }
  },
  () => MockClient(device.server.handle),
);

/// The Request editor with a filled, saved draft.
Future<BeaconCreateCubit> _editorWithDraft(
  WidgetTester tester,
  _App app,
) async {
  final editor = BeaconCreateCubit(
    beaconCreateCase: buildBeaconCreateCase(beacons: app.beacons),
    effects: app.effects,
  );
  await _settle(tester);
  editor
    ..setTitle('Need a ladder')
    ..setDescription('For an afternoon in the park.');
  await _run(tester, editor.ensureDraft(context: '', showMessage: false));
  return editor;
}

/// Publish from the editor, without recipients.
Future<void> _publish(WidgetTester tester, _App app) async {
  final editor = await _editorWithDraft(tester, app);
  await _run(tester, editor.makeLive(context: ''));
  unawaited(editor.close());
}

/// Write a Post's first message with one recipient and publish it.
Future<void> _publishPost(WidgetTester tester, _App app) async {
  final editor = BeaconCreateCubit(
    kind: BeaconKind.post,
    beaconCreateCase: buildBeaconCreateCase(beacons: app.beacons),
    postPublishCase: PostPublishCase(app.posts),
    effects: app.effects,
  );
  final picker = ForwardCubit(
    beaconId: _requestId,
    forwardCase: buildTestForwardCase(app.forwards, accountId: _account),
    effects: app.effects,
    embedded: true,
    debugSkipInitialLoad: true,
    debugInitialState: const ForwardState(
      beaconId: _requestId,
      targetProfile: ForwardTargetProfile.post,
      selectedIds: {_helper},
    ),
  );
  await _settle(tester);
  final published = await _run(
    tester,
    editor.publishPost(
      body: 'Hello',
      mentions: const [],
      forwardCubit: picker,
      forwardPolicy: BeaconForwardPolicyValue.open,
      attachments: const [],
    ),
  );
  expect(published, isTrue);
  unawaited(editor.close());
  unawaited(picker.close());
}

/// The forward picker with one recipient selected. [embedded] is the picker
/// inside the editor, which sends as part of the editor's own action.
ForwardCubit _picker(_App app, {bool embedded = false}) => ForwardCubit(
  beaconId: _requestId,
  forwardCase: buildTestForwardCase(app.forwards, accountId: _account),
  effects: app.effects,
  embedded: embedded,
  debugSkipInitialLoad: true,
  debugInitialState: ForwardState(
    beaconId: _requestId,
    beacon: Beacon.empty.copyWith(
      id: _requestId,
      status: BeaconStatus.open,
      viewerCanForward: true,
    ),
    candidates: const [
      ForwardCandidate(
        profile: Profile(
          id: _helper,
          displayName: 'Helper',
          myVote: 1,
          subjectExplicitlyTrustsViewer: true,
        ),
      ),
    ],
  ),
)..toggleSelection(_helper);

/// Forward from the picker; returns whether it was sent.
Future<bool> _forward(WidgetTester tester, _App app) async {
  final picker = _picker(app);
  final sent = await _run(tester, picker.forward());
  unawaited(picker.close());
  return sent;
}

/// The Offer help action of an inbox card: its dialog, then Cancel or submit.
Future<void> _offerHelp(
  WidgetTester tester,
  _App app, {
  bool cancel = false,
}) async {
  unawaited(
    inboxOfferHelp(
      app.pageContext,
      Beacon.empty.copyWith(id: _requestId, status: BeaconStatus.open),
    ),
  );
  await _settle(tester);
  if (cancel) {
    await tester.tap(find.text(app.l10n.buttonCancel));
  } else {
    await tester.enterText(find.byType(TextField).first, 'I have a ladder');
    await tester.pump();
    await tester.tap(find.text(app.l10n.helpOfferSubmitAction));
  }
  await _settle(tester);
}

Future<AcceptInviteCubit> _openInvite(WidgetTester tester, _App app) async {
  final cubit = AcceptInviteCubit.withPort(
    app.invitations,
    effects: app.effects,
    postJoinNavigation: PostJoinNavigationCubit(),
  );
  await _run(tester, cubit.start(_code));
  expect(cubit.state.pendingInvite, isNotNull);
  return cubit;
}

Future<void> _acceptInvite(WidgetTester tester, _App app) async {
  final cubit = await _openInvite(tester, app);
  await _run(tester, cubit.confirmAccept());
  unawaited(cubit.close());
}

/// The pinned invitation card's cubit, loaded with the author's invitation.
Future<ActivityOffersCubit> _inviteCard(WidgetTester tester, _App app) async {
  final at = DateTime.utc(2027, 3);
  final attention = ActivityTestAttentionRepo(firstPage: const [])
    ..offerRows = [
      activityOfferSortRow(
        InboxItem(beaconId: _requestId, latestForwardAt: at),
      ).copyWith(inviteId: _authorInvite),
    ];
  final sync = buildTestRealtimeSync();
  final cubit = ActivityOffersCubit(
    userId: _account,
    attentionCase: buildAttentionCase(
      repository: attention,
      realtimeSyncCase: sync.case_,
    ),
    actorProfiles: buildActorProfiles(const []),
    effects: app.effects,
  );
  await _run(tester, cubit.loadFirst());
  expect(cubit.state.inviteIdByBeacon, {_requestId: _authorInvite});
  return cubit;
}

/// Reports a moment while a dialog is up, so its offer has to wait, then signs
/// in as [_otherAccount] and closes the dialog.
Future<void> _switchWhileOfferWaits(WidgetTester tester, _App app) async {
  unawaited(
    showDialog<void>(
      context: app.pageContext,
      builder: (_) => const AlertDialog(),
    ),
  );
  await _settle(tester);
  GetIt.I<NotificationOfferCase>().report(
    NotificationOfferTrigger.values.first,
  );
  await _settle(tester);
  app.auth.switchTo(_otherAccount);
  await _settle(tester);
  expect(app.offer, findsNothing);
  app.navigator.currentState!.pop();
  await _settle(tester);
}

Future<void> _closeWithoutAnswer(WidgetTester tester, _App app) async {
  app.navigator.currentState!.pop();
  await _settle(tester);
}

Future<void> _notNow(WidgetTester tester, _App app) async {
  expect(find.text(app.l10n.notificationPromptDismiss), findsWidgets);
  await tester.tap(find.text(app.l10n.notificationPromptDismiss).last);
  await _settle(tester);
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late _Device device;

  setUp(() async {
    await GetIt.I.reset();
    device = _Device();
  });
  tearDown(() => device.database.close());

  group('Publishing and forwarding a Request', () {
    testWidgets('publishing from the editor explains notifications once and '
        'keeps the publish confirmation', (tester) async {
      await _withApp(tester, device, (app) async {
        final editor = await _editorWithDraft(tester, app);
        expect(app.offer, findsNothing, reason: 'saving a draft');

        await _run(tester, editor.makeLive(context: ''));

        expect(editor.state.isLive, isTrue);
        expect(app.emitted<ShowMessage>(), hasLength(1));
        expect(app.emitted<ShowError>(), isEmpty);
        expect(app.offer, findsOneWidget);
        expect(device.local.requestPermissionCalls, 0);
        unawaited(editor.close());
      });
    });

    testWidgets('a first forward explains notifications once and is '
        'confirmed', (tester) async {
      await _withApp(tester, device, (app) async {
        expect(await _forward(tester, app), isTrue);
        expect(app.emitted<ShowMessage>(), hasLength(1));
        expect(app.offer, findsOneWidget);
        expect(device.local.requestPermissionCalls, 0);
        await _closeWithoutAnswer(tester, app);

        expect(await _forward(tester, app), isTrue);
        expect(app.offer, findsNothing);
      });
    });

    testWidgets('publishing with recipients in one action opens one sheet', (
      tester,
    ) async {
      await _withApp(tester, device, (app) async {
        final editor = await _editorWithDraft(tester, app);
        final picker = _picker(app, embedded: true);

        final outcome = await _run(
          tester,
          editor.sendRequest(context: '', forwardCubit: picker),
        );

        expect(outcome, isNotNull);
        expect(editor.state.isLive, isTrue);
        expect(
          device.server.operations,
          containsAllInOrder(['BeaconPublish', 'ForwardBeacon']),
        );
        expect(app.offer, findsOneWidget);
        expect(device.local.requestPermissionCalls, 0);
        // The app leaves the editor after sending.
        unawaited(editor.close());
        unawaited(picker.close());

        await _closeWithoutAnswer(tester, app);
        expect(app.offer, findsNothing, reason: 'no second sheet underneath');
        await _forward(tester, app);
        expect(app.offer, findsNothing);
      });
    });

    testWidgets('a forward after a publish that already offered opens '
        'nothing more', (tester) async {
      await _withApp(tester, device, (app) async {
        await _publish(tester, app);
        expect(app.offer, findsOneWidget);
        await _closeWithoutAnswer(tester, app);

        await _forward(tester, app);
        expect(app.offer, findsNothing);
      });
    });

    testWidgets('a failed publish or forward, and publishing a Post, open '
        'nothing and use up no offer', (tester) async {
      await _withApp(tester, device, (app) async {
        device.server.failPublish = true;
        await _publish(tester, app);
        expect(device.server.operations, contains('BeaconPublish'));
        device.server.failForward = true;
        expect(await _forward(tester, app), isFalse);
        expect(app.emitted<ShowError>(), hasLength(2));
        await _publishPost(tester, app);
        expect(device.server.operations, contains('PostPublish'));
        expect(app.offer, findsNothing);

        device.server.failForward = false;
        await _forward(tester, app);
        expect(app.offer, findsOneWidget);
      });
    });
  });

  group('Offering help', () {
    testWidgets('a sent offer explains notifications once and is confirmed', (
      tester,
    ) async {
      await _withApp(tester, device, (app) async {
        await _offerHelp(tester, app);

        expect(device.server.operations, contains('BeaconOfferHelp'));
        expect(app.emitted<ShowMessage>(), hasLength(1));
        expect(app.offer, findsOneWidget);
        expect(device.local.requestPermissionCalls, 0);
        await _closeWithoutAnswer(tester, app);

        await _offerHelp(tester, app);
        expect(app.offer, findsNothing);
      });
    });

    testWidgets('a cancelled or refused offer opens nothing', (tester) async {
      await _withApp(tester, device, (app) async {
        await _offerHelp(tester, app, cancel: true);
        expect(app.offer, findsNothing);

        device.server.failOfferHelp = true;
        await _offerHelp(tester, app);
        expect(app.emitted<ShowError>(), hasLength(1));
        expect(app.offer, findsNothing);
      });
    });
  });

  group('Accepting an invitation', () {
    testWidgets('a signed-in accept explains notifications once and still '
        'leaves the invite screen', (tester) async {
      await _withApp(tester, device, (app) async {
        await _acceptInvite(tester, app);

        expect(app.emitted<NavigateReplace>(), hasLength(1));
        expect(app.offer, findsOneWidget);
        expect(device.local.requestPermissionCalls, 0);
        await _closeWithoutAnswer(tester, app);

        await _acceptInvite(tester, app);
        expect(app.offer, findsNothing);
      });
    });

    testWidgets('declining or a failed accept opens nothing', (tester) async {
      await _withApp(tester, device, (app) async {
        final declined = await _openInvite(tester, app);
        declined.cancelAccept();
        await _settle(tester);
        expect(app.offer, findsNothing);
        unawaited(declined.close());

        device.server.failAccept = true;
        await _acceptInvite(tester, app);
        expect(app.emitted<ShowError>(), hasLength(1));
        expect(app.offer, findsNothing);
      });
    });
  });

  group('Accepting an author invitation to a Request', () {
    testWidgets('from the invitation card explains notifications once', (
      tester,
    ) async {
      await _withApp(tester, device, (app) async {
        final card = await _inviteCard(tester, app);
        await _run(tester, card.acceptInvite(_requestId));

        expect(app.emitted<ShowError>(), isEmpty);
        expect(app.offer, findsOneWidget);
        unawaited(card.close());
      });
    });

    testWidgets('refused or declined on the card opens nothing', (
      tester,
    ) async {
      await _withApp(tester, device, (app) async {
        device.server.failAccept = true;
        final card = await _inviteCard(tester, app);
        await _run(tester, card.acceptInvite(_requestId));
        expect(app.emitted<ShowError>(), hasLength(1));
        expect(app.offer, findsNothing);

        await _run(tester, card.declineInvite(_requestId));
        expect(app.offer, findsNothing);
        unawaited(card.close());
      });
    });

    for (final refused in [false, true]) {
      testWidgets(
        'from the Request page banner '
        '${refused ? 'opens nothing when refused' : 'explains once'}',
        (tester) async {
          device.server.failAccept = refused;
          await _withApp(
            tester,
            device,
            (app) async {
              await tester.tap(find.byKey(BeaconMyInviteBanner.acceptKey));
              await _settle(tester);

              expect(device.server.operations, contains('AuthorInviteAccept'));
              expect(app.offer, refused ? findsNothing : findsOneWidget);
              expect(
                app.emitted<ShowError>(),
                hasLength(refused ? 1 : 0),
              );
            },
            page: (_) => const BeaconMyInviteBanner(
              beaconId: _requestId,
            ),
          );
        },
      );
    }
  });

  group('Answering the offer', () {
    for (final answer in [
      NotificationPermissionStatus.granted,
      NotificationPermissionStatus.denied,
    ]) {
      testWidgets('Turn on asks the system exactly once, and after '
          '${answer.name} nothing more is offered', (tester) async {
        device.local
          ..permissionAfterRequest = answer
          ..permissionResult = device.local.permissionResult.copyWith(
            authorized: answer == NotificationPermissionStatus.granted,
          );
        await _withApp(tester, device, (app) async {
          await _publish(tester, app);
          expect(device.local.requestPermissionCalls, 0);

          expect(app.offer, findsOneWidget);
          await tester.tap(find.text(app.l10n.notificationPromptAllow));
          await tester.pump();
          expect(device.local.requestPermissionCalls, 1);
          await _settle(tester);

          device.now = device.now.add(_week * 2);
          await _offerHelp(tester, app);
          expect(app.offer, findsNothing);
        });
      });
    }

    testWidgets('Not now asks nothing and holds off the next moment for seven '
        'days', (tester) async {
      await _withApp(tester, device, (app) async {
        await _publish(tester, app);
        await _notNow(tester, app);
        expect(app.offer, findsNothing);
        expect(device.local.requestPermissionCalls, 0);

        device.now = device.now.add(_week - const Duration(seconds: 1));
        await _offerHelp(tester, app);
        expect(app.offer, findsNothing);

        device.now = device.now.add(const Duration(seconds: 1));
        await _settle(tester);
        expect(app.offer, findsNothing, reason: 'nothing is queued');
        await _offerHelp(tester, app);
        expect(app.offer, findsOneWidget);
      });
    });
  });

  group('Not now outside the offer', () {
    testWidgets('in Finish setup starts the seven-day pause', (tester) async {
      await _withApp(
        tester,
        device,
        page: (fcm) => NotificationPermissionBanner(cubit: fcm),
        (app) async {
          await _notNow(tester, app);
          await _publish(tester, app);
          expect(app.offer, findsNothing);

          device.now = device.now.add(_week);
          await _forward(tester, app);
          expect(app.offer, findsOneWidget);
        },
      );
    });

    testWidgets('in notification settings starts the seven-day pause', (
      tester,
    ) async {
      await _withApp(
        tester,
        device,
        page: (fcm) => NotificationPermissionDeviceTile(cubit: fcm),
        (app) async {
          await tester.tap(find.text(app.l10n.notificationPromptAllow));
          await _settle(tester);
          await _notNow(tester, app);

          await _publish(tester, app);
          expect(app.offer, findsNothing);

          device.now = device.now.add(_week);
          await _forward(tester, app);
          expect(app.offer, findsOneWidget);
        },
      );
    });

    testWidgets('sheets opened from settings use up none of the three offers', (
      tester,
    ) async {
      await _withApp(
        tester,
        device,
        page: (fcm) => NotificationPermissionDeviceTile(cubit: fcm),
        (app) async {
          for (var i = 0; i < 3; i++) {
            await tester.tap(find.text(app.l10n.notificationPromptAllow));
            await _settle(tester);
            await _closeWithoutAnswer(tester, app);
          }
          for (final moment in [_publish, _offerHelp, _acceptInvite]) {
            await moment(tester, app);
            expect(app.offer, findsOneWidget);
            await _closeWithoutAnswer(tester, app);
          }
        },
      );
    });
  });

  group('Switching accounts while an offer waits', () {
    testWidgets("the previous account's offer is neither shown nor recorded", (
      tester,
    ) async {
      await _withApp(tester, device, (app) async {
        await _switchWhileOfferWaits(tester, app);

        expect(app.offer, findsNothing);
        final settings = GetIt.I<SettingsRepositoryPort>();
        for (final id in [_account, _otherAccount]) {
          final history = await _run(
            tester,
            settings.getNotificationOfferHistory(id),
          );
          expect(history.offers, 0, reason: id);
          expect(history.usedTriggers, isEmpty, reason: id);
        }
      });
    });

    testWidgets('the next account still gets its own third-session offer', (
      tester,
    ) async {
      await _withApp(tester, device, (app) async {
        final settings = GetIt.I<SettingsRepositoryPort>();
        await _run(
          tester,
          settings.setNotificationOfferHistory(
            _otherAccount,
            const NotificationOfferHistory(sessions: 2),
          ),
        );

        await _switchWhileOfferWaits(tester, app);

        expect(app.offer, findsOneWidget);
        final history = await _run(
          tester,
          settings.getNotificationOfferHistory(_otherAccount),
        );
        expect(history.sessions, 3);
        expect(history.offers, 1);
      });
    });
  });

  group('Third session', () {
    testWidgets('the third app start explains notifications, and returning '
        'from the background is not a start', (tester) async {
      Future<void> background(_App app) async {
        for (var i = 0; i < 3; i++) {
          [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused,
            AppLifecycleState.hidden,
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ].forEach(tester.binding.handleAppLifecycleStateChanged);
          await _settle(tester);
        }
      }

      for (var start = 1; start <= 2; start++) {
        await _withApp(tester, device, (app) async {
          await background(app);
          expect(app.offer, findsNothing, reason: 'start $start');
        });
      }
      await _withApp(tester, device, (app) async {
        expect(app.offer, findsOneWidget);
        expect(device.local.requestPermissionCalls, 0);
      });
    });
  });
}
