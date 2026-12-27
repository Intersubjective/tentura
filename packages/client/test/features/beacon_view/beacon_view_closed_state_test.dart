import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_threads/domain/coordination_item_room_sync.dart';
import 'package:tentura/features/beacon_threads/domain/room_host.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/room_cubit.dart';
import 'package:tentura/features/beacon_threads/ui/bloc/thread_host_cubit.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_state.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_hud_sections.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_now_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_room_surface.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/util/date_format.dart';
import 'package:tentura/ui/widget/basic_chat_body.dart';

import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../beacon_threads/room_cubit_fakes.dart';
import '../beacon_threads/support/compact_composer.dart';
import '../beacon_threads/support/room_body_harness.dart';
import 'beacon_detail_header_finders.dart'
    show expectRequestTabs, requestDetailHeader;
import 'beacon_view_screen_harness.dart';

final _completedAt = DateTime(2026, 6, 30, 1, 11);
final _clockText = RegExp(r'\b\d{1,2}:\d{2}\b');
const _mobile = Size(390, 844);
const _desktop = Size(1440, 900);
const _helpers = [
  Profile(id: 'helper-alex', displayName: 'Alex'),
  Profile(id: 'helper-sam', displayName: 'Sam'),
];
const _recipients = [
  Profile(id: 'recipient-ren', displayName: 'Ren'),
  Profile(id: 'recipient-lee', displayName: 'Lee'),
];
final _overview = find.byType(BeaconNowSurface);
final _outcome = find.byType(BeaconHudOutcomeSection);

Finder _in(Finder parent, Finder child) =>
    find.descendant(of: parent, matching: child);

List<String> _displayedTimes(Finder section) => [
  for (final element in _in(section, find.byType(Text)).evaluate())
    for (final match in _clockText.allMatches(
      (element.widget as Text).data ??
          (element.widget as Text).textSpan!.toPlainText(),
    ))
      match.group(0)!,
];

/// On a phone the result card right below the title is the one place with the
/// completion time; beside the split the header repeats the same one.
void _expectMatchingCompletionTimes({
  required List<String> outcome,
  required List<String> header,
  required bool split,
  required L10n l10n,
}) {
  final time = timeFormatHm(_completedAt, locale: l10n.localeName);
  expect(outcome, [time]);
  expect(header, [if (split) time]);
}

Future<void> _pumpRequest(
  WidgetTester tester, {
  required Size size,
  BeaconStatus status = BeaconStatus.closed,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  TextScaler textScaler = TextScaler.noScaling,
  List<Profile> contributors = const [],
}) async {
  final author = beaconViewHarnessAuthorState();
  final repo = FakeBeaconThreadsRepository(userId: author.myProfile.id)
    ..participants = author.roomParticipants;
  final host = ThreadHostCubit(
    beaconId: author.beacon.id,
    roomCubitFactory:
        ({
          required beaconId,
          threadItemId,
          initialUnreadAnchorAt,
          capabilities = const RoomCapabilities.request(),
        }) {
          final room = RoomCubit(
            beaconId: beaconId,
            threadItemId: threadItemId,
            initialUnreadAnchorAt: initialUnreadAnchorAt,
            capabilities: capabilities,
            beaconRoomCase: roomCubitMakeCase(repo),
            coordinationItemRoomSync: CoordinationItemRoomSync(),
            presenceRepository: roomCubitFakePresenceRepository(),
            effects: FakeUiEffectPort(),
          );
          addTearDown(room.close);
          return room;
        },
  );
  await pumpBeaconViewHarness(
    tester,
    size: size,
    brightness: brightness,
    locale: locale,
    textScaler: textScaler,
    viewTab: 'now',
    host: host,
    beaconState: author.copyWith(
      beacon: author.beacon.copyWith(
        accessLevel: BeaconAccessLevel.author,
        status: status,
        statusChangedAt: _completedAt,
        admittedHelperCount: contributors.length,
        admittedHelperUsers: contributors,
        viewerCanForward: status == BeaconStatus.open,
      ),
      forwardsLoad: ForwardsLoad.loaded,
      viewerForwardEdges: [
        for (final recipient in _recipients)
          ForwardEdge(
            id: 'to-${recipient.id}',
            beaconId: author.beacon.id,
            sender: author.myProfile,
            recipient: recipient,
            createdAt: author.beacon.createdAt,
          ),
      ],
    ),
    threadsState: beaconViewHarnessThreadsState(),
  );
  await tester.pumpAndSettle();
}

Future<void> _expectReadOnlyDiscussion(
  WidgetTester tester,
  L10n l10n, {
  required bool mobile,
}) async {
  if (mobile) {
    await tester.tap(find.byKey(TestIds.key(TestIds.beaconTabRoom)));
    await tester.pumpAndSettle();
  } else {
    expect(_overview, findsOneWidget);
    expect(find.byType(TenturaVerticalResizeHandle), findsOneWidget);
    expect(
      find.text(l10n.requestDiscussionPaneTitle).hitTestable(),
      findsOneWidget,
    );
  }
  final room = find.byType(BeaconRoomSurface);
  expect(_in(room, find.byType(BasicChatBody)), findsOneWidget);
  if (!mobile) await pumpUntilViewportDone(tester);
  expectReadOnlyComposer(l10n.beaconRoomMessageReadOnlyHint, within: room);
}

// Unmount the screen before teardown closes the real RoomCubit it observes.
void _testScreen(
  String description,
  Future<void> Function(WidgetTester) check,
) {
  testWidgets(description, (tester) async {
    try {
      await check(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });
}

void main() {
  tearDown(unregisterBeaconViewHarnessGetIt);
  final en = lookupL10n(const Locale('en'));

  for (final (layout, size) in [('phone', _mobile), ('desktop', _desktop)]) {
    for (final brightness in Brightness.values) {
      _testScreen(
        'completed Overview uses a success card without actions on $layout '
        'in ${brightness.name} mode',
        (tester) async {
          await _pumpRequest(tester, size: size, brightness: brightness);
          expect(_overview, findsOneWidget);
          expect(requestDetailHeader, findsOneWidget);
          expectRequestTabs(split: size == _desktop);
          expect(_in(_overview, find.bySubtype<FilledButton>()), findsNothing);
          expect(_in(_overview, find.text(en.labelForward)), findsNothing);
          expect(_outcome, findsOneWidget);
          _expectMatchingCompletionTimes(
            outcome: _displayedTimes(_outcome),
            header: _displayedTimes(requestDetailHeader),
            split: size == _desktop,
            l10n: en,
          );
          expect(
            _in(_outcome, find.byIcon(Icons.check_circle_outline)),
            findsOneWidget,
          );
          expect(
            _in(_outcome, find.text(en.beaconOutcomeClosed)),
            findsOneWidget,
          );
          expect(
            _in(_outcome, find.text(en.beaconOutcomeReadOnlyNote)),
            findsOneWidget,
          );

          expect(_in(_outcome, find.byType(TenturaAvatarStack)), findsNothing);
          for (final profile in _helpers) {
            expect(
              _in(
                _outcome,
                find.textContaining(profile.displayName, findRichText: true),
              ),
              findsNothing,
            );
          }
          expect(
            _in(
              _outcome,
              find.textContaining(
                RegExp(r'\b(?:helpers?|contributors?)\b', caseSensitive: false),
                findRichText: true,
              ),
            ),
            findsNothing,
          );

          final good = tester.element(_outcome).tt.goodContainer;
          final goodSurface = find.byWidgetPredicate(
            (widget) => switch (widget) {
              Material(:final color) => color == good,
              DecoratedBox(decoration: BoxDecoration(:final color)) =>
                color == good,
              _ => false,
            },
          );
          // The card can wrap the section or be built by the section itself.
          final completed = _in(_outcome, find.text(en.beaconOutcomeClosed));
          final goodCardCount = find
              .ancestor(of: completed, matching: goodSurface)
              .evaluate()
              .length;
          expect(tester.takeException(), isNull);
          await _expectReadOnlyDiscussion(tester, en, mobile: size == _mobile);
          expect(tester.takeException(), isNull);
          expect(
            goodCardCount,
            1,
            reason: 'Completed belongs in a goodContainer card',
          );
        },
      );
    }
  }

  _testScreen(
    'closing hides empty coordination rows but keeps the forward recipients',
    (tester) async {
      await _pumpRequest(tester, size: _mobile, status: BeaconStatus.open);
      final openHelperLabel = _in(
        _overview,
        find.text(en.beaconHudCounterHelpersShort(0)),
      ).evaluate().length;
      expect(
        _in(_overview, find.text(en.beaconHudEditCurrentLineTitle)),
        findsOneWidget,
      );
      expect(_in(_overview, find.text(en.requestStepNotSet)), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());

      await _pumpRequest(tester, size: _mobile);
      for (final label in [
        en.requestHelpersNoneYet,
        en.beaconHudCounterHelpersShort(0),
        en.beaconHudEditCurrentLineTitle,
        en.requestStepNotSet,
      ]) {
        expect(_in(_overview, find.text(label)), findsNothing, reason: label);
      }
      final reach = find
          .ancestor(
            of: _in(_overview, find.text(en.requestReachForwardedTo(2))),
            matching: find.byType(TenturaListRow),
          )
          .first;
      final stack = tester.widget<TenturaAvatarStack>(
        _in(reach, find.byType(TenturaAvatarStack)),
      );
      expect(stack.profiles, _recipients);
      expect(_in(reach, find.bySubtype<ButtonStyleButton>()), findsNothing);
      expect(tester.widget<TenturaListRow>(reach).trailing, isNull);
      expect(
        openHelperLabel,
        1,
        reason: 'Opening the same Request shows the zero-helper label',
      );
      _expectMatchingCompletionTimes(
        outcome: _displayedTimes(_outcome),
        header: _displayedTimes(requestDetailHeader),
        split: false,
        l10n: en,
      );
    },
  );

  _testScreen(
    'Russian completed Overview and Discussion fit a narrow phone with larger text',
    (tester) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      final ru = lookupL10n(locale);
      await _pumpRequest(
        tester,
        size: kPhoneSurface,
        locale: locale,
        contributors: _helpers,
        textScaler: const TextScaler.linear(1.3),
      );
      expect(_in(_outcome, find.text(ru.beaconOutcomeClosed)), findsOneWidget);
      expect(tester.takeException(), isNull);
      final hasNames = _helpers.every(
        (profile) => _in(
          _outcome,
          find.textContaining(profile.displayName, findRichText: true),
        ).evaluate().isNotEmpty,
      );
      final outcomeTimes = _displayedTimes(_outcome);
      final headerTimes = _displayedTimes(requestDetailHeader);
      await _expectReadOnlyDiscussion(tester, ru, mobile: true);
      expect(tester.takeException(), isNull);
      expect(
        hasNames,
        isTrue,
        reason: 'The completed Overview names its contributors',
      );
      _expectMatchingCompletionTimes(
        outcome: outcomeTimes,
        header: headerTimes,
        split: false,
        l10n: ru,
      );
    },
  );
}
