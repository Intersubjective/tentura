import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_coordination_phase.dart';
import 'package:tentura/domain/entity/beacon_display_status_dto.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/coordination_response_type.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/data/repository/coordination_repository.dart';
import 'package:tentura/features/beacon_view/domain/beacon_status_menu.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/dialog/beacon_view_offer_help_flow.dart';
import 'package:tentura/features/beacon_view/ui/dialog/help_offer_message_dialog.dart';
import 'package:tentura/features/beacon_view/ui/presenter/beacon_hud_author_action.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_showcase_surface.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_overflow.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_forward_overflow.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_status_bottom_sheet.dart';
import 'package:tentura/features/closure/domain/entity/beacon_close_result.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/fake_app_navigator.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/request_close_choices.dart' show disclosure;
import '../../support/test_realtime_sync.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_case_test_support.dart';

const _id = 'Brequest00001';
const _author = Profile(id: 'Uviewer000001', displayName: 'Алиса');
const _viewer = Profile(id: 'Uhelper', displayName: 'Борис');
const _locale = Locale('ru');

void main() {
  tearDown(() => GetIt.I.reset());

  for (final receivesRealtime in [false, true]) {
    testWidgets(
      receivesRealtime
          ? 'stale status action and its matching realtime update share one Request refresh'
          : 'stale status action shows 1505 and reloads the Request once',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 1200);
        addTearDown(tester.view.reset);
        registerFakeAppNavigator();
        GetIt.I.registerSingleton<Logger>(Logger('stale-status-test'));
        await tester.runAsync(() async {
          final realtime = buildTestRealtimeSync();
          addTearDown(realtime.port.dispose);
          var serverStatus = BeaconStatus.open;
          final sent = <WireSent>[];
          final mutationArrived = Completer<void>();
          final releaseMutationResponse = Completer<void>();
          await withRemoteWire(
            const {},
            sent,
            errorFor: (request) async {
              if (request.operationName != 'SetBeaconStatus') return null;
              if (receivesRealtime) {
                mutationArrived.complete();
                await releaseMutationResponse.future.timeout(
                  const Duration(seconds: 10),
                );
              }
              return wireCodeError(1505);
            },
            responseFor: (_) async => {
              '__typename': 'query_root',
              'beacon_by_pk': {
                '__typename': 'beacon',
                'id': _id,
                'title': 'Лестница',
                'description': '',
                'needs': '',
                'tags': '',
                'kind': 0,
                'forward_policy': 1,
                'cover_source': 0,
                'is_discoverable': true,
                'created_at': '2026-06-01T12:00:00Z',
                'updated_at': '2026-06-01T12:00:00Z',
                'status': serverStatus.smallintValue,
                'viewer_can_forward': false,
                'author': {
                  '__typename': 'user',
                  'id': _author.id,
                  'display_name': _author.displayName,
                  'description': '',
                },
                for (final key in [
                  'beacon_images',
                  'post_draft_attachments',
                  'active_help_offers',
                  'participant_help_offers',
                  'admitted_helpers',
                ])
                  key: <Object>[],
              },
            },
            (remote) async {
              final repo = BeaconRepository(remote, realtime.port);
              final effects = FakeUiEffectPort();
              final cubit = BeaconViewCubit(
                id: _id,
                myProfile: _author,
                beaconViewCase: buildTestBeaconViewCase(
                  beaconRepo: repo,
                  coordinationRepo: CoordinationRepository(remote),
                  realtimeSyncCase: realtime.case_,
                ),
                effects: effects,
              );
              try {
                await _ready(cubit);
                await _mount(
                  tester,
                  BlocBuilder<BeaconViewCubit, BeaconViewState>(
                    bloc: cubit,
                    builder: (context, state) => TextButton(
                      onPressed: beaconViewShowsRequestStatusOverflow(state)
                          ? () => unawaited(
                              showBeaconViewUpdateStatusSheet(
                                context,
                                state,
                                cubit,
                              ),
                            )
                          : null,
                      child: const Text('Статус'),
                    ),
                  ),
                  effects: effects,
                );
                await tester.tap(find.text('Статус'));
                await tester.pumpAndSettle();
                // Another session closed it after this session opened the sheet.
                serverStatus = BeaconStatus.closed;
                sent.clear();
                final errorShown = effects.effects.first;
                await tester.tap(
                  find.byKey(TestIds.key(TestIds.beaconStatusRow('moreHelp'))),
                );
                if (receivesRealtime) {
                  await mutationArrived.future.timeout(
                    const Duration(seconds: 5),
                  );
                  final closed = cubit.stream.firstWhere(
                    (s) => s.beacon.status == BeaconStatus.closed,
                  );
                  // The push for the very same change arrives ahead of the HTTP
                  // rejection, so the Request can already be current at rejection.
                  realtime.port.emitChange(
                    const RealtimeEntityChange(
                      kind: RealtimeEntityKind.beacon,
                      aggregateId: _id,
                      operation: RealtimeOperation.update,
                      source: RealtimeChangeSource.serverInvalidation,
                    ),
                  );
                  await closed.timeout(const Duration(seconds: 5));
                  expect(
                    sent.where((r) => r.operationName == 'BeaconFetchById'),
                    hasLength(1),
                  );
                  releaseMutationResponse.complete();
                }
                // Wait for the real error response before asserting the outcome.
                await errorShown.timeout(const Duration(seconds: 5));
                await tester.pumpAndSettle();
                expect(
                  find.text(
                    'Статус запроса изменился. Обновите страницу и повторите.',
                    findRichText: true,
                  ),
                  findsOneWidget,
                );
                if (cubit.state.beacon.status != BeaconStatus.closed) {
                  await cubit.stream
                      .firstWhere((s) => s.beacon.status == BeaconStatus.closed)
                      .timeout(const Duration(seconds: 5));
                }
                await tester.pumpAndSettle();
                expect(
                  sent.where((r) => r.operationName == 'BeaconFetchById'),
                  hasLength(1),
                );
                expect(
                  tester
                      .widget<TextButton>(
                        find.widgetWithText(TextButton, 'Статус'),
                      )
                      .onPressed,
                  isNull,
                );
                expect(tester.takeException(), isNull);
              } finally {
                if (!releaseMutationResponse.isCompleted) {
                  releaseMutationResponse.complete();
                }
                await cubit.close();
                await repo.dispose();
              }
            },
          );
        });
      },
    );
  }

  testWidgets('forward nudge submits the draft and keeps it on refusal', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(450, 667);
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final refused = Completer<bool>();
      final forward = _OfferRecorder(
        (attempt) async => attempt == 1 ? refused.future : true,
      );
      final repo = TrackingBeaconRepository();
      final effects = FakeUiEffectPort();
      final cubit = _ForwardedCubit(forward, repo, effects);
      addTearDown(forward.dispose);
      addTearDown(repo.dispose);
      addTearDown(cubit.close);
      GetIt.I.registerSingleton<AppNavigator>(_ForwardNavigation(cubit));
      await _ready(cubit);
      await _mount(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              beaconViewOpenForwardThenMaybeNudgeOfferHelp(
                context,
                cubit,
                lookupL10n(_locale),
              ),
            ),
            child: const Text('Forward'),
          ),
        ),
      );
      final l10n = lookupL10n(_locale);
      await tester.tap(find.text('Forward'));
      await tester.pumpAndSettle();
      expect(
        find.text(l10n.nudgeOfferHelpAfterForward, findRichText: true),
        findsOneWidget,
      );
      await tester.tap(find.text(l10n.labelOfferHelp));
      await tester.pumpAndSettle();
      tester.view.physicalSize = kPhoneSurface;
      await tester.pumpAndSettle();
      final message = find.byKey(TestIds.key(TestIds.helpOfferMessage));
      final submit = find.byKey(TestIds.key(TestIds.helpOfferSubmit));
      await tester.enterText(message, ' Могу помочь ');
      await tester.pump();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(forward.messages, ['Могу помочь']);
      expect(message, findsOneWidget, reason: 'offer is still being sent');
      refused.complete(false);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(message).controller?.text,
        ' Могу помочь ',
      );
      expect(cubit.state.isHelpOffered, isFalse);
      expect(find.text(l10n.errorGenericAction), findsOneWidget);
      final accepted = effects.effects.where((e) => e is ShowMessage).first;
      await tester.tap(submit);
      expect(forward.messages, ['Могу помочь', 'Могу помочь']);
      await accepted.timeout(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(message, findsNothing);
      expect(cubit.state.isHelpOffered, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  for (final enoughHelp in [false, true]) {
    final status = enoughHelp ? BeaconStatus.enoughHelp : BeaconStatus.open;
    final phase = enoughHelp ? 'Enough help overflow' : 'Open Request showcase';
    testWidgets('$phase sends one offer and closes on acceptance', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final l10n = lookupL10n(_locale);
      final acceptance = Completer<bool>();
      final forward = _OfferRecorder((_) => acceptance.future);
      final cubit = (await tester.runAsync(
        () => _loadViewer(forward, status: status),
      ))!;
      expect(cubit.state.beacon.status, status);
      expect(cubit.state.isBeaconMine, isFalse);
      expect(cubit.state.isHelpOffered, isFalse);
      final screenCubit = ScreenCubit.local(FakeUiEffectPort());
      addTearDown(screenCubit.close);
      await _mount(
        tester,
        Column(
          children: [
            Builder(
              builder: (context) => beaconViewAppBarOverflow(
                context: context,
                state: cubit.state,
                cubit: cubit,
                screenCubit: screenCubit,
                l10n: l10n,
                onAuthorManageStatus: () async {},
                onActivityLog: () {},
                inRoomSurface: false,
                onItemsTabRefresh: () {},
              ),
            ),
            Expanded(
              child: BeaconShowcaseSurface(
                beaconViewCubit: cubit,
                screenCubit: screenCubit,
              ),
            ),
          ],
        ),
      );
      await tester.tap(find.byKey(TestIds.key(TestIds.beaconOverflowMenu)));
      await tester.pumpAndSettle();
      expect(
        find.byKey(TestIds.key(TestIds.beaconOverflowActivity)),
        findsOneWidget,
      );
      // Restrict the check to items in the popup, not the underlying showcase.
      final popup = find.byType(PopupMenuItem<String>);
      if (enoughHelp) {
        final offer = find.descendant(
          of: popup,
          matching: find.text(l10n.labelOfferHelpAnyway),
        );
        expect(offer, findsOneWidget, reason: 'Opened Enough help menu');
        await tester.tap(offer);
      } else {
        // Open Requests put Offer help on the showcase, not in two places.
        expect(
          find.descendant(of: popup, matching: find.text(l10n.labelOfferHelp)),
          findsNothing,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.labelOfferHelp));
      }
      await tester.pumpAndSettle();
      final dialog = find.byType(HelpOfferMessageDialog);
      expect(
        find.descendant(
          of: dialog,
          matching: find.text(
            enoughHelp
                ? l10n.dialogOfferHelpAnywayTitle
                : l10n.dialogOfferHelpTitle,
          ),
        ),
        findsOneWidget,
      );
      final message = find.byKey(TestIds.key(TestIds.helpOfferMessage));
      await tester.enterText(message, ' Могу помочь ');
      await tester.pump();
      await tester.tap(find.byKey(TestIds.key(TestIds.helpOfferSubmit)));
      await tester.pumpAndSettle();
      expect(forward.messages, ['Могу помочь']);
      expect(message, findsOneWidget, reason: 'The offer is still pending');
      expect(cubit.state.isHelpOffered, isFalse);
      acceptance.complete(true);
      await tester.pumpAndSettle();
      expect(forward.messages, ['Могу помочь']);
      expect(message, findsNothing);
      expect(cubit.state.isHelpOffered, isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the shared editor titles a new Enough help offer differently', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    final l10n = lookupL10n(_locale);
    final forward = _OfferRecorder((_) async => true);
    final cubit = (await tester.runAsync(
      () => _loadViewer(forward, status: BeaconStatus.enoughHelp),
    ))!;
    expect(cubit.state.beacon.status, BeaconStatus.enoughHelp);
    await _mountAction(
      tester,
      (context) => beaconViewRunOfferHelpDialog(context, cubit, l10n),
    );
    final dialog = find.byType(HelpOfferMessageDialog);
    expect(
      find.descendant(
        of: dialog,
        matching: find.text(l10n.dialogOfferHelpAnywayTitle),
      ),
      findsOneWidget,
    );
    expect(forward.messages, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final hasOffer in [true, false]) {
    testWidgets(
      hasOffer
          ? 'showcase edit opens the current offer and prefills its message'
          : 'showcase without an active offer has no edit action',
      (tester) async {
        await usePhoneSurface(tester);
        final l10n = lookupL10n(_locale);
        final forward = _OfferRecorder((_) async => true);
        final cubit = (await tester.runAsync(() => _loadViewer(forward)))!;
        const draft = 'Могу в субботу';
        if (hasOffer) cubit.seedOffer(draft);
        final screenCubit = ScreenCubit.local(FakeUiEffectPort());
        addTearDown(screenCubit.close);
        await _mount(
          tester,
          BeaconShowcaseSurface(
            beaconViewCubit: cubit,
            screenCubit: screenCubit,
          ),
        );
        final edit = find.text(l10n.beaconCtaEditHelpOffer);
        final message = find.byKey(TestIds.key(TestIds.helpOfferMessage));
        if (hasOffer) {
          await tester.tap(edit);
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byType(HelpOfferMessageDialog),
              matching: find.text(l10n.beaconHeaderUpdateHelpOffer),
            ),
            findsOneWidget,
          );
          expect(tester.widget<TextField>(message).controller?.text, draft);
        } else {
          expect(edit, findsNothing);
          expect(find.text(l10n.labelOfferHelp), findsOneWidget);
          // Guard a stale Edit callback after the underlying offer is gone.
          await _mountAction(
            tester,
            (context) =>
                beaconViewRunOfferHelpDialog(context, cubit, l10n, edit: true),
          );
          expect(message, findsNothing);
        }
        expect(forward.messages, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  group('Request detail offer permissions and editing', () {
    for (final (isAuthor, canForward) in [
      (false, true),
      (false, false),
      (true, false),
      (true, true),
    ]) {
      testWidgets(
        'Offer and Forward respect the viewer permissions '
        '(author: $isAuthor, can forward: $canForward)',
        (tester) async {
          await usePhoneSurface(tester);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = kPhoneSurface;
          addTearDown(tester.view.reset);
          final strings = lookupL10n(_locale);
          final forward = _OfferRecorder((_) async => true);
          final cubit = (await tester.runAsync(
            () => _loadViewer(
              forward,
              viewer: isAuthor ? _author : _viewer,
              canForward: canForward,
            ),
          ))!;
          final screenCubit = ScreenCubit.local(FakeUiEffectPort());
          addTearDown(screenCubit.close);
          await _mount(
            tester,
            BeaconShowcaseSurface(
              beaconViewCubit: cubit,
              screenCubit: screenCubit,
            ),
          );
          expect(find.text('Лестница'), findsWidgets);
          expect(
            find.text(strings.labelOfferHelp).hitTestable(),
            isAuthor ? findsNothing : findsOneWidget,
          );
          expect(
            find.text(strings.labelForward).hitTestable(),
            !isAuthor && canForward ? findsOneWidget : findsNothing,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'closing the prefilled offer editor keeps the Request and its scroll position',
      (
        tester,
      ) async {
        await usePhoneSurface(tester);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = kPhoneSurface;
        addTearDown(tester.view.reset);
        final strings = lookupL10n(_locale);
        final forward = _OfferRecorder((_) async => true);
        final cubit = (await tester.runAsync(
          () => _loadViewer(
            forward,
            description: List.filled(
              30,
              'Нужна лестница для работы у дома.',
            ).join(' '),
          ),
        ))!;
        const savedMessage = 'Могу в субботу';
        cubit.seedOffer(savedMessage);
        final screenCubit = ScreenCubit.local(FakeUiEffectPort());
        addTearDown(screenCubit.close);
        await _mount(
          tester,
          BeaconShowcaseSurface(
            beaconViewCubit: cubit,
            screenCubit: screenCubit,
          ),
        );
        final readMore = find.text(strings.beaconShowcaseReadMore);
        await tester.ensureVisible(readMore);
        await tester.tap(readMore.hitTestable());
        await tester.pumpAndSettle();
        expect(find.text(strings.beaconShowcaseShowLess), findsOneWidget);
        final detail = find.byType(BeaconShowcaseSurface);
        final scroll = find
            .descendant(of: detail, matching: find.byType(Scrollable))
            .first;
        final position = tester.state<ScrollableState>(scroll).position;
        expect(position.maxScrollExtent, greaterThan(0));
        await tester.drag(scroll, const Offset(0, -50));
        await tester.pumpAndSettle();
        final previousOffset = position.pixels;
        expect(previousOffset, greaterThan(0));
        final before = cubit.state.myActiveHelpOffer;
        expect(before?.message, savedMessage);
        final edit = find.text(strings.beaconCtaEditHelpOffer).hitTestable();
        await tester.tap(edit);
        await tester.pumpAndSettle();
        final dialog = find.byType(HelpOfferMessageDialog);
        expect(
          find.descendant(
            of: dialog,
            matching: find.text(strings.beaconHeaderUpdateHelpOffer),
          ),
          findsOneWidget,
        );
        final message = find.byKey(TestIds.key(TestIds.helpOfferMessage));
        expect(
          tester.widget<TextField>(message).controller?.text,
          savedMessage,
        );
        await tester.enterText(message, 'Не сохранять');
        await tester.pumpAndSettle();
        await tester.tap(
          find
              .descendant(of: dialog, matching: find.text(strings.buttonCancel))
              .hitTestable(),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text(strings.composerDiscardConfirm).hitTestable(),
        );
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(detail, findsOneWidget);
        expect(edit, findsOneWidget);
        expect(find.text(strings.beaconShowcaseShowLess), findsOneWidget);
        expect(
          tester.state<ScrollableState>(scroll).position.pixels,
          previousOffset,
        );
        expect(cubit.state.myActiveHelpOffer, before);
        expect(forward.messages, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  });

  for (final (surface, row) in [
    ('status sheet Closed row', BeaconStatusMenuRowId.closed),
    ('status sheet Wrapping up row', BeaconStatusMenuRowId.wrappingUp),
    ('author HUD Wrap up action', null),
  ]) {
    for (final mismatch in [true, false]) {
      testWidgets(
        mismatch
            ? '$surface asks again when the close branch changes'
            : '$surface dismisses confirmation after one successful close',
        (tester) async {
          // The existing close sheet can overflow at phone width in Russian.
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1000, 1000);
          addTearDown(tester.view.reset);
          final startsWithReview = row != BeaconStatusMenuRowId.closed;
          final cubit = _CloseBranchCubit(
            startsWithReview: startsWithReview,
            mismatch: mismatch,
          );
          final l10n = lookupL10n(_locale);
          await _mountAction(
            tester,
            (context) => row == null
                ? beaconViewHandleAuthorHudAction(
                    context: context,
                    cubit: cubit,
                    l10n: l10n,
                    action: BeaconHudAuthorAction.wrapUpForReview,
                    onOpenPeopleTab: () {},
                    onActivatePeopleAttention: () {},
                    onFocusCoordinationItem: (_) {},
                    onOpenItemsTab: () {},
                    onOpenGeneralThread: () {},
                  )
                : showBeaconViewUpdateStatusSheet(context, cubit.state, cubit),
          );
          if (row != null) {
            await tester.tap(
              find.byKey(TestIds.key(TestIds.beaconStatusRow(row.name))),
            );
            await tester.pumpAndSettle();
          }
          Finder branchPreview(bool review) => find.text(
            review
                ? l10n.beaconCloseSheetBranchWrappingUp
                : l10n.beaconCloseSheetBranchClosedImmediate,
          );
          final confirm = find.byKey(TestIds.key(TestIds.beaconCloseConfirm));
          expect(branchPreview(startsWithReview), findsOneWidget);
          expect(cubit.confirmedReviewWindows, isEmpty);
          await tester.tap(confirm);
          await tester.pumpAndSettle();
          expect(cubit.confirmedReviewWindows, [startsWithReview]);
          if (mismatch) {
            expect(branchPreview(!startsWithReview), findsOneWidget);
            await tester.tap(confirm);
            await tester.pumpAndSettle();
          }
          expect(cubit.confirmedReviewWindows, [
            startsWithReview,
            if (mismatch) !startsWithReview,
          ]);
          expect(confirm, findsNothing);
          expect(branchPreview(true), findsNothing);
          expect(branchPreview(false), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final startsWithReview in [false, true]) {
    for (final checked in [true, false]) {
      testWidgets(
        'switching to ${startsWithReview ? 'immediate closure' : 'final check'} keeps the ${checked ? 'checked' : 'unchecked'} result choice through reconfirmation',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1280, 800);
          addTearDown(tester.view.reset);
          final cubit = _CloseBranchCubit(
            startsWithReview: startsWithReview,
            mismatch: true,
          );
          final l = lookupL10n(_locale);
          await _mountAction(
            tester,
            (context) =>
                beaconViewRunAuthorCloseSheet(context: context, cubit: cubit),
          );
          final box = find.byType(Checkbox);
          final confirm = find.byKey(TestIds.key(TestIds.beaconCloseConfirm));
          final branches = [startsWithReview, !startsWithReview];
          for (final review in branches) {
            final reopened = review != startsWithReview;
            expect(
              find.text(
                review
                    ? l.beaconCloseSheetBranchWrappingUp
                    : l.beaconCloseSheetBranchClosedImmediate,
              ),
              findsOneWidget,
            );
            expect(
              find.text(
                review
                    ? l.beaconCloseSheetBranchClosedImmediate
                    : l.beaconCloseSheetBranchWrappingUp,
              ),
              findsNothing,
            );
            expect(box, findsOneWidget);
            expect(tester.widget<Checkbox>(box).value, reopened && checked);
            disclosure(_locale, card: false, review: review);
            if (!reopened && checked) {
              await tester.ensureVisible(box);
              await tester.tap(box);
              await tester.pumpAndSettle();
            }
            await tester.ensureVisible(confirm);
            await tester.tap(confirm);
            await tester.pumpAndSettle();
          }
          expect(confirm, findsNothing);
          expect(cubit.confirmedReviewWindows, branches);
          expect(cubit.submittedResults, [checked, checked]);
        },
      );
    }
  }

  group('offer help sheet footer labels', () {
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      // Real glyph widths: the test font would wrap at other places.
      await loadBundledBodyFont();
    });

    for (final (code, cancelLabel, submitLabel, cancelRight, submitLeft) in [
      ('en', 'Cancel', 'Offer help', 108.6, 120.6),
      ('ru', 'Отмена', 'Предложить помощь', 115.2, 127.2),
    ]) {
      testWidgets(
        'never break inside a word or shrink on a 320x568 phone ($code)',
        (tester) async {
          const screen = Size(320, 568);
          await _openOfferHelpSheet(tester, Locale(code), screen);
          expect(tester.takeException(), isNull);

          for (final (label, isPrimary) in [
            (submitLabel, true),
            (cancelLabel, false),
          ]) {
            final text = _sheetText(label);
            expect(text, findsOneWidget);
            final paragraph = _paragraphOf(tester, text);
            final button = _buttonOf(text);
            final context = tester.element(button);
            final buttonTheme = isPrimary
                ? FilledButtonTheme.of(context).style
                : TextButtonTheme.of(context).style;
            final themed = buttonTheme!.textStyle!.resolve({
              if (!tester.widget<ButtonStyleButton>(button).enabled)
                WidgetState.disabled,
            })!;
            expect(
              paragraph.text.style?.fontSize,
              themed.fontSize,
              reason: label,
            );
            expect(paragraph.textScaler.scale(100), 100, reason: label);
            expect(
              find.ancestor(of: text, matching: find.byType(FittedBox)),
              findsNothing,
            );
            final onScreen = MatrixUtils.transformRect(
              paragraph.getTransformTo(null),
              Offset.zero & paragraph.size,
            );
            expect(
              onScreen.width,
              moreOrLessEquals(paragraph.size.width, epsilon: 0.01),
              reason: '"$label" is scaled',
            );
            expect(
              onScreen.height,
              moreOrLessEquals(paragraph.size.height, epsilon: 0.01),
              reason: '"$label" is scaled',
            );

            expect(paragraph.didExceedMaxLines, isFalse, reason: label);
            final buttonRect = tester.getRect(button);
            _expectContains(Offset.zero & screen, buttonRect, label);
            for (var i = 0; i < label.length; i++) {
              if (label[i] == ' ') continue;
              final boxes = _boxesAt(paragraph, i);
              final reason = '"$label" at character $i';
              expect(boxes, isNotEmpty, reason: reason);
              for (final box in boxes) {
                final glyph = box.toRect();
                _expectContains(Offset.zero & paragraph.size, glyph, reason);
                _expectContains(
                  buttonRect,
                  MatrixUtils.transformRect(
                    paragraph.getTransformTo(null),
                    glyph,
                  ),
                  reason,
                );
                // A label can fit its layout box but still be cut off by a
                // parent that clips its children.
                RenderObject child = paragraph;
                while (true) {
                  final parent = child.parent;
                  if (parent == null) break;
                  final clip = parent.describeApproximatePaintClip(child);
                  if (clip != null) {
                    _expectContains(
                      clip,
                      MatrixUtils.transformRect(
                        paragraph.getTransformTo(parent),
                        glyph,
                      ),
                      reason,
                    );
                  }
                  child = parent;
                }
              }
            }

            expect(
              _lines(paragraph),
              isPrimary
                  ? anyOf(equals([label]), equals(label.split(' ')))
                  : [label],
              reason: isPrimary
                  ? 'the two words may only wrap at the space'
                  : 'a single word stays on one line',
            );
          }
        },
      );

      testWidgets(
        'keep their one-row layout on a 375x667 phone ($code)',
        (tester) async {
          await _openOfferHelpSheet(tester, Locale(code), kPhoneSurface);
          final cancel = _sheetText(cancelLabel);
          final submit = _sheetText(submitLabel);
          expect(_lines(_paragraphOf(tester, cancel)), [cancelLabel]);
          expect(_lines(_paragraphOf(tester, submit)), [submitLabel]);

          // Bounds measured on the original sheet with the bundled font.
          expect(
            tester.getRect(_buttonOf(cancel)),
            rectMoreOrLessEquals(
              Rect.fromLTRB(16, 607, cancelRight, 655),
              epsilon: 0.5,
            ),
          );
          expect(
            tester.getRect(_buttonOf(submit)),
            rectMoreOrLessEquals(
              Rect.fromLTRB(submitLeft, 607, 359, 655),
              epsilon: 0.5,
            ),
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}

void _expectContains(Rect outer, Rect inner, String label) {
  final bounds = outer.inflate(0.5);
  expect(bounds.expandToInclude(inner), bounds, reason: '$label is clipped');
}

/// Opens the first-offer sheet the way the app does, on a [screen]-sized phone.
Future<void> _openOfferHelpSheet(
  WidgetTester tester,
  Locale locale,
  Size screen,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = screen;
  addTearDown(tester.view.reset);
  final l10n = lookupL10n(locale);
  final cubit = (await tester.runAsync(_loadOfferHelpViewer))!;
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      // Above the navigator, as in the app, so the sheet gets phone tokens.
      builder: (_, child) => TenturaResponsiveScope(child: child!),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => unawaited(
              beaconViewRunOfferHelpDialog(context, cubit, l10n),
            ),
            child: const Text('Open action'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open action'));
  await tester.pumpAndSettle();
  expect(_sheetText(l10n.dialogOfferHelpTitle), findsOneWidget);
}

Future<BeaconViewCubit> _loadOfferHelpViewer() async {
  final realtime = buildTestRealtimeSync();
  addTearDown(realtime.port.dispose);
  late BeaconViewCubit cubit;
  await withRemoteWire(
    {
      'BeaconFetchById': {
        '__typename': 'query_root',
        'blocked_request_author': <Object>[],
        'beacon_by_pk': {
          '__typename': 'beacon',
          'id': _id,
          'title': 'Move a ladder',
          'description': '',
          'needs': '',
          'tags': '',
          'kind': 0,
          'forward_policy': 1,
          'cover_source': 0,
          'is_discoverable': true,
          'can_read_content': true,
          'created_at': '2026-06-01T12:00:00Z',
          'updated_at': '2026-06-01T12:00:00Z',
          'status': BeaconStatus.open.smallintValue,
          'viewer_can_forward': true,
          'author': {
            '__typename': 'user',
            'id': _author.id,
            'display_name': _author.displayName,
            'description': '',
          },
          for (final key in [
            'beacon_images',
            'post_draft_attachments',
            'active_help_offers',
            'participant_help_offers',
            'admitted_helpers',
          ])
            key: <Object>[],
        },
      },
    },
    [],
    (remote) async {
      final repo = BeaconRepository(remote, realtime.port);
      addTearDown(repo.dispose);
      cubit = BeaconViewCubit(
        id: _id,
        myProfile: _viewer,
        beaconViewCase: buildTestBeaconViewCase(
          beaconRepo: repo,
          realtimeSyncCase: realtime.case_,
        ),
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);
      await _ready(cubit);
    },
    sessionSubject: _viewer.id,
    deferClose: addTearDown,
  );
  return cubit;
}

Finder _sheetText(String text) => find.descendant(
  of: find.byType(HelpOfferMessageDialog),
  matching: find.text(text),
);

Finder _buttonOf(Finder label) => find.ancestor(
  of: label,
  matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
);

RenderParagraph _paragraphOf(WidgetTester tester, Finder text) =>
    tester.renderObject<RenderParagraph>(
      find.descendant(of: text, matching: find.byType(RichText)),
    );

List<TextBox> _boxesAt(RenderParagraph paragraph, int index) =>
    paragraph.getBoxesForSelection(
      TextSelection(baseOffset: index, extentOffset: index + 1),
    );

/// The text of each laid-out line, without the space a line wrapped at.
List<String> _lines(RenderParagraph paragraph) {
  final text = paragraph.text.toPlainText();
  final lines = <StringBuffer>[];
  double? lineTop;
  for (var i = 0; i < text.length; i++) {
    final boxes = _boxesAt(paragraph, i);
    if (boxes.isEmpty) continue;
    if (text[i] != ' ') {
      final top = boxes.first.top;
      if (lineTop == null || (top - lineTop).abs() > 1) {
        lines.add(StringBuffer());
        lineTop = top;
      }
    }
    lines.lastOrNull?.write(text[i]);
  }
  return [for (final line in lines) line.toString().trim()];
}

Future<void> _mountAction(
  WidgetTester tester,
  Future<void> Function(BuildContext) action,
) async {
  await _mount(
    tester,
    Builder(
      builder: (context) => TextButton(
        onPressed: () => unawaited(action(context)),
        child: const Text('Open action'),
      ),
    ),
  );
  await tester.tap(find.text('Open action'));
  await tester.pumpAndSettle();
}

Future<_ForwardedCubit> _loadViewer(
  _OfferRecorder forward, {
  BeaconStatus status = BeaconStatus.open,
  Profile viewer = _viewer,
  bool canForward = true,
  String description = '',
}) async {
  final repo = TrackingBeaconRepository();
  final cubit = _ForwardedCubit(
    forward,
    repo,
    FakeUiEffectPort(),
    status: status,
    viewer: viewer,
    canForward: canForward,
    description: description,
  );
  addTearDown(forward.dispose);
  addTearDown(repo.dispose);
  addTearDown(cubit.close);
  await _ready(cubit);
  return cubit;
}

class _CloseBranchCubit extends Mock implements BeaconViewCubit {
  _CloseBranchCubit({required bool startsWithReview, required this.mismatch})
    : _current = _stateForClose(startsWithReview);

  final bool mismatch;

  static BeaconDisplayStatusDto _display(bool review) => BeaconDisplayStatusDto(
    beaconId: _id,
    status: BeaconStatus.enoughHelp,
    phase: BeaconCoordinationPhase.enoughHelpInMotion,
    suggestedAction: BeaconPhasePrimaryAction.none,
    slot2Kind: BeaconPhaseSlot2Kind.none,
    tier: BeaconDisplayTier.coordination,
    everAcknowledgedCommitterCount: review ? 3 : 0,
  );

  BeaconViewState _current;

  static BeaconViewState _stateForClose(bool review) => BeaconViewState(
    beacon: Beacon.empty.copyWith(
      id: _id,
      author: _author,
      status: BeaconStatus.enoughHelp,
    ),
    load: BeaconViewLoad.ready,
    myProfile: _author,
    displayStatus: _display(review),
    helpOffers: review ? _committedOffers() : [],
  );

  static List<TimelineHelpOffer> _committedOffers() => [
    for (final id in ['U1', 'U2', 'U3'])
      TimelineHelpOffer(
        user: Profile(id: id),
        message: 'Помогу',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        coordinationResponse: CoordinationResponseType.useful,
        stakeState: CommitmentStakeState.acknowledged,
      ),
  ];
  final confirmedReviewWindows = <bool>[];
  final submittedResults = <bool?>[];

  @override
  BeaconViewState get state => _current;

  @override
  Stream<BeaconViewState> get stream => const Stream.empty();

  @override
  Future<BeaconCloseResult?> closeBeacon({
    required bool expectedRequiresReviewWindow,
    bool? successConfirmed,
  }) async {
    submittedResults.add(successConfirmed);
    confirmedReviewWindows.add(expectedRequiresReviewWindow);
    if (mismatch && confirmedReviewWindows.length == 1) {
      // The refreshed Request now requires the other close branch.
      _current = _stateForClose(!expectedRequiresReviewWindow);
      return const BeaconCloseResult(
        beaconId: _id,
        state: 1,
        branchMismatch: true,
      );
    }
    return BeaconCloseResult(
      beaconId: _id,
      state: expectedRequiresReviewWindow ? 0 : 1,
      requiresReviewWindow: expectedRequiresReviewWindow,
    );
  }
}

Future<void> _ready(BeaconViewCubit cubit) async {
  if (!cubit.state.beaconContextLoaded) {
    await cubit.stream
        .firstWhere((s) => s.beaconContextLoaded)
        .timeout(const Duration(seconds: 5));
  }
}

Future<void> _mount(
  WidgetTester tester,
  Widget body, {
  FakeUiEffectPort? effects,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: _locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: effects == null
              ? body
              : UiEffectHandler(effects: effects, child: body),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _OfferRecorder extends FakeBeaconViewForwardRepository {
  _OfferRecorder(this.respond);

  final Future<bool> Function(int attempt) respond;
  final messages = <String?>[];

  @override
  Future<bool> offerHelp({
    required String beaconId,
    String? message,
    List<String>? helpTypes,
    int? expectedOfferKind,
    bool notifyHelpOfferListeners = true,
  }) async {
    expect(beaconId, _id);
    messages.add(message);
    return respond(messages.length);
  }
}

class _ForwardedCubit extends BeaconViewCubit {
  _ForwardedCubit(
    _OfferRecorder forward,
    TrackingBeaconRepository repo,
    FakeUiEffectPort effects, {
    BeaconStatus status = BeaconStatus.open,
    Profile viewer = _viewer,
    bool canForward = true,
    String description = '',
  }) : super(
         id: _id,
         myProfile: viewer,
         beaconViewCase: buildTestBeaconViewCase(
           forward: forward,
           beaconRepo: repo
             ..fetchByIdHandler = (_) async => Beacon.empty.copyWith(
               id: _id,
               title: 'Лестница',
               description: description,
               author: _author,
               status: status,
               canReadContent: true,
               viewerCanForward: canForward,
             ),
         ),
         effects: effects,
       );

  void forwarded() => emit(state.copyWith(hasForwardedThisBeaconOnce: true));

  void seedOffer(String draft) => emit(
    state.copyWith(
      isHelpOffered: true,
      helpOffers: [
        TimelineHelpOffer(
          user: _viewer,
          message: draft,
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ],
    ),
  );
}

class _ForwardNavigation extends FakeAppNavigator {
  _ForwardNavigation(this.cubit);
  final _ForwardedCubit cubit;

  @override
  Future<void> forwardBeacon(String beaconId, {String? tags}) async =>
      cubit.forwarded();
}
