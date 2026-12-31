@TestOn('vm')
library;

// The real app shell on a 320x568 phone with a freshly registered account, so
// the «connect an AI assistant» offer applies. The Field response goes through
// the real transport, mapper, repository and cubit. The offer may stay on the
// Field or give way there; either way the Field's controls must take taps.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/home/ui/screen/home_screen.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/my_work/ui/screen/my_work_screen.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/assistant_onboarding_copy.dart';
import '../credentials/connected_assistants_test_support.dart';

const _phone = Size(320, 568);
const _viewer = 'Uviewer000001';
const _friend = 'Uamy000000001';
// A second author: one person's Request and Post share a single map slot.
const _neighbour = 'Ubob000000001';
const _request = 'Reve000000001';
const _post = 'Ppost00000001';

void main() {
  for (final locale in assistantDiscoveryLocales) {
    group('New account on a 320x568 Field (${locale.languageCode})', () {
      final l10n = lookupL10n(locale);

      accessWidgetTest('a Request preview lets the user open the Request', (
        tester,
        app,
      ) async {
        await _openFieldAsNewAccount(tester, app, locale);
        await _selectNode(tester, _request);
        expect(
          find.byKey(const Key('constellation.request_preview')),
          findsOneWidget,
        );
        await _tapReachable(
          tester,
          find.descendant(
            of: find.byKey(const Key('constellation.request_preview')),
            matching: find.text(l10n.openBeacon),
          ),
        );
        expect(
          tester.widget<BeaconViewScreen>(find.byType(BeaconViewScreen)).id,
          _request,
        );
        await app.stop();
      });

      accessWidgetTest('a Post preview lets the user open the Post', (
        tester,
        app,
      ) async {
        await _openFieldAsNewAccount(tester, app, locale);
        await _selectNode(tester, _post);
        expect(
          find.byKey(const Key('constellation.post_preview')),
          findsOneWidget,
        );
        await _tapReachable(
          tester,
          find.descendant(
            of: find.byKey(const Key('constellation.post_preview')),
            matching: find.text(l10n.constellationOpenPost),
          ),
        );
        // The app opens a Post through its item route, so either detail screen
        // is right as long as it shows this Post.
        expect(
          find.byWidgetPredicate(
            (w) =>
                (w is PostViewScreen && w.id == _post) ||
                (w is BeaconViewScreen && w.id == _post),
          ),
          findsOneWidget,
        );
        await app.stop();
      });

      accessWidgetTest('the Arrange control starts Arranging', (
        tester,
        app,
      ) async {
        await _openFieldAsNewAccount(tester, app, locale);
        // As opened: map view, nothing selected.
        final done = find.byKey(const Key('constellation.arranging.done'));
        expect(done, findsNothing);
        await _tapReachable(
          tester,
          find.byKey(const Key('constellation.camera.arrange')),
        );
        expect(done, findsOneWidget);
        await app.stop();
      });

      accessWidgetTest(
        'visiting the Field does not dismiss the assistant offer',
        (tester, app) async {
          await _openFieldAsNewAccount(tester, app, locale);
          await _selectNode(tester, _request);
          expect(
            find.byKey(const Key('constellation.request_preview')),
            findsOneWidget,
          );
          await tester.tap(_navDestination(l10n.myWork));
          await _settle(tester);
          expect(find.byType(MyWorkScreen).hitTestable(), findsOneWidget);
          // The offer follows the empty state's main action.
          await scrollToHomeOffer(tester, l10n.assistantOnboardingTitle);
          for (final part in [
            find.text(l10n.assistantOnboardingTitle, findRichText: true),
            find.text(l10n.assistantOnboardingLater),
          ]) {
            await tester.ensureVisible(part);
            await _settle(tester);
            expect(part.hitTestable(), findsOneWidget);
          }
          expect(await _dismissed(tester), isFalse);
          await app.stop();
        },
      );
    });
  }
}

Future<void> _openFieldAsNewAccount(
  WidgetTester tester,
  AccessApp app,
  Locale locale,
) async {
  // accessWidgetTest installed 375x667; narrow it to the small phone. The view
  // feeds MediaQuery, the surface size feeds layout; both must change.
  tester.view.physicalSize = _phone;
  await tester.binding.setSurfaceSize(_phone);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  app.server.replies['constellationField'] = _fieldReply;
  app.server.signedIn = false;
  await app.start(path: kPathSignIn, locale: locale);
  await app.registerWithoutInvite();
  expect(find.byType(HomeScreen), findsOneWidget);
  expect(MediaQuery.sizeOf(tester.element(find.byType(HomeScreen))), _phone);
  expect(tester.getSize(find.byType(HomeScreen)), _phone);

  final l10n = lookupL10n(locale);
  // The offer is shown on the Requests empty state. Open it explicitly
  // before checking what stays reachable on the Field.
  await tester.tap(_navDestination(l10n.myWork));
  await _settle(tester);
  await scrollToHomeOffer(tester, l10n.assistantOnboardingTitle);
  expect(
    find.text(l10n.assistantOnboardingTitle, findRichText: true),
    findsOneWidget,
  );
  await tester.tap(_navDestination(l10n.constellationNavLabel));
  await _settle(tester);
  expect(find.byType(ConstellationBody), findsOneWidget);
  // Overview is the default. These checks exercise the interactive graph.
  await tester.tap(
    find.byKey(TestIds.key(TestIds.constellationAppBarViewModeMap)),
  );
  await _settle(tester);
  // Counted from the Field response. Whether the nodes are on screen is left to
  // each test: a squeezed map culls them.
  for (final kind in ['requests', 'posts']) {
    expect(
      find.descendant(
        of: find.byKey(Key('constellation.show.$kind.count')),
        matching: find.text('1'),
        matchRoot: true,
      ),
      findsOneWidget,
      reason: 'the Field loaded its $kind',
    );
  }
  expect(await _dismissed(tester), isFalse);
}

// The Field answers over real async work, so alternate frames and real time.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 25; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(tester.takeException(), isNull);
}

Finder _navDestination(String label) => find.descendant(
  of: find.byType(HomeBottomNavigationBar),
  matching: find.byTooltip(label),
);

Finder _node(String id) => find.byKey(TestIds.key(TestIds.graphNode(id)));

/// Selects a map node the way a user would: close the one-time hold hint and
/// press Fit all when they are there, then tap the node.
Future<void> _selectNode(WidgetTester tester, String id) async {
  for (final control in [
    find.descendant(
      of: find.byKey(const Key('constellation.field_hold_hint')),
      matching: find.text('OK'),
    ),
    find.byKey(TestIds.key(TestIds.constellationFitAll)),
  ]) {
    if (control.hitTestable().evaluate().isNotEmpty) {
      await tester.tap(control.hitTestable());
      await _settle(tester);
    }
  }
  expect(
    _node(id).hitTestable(),
    findsOneWidget,
    reason: 'the node must be on the map and not covered or squeezed away',
  );
  await tester.tap(_node(id));
  await _settle(tester);
}

/// Taps [control] as it sits on screen: no scrolling, dragging or dismissal.
Future<void> _tapReachable(WidgetTester tester, Finder control) async {
  expect(
    control.hitTestable(),
    findsOneWidget,
    reason: 'the control must be on screen and not covered',
  );
  await tester.tap(control.hitTestable());
  await _settle(tester);
}

Future<bool> _dismissed(WidgetTester tester) async => (await tester.runAsync(
  () => GetIt.I<SettingsRepositoryPort>()
      .getAssistantConnectionHintDismissed()
      .timeout(const Duration(seconds: 5)),
))!;

Map<String, Object?> _peer(String id, String displayName) => {
  '__typename': 'v2_ConstellationPeer',
  'id': id,
  'pinState': null,
  'contactOnly': false,
  'presence': 'visible',
  'temporaryBeaconId': null,
  'bondContexts': <Object?>[],
  'displayName': displayName,
  'handle': null,
  'isNew': false,
  'image': null,
};

Map<String, Object?> _edge(String contactId) => {
  '__typename': 'v2_ConstellationEdge',
  'src': _viewer,
  'dst': contactId,
  'tier': 1,
};

Map<String, Object?> _fieldReply() {
  final now = DateTime.now().toUtc();
  final recent = now.subtract(const Duration(hours: 1)).toIso8601String();
  return {
    '__typename': 'v2_ConstellationField',
    'loadedAt': now.toIso8601String(),
    'context': '',
    'peersCapped': false,
    'requestsCapped': false,
    'directContactIds': [_friend, _neighbour],
    'peers': [_peer(_friend, 'Анна'), _peer(_neighbour, 'Борис')],
    'edges': [_edge(_friend), _edge(_neighbour)],
    'requests': [
      {
        '__typename': 'v2_ConstellationRequest',
        'id': _request,
        'pinState': null,
        'authorId': _neighbour,
        'title': 'Нужна стремянка на выходные',
        'status': 0,
        'needs': <String>[],
        'primaryNeedSlug': null,
        'startAt': null,
        'endAt': null,
        'lastActivityAt': recent,
        'addressLabel': null,
        'hasCoordinates': false,
        'isMine': false,
        'viewerHasActiveHelpOffer': false,
        'viewerIsRoomParticipant': false,
        'viewerHasForwardEdge': false,
        'forwardedById': null,
        'forwardedByName': null,
        'parentBeaconId': null,
        'helpOfferCount': 0,
        'coverSource': 0,
        'coverThumb': null,
        'has_unread': false,
      },
    ],
    'posts': [
      {
        '__typename': 'v2_ConstellationPost',
        'id': _post,
        'authorId': _friend,
        'lastActivityAt': recent,
        'expiresAt': now.add(const Duration(hours: 48)).toIso8601String(),
        'status': 0,
        'rootExcerpt': 'У кого есть лестница?',
        'isPinned': false,
        'hiddenReachCount': 0,
        'has_unread': false,
      },
    ],
    'memberWebs': <Object?>[],
    'pendingForwards': <Object?>[],
    'linkHints': <Object?>[],
    'phantoms': <Object?>[],
    'anchorProjection': {
      '__typename': 'v2_ConstellationAnchorProjection',
      'revision': '0',
      'anchors': <Object?>[],
      'pinnedPeers': <Object?>[],
      'pinnedRequests': <Object?>[],
      'supportPeers': <Object?>[],
      'supportEdges': <Object?>[],
      'serverFilteredBeaconIds': <String>[],
      'serverFilteredBeaconCount': 0,
    },
  };
}
