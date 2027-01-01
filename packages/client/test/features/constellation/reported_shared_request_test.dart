@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/complaint/data/repository/complaint_repository.dart';
import 'package:tentura/features/complaint/domain/use_case/complaint_case.dart';
import 'package:tentura/features/complaint/ui/bloc/complaint_messages.dart';
import 'package:tentura/features/complaint/ui/screen/complaint_screen.dart';
import 'package:tentura/features/constellation/data/repository/constellation_field_hide_repository.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/credentials/domain/use_case/credentials_case.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/enums.dart';

import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../complaint/recording_complaint_case.dart';
import '../credentials/credentials_case_test.dart'
    show FakeCredentialsRepository, TrackingAuthLocal;
import 'fixtures/constellation_reference_fixture.dart';

const _viewer = Profile(id: 'Uviewer000001', displayName: 'Viewer');
const _author = Profile(id: 'Uauthor000001', displayName: 'Alina');
const _id = 'B000000000042';
const _title = 'Help with the garden';
final _now = DateTime.utc(2026, 12);

void main() {
  for (final (kind, isPost) in [('Request', false), ('Post', true)]) {
    testWidgets('A successful report removes a shared $kind from the open map', (
      tester,
    ) async {
      final sent = <WireSent>[];
      await withRemoteWire(
        {},
        sent,
        (remote) async {
          final repository = ConstellationRepository(remote);
          final fixture = ConstellationStoreFixture(
            repository,
            accountId: _viewer.id,
            now: () => _now,
          );
          final hideCase = ConstellationFieldHideCase(
            ConstellationFieldHideRepository(remote),
            fixture.store,
          );
          final field = ConstellationCubit(
            case_: fixture.store,
            viewer: _viewer,
            fieldHideCase: hideCase,
            loadOnCreate: false,
          );
          addTearDown(field.close);
          await field.load().timeout(const Duration(seconds: 5));
          expect(field.state.loadError, isNull);

          final effects = FakeUiEffectPort();
          final beacon = Beacon(
            id: _id,
            title: _title,
            kind: isPost ? BeaconKind.post : BeaconKind.request,
            author: _author,
            createdAt: _now,
            updatedAt: _now,
          );
          final navigator = _ComplaintNavigator(beacon);
          final services = GetIt.I
            ..pushNewScope(
              init: (scope) => scope
                ..registerSingleton<AppNavigator>(navigator)
                ..registerSingleton<UiEffectPort>(effects)
                ..registerSingleton<ConstellationFieldStoreCase>(fixture.store)
                ..registerSingleton<ConstellationFieldHideCase>(hideCase)
                ..registerSingleton<ComplaintCase>(
                  ComplaintCase(
                    ComplaintRepository(
                      remoteApiService: remote,
                      log: Logger.root,
                    ),
                    CredentialsCase(
                      FakeCredentialsRepository(),
                      TrackingAuthLocal(),
                    ),
                    FakeComplaintBeacons(beacon),
                    FakeComplaintProfiles(),
                    repository,
                  ),
                ),
            );
          addTearDown(services.popScope);
          addTearDown(navigator.router.dispose);
          await pumpConstellationBody(
            tester,
            field,
            size: kPhoneSurface,
            disableAnimations: true,
            effects: effects,
            wrapBody: (body) => Builder(
              builder: (context) {
                navigator.context = context;
                return UiEffectHandler(effects: effects, child: body);
              },
            ),
          );

          final node = find.byKey(
            TestIds.key(TestIds.graphNode(_id)),
            skipOffstage: false,
          );
          final authorNode = find.byKey(
            TestIds.key(TestIds.graphNode(_author.id)),
            skipOffstage: false,
          );
          expect(authorNode, findsOneWidget);
          expect(
            node,
            findsOneWidget,
            reason: 'The shared $kind is on the map',
          );
          final previousReads = sent
              .where((call) => call.operationName == 'ConstellationFieldFetch')
              .length;

          final fieldContext = navigator.context!;
          final l10n = L10n.of(fieldContext)!;
          await tester.tap(node.hitTestable());
          await _settle(tester);

          final open = find.text(
            isPost ? l10n.constellationOpenPost : l10n.openBeacon,
          );
          expect(open, findsOneWidget);
          await tester.ensureVisible(open);
          await tester.tap(open.hitTestable());
          await _settle(tester);
          final menu = find.byKey(TestIds.key(TestIds.beaconOverflowMenu));
          expect(menu, findsOneWidget);
          await tester.tap(menu);
          await _settle(tester);
          await tester.tap(find.text(l10n.buttonComplaint));
          await _settle(tester);

          final screen = find.byType(ComplaintScreen);
          expect(screen, findsOneWidget);
          final category = find.byType(DropdownButton<ComplaintType>);
          await tester.tap(category);
          await _settle(tester);
          await tester.tap(find.text(l10n.violatesPlatformRules).last);
          await _settle(tester);
          await tester.enterText(
            find.widgetWithText(
              TextFormField,
              l10n.detailsRequired(kComplaintDetailsMinLength),
            ),
            'This shared entry contains unwanted spam links.',
          );
          final submit = find.widgetWithText(
            FilledButton,
            l10n.buttonSubmitComplaint,
          );
          await tester.ensureVisible(submit);
          await tester.tap(submit);
          await _settle(tester);

          final submitted = sent.singleWhere(
            (call) => call.operationName == 'CreateComplaint',
          );
          expect(submitted.variables['id'], _id);
          expect(
            effects.emitted.whereType<ShowMessage>().map(
              (event) => event.message,
            ),
            contains(isA<ComplaintSentMessage>()),
          );
          expect(screen, findsNothing);
          expect(
            menu,
            findsOneWidget,
            reason: 'The entry detail is still open',
          );
          expect(
            sent.where(
              (call) => call.operationName == 'ConstellationFieldFetch',
            ),
            hasLength(previousReads),
          );
          expect(tester.takeException(), isNull);
          expect(authorNode, findsOneWidget);
          final snapshot = fixture.store.current.field!;
          final fieldIds = isPost
              ? snapshot.posts.map((entry) => entry.id)
              : snapshot.requests.map((entry) => entry.id);
          expect(
            (
              stored: fieldIds.contains(_id),
              rendered: node.evaluate().isNotEmpty,
            ),
            (stored: false, rendered: false),
            reason:
                'The successful report removes the entry before returning to the map',
          );
        },
        responseFor: (request) async {
          return switch (request.operationName) {
            'FieldHiddenItems' => {
              'fieldHiddenItems': [
                if (sent.any((r) => r.operationName == 'FieldHide'))
                  {
                    'targetKind': isPost ? 1 : 0,
                    'targetId': _id,
                    'title': _title,
                    'authorId': 'other',
                    'hiddenAt': _now.toIso8601String(),
                  },
              ],
            },
            'ConstellationFieldFetch' => _fieldResponse(isPost: isPost),
            'CreateComplaint' => {'complaintCreate': true},
            'FieldHide' => {'fieldHide': true},
            _ => throw StateError(request.operationName),
          };
        },
      );
    });
  }
}

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 40),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 5),
);

class _ComplaintNavigator extends FakeAppNavigator {
  _ComplaintNavigator(this.beacon);

  final Beacon beacon;
  final router = RootStackRouter.build(routes: []);

  @override
  Future<void> openBeacon(
    String id, {
    String? entry,
    String? viewTab,
    String? threadId,
    String? messageId,
    String? peopleTabAttention,
    BeaconKind? kind,
  }) async {
    expect(id, beacon.id);
    // Host the public report menu at the detail-route boundary. The Field
    // remains mounted under this route and the real complaint screen.
    await Navigator.of(context!).push<void>(
      MaterialPageRoute(
        builder: (_) => TenturaResponsiveScope(
          child: Scaffold(
            body: Center(
              child: BeaconOverflowMenu(
                beacon: beacon,
                onComplaint: () =>
                    context!.read<ScreenCubit>().showComplaint(id),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Future<void> openPath(String path) async {
    expect(path, '$kPathComplaint/$_id');
    const page = ComplaintScreen(id: _id);
    await Navigator.of(context!).push<void>(
      MaterialPageRoute(
        builder: (context) => TenturaResponsiveScope(
          child: RouterScope(
            controller: router,
            stateHash: 0,
            inheritableObserversBuilder: () => const [],
            child: StackRouterScope(
              controller: router,
              stateHash: 0,
              child: page.wrappedRoute(context),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Future<void> popOrGoHome([Object? result]) async {
    Navigator.of(context!).pop(result);
  }
}

Map<String, dynamic> _fieldResponse({required bool isPost}) {
  final payload = constellationFieldWire(
    now: _now,
    viewerId: _viewer.id,
    phantoms: [],
    contacts: {_author.id: _author.displayName},
  );
  final field = payload['constellationField'] as Map<String, dynamic>;
  field['posts'] = [
    if (isPost)
      {
        '__typename': 'v2_ConstellationPost',
        'id': _id,
        'authorId': _author.id,
        'lastActivityAt': _now.toIso8601String(),
        'expiresAt': _now.add(const Duration(days: 2)).toIso8601String(),
        'status': 0,
        'rootExcerpt': _title,
        'isPinned': false,
        'hiddenReachCount': 0,
        'has_unread': false,
      },
  ];
  field['memberWebs'] = [
    if (isPost)
      {
        '__typename': 'v2_ConstellationMemberWeb',
        'beaconId': _id,
        'personId': _viewer.id,
        'state': 'FORWARDED',
      },
  ];
  field['requests'] = [
    if (!isPost)
      {
        '__typename': 'v2_ConstellationRequest',
        'id': _id,
        'authorId': _author.id,
        'title': _title,
        'status': 0,
        'needs': <String>[],
        'lastActivityAt': _now.toIso8601String(),
        'hasCoordinates': false,
        'isMine': false,
        'viewerHasActiveHelpOffer': false,
        'viewerIsRoomParticipant': false,
        'viewerHasForwardEdge': true,
        'forwardedById': _author.id,
        'forwardedByName': _author.displayName,
        'helpOfferCount': 0,
        'coverSource': 0,
        'has_unread': false,
      },
  ];
  return payload;
}
