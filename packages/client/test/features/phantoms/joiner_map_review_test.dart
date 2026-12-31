@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:gql/language.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';
// The federated plugin provides an in-memory backend for widget tests.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
// Keep the same platform store when the test restarts the app.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:tentura/app/app.dart';
import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/data/service/remote_api_client/realtime_transport_status.dart';
import 'package:tentura/data/service/remote_api_client/remote_request_client.dart';
import 'package:tentura/data/service/remote_api_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/domain/entity/repository_event.dart';
import 'package:tentura/domain/port/platform_repository_port.dart';
import 'package:tentura/domain/use_case/realtime_sync_case.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/auth/domain/port/auth_remote_repository_port.dart';
import 'package:tentura/features/auth/domain/use_case/account_case.dart';
import 'package:tentura/features/auth/domain/use_case/auth_case.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/auth/ui/bloc/register_invite_cubit.dart';
import 'package:tentura/features/auth/ui/screen/auth_register_screen.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_store_case.dart';
import 'package:tentura/features/home/ui/bloc/post_join_navigation_cubit.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/invitation/domain/entity/invite_preview.dart';
import 'package:tentura/features/invitation/domain/port/invitation_accept_port.dart';
import 'package:tentura/features/invitation/ui/bloc/accept_invite_cubit.dart';
import 'package:tentura/features/invitation/ui/message/accept_invite_messages.dart';
import 'package:tentura/features/notification/domain/use_case/notification_offer_case.dart';
import 'package:tentura/features/phantoms/data/repository/joiner_review_dismissals.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/screen/joiner_review_screen.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/bloc/app_update_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/realtime_status_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_bus.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_statements_case.dart';

import '../../data/service/_session_account_test_harness.dart'
    show FakeRealtimeSocket, FakeRealtimeSocketFactory, waitUntil;
import '../../support/constellation_field_wire_fixture.dart';
import '../../support/constellation_store_fixture.dart';
import '../../support/joiner_review_actions.dart';
import '../../support/no_notification_offers.dart';
import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../support/no_profile_statements.dart';
import '../auth/auth_test_helpers.dart';

const _env = Env(needInviteCode: true);
const _invite = 'I806d29daebbe';
const _viewer = 'Uviewer000001';
const _profile = 'Ada Lovelace';
const _heading = '2 people already had you on their map';
const _proposal = 'Is this you?';
const _accept = "That's me";
const _reject = 'Not me';
const _continue = 'Continue';
const _remove = "Remove me from everyone's maps";
const _firstProposal = 'LP000000000001';
const _secondProposal = 'LP000000000002';
const _otherViewer = 'Uviewer000002';
const _olgaId = 'U000000000003';
// Identify the tappable entry without fixing its localized wording.
const _reviewEntryKey = ValueKey('pending-joiner-review-entry');
const _answerField = 'phantomLinkProposalAnswer';
const _removeField = 'phantomLinkProposalRemoveMe';
// Names shared with the server pg test (joiner_review_pg_test.dart).
const _acknowledgeField = 'joinerReviewAcknowledge';
const _acknowledgedMarker = 'acknowledged';
const _legacyDismissedKey = 'joinerReview:dismissed:$_viewer';
const _publicCopy = [_heading, _proposal, _accept, _reject, _continue, _remove];
final _privateTerm = RegExp('phantom|фантом', caseSensitive: false);

void main() {
  setUp(() {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
  });

  group('Unanswered map matches', () {
    for (final language in ['en', 'ru']) {
      testWidgets(
        'the invitee sees acceptance and the named map alongside map review ($language)',
        (tester) async {
          final locale = Locale(language);
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = kPhoneSurface;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final owners = <String, String>{};
          final server = _ReviewServer(owners: owners, offersMapInvite: true);
          final hints = _ReviewHints();
          await _openWireReview(
            tester,
            server,
            (remote) async {
              _expectProfileWithoutReview();
              final invitation = InvitationRepository(remote);
              addTearDown(invitation.dispose);
              GetIt.I.registerFactory<AcceptInviteCubit>(
                () => AcceptInviteCubit(
                  invitation,
                  GetIt.I<UiEffectPort>(),
                  GetIt.I<PostJoinNavigationCubit>(),
                ),
              );
              unawaited(
                GetIt.I<AppNavigator>().openPath('$kPathAcceptInvite/$_invite'),
              );
              // The invite route shows an animating progress indicator behind
              // the confirmation dialog, so it cannot settle until accepted.
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 350));
              await tester.pump(const Duration(milliseconds: 350));
              expect(server.acceptRequests, 0);
              final accept = find
                  .text(lookupL10n(locale).buttonYes)
                  .hitTestable();
              expect(accept, findsOneWidget);
              await tester.tap(accept);
              await _settle(tester);
              expect(server.acceptRequests, 1);

              // The async merge publishes the owner and prompts the normal
              // review; the test does not construct or open a replacement screen.
              owners[_olgaId] = 'Olga';
              await hints.deliver(tester);
              _expectReviewShowing('Olga');
              expect(
                MediaQuery.sizeOf(
                  tester.element(find.byType(JoinerReviewScreen)),
                ),
                kPhoneSurface,
              );
              expect(
                find
                    .text(lookupL10n(locale).joinerReviewContinue)
                    .hitTestable(),
                findsOneWidget,
              );
              expect(tester.takeException(), isNull);
              expect(
                find
                    .textContaining(
                      language == 'en'
                          ? RegExp(
                              r"\byou(?:['’]re| are) (?:now )?on Olga['’]s map\b",
                              caseSensitive: false,
                            )
                          : RegExp(
                              '(?:теперь )?вы (?:теперь )?на карте (?:пользователя )?Olga',
                              caseSensitive: false,
                            ),
                      findRichText: true,
                    )
                    .hitTestable(),
                findsWidgets,
                reason:
                    'Opening the review must not replace the named map confirmation.',
              );
              expect(
                find
                    .textContaining(
                      language == 'en'
                          ? RegExp(
                              r'\binvitation (?:was |has been )?accepted\b',
                              caseSensitive: false,
                            )
                          : RegExp(
                              'приглашение (?:успешно )?принято',
                              caseSensitive: false,
                            ),
                      findRichText: true,
                    )
                    .hitTestable(),
                findsWidgets,
                reason:
                    'The review itself does not tell the invitee their invitation was accepted.',
              );
            },
            locale: locale,
            reviewSync: hints.sync,
          );
        },
      );
    }

    testWidgets(
      'After accepting a second invite both owners can be revisited from '
      'Profile without a manual proposal',
      (tester) async {
        final owners = {'U000000000001': 'Ivan'};
        final server = _ReviewServer(
          owners: owners,
          acknowledged: true,
          offersMapInvite: true,
        );
        final hints = _ReviewHints();
        await _openWireReview(tester, server, (remote) async {
          _expectProfileWithoutReview();
          final invitation = InvitationRepository(remote);
          final invite = AcceptInviteCubit(
            invitation,
            GetIt.I<UiEffectPort>(),
            GetIt.I<PostJoinNavigationCubit>(),
          );
          addTearDown(invitation.dispose);
          addTearDown(invite.close);
          await invite.start(_invite);
          expect(invite.state.needsConfirmation, isTrue);
          await invite.confirmAccept();
          await _settle(tester);
          expect(server.acceptRequests, 1);

          // The invite merge completes asynchronously. It adds an owner,
          // not an LP id that could be sent to phantomLinkProposalAnswer.
          final before = server.wireReads;
          owners[_olgaId] = 'Olga';
          await hints.deliver(tester);
          expect(
            server.wireReads,
            greaterThan(before),
            reason: 'The incoming match must refresh the review',
          );
          _expectReviewShowing('Ivan');
          _expectReviewShowing('Olga');
          expect(find.text(_heading), findsOneWidget);
          await _tap(tester, find.text(_continue));
          expect(server.answers, isEmpty);
          expect(server.acknowledged, isTrue);
          expect(tester.takeException(), isNull);
        }, reviewSync: hints.sync);

        // Keep both the browser store and the same signed-in account.
        await _openWireReview(tester, server, (_) async {
          _expectProfileWithoutReview();
          final before = server.wireReads;
          await _tap(tester, find.text('Review map matches'));
          expect(server.wireReads, greaterThan(before));
          _expectReviewShowing('Ivan');
          _expectReviewShowing('Olga');
          expect(find.text(_remove).hitTestable(), findsOneWidget);
          expect(
            server.sent.map((call) => call.operationName),
            isNot(contains('PhantomLinkProposalAnswer')),
            reason: 'Opening the review must not answer on the user’s behalf',
          );
        });
      },
    );

    testWidgets(
      'Answering the last proposal leaves the separate invite owner on '
      'Profile until no matches remain',
      (tester) async {
        final owners = {_olgaId: 'Olga'};
        final server = _ReviewServer(
          owners: owners,
          proposals: {_firstProposal: 'Ivan'},
        );
        final hints = _ReviewHints();
        await _openWireReview(tester, server, (_) async {
          _expectReviewShowing('Olga');
          _expectProposals(['Ivan']);
          await _tap(tester, find.text(_reject));
          expect(server.answers.single.$2, {
            'id': _firstProposal,
            'confirm': false,
          });
          await _tap(tester, find.text(_continue));
          _expectProfileWithoutReview();
          final before = server.wireReads;
          await _tap(tester, find.text('Review map matches'));
          expect(server.wireReads, greaterThan(before));
          _expectReviewShowing('Olga');
          expect(find.text('Ivan'), findsNothing);
          expect(find.text(_proposal), findsNothing);
          await _tap(tester, find.text(_continue));

          // The remaining owner unlinks the entry on their own map.
          owners.clear();
          await hints.deliver(tester);
          _expectProfileWithoutReview();
          expect(find.text('Review map matches'), findsNothing);
        }, reviewSync: hints.sync);
      },
    );

    for (final language in ['en', 'ru']) {
      final locale = Locale(language);
      for (final input in ReviewInput.values) {
        final mode = '$language, ${input.name}';
        final ivan = language == 'ru' ? 'Иван' : 'Ivan';
        final olga = language == 'ru' ? 'Ольга' : 'Olga';
        Future<void> act(WidgetTester tester, Finder label) =>
            activateReviewAction(tester, label, input);
        testWidgets(
          'A second invite merge updates the open owner list ($mode)',
          (tester) async {
            final owners = {'U000000000001': ivan};
            final server = _ReviewServer(owners: owners);
            final hints = _ReviewHints();

            final l10n = lookupL10n(locale);
            await _openWireReview(
              tester,
              server,
              (_) async {
                _expectReviewShowing(ivan);
                expect(find.text(l10n.joinerReviewOwners(1)), findsOneWidget);
                final before = server.wireReads;
                owners[_olgaId] = olga;
                await hints.deliver(tester);
                _expectReviewShowing(ivan);
                _expectReviewShowing(olga);
                expect(
                  server.wireReads,
                  greaterThan(before),
                  reason: 'The incoming match must refresh the review',
                );
                expect(find.text(l10n.joinerReviewOwners(2)), findsOneWidget);
                expect(server.answers, isEmpty);
                await act(tester, find.text(l10n.joinerReviewContinue));
                await act(tester, find.text(l10n.joinerReviewOpen));
                _expectReviewShowing(ivan);
                _expectReviewShowing(olga);
                expect(server.answers, isEmpty);
                expect(tester.takeException(), isNull);
              },
              locale: locale,
              reviewSync: hints.sync,
            );
          },
        );

        testWidgets(
          'An incoming match joins the open review and each owner can be '
          'answered independently ($mode)',
          (tester) async {
            final server = _ReviewServer(proposals: {_firstProposal: ivan});
            final hints = _ReviewHints();

            final l10n = lookupL10n(locale);
            await _openWireReview(
              tester,
              server,
              (_) async {
                _expectReviewShowing(ivan);
                final before = server.wireReads;
                server.pending[_secondProposal] = olga;
                await hints.deliver(tester);
                _expectReviewShowing(ivan);
                _expectReviewShowing(olga);
                expect(
                  server.wireReads,
                  greaterThan(before),
                  reason: 'The incoming match must refresh the review',
                );
                expect(find.text(l10n.joinerReviewQuestion), findsNWidgets(2));

                Finder answer(String owner, String label) => find.descendant(
                  of: find.ancestor(
                    of: find.text(owner),
                    matching: find.byType(TenturaTechCard),
                  ),
                  matching: find.text(label),
                );
                await act(tester, answer(olga, l10n.joinerReviewReject));
                expect(server.answers.single.$1, _answerField);
                expect(server.answers.single.$2, {
                  'id': _secondProposal,
                  'confirm': false,
                });
                expect(find.text(olga), findsNothing);
                _expectReviewShowing(ivan);
                await act(tester, find.text(l10n.joinerReviewContinue));
                await act(tester, find.text(l10n.joinerReviewOpen));
                expect(find.text(olga), findsNothing);
                await act(tester, answer(ivan, l10n.joinerReviewConfirm));
                expect(server.answers, hasLength(2));
                expect(server.answers.last.$1, _answerField);
                expect(server.answers.last.$2, {
                  'id': _firstProposal,
                  'confirm': true,
                });
                expect(find.text(l10n.joinerReviewQuestion), findsNothing);
                await act(tester, find.text(l10n.joinerReviewContinue));
                _expectProfileWithoutReview();
                expect(find.text(l10n.joinerReviewOpen), findsNothing);
                expect(tester.takeException(), isNull);
              },
              locale: locale,
              reviewSync: hints.sync,
            );
          },
        );

        for (final exit in ['Back', 'Continue']) {
          for (final count in [1, 2]) {
            for (final pending in [false, true]) {
              testWidgets(
                '$exit keeps invite matches and removal reachable from Profile ($mode, owners: $count, pending: $pending)',
                (tester) async {
                  final l10n = lookupL10n(locale);
                  final owners = {
                    _olgaId: olga,
                    if (count == 2) 'U000000000001': ivan,
                  };
                  final server = _ReviewServer(
                    owners: owners,
                    proposals: {if (pending) _firstProposal: 'Vera'},
                  );
                  await _openWireReview(tester, server, (_) async {
                    Future<void> leaveAndReturn({
                      required bool unanswered,
                    }) async {
                      owners.values.forEach(_expectReviewShowing);
                      if (exit == 'Back') {
                        await tester.binding.handlePopRoute();
                        await _settle(tester);
                      } else {
                        await act(tester, find.text(l10n.joinerReviewContinue));
                      }
                      _expectProfileWithoutReview();
                      final before = server.wireReads;
                      await act(tester, find.text(l10n.joinerReviewOpen));
                      expect(server.wireReads, greaterThan(before));
                      owners.values.forEach(_expectReviewShowing);
                      expect(
                        find.text('Vera'),
                        unanswered ? findsOneWidget : findsNothing,
                      );
                      expect(
                        find.text(l10n.joinerReviewQuestion),
                        unanswered ? findsOneWidget : findsNothing,
                      );
                    }

                    await leaveAndReturn(unanswered: pending);
                    expect(server.answers, isEmpty);
                    if (pending) {
                      await act(tester, find.text(l10n.joinerReviewReject));
                      expect(server.answers.single.$2, {
                        'id': _firstProposal,
                        'confirm': false,
                      });
                      await leaveAndReturn(unanswered: false);
                    }
                    await activateRemoval(tester, l10n, input);
                    expect(server.removals, isEmpty);
                    expect(find.byType(TenturaConfirmDialog), findsOneWidget);
                    expect(server.answers, hasLength(pending ? 1 : 0));
                    expect(tester.takeException(), isNull);
                  }, locale: locale);
                },
              );
            }
          }
        }

        testWidgets(
          'Cancel keeps the invite and pending match intact ($mode)',
          (tester) async {
            final l10n = lookupL10n(locale);
            final server = _ReviewServer(
              owners: {_olgaId: 'Olga'},
              proposals: {_firstProposal: 'Ivan'},
            );
            await _openWireReview(tester, server, (_) async {
              _expectReviewShowing('Olga');
              _expectReviewShowing('Ivan');
              await _requestRemoval(tester, server, locale, input);
              await decideRemoval(tester, input, confirm: false);
              _expectReviewShowing('Olga');
              _expectReviewShowing('Ivan');
              expect(find.text(l10n.joinerReviewQuestion), findsOneWidget);
              expect(server.answers, isEmpty);
              expect(server.removals, isEmpty);
              expect(tester.takeException(), isNull);
            }, locale: locale);
          },
        );

        for (final count in [1, 2]) {
          for (final pending in [false, true]) {
            testWidgets('Confirm sends one removal and shows visible success '
                '($mode, owners: $count, pending: $pending)', (tester) async {
              final l10n = lookupL10n(locale);
              final server = _ReviewServer(
                owners: {
                  _olgaId: 'Olga',
                  if (count == 2) 'U000000000001': 'Vera',
                },
                proposals: {if (pending) _firstProposal: 'Ivan'},
              );
              await _openWireReview(tester, server, (_) async {
                server.owners.values.forEach(_expectReviewShowing);
                expect(
                  find.text(l10n.joinerReviewQuestion),
                  pending ? findsOneWidget : findsNothing,
                );
                await _requestRemoval(tester, server, locale, input);
                await decideRemoval(tester, input, confirm: true);
                expect(server.removals, hasLength(1));
                expect(server.removals.single.$2, isEmpty);
                expect(server.answers.single.$1, _removeField);
                expect(find.text(l10n.joinerReviewQuestion), findsNothing);
                _expectRemovalSuccess(tester, locale);
              }, locale: locale);
            });
          }
        }
      }
    }
  });

  group('Review updates in the current session', () {
    testWidgets(
      'A WebSocket update opens the review with the new proposal from GraphQL',
      (tester) async {
        final server = _ReviewServer();
        final wire = (await tester.runAsync(() => _ReviewWire.start(server)))!;
        addTearDown(() => tester.runAsync(wire.close));
        await _openApp(tester, server, (_) async {
          _expectProfileWithoutReview();
          final readsBefore = server.reviewReads;
          expect(readsBefore, greaterThan(0));

          server.pending[_firstProposal] = 'Olga';
          await tester.runAsync(wire.deliver);
          await _settle(tester);

          expect(
            server.reviewReads,
            greaterThan(readsBefore),
            reason: 'The socket update must trigger a new GraphQL request.',
          );
          _expectReviewShowing('Olga');
          _expectProposals(['Olga']);
        }, wire: wire);
      },
    );

    testWidgets('An invite merge opens the review after signup', (
      tester,
    ) async {
      final owners = <String, String>{};
      final server = _ReviewServer(owners: owners);
      final hints = _ReviewHints();
      const locale = Locale('ru');
      await _signUp(
        tester,
        server,
        (_) async {
          _expectProfileWithoutReview();
          expect(server.reviewReads, greaterThan(0));

          owners[_olgaId] = 'Ольга';
          await hints.deliver(tester);

          _expectReviewShowing('Ольга');
          expect(
            find.text(lookupL10n(locale).joinerReviewOwners(1)),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
        locale: locale,
        reviewSync: hints.sync,
      );
    });

    testWidgets(
      'An accepted map invite stops checking while empty and opens on merge',
      (tester) async {
        final owners = <String, String>{};
        final server = _ReviewServer(owners: owners, offersMapInvite: true);
        final hints = _ReviewHints();
        await _openApp(tester, server, (remote) async {
          _expectProfileWithoutReview();
          expect(server.reviewReads, greaterThan(0));
          final auth = GetIt.I<AuthCubit>();
          final account = auth.state.currentAccountId;
          final accountChanges = <String>[];
          final authSubscription = auth.stream
              .where((state) => state.currentAccountId != account)
              .listen((state) => accountChanges.add(state.currentAccountId));
          addTearDown(authSubscription.cancel);

          final effects = GetIt.I<UiEffectPort>();
          final messages = <ShowMessage>[];
          final effectSubscription = effects.effects
              .where((effect) => effect is ShowMessage)
              .cast<ShowMessage>()
              .listen(messages.add);
          addTearDown(effectSubscription.cancel);
          final invitation = InvitationRepository(remote);
          final invite = AcceptInviteCubit(
            invitation,
            effects,
            GetIt.I<PostJoinNavigationCubit>(),
          );
          addTearDown(invitation.dispose);
          addTearDown(invite.close);
          await invite.start(_invite);
          expect(invite.state.needsConfirmation, isTrue);
          final readsBeforeAccept = server.reviewReads;
          await invite.confirmAccept();
          await _settle(tester);

          expect(server.acceptRequests, 1);
          expect(
            messages.map((effect) => effect.message),
            [isA<InviteMapConfirmationMessage>()],
          );
          expect(find.byType(JoinerReviewScreen), findsNothing);
          final initialReview = await GetIt.I<PhantomRepositoryPort>()
              .fetchJoinerReview();
          expect(initialReview.isEmpty, isTrue);

          // Advance in steps so recurring and self-rescheduling reads both
          // run under the widget binding's fake clock.
          for (var i = 0; i < 120; i++) {
            await tester.pump(const Duration(seconds: 1));
          }
          final settledReads = server.reviewReads;
          // Exclude the explicit snapshot used to verify the server is empty.
          expect(settledReads - readsBeforeAccept - 1, lessThanOrEqualTo(20));
          for (var i = 0; i < 60; i++) {
            await tester.pump(const Duration(minutes: 1));
          }
          expect(server.reviewReads, settledReads);
          expect(find.byType(JoinerReviewScreen), findsNothing);

          owners[_olgaId] = 'Olga';
          await hints.deliver(tester);

          expect(auth.state.currentAccountId, account);
          expect(accountChanges, isEmpty);
          _expectReviewShowing('Olga');
          expect(server.reviewReads, greaterThan(settledReads));
        }, reviewSync: hints.sync);
      },
    );

    testWidgets('Previously shown proposals stay available on the profile', (
      tester,
    ) async {
      await JoinerReviewDismissals().save(_viewer, {
        _firstProposal,
        _secondProposal,
      });
      final server = _ReviewServer();
      final hints = _ReviewHints();
      await _openApp(tester, server, (_) async {
        _expectProfileWithoutReview();
        expect(find.byKey(_reviewEntryKey), findsNothing);
        expect(server.reviewReads, greaterThan(0));

        server.pending.addAll({
          _firstProposal: 'Olga',
          _secondProposal: 'Ivan',
        });
        await hints.deliver(tester);

        _expectProfileWithoutReview();
        expect(find.byKey(_reviewEntryKey).hitTestable(), findsOneWidget);
        await _tap(tester, find.byKey(_reviewEntryKey));
        _expectProposals(['Olga', 'Ivan']);
      }, reviewSync: hints.sync);
    });
  });

  group('Pending review after Continue', () {
    testWidgets('Reconnect reopens the review when a new proposal arrives', (
      tester,
    ) async {
      final server = _ReviewServer(proposals: {_firstProposal: 'Vadim'});
      final sync = buildTestRealtimeSync();
      await _signUp(tester, server, (_) async {
        _expectProposals(['Vadim']);
        await _tap(tester, find.text(_continue));

        await _catchUp(tester, sync.port, epoch: 2);
        _expectProfileWithoutReview();
        _expectMutations(server, [_acknowledgeField]);

        server.pending[_secondProposal] = 'Ivan';
        await _catchUp(tester, sync.port, epoch: 3);
        _expectProposals(['Vadim', 'Ivan']);
        _expectMutations(server, [_acknowledgeField]);
      }, reviewSync: sync);
    });

    testWidgets('Restart remembers shown proposals for each account', (
      tester,
    ) async {
      final server = _ReviewServer(proposals: {_firstProposal: 'Vadim'});
      await _signUp(tester, server, (_) async {
        _expectProposals(['Vadim']);
        await _tap(tester, find.text(_continue));
      });

      await _openApp(tester, server, (_) async {
        _expectProfileWithoutReview();
      });

      final otherAccount = _ReviewServer(
        viewer: _otherViewer,
        proposals: {'LP000000000003': 'Mira'},
      );
      await _openApp(tester, otherAccount, (_) async {
        _expectProposals(['Mira']);
      });

      server.pending[_secondProposal] = 'Ivan';
      await _openApp(tester, server, (_) async {
        _expectProposals(['Vadim', 'Ivan']);
        _expectMutations(server, [_acknowledgeField]);
      });
    });

    testWidgets(
      'An owners-only review stays reachable without reopening until a '
      'proposal arrives',
      (tester) async {
        final server = _ReviewServer(
          owners: {'U000000000001': 'Vadim', 'U000000000002': 'Ivan'},
        );
        final sync = buildTestRealtimeSync();
        await _openWireReview(
          tester,
          server,
          (_) async {
            expect(find.text(_heading, findRichText: true), findsOneWidget);
            await _tap(tester, find.text(_continue));
            await _catchUp(tester, sync.port, epoch: 2);
            _expectProfileWithoutReview();
            expect(find.byKey(_reviewEntryKey).hitTestable(), findsOneWidget);
            expect(find.text('Review map matches'), findsOneWidget);
          },
          signUp: true,
          reviewSync: sync,
        );

        await _openWireReview(tester, server, (_) async {
          _expectProfileWithoutReview();
          expect(find.byKey(_reviewEntryKey).hitTestable(), findsOneWidget);
          expect(find.text('Review map matches'), findsOneWidget);
        });

        server.pending[_firstProposal] = 'Oleg';
        await _openWireReview(tester, server, (_) async {
          _expectProposals(['Oleg']);
          _expectMutations(server, [_acknowledgeField]);
        });
      },
    );

    for (final (answer, confirm) in [(_accept, true), (_reject, false)]) {
      testWidgets('The profile entry lets the user answer with “$answer”', (
        tester,
      ) async {
        final server = _ReviewServer(proposals: {_firstProposal: 'Vadim'});
        await _signUp(tester, server, (_) async {
          _expectProposals(['Vadim']);
          await _tap(tester, find.text(_continue));
          _expectProfileWithoutReview();
          _expectMutations(server, [_acknowledgeField]);
          await _openPendingReview(tester);

          await _tap(tester, find.text(answer));
          expect(server.answers.map((call) => call.$1), [_answerField]);
          expect(server.answers.single.$2, {
            'id': _firstProposal,
            'confirm': confirm,
          });
          expect(find.text('Vadim', findRichText: true), findsNothing);
          expect(find.text(_proposal, findRichText: true), findsNothing);
          await _tap(tester, find.text(_continue));
          _expectProfileWithoutReview();
          expect(find.byKey(_reviewEntryKey), findsNothing);
        });
      });
    }

    testWidgets(
      'Confirmed removal gives feedback and clears the profile review entry',
      (tester) async {
        await _openWireReview(tester, _ReviewServer(), (_) async {
          _expectProfileWithoutReview();
          expect(find.byKey(_reviewEntryKey), findsNothing);
        });
        final server = _ReviewServer(proposals: {_firstProposal: 'Vadim'});
        await _openWireReview(tester, server, (_) async {
          _expectProposals(['Vadim']);
          await _tap(tester, find.text(_continue));
          await _openPendingReview(tester);

          await _removeFromMaps(tester, server);
          _expectRemovalSuccess(tester, const Locale('en'));
          expect(server.answers.map((call) => call.$1), [_removeField]);
          expect(find.text(_proposal, findRichText: true), findsNothing);
          await _tap(tester, find.text(_continue));
          _expectProfileWithoutReview();
          expect(find.byKey(_reviewEntryKey), findsNothing);
        });
      },
    );

    testWidgets(
      'The Russian profile entry opens pending review after restart',
      (
        tester,
      ) async {
        final server = _ReviewServer(proposals: {_firstProposal: 'Vadim'});
        await _signUp(tester, server, (_) async {
          _expectProposals(['Vadim']);
          await _tap(tester, find.text(_continue));
        });

        const locale = Locale('ru');
        final l10n = lookupL10n(locale);
        await _openApp(tester, server, (_) async {
          _expectProfileWithoutReview();
          final entry = find.byKey(_reviewEntryKey).hitTestable();
          expect(entry, findsOneWidget);
          expect(
            find.descendant(
              of: entry,
              matching: find.textContaining(
                RegExp('[А-Яа-яЁё]'),
                findRichText: true,
              ),
              matchRoot: true,
            ),
            findsWidgets,
          );
          _expectPublicCopy();
          await _tap(tester, entry);
          expect(find.text('Vadim', findRichText: true), findsOneWidget);
          expect(find.text(l10n.joinerReviewQuestion), findsOneWidget);
          expect(find.text(l10n.joinerReviewConfirm), findsOneWidget);
          expect(find.text(l10n.joinerReviewReject), findsOneWidget);
          _expectMutations(server, [_acknowledgeField]);
          expect(tester.takeException(), isNull);
        }, locale: locale);
      },
    );
  });

  group('Review acknowledgement stored on the account', () {
    testWidgets(
      'Continue acknowledges exactly the shown proposals and owners and '
      'answers nothing',
      (tester) async {
        final server = _ReviewServer(
          owners: {'U000000000001': 'Vadim'},
          proposals: {_firstProposal: 'Oleg'},
        );
        await _signUp(tester, server, (_) async {
          _expectReviewShowing('Oleg');
          expect(server.mutations, isEmpty);
          await _tap(tester, find.text(_continue));
          _expectProfileWithoutReview();

          expect(server.acknowledgements, hasLength(1));
          expect(server.acknowledgements.single, {
            'proposalIds': unorderedEquals([_firstProposal]),
            'ownerIds': unorderedEquals(['U000000000001']),
          });
          _expectMutations(server, [_acknowledgeField]);
          expect(server.pending, {_firstProposal: 'Oleg'});
          expect(server.acknowledged, isTrue);
        });
      },
    );

    testWidgets(
      'Continue on an owners-only review acknowledges the shown owners and no '
      'proposals',
      (tester) async {
        final server = _ReviewServer(
          owners: {'U000000000001': 'Vadim', 'U000000000002': 'Ivan'},
        );
        await _signUp(tester, server, (_) async {
          expect(find.text(_heading, findRichText: true), findsOneWidget);
          expect(server.mutations, isEmpty);
          await _tap(tester, find.text(_continue));
          _expectProfileWithoutReview();

          expect(server.acknowledgements, hasLength(1));
          expect(server.acknowledgements.single, {
            'proposalIds': isEmpty,
            'ownerIds': unorderedEquals(['U000000000001', 'U000000000002']),
          });
          _expectMutations(server, [_acknowledgeField]);
          expect(server.acknowledged, isTrue);
        });
      },
    );

    testWidgets(
      'A device with empty storage shows no review the account acknowledged',
      (tester) async {
        final server = _ReviewServer(
          proposals: {_firstProposal: 'Vadim'},
          acknowledged: true,
        );
        await _openApp(tester, server, (_) async {
          expect(server.reviewReads, greaterThan(0));
          _expectProfileWithoutReview();
          expect(find.byKey(_reviewEntryKey).hitTestable(), findsOneWidget);
          expect(server.mutations, isEmpty);
        });
      },
    );

    testWidgets(
      'A new proposal after acknowledgement opens the review once on any '
      'device',
      (tester) async {
        final server = _ReviewServer(
          proposals: {_firstProposal: 'Vadim'},
          acknowledged: true,
        );
        await _openApp(tester, server, (_) async {
          _expectProfileWithoutReview();
        });

        server.pending[_secondProposal] = 'Ivan';
        expect(server.acknowledged, isFalse);
        _clearDeviceStorage();
        await _openApp(tester, server, (_) async {
          _expectProposals(['Vadim', 'Ivan']);
          await _tap(tester, find.text(_continue));
          expect(server.acknowledgements.last, {
            'proposalIds': unorderedEquals([_firstProposal, _secondProposal]),
            'ownerIds': isEmpty,
          });
        });

        _clearDeviceStorage();
        await _openApp(tester, server, (_) async {
          _expectProfileWithoutReview();
          expect(find.byKey(_reviewEntryKey).hitTestable(), findsOneWidget);
        });
        _expectMutations(server, [_acknowledgeField]);
        expect(server.pending.keys.toList(), [_firstProposal, _secondProposal]);
      },
    );

    testWidgets(
      'The device record does not hide a review when the server reports a '
      'new owner',
      (tester) async {
        final owners = <String, String>{};
        final server = _ReviewServer(
          owners: owners,
          proposals: {_firstProposal: 'Vadim'},
        );
        await _signUp(tester, server, (_) async {
          _expectProposals(['Vadim']);
          await _tap(tester, find.text(_continue));
        });

        owners['U000000000004'] = 'Nadia';
        await _openApp(tester, server, (_) async {
          _expectReviewShowing('Nadia');
          _expectMutations(server, [_acknowledgeField]);
        });
      },
    );

    for (final hasProposal in [false, true]) {
      testWidgets(
        'legacy proposal history leaves a new map owner for review '
        '(pending proposal: $hasProposal)',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = kPhoneSurface;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          await JoinerReviewDismissals().save(_viewer, {_firstProposal});
          final server = _ReviewServer(
            proposals: {if (hasProposal) _firstProposal: 'Вадим'},
            owners: {_olgaId: 'Ольга'},
          );
          await _openWireReview(tester, server, (_) async {
            expect(
              server.acknowledgements.expand((ack) => ack['ownerIds']!),
              isNot(contains(_olgaId)),
              reason: 'The legacy record only describes proposals',
            );
            _expectReviewShowing('Ольга');
          }, locale: const Locale('ru'));
        },
      );
    }

    testWidgets(
      'A legacy device record covering every proposal is moved to the '
      'account once',
      (tester) async {
        await JoinerReviewDismissals().save(_viewer, {_firstProposal});
        final server = _ReviewServer(proposals: {_firstProposal: 'Vadim'});
        await _openApp(tester, server, (_) async {
          _expectProfileWithoutReview();
          expect(server.acknowledgements, [
            {
              'proposalIds': {_firstProposal},
              'ownerIds': isEmpty,
            },
          ]);
          _expectMutations(server, [_acknowledgeField]);
        });

        await _openApp(tester, server, (_) async {
          _expectProfileWithoutReview();
        });
        _expectMutations(server, [_acknowledgeField]);
      },
    );

    testWidgets(
      'A legacy seen flag leaves owners unacknowledged until Continue',
      (tester) async {
        await SharedPreferencesAsync().setBool(_legacyDismissedKey, true);
        final server = _ReviewServer(owners: {'U000000000001': 'Vadim'});
        await _openApp(tester, server, (_) async {
          _expectReviewShowing('Vadim');
          expect(server.acknowledgements, isEmpty);
          expect(await JoinerReviewDismissals().read(_viewer), isNull);
          await _tap(tester, find.text(_continue));
          _expectProfileWithoutReview();
          expect(server.acknowledgements, [
            {
              'proposalIds': isEmpty,
              'ownerIds': {'U000000000001'},
            },
          ]);
        });

        await _openApp(tester, server, (_) async {
          _expectProfileWithoutReview();
        });
        _expectMutations(server, [_acknowledgeField]);
      },
    );

    testWidgets(
      'A legacy device record missing a current proposal opens the review '
      'without acknowledging it',
      (tester) async {
        await JoinerReviewDismissals().save(_viewer, {_firstProposal});
        final server = _ReviewServer(
          proposals: {_firstProposal: 'Vadim', _secondProposal: 'Ivan'},
        );
        await _openApp(tester, server, (_) async {
          _expectProposals(['Vadim', 'Ivan']);
          expect(server.mutations, isEmpty);
          expect(server.acknowledged, isFalse);
        });
      },
    );
  });

  testWidgets('Signup shows the number and names of people who mapped you', (
    tester,
  ) async {
    final server = _ReviewServer(
      owners: {'U000000000001': 'Vadim', 'U000000000002': 'Ivan'},
    );
    await _signUp(tester, server, (_) async {
      expect(find.text(_heading, findRichText: true), findsOneWidget);
      expect(find.text('Vadim', findRichText: true), findsOneWidget);
      expect(find.text('Ivan', findRichText: true), findsOneWidget);
      expect(server.mutations, isEmpty);
    });
  });

  testWidgets(
    'Signup shows the person asking for confirmation and both answers',
    (
      tester,
    ) async {
      final server = _ReviewServer(proposals: {_firstProposal: 'Vadim'});
      await _signUp(tester, server, (_) async {
        _expectProposals(['Vadim']);
        expect(find.text(_accept), findsOneWidget);
        expect(find.text(_reject), findsOneWidget);
        expect(server.mutations, isEmpty);
      });
    },
  );

  for (final (label, confirm) in [(_accept, true), (_reject, false)]) {
    testWidgets(
      '$label sends one answer for the selected proposal and clears it',
      (
        tester,
      ) async {
        final server = _ReviewServer(proposals: {_firstProposal: 'Vadim'});
        await _signUp(tester, server, (_) async {
          _expectProposals(['Vadim']);
          await _tap(tester, find.text(label));
          expect(server.mutations.map((call) => call.$1), [_answerField]);
          expect(server.mutations.single.$2, {
            'id': _firstProposal,
            'confirm': confirm,
          });
          expect(find.text(_proposal, findRichText: true), findsNothing);
          expect(find.text('Vadim', findRichText: true), findsNothing);
        });
      },
    );
  }

  testWidgets('Continue opens the profile and leaves both proposals pending', (
    tester,
  ) async {
    final server = _ReviewServer(
      proposals: {_firstProposal: 'Vadim', _secondProposal: 'Ivan'},
    );
    await _signUp(tester, server, (_) async {
      _expectProposals(['Vadim', 'Ivan']);
      await _tap(tester, find.text(_continue));
      expect(find.text(_proposal, findRichText: true), findsNothing);
      expect(find.text(_profile).hitTestable(), findsOneWidget);
      _expectMutations(server, [_acknowledgeField]);

      final review = await GetIt.I<PhantomRepositoryPort>()
          .fetchJoinerReview()
          .timeout(const Duration(seconds: 5));
      // The follow-up read schedules a zero-duration Ferry cleanup timer.
      await tester.pump(Duration.zero);
      expect(
        review.pendingProposals.map((proposal) => proposal.id),
        unorderedEquals([_firstProposal, _secondProposal]),
      );
    });
  });

  testWidgets(
    'Removing yourself from all maps sends one request and clears every proposal',
    (
      tester,
    ) async {
      final server = _ReviewServer(
        proposals: {_firstProposal: 'Vadim', _secondProposal: 'Ivan'},
      );
      await _openWireReview(tester, server, (_) async {
        _expectProposals(['Vadim', 'Ivan']);
        await _removeFromMaps(tester, server);
        _expectRemovalSuccess(tester, const Locale('en'));
        expect(server.mutations.map((call) => call.$1), [_removeField]);
        expect(server.mutations.single.$2, isEmpty);
        expect(find.text(_proposal, findRichText: true), findsNothing);
        expect(find.text('Vadim', findRichText: true), findsNothing);
        expect(find.text('Ivan', findRichText: true), findsNothing);
      }, signUp: true);
    },
  );

  for (final (action, field) in [
    (_accept, _answerField),
    (_remove, _removeField),
  ]) {
    testWidgets(
      'A failed $action request shows an error and keeps proposals pending',
      (
        tester,
      ) async {
        final server = _ReviewServer(
          proposals: {_firstProposal: 'Vadim', _secondProposal: 'Ivan'},
          failingField: field,
        );
        await _signUp(tester, server, (_) async {
          _expectProposals(['Vadim', 'Ivan']);
          if (field == _removeField) {
            await _removeFromMaps(tester, server);
          } else {
            await _tap(tester, find.text(action).first);
          }
          expect(server.mutations.map((call) => call.$1), [field]);
          final snackbar = find.byType(SnackBar);
          expect(
            find.descendant(
              of: snackbar,
              matching: find.text(
                lookupL10n(const Locale('en')).errorGenericAction,
              ),
            ),
            findsOneWidget,
          );
          _expectProposals(['Vadim', 'Ivan']);
        });
      },
    );
  }

  testWidgets('Signup with nothing to review goes directly to the profile', (
    tester,
  ) async {
    final server = _ReviewServer();
    await _signUp(tester, server, (_) async {
      expect(find.text(_profile).hitTestable(), findsOneWidget);
      for (final text in _publicCopy) {
        expect(find.text(text, findRichText: true), findsNothing);
      }
      expect(
        server.reviewReads,
        greaterThan(0),
        reason: 'Check the signed-in account for a review before skipping it.',
      );
      expect(server.mutations, isEmpty);
    });
  });

  testWidgets('Existing Field ties do not appear in the signup review', (
    tester,
  ) async {
    final server = _ReviewServer(
      proposals: {_firstProposal: 'Vadim'},
      withTies: true,
    );
    await _signUp(tester, server, (_) async {
      _expectProposals(['Vadim']);
      final l10n = lookupL10n(const Locale('en'));
      for (final text in [
        'Ties',
        'Suggested ties',
        'Suggested edges',
        'Mira',
        'Alex',
        l10n.suggestedTieKnowEachOther,
        l10n.suggestedTieFromVouchesTo('Mira', 'Alex'),
      ]) {
        expect(find.textContaining(text, findRichText: true), findsNothing);
      }
    });
  });

  testWidgets('Russian review labels and feedback use public terms', (
    tester,
  ) async {
    final server = _ReviewServer(
      owners: {'U000000000001': 'Vadim', 'U000000000002': 'Ivan'},
      proposals: {_firstProposal: 'Oleg'},
      failingField: _answerField,
    );
    await _signUp(tester, server, (_) async {
      for (final name in ['Vadim', 'Ivan', 'Oleg']) {
        expect(find.text(name, findRichText: true), findsOneWidget);
      }
      for (final pattern in [
        '(?=.*(?:2|дв[аое]))(?=.*(?:человек|люд|пользоват))(?=.*карт)',
        r'^(?:это вы|вы ли это)\s*\?',
        r'^(?:да,\s*)?это я[.!]?$',
        r'^(?:нет,\s*)?(?:это )?не я[.!]?$',
        r'^продолжить[.!]?$',
        '(?=.*(?:удал|убра))(?=.*(?:меня|себя))(?=.*(?:всех|кажд))(?=.*карт)',
      ]) {
        expect(
          find.textContaining(
            RegExp(pattern, caseSensitive: false),
            findRichText: true,
          ),
          findsOneWidget,
        );
      }
      for (final text in _publicCopy) {
        expect(find.text(text, findRichText: true), findsNothing);
      }
      _expectPublicCopy();
      await _tap(
        tester,
        find.textContaining(
          RegExp(r'^(?:да,\s*)?это я[.!]?$', caseSensitive: false),
        ),
      );
      final snackbar = find.byType(SnackBar);
      for (final (language, matcher) in [
        ('ru', findsOneWidget),
        ('en', findsNothing),
      ]) {
        expect(
          find.descendant(
            of: snackbar,
            matching: find.text(
              lookupL10n(Locale(language)).errorGenericAction,
            ),
          ),
          matcher,
        );
      }
      expect(find.text('Oleg', findRichText: true), findsOneWidget);
      _expectPublicCopy();
      expect(tester.takeException(), isNull);
    }, locale: const Locale('ru'));
  });

  testWidgets('English review labels use public terms', (tester) async {
    final server = _ReviewServer(
      owners: {'U000000000001': 'Vadim', 'U000000000002': 'Ivan'},
      proposals: {_firstProposal: 'Oleg'},
    );
    await _signUp(tester, server, (_) async {
      for (final text in _publicCopy) {
        expect(find.text(text, findRichText: true), findsOneWidget);
      }
      _expectPublicCopy();
    });
  });
}

/// The account's mutations so far, by name and in order.
void _expectMutations(_ReviewServer server, List<String> names) =>
    expect(server.mutations.map((call) => call.$1).toList(), names);

/// A new browser profile or cleared site data.
void _clearDeviceStorage() {
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
}

void _expectProfileWithoutReview() {
  expect(
    find
        .descendant(
          of: find.byType(ProfileScreen),
          matching: find.text(_profile),
        )
        .hitTestable(),
    findsOneWidget,
  );
  expect(find.byType(JoinerReviewScreen), findsNothing);
}

void _expectReviewShowing(String owner) {
  final screen = find.byType(JoinerReviewScreen);
  expect(screen, findsOneWidget);
  expect(
    find.descendant(of: screen, matching: find.text(owner, findRichText: true)),
    findsOneWidget,
  );
}

Future<void> _openPendingReview(WidgetTester tester) async {
  await _tap(tester, find.byKey(_reviewEntryKey).hitTestable());
  expect(find.byType(JoinerReviewScreen), findsOneWidget);
  _expectProposals(['Vadim']);
  expect(find.text(_accept).hitTestable(), findsOneWidget);
  expect(find.text(_reject).hitTestable(), findsOneWidget);
  _expectPublicCopy();
}

Future<void> _catchUp(
  WidgetTester tester,
  TestRealtimeSyncPort sync, {
  required int epoch,
}) async {
  sync.emitCatchUp(
    accountId: _viewer,
    connectionEpoch: epoch,
  );
  await _settle(tester);
}

void _expectProposals(List<String> ownerNames) {
  expect(
    find.text(_proposal, findRichText: true),
    findsNWidgets(ownerNames.length),
  );
  for (final name in ownerNames) {
    expect(find.text(name, findRichText: true), findsOneWidget);
  }
}

void _expectPublicCopy() {
  expect(find.textContaining(_privateTerm, findRichText: true), findsNothing);
  expect(
    find.byWidgetPredicate(
      (widget) =>
          widget is Tooltip &&
          _privateTerm.hasMatch(
            widget.message ?? widget.richMessage?.toPlainText() ?? '',
          ),
    ),
    findsNothing,
  );
}

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle(
  const Duration(milliseconds: 100),
  EnginePhase.sendSemanticsUpdate,
  const Duration(seconds: 5),
);

Future<void> _tap(WidgetTester tester, Finder button) async {
  expect(button, findsOneWidget);
  await tester.ensureVisible(button);
  await tester.pump();
  expect(button.hitTestable(), findsOneWidget);
  await tester.tap(button);
  await _settle(tester);
}

Future<void> _requestRemoval(
  WidgetTester tester,
  _ReviewServer server,
  Locale locale,
  ReviewInput input,
) async {
  final l10n = lookupL10n(locale);
  await activateRemoval(tester, l10n, input);
  expect(
    server.removals,
    isEmpty,
    reason: 'No removal before explicit consent',
  );
  expect(server.answers, isEmpty);
  expectRemovalExplanation(
    tester,
    l10n,
    hasOwners: server.owners.isNotEmpty,
    hasPending: server.pending.isNotEmpty,
  );
  _expectPublicCopy();
}

void _expectRemovalSuccess(WidgetTester tester, Locale locale) {
  expectRemovalSuccess(tester, lookupL10n(locale));
  _expectPublicCopy();
}

Future<void> _removeFromMaps(WidgetTester tester, _ReviewServer server) async {
  await _requestRemoval(tester, server, const Locale('en'), ReviewInput.touch);
  await decideRemoval(tester, ReviewInput.touch, confirm: true);
}

Future<void> _signUp(
  WidgetTester tester,
  _ReviewServer server,
  Future<void> Function(RemoteApiService remote) verify, {
  Locale locale = const Locale('en'),
  ({RealtimeSyncCase case_, TestRealtimeSyncPort port})? reviewSync,
}) => _openApp(
  tester,
  server,
  verify,
  signUp: true,
  locale: locale,
  reviewSync: reviewSync,
);

/// Ferry captures the harness client at sign-in. The app fixture's nested
/// HTTP zone serves only the separate REST invitation preview/accept calls.
Future<void> _openWireReview(
  WidgetTester tester,
  _ReviewServer server,
  Future<void> Function(RemoteApiService remote) verify, {
  bool signUp = false,
  Locale locale = const Locale('en'),
  ({RealtimeSyncCase case_, TestRealtimeSyncPort port})? reviewSync,
}) {
  final before = server.wireReads;
  final paths = <String>[];
  return withRemoteWire(
    const {},
    server.sent,
    (remote) => _openApp(
      tester,
      server,
      (_) async {
        expect(server.wireReads, greaterThan(before));
        await verify(remote);
      },
      locale: locale,
      reviewSync: reviewSync,
      suppliedRemote: remote,
      signUp: signUp,
    ),
    requestPaths: paths,
    responseFor: (request) async => request.variables,
    selectResponse: (query, variables) =>
        server.graphql(query, variables, paths.last)['data']
            as Map<String, dynamic>,
    sessionSubject: server.viewer,
    deferClose: addTearDown,
  );
}

Future<void> _openApp(
  WidgetTester tester,
  _ReviewServer server,
  Future<void> Function(RemoteApiService remote) verify, {
  bool signUp = false,
  Locale locale = const Locale('en'),
  ({RealtimeSyncCase case_, TestRealtimeSyncPort port})? reviewSync,
  _ReviewWire? wire,
  RemoteApiService? suppliedRemote,
}) => http.runWithClient(() async {
  await usePhoneSurface(tester);
  final remote =
      suppliedRemote ??
      wire?.remote ??
      RemoteApiService(_env, const WebSocketClientRealtimeSocketFactory());
  if (wire == null && suppliedRemote == null) await remote.setSessionAuth();
  final fixture = ConstellationStoreFixture(
    ConstellationRepository(remote),
    accountId: server.viewer,
  );
  final signup = _SuccessfulSignup();
  final authRemote = signUp
      ? signup
      : EmptyAuthRemote(sessionUserId: server.viewer);
  final effects = UiEffectBus();
  final local = signUp ? EmptyAuthLocal() : _SessionAuthLocal(server.viewer);
  final profiles = _Profiles();
  final log = Logger('JoinerMapReviewTest');
  final authCase = buildTestAuthCase(local, authRemote);
  final auth = await AuthCubit.hydrated(
    _env,
    authCase,
    AccountCase(
      local,
      authRemote,
      _Clipboard(),
      profiles,
      env: _env,
      logger: log,
    ),
    profiles,
    effects,
  );
  final settings = _Settings(locale);
  final screen = ScreenCubit(effects);
  final sync = reviewSync ?? buildTestRealtimeSync();
  final realtime = RealtimeStatusCubit.forTesting(
    sync.case_,
    pausedDelay: Duration.zero,
  );
  final postJoin = PostJoinNavigationCubit();
  final router = RootRouter(log, auth, settings, postJoin)
    ..fieldShellOverride = constellationTabShell.page;
  final profile = _TestProfileCubit(server.viewer);
  final homePage = HomeRoute.page;
  final workPage = MyWorkRoute.page;
  final fieldPage = ConstellationRoute.page;
  HomeRoute.page = PageInfo(
    HomeRoute.name,
    builder: (_) => AutoTabsRouter(
      routes: [for (final tab in HomeTabSpec.all) tab.shell()],
      duration: Duration.zero,
      // HomeRailLayout.compact gives the tabs a single root Scaffold. Without
      // it each mounted tab duplicates the app messenger’s SnackBar Hero.
      builder: (_, child) => Scaffold(body: child),
    ),
  );
  MyWorkRoute.page = PageInfo(
    MyWorkRoute.name,
    builder: (_) => const Scaffold(body: Center(child: Text('My Work'))),
  );
  ConstellationRoute.page = PageInfo(
    ConstellationRoute.name,
    builder: (_) => const SizedBox.shrink(),
  );
  final services = GetIt.I
    ..pushNewScope(
      init: (scope) {
        scope
          ..registerSingleton<Env>(_env)
          ..registerSingleton<AuthCase>(authCase)
          ..registerSingleton<AuthCubit>(auth)
          ..registerSingleton<NotificationOfferCase>(NoNotificationOffers())
          ..registerSingleton<SettingsCubit>(settings)
          ..registerSingleton<RootRouter>(router)
          ..registerSingleton<ScreenCubit>(screen)
          ..registerSingleton<ProfileCubit>(profile)
          ..registerSingleton<ProfileStatementsCase>(noProfileStatements())
          ..registerSingleton<PresenceCubit>(_UnusedPresence())
          ..registerSingleton<AppUpdateCubit>(_NoUpdate())
          ..registerSingleton<RealtimeStatusCubit>(realtime)
          ..registerSingleton<AppNavigator>(router)
          ..registerSingleton<UiEffectPort>(effects)
          ..registerSingleton<PostJoinNavigationCubit>(postJoin)
          ..registerSingleton<RemoteApiService>(remote)
          ..registerSingleton<RemoteRequestClient>(remote)
          ..registerSingleton<ConstellationFieldStoreCase>(fixture.store)
          ..registerSingleton<PhantomRepositoryPort>(PhantomRepository(remote))
          ..registerSingleton(JoinerReviewDismissals())
          ..registerSingleton<RealtimeSyncCase>(wire?.sync ?? sync.case_)
          ..registerFactory<RegisterInviteCubit>(
            () => RegisterInviteCubit.withPort(
              _AvailableInvite(),
              effects: effects,
            ),
          );
      },
    );
  tester.binding.platformDispatcher.defaultRouteNameTestValue = signUp
      ? '$kPathSignUp/$_invite'
      : kPathProfile;
  addTearDown(tester.binding.platformDispatcher.clearDefaultRouteNameTestValue);
  if (wire == null && suppliedRemote == null) addTearDown(remote.close);
  addTearDown(sync.port.dispose);
  addTearDown(realtime.close);
  addTearDown(screen.close);
  addTearDown(profile.close);
  addTearDown(auth.dispose);
  try {
    if (server.withTies) {
      final lease = fixture.store.lease()..setVisible(true);
      try {
        await fixture.store
            .requestRefresh(ConstellationRefreshReason.load)
            .timeout(const Duration(seconds: 5));
        expect(fixture.store.current.field?.ties.single.id, 'PT000000000001');
      } finally {
        lease.dispose();
      }
    }
    await tester.pumpWidget(const App());
    await _settle(tester);
    if (signUp) {
      expect(find.byType(AuthRegisterScreen), findsOneWidget);
      final l10n = lookupL10n(locale);
      final displayName = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == l10n.labelDisplayName,
      );
      await tester.ensureVisible(displayName);
      await tester.enterText(displayName, _profile);
      await _settle(tester);
      await _tap(tester, find.text(l10n.buttonYes));
      await _tap(tester, find.text(l10n.buttonCreate));
      expect(signup.calls, 1);
    }
    expect(auth.state.currentAccountId, server.viewer);
    expect(tester.takeException(), isNull);
    await verify(remote);
  } finally {
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
    HomeRoute.page = homePage;
    MyWorkRoute.page = workPage;
    ConstellationRoute.page = fieldPage;
    await services.popScope();
  }
}, () => MockClient(server.respond));

final class _ReviewServer {
  _ReviewServer({
    this.viewer = _viewer,
    this.owners = const {},
    Map<String, String> proposals = const {},
    this.failingField,
    this.withTies = false,
    this.offersMapInvite = false,
    bool acknowledged = false,
  }) : pending = Map.of(proposals) {
    if (acknowledged) {
      acknowledgedProposals = pending.keys.toSet();
      acknowledgedOwners = owners.keys.toSet();
    }
  }

  final String viewer;
  final Map<String, String> owners;
  final Map<String, String> pending;
  final String? failingField;
  final bool withTies;
  final bool offersMapInvite;
  final mutations = <(String, Map<String, Object?>)>[];
  final sent = <WireSent>[];
  int get wireReads =>
      sent.where((call) => call.operationName == 'JoinerReview').length;
  Iterable<(String, Map<String, Object?>)> get removals =>
      mutations.where((call) => call.$1 == _removeField);
  int reviewReads = 0;
  int acceptRequests = 0;

  /// What the account acknowledged on the server; null until it does.
  Set<String>? acknowledgedProposals;
  Set<String>? acknowledgedOwners;

  /// The account has acknowledged everything its review currently holds.
  bool get acknowledged =>
      acknowledgedProposals != null &&
      pending.keys.every(acknowledgedProposals!.contains) &&
      owners.keys.every(acknowledgedOwners!.contains);

  bool _isAcknowledgement(String name) => name == _acknowledgeField;

  /// Each acknowledge call's arguments as sets of ids.
  List<Map<String, Set<String>>> get acknowledgements => [
    for (final (name, args) in mutations)
      if (_isAcknowledgement(name)) _acknowledgedIds(args),
  ];

  /// Mutations that answer or withdraw proposals (not acknowledgements).
  List<(String, Map<String, Object?>)> get answers => [
    for (final call in mutations)
      if (call.$1 == _answerField || call.$1 == _removeField) call,
  ];

  /// `joinerReviewAcknowledge(proposalIds: [String!]!, ownerIds: [String!]!)`.
  static Map<String, Set<String>> _acknowledgedIds(Map<String, Object?> args) {
    expect(
      args.keys,
      unorderedEquals(['proposalIds', 'ownerIds']),
      reason: '$_acknowledgeField takes the shown proposal and owner ids',
    );
    return {
      for (final key in ['proposalIds', 'ownerIds'])
        key: (args[key]! as List<Object?>).cast<String>().toSet(),
    };
  }

  /// The review as the server returns it, with the acknowledged marker
  /// when the query selects it.
  Map<String, Object?> _reviewPayload(
    SelectionSetNode? selections,
    DocumentNode document,
  ) => {
    '__typename': 'v2_JoinerReview',
    for (final field in _fields(selections, document))
      if (field.name.value == _acknowledgedMarker)
        field.alias?.value ?? field.name.value: acknowledged,
    'count': owners.length,
    'owners': [
      for (final entry in owners.entries)
        {
          '__typename': 'v2_JoinerReviewOwner',
          'id': entry.key,
          'title': entry.value,
        },
    ],
    'pendingProposals': [
      for (final entry in pending.entries)
        {
          '__typename': 'v2_JoinerReviewProposal',
          'id': entry.key,
          'ownerTitle': entry.value,
        },
    ],
  };

  static Iterable<FieldNode> _fields(
    SelectionSetNode? selections,
    DocumentNode document,
  ) sync* {
    for (final selection in selections?.selections ?? const <SelectionNode>[]) {
      switch (selection) {
        case final FieldNode field:
          yield field;
        case InlineFragmentNode(:final selectionSet):
          yield* _fields(selectionSet, document);
        case FragmentSpreadNode(:final name):
          yield* _fields(
            document.definitions
                .whereType<FragmentDefinitionNode>()
                .singleWhere((fragment) => fragment.name.value == name.value)
                .selectionSet,
            document,
          );
      }
    }
  }

  Future<http.Response> respond(http.Request request) async {
    if (request.url.path.endsWith('/session/access-token')) {
      return _json({
        'subject': viewer,
        'access_token': 'test-token',
        'expires_in': 3600,
      });
    }
    if (offersMapInvite) {
      switch (request.url.path) {
        case '/api/v2/invite/$_invite/preview':
          expect(request.method, 'GET');
          return _json({
            'codeStatus': 'available',
            'callerStatus': 'existing-user',
            'phantomInvite': true,
            'inviter': {'id': _olgaId, 'displayName': 'Olga'},
          });
        case '/api/v2/invite/$_invite/accept-as-existing':
          expect(request.method, 'POST');
          acceptRequests++;
          return _json({'ok': true});
      }
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    return _json(
      graphql(
        body['query'] as String,
        (body['variables'] as Map<String, dynamic>?) ?? const {},
        request.url.path,
      ),
    );
  }

  Map<String, dynamic> graphql(
    String query,
    Map<String, dynamic> variables,
    String path,
  ) {
    final document = parseString(query);
    final operation = document.definitions
        .whereType<OperationDefinitionNode>()
        .single;
    final root = operation.selectionSet.selections
        .whereType<FieldNode>()
        .singleWhere((field) => field.name.value != '__typename');
    final name = root.name.value;
    final isMutation = operation.type == OperationType.mutation;
    if (name == 'joinerReview' || isMutation) {
      expect(
        path,
        '/api/v2/graphql',
        reason: '${operation.name?.value} must use Tentura V2 GraphQL',
      );
    }
    if (isMutation) {
      mutations.add((
        name,
        {
          for (final arg in root.arguments)
            arg.name.value: _argument(arg.value, variables),
        },
      ));
    }
    if (name == failingField) {
      return {
        'data': null,
        'errors': [
          {'message': 'The request failed'},
        ],
      };
    }
    final Object? payload;
    switch (name) {
      case 'joinerReview':
        reviewReads++;
        payload = _reviewPayload(root.selectionSet, document);
      case _answerField:
        payload = pending.remove(mutations.last.$2['id']) != null;
      case _removeField:
        pending.clear();
        payload = true;
      case 'constellationField' when withTies:
        final now = DateTime.utc(2026, 11, 30);
        payload =
            (constellationFieldWire(
                    now: now,
                    viewerId: viewer,
                    contacts: {'Ualex00000001': 'Alex'},
                    phantoms: [
                      constellationPhantomWire(
                        'PH000000000011',
                        'Mira',
                        now: now,
                      ),
                    ],
                  )['constellationField']
                  as Map<String, dynamic>)
              ..['ties'] = [
                {
                  '__typename': 'v2_PhantomTie',
                  'id': 'PT000000000001',
                  'fromId': 'PH000000000011',
                  'toId': 'Ualex00000001',
                  'kind': 'know_each_other',
                },
              ];
      case _acknowledgeField:
        final ids = _acknowledgedIds(mutations.last.$2);
        acknowledgedProposals = ids['proposalIds'];
        acknowledgedOwners = ids['ownerIds'];
        final selections = root.selectionSet;
        payload = selections == null || selections.selections.isEmpty
            ? true
            : _reviewPayload(selections, document);
      default:
        throw StateError('Unexpected GraphQL field $name');
    }
    return {
      'data': {
        '__typename': isMutation ? 'mutation_root' : 'query_root',
        root.alias?.value ?? name: payload,
      },
    };
  }

  static Object? _argument(ValueNode value, Map<String, dynamic> variables) =>
      switch (value) {
        VariableNode(:final name) => variables[name.value],
        StringValueNode(:final value) => value,
        BooleanValueNode(:final value) => value,
        IntValueNode(:final value) => int.parse(value),
        NullValueNode() => null,
        ListValueNode(:final values) => [
          for (final item in values) _argument(item, variables),
        ],
        ObjectValueNode(:final fields) => {
          for (final field in fields)
            field.name.value: _argument(field.value, variables),
        },
        _ => throw StateError('Unexpected argument $value'),
      };

  static http.Response _json(Map<String, Object?> body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );
}

const _joinerInvalidationFrame =
    '''
{
  "type": "subscription",
  "path": "entity_changes",
  "payload": {
    "entity": "phantom",
    "id": "$_viewer",
    "event": "update",
    "actor_user_id": "$_olgaId"
  }
}
''';

final class _ReviewWire {
  _ReviewWire(this.remote, this._socket, this._invalidations) {
    _subscription = sync.entityChanges.listen(_received.add);
  }

  final RemoteApiService remote;
  final FakeRealtimeSocket _socket;
  final InvalidationService _invalidations;
  late final sync = RealtimeSyncCase(_invalidations);
  final _received = <RealtimeEntityChange>[];
  late final StreamSubscription<RealtimeEntityChange> _subscription;

  static Future<_ReviewWire> start(_ReviewServer server) => http.runWithClient(
    () async {
      final socketFactory = FakeRealtimeSocketFactory();
      final remote = RemoteApiService(_env, socketFactory);
      try {
        await remote.setSessionAuth();
        await remote.bindRealtimeAccount(server.viewer);
        final socket = socketFactory.sockets.single
          ..addConnection(RealtimeSocketConnectionState.connected);
        await waitUntil(
          'The client must sign in on the socket',
          () => socket.sent.isNotEmpty,
        );
        expect(
          jsonDecode(socket.sent.single as String),
          containsPair('token', 'test-token'),
        );
        socket.addMessage(
          '{"type":"auth","intent":"sign_in","result":"success"}',
        );
        await remote.realtimeTransportStatus
            .firstWhere(
              (status) => status.phase == RealtimeTransportPhase.authenticated,
            )
            .timeout(const Duration(seconds: 2));
        return _ReviewWire(remote, socket, InvalidationService(remote));
      } on Object {
        await remote.close();
        rethrow;
      }
    },
    () => MockClient(server.respond),
  );

  Future<void> deliver() async {
    _socket.addMessage(_joinerInvalidationFrame);
    await waitUntil(
      'The realtime adapter must deliver the decoded phantom update',
      () => _received.isNotEmpty,
    );
    expect(_received.single.kind, RealtimeEntityKind.phantom);
    expect(_received.single.aggregateId, _viewer);
  }

  Future<void> close() async {
    await _subscription.cancel();
    await _invalidations.dispose();
    await remote.close();
  }
}

final class _ReviewHints {
  final sync = buildTestRealtimeSync();

  Future<void> deliver(WidgetTester tester) async {
    final change = fakeAsync((clock) {
      final frames = StreamController<Map<String, dynamic>>.broadcast();
      final parser = InvalidationService.forTesting(frames.stream);
      final parsed = <RealtimeEntityChange>[];
      final subscription = parser.entityChanges.listen(parsed.add);
      frames.add(jsonDecode(_joinerInvalidationFrame) as Map<String, dynamic>);
      clock.elapse(const Duration(milliseconds: 250));
      unawaited(subscription.cancel());
      unawaited(parser.dispose());
      unawaited(frames.close());
      return parsed.single;
    });
    sync.port.emitChange(change);
    await _settle(tester);
  }
}

final class _SuccessfulSignup extends EmptyAuthRemote {
  _SuccessfulSignup() : super(sessionRejected: true);

  int calls = 0;

  @override
  Future<SignupResult> signUp({
    required String seed,
    required String displayName,
    required String invitationCode,
    required bool discoverability,
    String? handle,
  }) async {
    calls++;
    expect(invitationCode, _invite);
    return (accountId: _viewer, requestLapsed: false);
  }
}

final class _SessionAuthLocal extends EmptyAuthLocal {
  _SessionAuthLocal(this.viewer);

  final String viewer;

  @override
  Future<bool> isSessionAccount(String id) async => id == viewer;
}

final class _Profiles extends Fake implements ProfileRepositoryPort {
  @override
  Stream<RepositoryEvent<Profile>> get changes => const Stream.empty();
}

final class _Clipboard extends Fake implements PlatformRepositoryPort {
  @override
  Future<String> getStringFromClipboard() async => '';
}

final class _Settings extends Fake implements SettingsCubit {
  _Settings(Locale locale)
    : state = SettingsState(
        introEnabled: false,
        localePreference: locale.languageCode,
      );

  @override
  final SettingsState state;

  @override
  Stream<SettingsState> get stream => const Stream.empty();
}

final class _NoUpdate extends Fake implements AppUpdateCubit {
  @override
  AppUpdateState get state => const AppUpdateState();

  @override
  Stream<AppUpdateState> get stream => const Stream.empty();
}

final class _TestProfileCubit extends Cubit<ProfileState>
    implements ProfileCubit {
  _TestProfileCubit(String viewer)
    : super(
        ProfileState(
          profile: Profile(id: viewer, displayName: _profile),
        ),
      );

  @override
  Future<void> fetch({
    bool showLoading = true,
    bool showError = true,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _UnusedPresence extends Fake implements PresenceCubit {}

final class _AvailableInvite extends Fake implements InvitationAcceptPort {
  @override
  Future<InvitePreview> fetchInvitePreview(String code) async =>
      const InvitePreview(
        codeStatus: InviteCodeStatus.available,
        callerStatus: InviteCallerStatus.anonymous,
      );
}
