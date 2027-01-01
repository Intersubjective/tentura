import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/contacts/contact_name_store.dart';
import 'package:tentura/domain/entity/likable.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/env.dart';
import 'package:tentura/features/block/data/repository/block_repository.dart';
import 'package:tentura/features/block/domain/use_case/block_case.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/like/data/repository/like_remote_repository.dart';
import 'package:tentura/features/people_tags/data/repository/people_tags_repository.dart';
import 'package:tentura/features/people_tags/domain/use_case/people_tags_case.dart';
import 'package:tentura/features/people_tags/ui/widget/person_tags_block.dart';
import 'package:tentura/features/profile/data/repository/profile_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile_view/domain/use_case/profile_view_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_view_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/blocked_profile_view_body.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_info_sheet.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_view_body.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/effect/ui_effect.dart';
import 'package:tentura/ui/effect/ui_effect_handler.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/person_auto_tag_kind.dart';

import '../../../../support/a11y_spoken.dart';
import '../../../../support/fake_app_navigator.dart';
import '../../../../support/fake_person_shared_context_port.dart';
import '../../../../support/phone_surface.dart';
import '../../../../support/profile_reach_wire.dart';
import '../../../../support/remote_wire_harness.dart';
import '../../../../support/test_realtime_sync.dart';
import '../../../../support/typography_expectations.dart';
import '../../../../ui/effect/fake_ui_effect_port.dart';
import '../../../auth/auth_test_helpers.dart';
import '../../../contacts/contacts_case_test.dart'
    show FakeContactsRepository, StreamingAuthLocal;

const _wireTimeout = Duration(seconds: 5);
const _peer = Profile(id: 'Upeer00000001', displayName: 'Alex');
final _switch = find.byType(Switch);
final _infoIcon = find.byIcon(Icons.info_outline);
final _reachRow = find.ancestor(
  of: _infoIcon,
  matching: find.byType(ProfileFactRow),
);
final _relationshipCard = find.ancestor(
  of: _switch,
  matching: find.byType(TenturaTechCard),
);

final _autoRow = find.byType(PersonAutoTagsRow);

Finder _inside(Finder of, Finder matching) =>
    find.descendant(of: of, matching: matching);

void main() {
  for (final width in [320.0, 375.0, 1440.0]) {
    for (final trusts in [false, true]) {
      testWidgets('$width RU: trust ($trusts) leaves room for both controls', (
        tester,
      ) async {
        await tester.runAsync(loadBundledBodyFont);
        await _ProfileScreen(
          profile: _peer.copyWith(myVote: trusts ? 1 : 0),
        ).open(
          tester,
          locale: const Locale('ru'),
          size: Size(width, 667),
          verify: (screen) async {
            final label = find.text(_trustLabel(screen.l10n, trusts));
            final text = tester.renderObject<RenderParagraph>(label);
            final icon = _inside(
              _relationshipCard,
              find.byIcon(
                trusts ? Icons.handshake_outlined : Icons.person_outline,
              ),
            );
            final inset =
                tester.getTopLeft(icon).dx -
                tester.getTopLeft(_relationshipCard).dx;
            final tt = tester.element(icon).tt;
            expect(
              inset,
              width == 1440 ? tt.cardPadding.horizontal / 2 : tt.iconTextGap,
            );
            if (width == 375 && trusts) {
              expect(
                text.getMaxIntrinsicWidth(double.infinity),
                lessThanOrEqualTo(text.size.width),
              );
            }
            expect(text.didExceedMaxLines, isFalse);
            expect(
              tester.getTopRight(label).dx,
              lessThanOrEqualTo(tester.getTopLeft(_switch).dx),
            );
            expect(tester.getSize(_switch).width, greaterThanOrEqualTo(48));
            expect(tester.takeException(), isNull);
          },
        );
      });
    }
  }

  for (final size in [const Size(390, 844), const Size(1440, 900)]) {
    for (final brightness in Brightness.values) {
      for (final trusts in [false, true]) {
        testWidgets(
          'trust and reach share a card at ${size.width.toInt()}×${size.height.toInt()} in ${brightness.name} mode with trust ${trusts ? 'on' : 'off'}',
          (tester) async {
            await _ProfileScreen(
              profile: _peer.copyWith(myVote: trusts ? 1 : 0),
            ).open(
              tester,
              size: size,
              brightness: brightness,
              verify: (screen) async {
                expect(tester.takeException(), isNull);
                expect(_relationshipCard, findsOneWidget);
                expect(_inside(_relationshipCard, _switch), findsOneWidget);
                expect(_inside(_relationshipCard, _reachRow), findsOneWidget);
                expect(tester.widget<Switch>(_switch).value, trusts);
                final trustIcon = _inside(
                  _relationshipCard,
                  find.byIcon(
                    trusts ? Icons.handshake_outlined : Icons.person_outline,
                  ),
                );
                _expectNeutralIcon(tester, trustIcon);
                _expectNeutralIcon(tester, _infoIcon);
              },
            );
          },
        );
      }
    }
  }

  for (final trusts in [false, true]) {
    testWidgets(
      'the ${trusts ? 'on' : 'off'} trust state uses the theme row title style',
      (tester) async {
        await _ProfileScreen(
          profile: _peer.copyWith(myVote: trusts ? 1 : 0),
        ).open(
          tester,
          verify: (screen) async {
            final label = find.text(_trustLabel(screen.l10n, trusts));
            final context = tester.element(label);
            final titleSmall = Theme.of(context).textTheme.titleSmall!;
            final expectedStyle = titleSmall.inherit
                ? DefaultTextStyle.of(context).style.merge(titleSmall)
                : titleSmall;
            final paragraph = tester.renderObject<RenderParagraph>(label);
            expect(paragraph.text.style, expectedStyle);
            expect(_inside(_relationshipCard, label), findsOneWidget);
          },
        );
      },
    );

    for (final language in ['en', 'ru']) {
      testWidgets(
        'the profile announces the ${trusts ? 'on' : 'off'} trust switch once in $language',
        (tester) async {
          await _ProfileScreen(
            profile: _peer.copyWith(myVote: trusts ? 1 : 0),
          ).open(
            tester,
            locale: Locale(language),
            verify: (screen) async {
              final label = _trustLabel(screen.l10n, trusts);
              expect(
                tester.getSemantics(_switch),
                isSemantics(
                  label: label,
                  hasToggledState: true,
                  isToggled: trusts,
                  hasTapAction: true,
                ),
              );
              expect(find.bySemanticsLabel(label), findsOneWidget);
              expect(spokenCount(label), 1, reason: spokenNodes().join(' | '));
              expect(_inside(_relationshipCard, _switch), findsOneWidget);
            },
          );
        },
      );
    }
  }

  testWidgets(
    'reach information has a large named button that opens its explanation',
    (
      tester,
    ) async {
      await _ProfileScreen().open(
        tester,
        verify: (screen) async {
          final infoButton = find.ancestor(
            of: _infoIcon,
            matching: find.byType(IconButton),
          );
          final title = screen.l10n.profileReachInfoTitle;
          final announcedNames = find.bySemanticsLabel(title).evaluate().length;
          expect(tester.getSize(infoButton).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(infoButton).height, greaterThanOrEqualTo(48));
          await tester.tap(infoButton);
          await tester.pumpAndSettle();
          expect(find.text(title), findsOneWidget);
          expect(find.text(screen.l10n.profileReachClosedHint), findsOneWidget);
          Navigator.of(tester.element(find.text(title))).pop();
          await tester.pumpAndSettle();
          expect(
            announcedNames,
            1,
            reason: 'the reach button has one accessible name',
          );
          _expectNeutralIcon(tester, _infoIcon);
        },
      );
    },
  );

  for (final (locale, title) in [
    (const Locale('en'), 'Connection details'),
    (const Locale('ru'), 'Как вы связаны'),
  ]) {
    testWidgets(
      'connection details show two localized read-only facts in ${locale.languageCode}',
      (
        tester,
      ) async {
        await _ProfileScreen(
          autoKinds: const [
            PersonAutoTagKind.mutualContact,
            PersonAutoTagKind.iTrust,
            PersonAutoTagKind.mutualContact,
            PersonAutoTagKind.iTrust,
          ],
        ).open(
          tester,
          locale: locale,
          verify: (screen) async {
            screen.expectFactsWereRequested();
            expect(tester.takeException(), isNull);
            expect(_inside(_relationshipCard, _autoRow), findsOneWidget);
            final heading = _inside(_relationshipCard, find.text(title));
            expect(heading, findsOneWidget);
            final divider = _inside(_relationshipCard, find.byType(Divider));
            expect(divider, findsOneWidget);
            expect(
              tester.getBottomLeft(_reachRow).dy,
              lessThanOrEqualTo(tester.getTopLeft(divider).dy),
            );
            expect(
              tester.getBottomLeft(divider).dy,
              lessThanOrEqualTo(tester.getTopLeft(heading).dy),
            );

            final wrap = _inside(_autoRow, find.byType(Wrap));
            expect(wrap, findsOneWidget);
            final chips = tester.widget<Wrap>(wrap).children;
            expect(chips, hasLength(2));
            expect(
              _inside(_autoRow, find.byIcon(Icons.auto_awesome)),
              findsNothing,
            );
            expect(_inside(_autoRow, find.byIcon(Icons.close)), findsNothing);
            expect(
              _inside(_autoRow, find.textContaining('✦', findRichText: true)),
              findsNothing,
            );
            for (final name in [
              screen.l10n.constellationAutoTagMutualContact,
              screen.l10n.constellationAutoTagITrust,
            ]) {
              final label = find.text(name);
              expect(label, findsOneWidget);
              final chip = find.ancestor(
                of: label,
                matching: find.byWidgetPredicate(chips.contains),
              );
              expect(chip, findsOneWidget);
              expect(tester.getSize(chip).height, 24);
              expect(
                tester
                    .getSemantics(chip)
                    .getSemanticsData()
                    .hasAction(SemanticsAction.tap),
                isFalse,
              );
              await tester.tap(chip);
              await tester.pumpAndSettle();
              expect(label.hitTestable(), findsOneWidget);
            }
            expect(screen.navigator.intents, isEmpty);
            expect(screen.writes, isEmpty);
            expect(find.byType(SnackBar), findsNothing);
            expect(find.text(screen.l10n.peopleTagsAutomatic), findsNothing);
          },
        );
      },
    );
  }

  testWidgets(
    'the narrow Russian reach explanation fits in three lines without clipping',
    (tester) async {
      await _ProfileScreen(profile: _peer.copyWith(myVote: 1)).open(
        tester,
        size: kPhoneSurface,
        locale: const Locale('ru'),
        verify: (screen) async {
          final text = _inside(
            _reachRow,
            find.text(screen.l10n.profileReachViewerOnly),
          );
          final paragraph = tester.renderObject<RenderParagraph>(text);
          final painter = TextPainter(
            text: paragraph.text,
            textDirection: paragraph.textDirection,
            textScaler: paragraph.textScaler,
            locale: paragraph.locale,
            strutStyle: paragraph.strutStyle,
            textWidthBasis: paragraph.textWidthBasis,
            textHeightBehavior: paragraph.textHeightBehavior,
          )..layout(maxWidth: paragraph.size.width);
          try {
            expect(painter.computeLineMetrics().length, lessThanOrEqualTo(3));
            expect(paragraph.didExceedMaxLines, isFalse);
          } finally {
            painter.dispose();
          }
          expect(tester.takeException(), isNull);
          expect(_relationshipCard, findsOneWidget);
        },
      );
    },
  );

  for (final (locale, title) in [
    (const Locale('en'), 'Connection details'),
    (const Locale('ru'), 'Как вы связаны'),
  ]) {
    for (final rejectsFacts in [false, true]) {
      testWidgets(
        '${rejectsFacts ? 'rejected' : 'empty'} connection facts leave a usable card without a details row in ${locale.languageCode}',
        (tester) async {
          await _ProfileScreen(rejectsFacts: rejectsFacts).open(
            tester,
            locale: locale,
            verify: (screen) async {
              screen.expectFactsWereRequested();
              expect(_autoRow, findsNothing);
              expect(find.text(title), findsNothing);
              expect(find.byType(SnackBar), findsNothing);
              expect(screen.effects.emitted, isEmpty);
              expect(tester.takeException(), isNull);
              expect(_relationshipCard, findsOneWidget);
              expect(tester.widget<Switch>(_switch).onChanged, isNotNull);
              expect(_inside(_relationshipCard, _reachRow), findsOneWidget);
            },
          );
        },
      );
    }
  }

  testWidgets(
    'the narrow Russian profile fits at larger text size with connection facts',
    (tester) async {
      await _ProfileScreen(autoKinds: const [PersonAutoTagKind.helpedMe]).open(
        tester,
        size: kPhoneSurface,
        locale: const Locale('ru'),
        textScale: 1.3,
        verify: (screen) async {
          screen.expectFactsWereRequested();
          expect(tester.takeException(), isNull);
          expect(
            _inside(_relationshipCard, find.text('Как вы связаны')),
            findsOneWidget,
          );
        },
      );
    },
  );

  testWidgets(
    'confirmed trust withdrawal clears mutual contact across profile layouts',
    (tester) async {
      await _ProfileScreen(
        profile: _peer.copyWith(
          displayName: 'Алиса',
          myVote: 1,
          subjectExplicitlyTrustsViewer: true,
          isMutualFriend: true,
        ),
        autoKinds: const [
          PersonAutoTagKind.mutualContact,
          PersonAutoTagKind.helpedMe,
        ],
      ).open(
        tester,
        size: kPhoneSurface,
        locale: const Locale('ru'),
        acceptWithdrawal: true,
        body: TenturaSupportingPaneScope(
          builder: (_) => const TenturaSupportingPaneLayout(
            header: ProfileViewBody(part: ProfileViewBodyPart.hero),
            primarySlivers: [
              ProfileViewBody(part: ProfileViewBodyPart.relationship),
            ],
            supportingSlivers: [],
          ),
        ),
        verify: (screen) async {
          final l10n = screen.l10n;
          Finder chip(String label) => _inside(
            find.byType(AutoTagChip),
            find.text(label),
          );
          final mutual = chip(l10n.constellationAutoTagMutualContact);
          final helped = chip(l10n.peopleTagsAutoHelpedMe);
          expect(find.text(l10n.profileReachOpen), findsOneWidget);
          expect(mutual, findsOneWidget);
          expect(helped, findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.tap(_switch);
          await tester.pumpAndSettle();
          final updated = screen.cubit.stream
              .firstWhere(
                (state) =>
                    !state.trustWritePending &&
                    !state.profile.viewerExplicitlyTrustsSubject,
              )
              .timeout(_wireTimeout);
          await tester.tap(
            _inside(
              find.byType(TenturaConfirmDialog),
              find.text(l10n.removeFromMyField),
            ),
          );
          await tester.pump();
          await updated;
          await tester.pumpAndSettle();
          expect(
            screen.sent
                .where((request) => request.operationName == 'UserVote')
                .map((request) => request.variables),
            [
              {'objectId': _peer.id, 'amount': 0, 'confirmTrustLoss': false},
            ],
          );
          expect(find.text(l10n.profileTrustNotYet), findsOneWidget);
          expect(find.text(l10n.profileReachSubjectOnly), findsOneWidget);
          expect(helped, findsOneWidget);
          expect(
            mutual,
            findsNothing,
            reason: 'after confirming Stop trusting',
          );
          expect(tester.takeException(), isNull);

          // A desktop window can expand while this same profile is still
          // open. Don't let a stale facts snapshot contradict the switch.
          tester.view.physicalSize = const Size(1440, 900);
          await tester.pump();
          await pumpEventQueue();
          await tester.pumpAndSettle();
          expect(find.text(l10n.profileTrustNotYet), findsOneWidget);
          expect(find.text(l10n.profileReachSubjectOnly), findsOneWidget);
          expect(helped, findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(mutual, findsNothing, reason: 'after expanding the window');
        },
      );
    },
  );

  testWidgets(
    'open profile reach stays closed through a stale score after Stop trusting',
    (tester) async {
      final mutual = _peer.copyWith(
        displayName: 'Алиса',
        myVote: 1,
        subjectExplicitlyTrustsViewer: true,
        isMutualFriend: true,
        score: 1,
        rScore: 1,
      );
      await _ProfileScreen(profile: mutual).open(
        tester,
        size: kPhoneSurface,
        locale: const Locale('ru'),
        liveRelationships: true,
        acceptWithdrawal: true,
        verify: (screen) async {
          final l10n = screen.l10n;
          expect(find.text(l10n.trustSentenceOneWayOut), findsOneWidget);
          expect(find.text(l10n.profileReachOpen), findsOneWidget);
          expect(find.text(l10n.profileSendRequestTo), findsOneWidget);

          await tester.tap(_switch);
          await tester.pumpAndSettle();
          final confirmed = screen.cubit.stream
              .firstWhere(
                (state) =>
                    !state.trustWritePending &&
                    !state.profile.viewerExplicitlyTrustsSubject,
              )
              .timeout(_wireTimeout);
          await tester.tap(
            _inside(
              find.byType(TenturaConfirmDialog),
              find.text(l10n.removeFromMyField),
            ),
          );
          await tester.pump();
          await confirmed;
          await tester.pumpAndSettle();
          _expectReach(screen, l10n.profileReachSubjectOnly, trusts: false);
          expect(tester.takeException(), isNull);

          // The vote is already gone, but the graph score in the late
          // projection still describes the old direct edge.
          await screen.refreshFromLiveHint(tester);
          _expectReach(
            screen,
            l10n.profileReachSubjectOnly,
            trusts: false,
            reason:
                'after a late refresh with the withdrawn edge still in the score',
          );
          expect(tester.takeException(), isNull);

          final caughtUp = mutual.copyWith(
            displayName: 'Алиса Н.',
            myVote: 0,
            isMutualFriend: false,
            score: 0,
          );
          screen.wireProfile = caughtUp;
          await screen.refreshFromLiveHint(tester);
          expect(find.text(caughtUp.displayName), findsOneWidget);
          _expectReach(screen, l10n.profileReachSubjectOnly, trusts: false);
          expect(tester.takeException(), isNull);

          // A new indirect route is legitimate once the old projection has
          // converged; do not keep reach closed just because the switch is off.
          screen.wireProfile = caughtUp.copyWith(score: 0.3);
          await screen.refreshFromLiveHint(tester);
          expect(find.text(l10n.profileTrustNotYet), findsOneWidget);
          expect(find.text(l10n.profileReachOpen), findsOneWidget);
          expect(find.text(l10n.profileSendRequestTo), findsOneWidget);
        },
      );
    },
  );

  testWidgets(
    'open profile reach restores a one-way vouch on Unblock despite a stale read',
    (tester) async {
      final oneWay = _peer.copyWith(myVote: 1, score: 1);
      await _ProfileScreen(profile: oneWay).open(
        tester,
        size: kPhoneSurface,
        liveRelationships: true,
        verify: (screen) async {
          final l10n = screen.l10n;
          _expectReach(screen, l10n.profileReachViewerOnly, trusts: true);

          // Block from another entry point while this profile stays open.
          await screen.blocks
              .block(objectId: oneWay.id, cascadeMode: 0)
              .timeout(_wireTimeout);
          await pumpEventQueue();
          await tester.pumpAndSettle();
          final unblock = find.text(l10n.unblockUserMenuItem);
          expect(unblock, findsOneWidget);
          expect(find.text(l10n.profileReachViewerOnly), findsNothing);

          final reopened = screen.cubit.stream
              .firstWhere((state) => state.hasLoadedIdentity)
              .timeout(_wireTimeout);
          await tester.tap(unblock);
          await tester.pump();
          await reopened;
          await pumpEventQueue();
          await tester.pumpAndSettle();
          expect(
            screen.sent
                .where((request) => request.operationName == 'UserUnblock')
                .map((request) => request.variables),
            [
              {'objectId': oneWay.id},
            ],
          );
          // Once the profile is open again, the local Unblock result must
          // hold even while the server is still returning the old projection.
          _expectReach(
            screen,
            l10n.profileReachViewerOnly,
            trusts: true,
            reason: 'when the profile reopens after Unblock',
          );
          await screen.refreshFromLiveHint(tester);
          _expectReach(
            screen,
            l10n.profileReachViewerOnly,
            trusts: true,
            reason: 'after a late refresh still missing the restored vouch',
          );
          expect(tester.takeException(), isNull);

          screen.wireProfile = oneWay.copyWith(displayName: 'Alex D.');
          await screen.refreshFromLiveHint(tester);
          expect(find.text('Alex D.'), findsOneWidget);
          _expectReach(screen, l10n.profileReachViewerOnly, trusts: true);
          expect(tester.takeException(), isNull);
        },
      );
    },
  );

  for (final initiallyTrusted in [false, true]) {
    testWidgets(
      initiallyTrusted
          ? 'rejected trust withdrawal re-enables the on switch and shows an error'
          : 'rejected trust addition re-enables the off switch and shows an error',
      (tester) async {
        await _ProfileScreen(
          profile: _peer.copyWith(myVote: initiallyTrusted ? 1 : 0),
        ).open(
          tester,
          verify: (screen) async {
            final original = screen.cubit.state.profile;
            expect(tester.widget<Switch>(_switch).value, initiallyTrusted);
            await tester.tap(_switch);
            await tester.pump();
            if (initiallyTrusted) {
              await tester.pumpAndSettle();
              expect(
                screen.writes,
                isEmpty,
                reason: 'withdrawal needs confirmation',
              );
              await tester.tap(
                _inside(
                  find.byType(TenturaConfirmDialog),
                  find.text(screen.l10n.removeFromMyField),
                ),
              );
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 350));
            }
            await screen.voteRequested.future.timeout(_wireTimeout);
            await tester.pump();
            final amount = initiallyTrusted ? 0 : 1;
            expect(screen.writes, [(_peer.id, amount)]);
            expect(
              screen.sent
                  .where((r) => r.operationName == 'UserVote')
                  .map((r) => r.variables),
              [
                {
                  'objectId': _peer.id,
                  'amount': amount,
                  'confirmTrustLoss': false,
                },
              ],
            );
            expect(find.byType(SnackBar), findsNothing);
            final wasDisabled =
                tester.widget<Switch>(_switch).onChanged == null;

            await screen.rejectVote(tester);
            expect(screen.effects.emitted, [isA<ShowError>()]);
            expect(screen.cubit.state.profile, original);
            expect(tester.widget<Switch>(_switch).value, initiallyTrusted);
            expect(tester.widget<Switch>(_switch).onChanged, isNotNull);
            final snack = find.byType(SnackBar);
            expect(snack, findsOneWidget);
            expect(
              tester.widget<SnackBar>(snack).backgroundColor,
              Theme.of(tester.element(snack)).colorScheme.errorContainer,
            );
            expect(screen.writes, [
              (_peer.id, amount),
            ], reason: 'one relationship write per interaction');
            expect(
              wasDisabled,
              isTrue,
              reason: 'the switch must be disabled until the vote completes',
            );
          },
        );
      },
    );
  }

  testWidgets('a second tap cannot submit another trust vote while pending', (
    tester,
  ) async {
    await _ProfileScreen().open(
      tester,
      verify: (screen) async {
        expect(tester.widget<Switch>(_switch).value, isFalse);
        await tester.tap(_switch);
        await screen.voteRequested.future.timeout(_wireTimeout);
        await tester.pump();
        expect(find.byType(SnackBar), findsNothing);
        expect(screen.writes, [(_peer.id, 1)]);

        // Dispatch to the same location even when the switch is disabled.
        await tester.tapAt(tester.getCenter(_switch));
        await tester.pump();
        final pendingWrites = List.of(screen.writes);
        await screen.rejectVote(tester);
        expect(pendingWrites, [(_peer.id, 1)]);
      },
    );
  });
}

void _expectReach(
  _ProfileScreen screen,
  String reach, {
  required bool trusts,
  String? reason,
}) {
  final l10n = screen.l10n;
  expect(find.text(_trustLabel(l10n, trusts)), findsOneWidget, reason: reason);
  expect(find.text(_trustLabel(l10n, !trusts)), findsNothing, reason: reason);
  expect(_inside(_reachRow, find.text(reach)), findsOneWidget, reason: reason);
  expect(
    _inside(_reachRow, find.byIcon(Icons.link_off)),
    findsOneWidget,
    reason: reason,
  );
  expect(
    _inside(_reachRow, find.byIcon(Icons.link)),
    findsNothing,
    reason: reason,
  );
  expect(find.text(l10n.profileSendRequestTo), findsNothing, reason: reason);
}

String _trustLabel(L10n l10n, bool trusts) =>
    trusts ? l10n.trustSentenceOneWayOut : l10n.profileTrustNotYet;

void _expectNeutralIcon(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  final context = tester.element(finder);
  final color =
      tester.widget<Icon>(finder).color ?? IconTheme.of(context).color;
  expect(color, context.tt.icon);
  expect(color, isNot(Theme.of(context).colorScheme.primary));
}

/// The profile view uses the real repositories and cases. Only the HTTP
/// responses, local identity and unrelated capabilities/contacts are fixtures.
final class _ProfileScreen {
  _ProfileScreen({
    this.profile = _peer,
    this.autoKinds = const [],
    this.rejectsFacts = false,
  });

  final Profile profile;
  late Profile? wireProfile = profile;
  late final TestRealtimeSyncPort realtimePort;
  late final ProfileRepository profileRepository;
  late final BlockCase blocks;
  final List<PersonAutoTagKind> autoKinds;
  final bool rejectsFacts;
  final sent = <WireSent>[];
  final writes = <(String, int)>[];
  late final Completer<void> voteRequested;
  late final Completer<void> releaseVote;
  late final FakeUiEffectPort effects;
  late final FakeAppNavigator navigator;
  late final ProfileViewCubit cubit;
  late final L10n l10n;

  void expectFactsWereRequested() => expect(
    sent
        .where((r) => r.operationName == 'PersonTagsOf')
        .map((r) => r.variables['personId']),
    contains(profile.id),
  );

  Future<void> rejectVote(WidgetTester tester) async {
    final error = effects.effects.firstWhere((effect) => effect is ShowError);
    releaseVote.complete();
    await error.timeout(_wireTimeout);
    await pumpEventQueue();
    await tester.pumpAndSettle();
  }

  Future<void> refreshFromLiveHint(WidgetTester tester) async {
    final refreshed = profileRepository.changes.first.timeout(_wireTimeout);
    realtimePort.emitCatchUp();
    await refreshed;
    await pumpEventQueue();
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    required Future<void> Function(_ProfileScreen) verify,
    Size size = const Size(390, 844),
    Brightness brightness = Brightness.light,
    Locale locale = const Locale('en'),
    double textScale = 1,
    bool acceptWithdrawal = false,
    bool liveRelationships = false,
    Widget body = const CustomScrollView(slivers: [ProfileViewBody()]),
  }) async {
    l10n = lookupL10n(locale);
    navigator = registerFakeAppNavigator();
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size;
    addTearDown(tester.view.reset);

    await tester.runAsync(() async {
      effects = FakeUiEffectPort();
      voteRequested = Completer<void>();
      releaseVote = Completer<void>();
      final responses = <String, Map<String, dynamic>>{
        'PersonTags': {'__typename': 'query_root', 'personTags': <Object>[]},
        'PersonTagMemberships': {
          '__typename': 'query_root',
          'personTagMemberships': <Object>[],
        },
        'PersonTagsOf': {
          '__typename': 'query_root',
          'personTagsOf': {
            '__typename': 'v2_PersonTagsOf',
            'own': <String>[],
            'auto': [
              for (final kind in autoKinds)
                {
                  '__typename': 'v2_PersonAutoTagOf',
                  'kind': kind.smallintValue,
                  'n': 1,
                  'direction': 0,
                },
            ],
          },
        },
      };
      await withRemoteWire(
        responses,
        sent,
        (remote) async {
          final realtime = buildTestRealtimeSync();
          realtimePort = realtime.port;
          final local = StreamingAuthLocal();
          final names = ContactNameStore();
          final log = Logger('profile relationship test');
          final contacts = ContactsCase(
            FakeContactsRepository(),
            buildTestAuthCase(local, EmptyAuthRemote()),
            names,
            realtime.case_,
            env: const Env(),
            logger: log,
          );
          final profiles = profileRepository = ProfileRepository(remote);
          final likes = _RecordingLikes(
            remoteApiService: remote,
            log: log,
            writes: writes,
          );
          final tags = PeopleTagsCase(
            PeopleTagsRepository(remote),
            realtime.case_,
            env: const Env(),
            logger: log,
          );
          final screenCubit = ScreenCubit(effects);
          final blockRepository = BlockRepository(remote);
          blocks = BlockCase(blockRepository);
          final viewCase = ProfileViewCase(
            profiles,
            likes,
            contacts,
            realtime.case_,
            FakePersonSharedContextPort(),
            env: const Env(),
            logger: log,
          );
          cubit = liveRelationships
              ? ProfileViewCubit(
                  id: profile.id,
                  profileViewCase: viewCase,
                  blockCase: blocks,
                  effects: effects,
                )
              : ProfileViewCubit.test(
                  id: profile.id,
                  profileViewCase: viewCase,
                  blockCase: blocks,
                  effects: effects,
                  autoFetch: false,
                );
          GetIt.I
            ..registerSingleton<PeopleTagsCase>(tags)
            ..registerSingleton<Logger>(log);
          try {
            if (liveRelationships) {
              await cubit.stream
                  .firstWhere((state) => state.hasLoadedIdentity)
                  .timeout(_wireTimeout);
            } else {
              await cubit.fetch().timeout(_wireTimeout);
            }
            expect(cubit.state.profile.shownName, profile.shownName);
            expect(cubit.state.loadError, isNull);
            await tester.pumpWidget(
              MaterialApp(
                locale: locale,
                theme: brightness == Brightness.dark
                    ? TenturaTheme.dark()
                    : TenturaTheme.light(),
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(textScale)),
                  child: child!,
                ),
                home: UiEffectHandler(
                  effects: effects,
                  child: TenturaResponsiveScope(
                    child: MultiBlocProvider(
                      providers: [
                        BlocProvider<ProfileViewCubit>.value(value: cubit),
                        BlocProvider<ProfileCubit>.value(value: _ViewerCubit()),
                        BlocProvider<ScreenCubit>.value(value: screenCubit),
                      ],
                      child: Scaffold(
                        body: liveRelationships
                            ? BlocBuilder<ProfileViewCubit, ProfileViewState>(
                                builder: (context, state) =>
                                    state.isBlockedFallback
                                    ? CustomScrollView(
                                        slivers: [
                                          BlockedProfileViewBody(
                                            profile: state.blockedProfile!,
                                          ),
                                        ],
                                      )
                                    : state.hasLoadedIdentity
                                    ? body
                                    : const SizedBox.shrink(),
                              )
                            : body,
                      ),
                    ),
                  ),
                ),
              ),
            );
            await pumpEventQueue();
            await tester.pumpAndSettle();
            await verify(this);
          } finally {
            if (!releaseVote.isCompleted) releaseVote.complete();
            await tester.pumpWidget(const SizedBox.shrink());
            await cubit.close();
            await screenCubit.close();
            await GetIt.I.unregister<PeopleTagsCase>();
            await GetIt.I.unregister<Logger>();
            await tags.dispose();
            await blockRepository.dispose();
            await contacts.dispose();
            await realtime.port.dispose();
            await names.dispose();
            await local.dispose();
            await profiles.dispose();
            await likes.dispose();
          }
        },
        useSeedAuth: true,
        deferClose: addTearDown,
        responseFor: (request) async {
          switch (request.operationName) {
            case 'UserVote' when acceptWithdrawal:
              wireProfile = profile.copyWith(myVote: 0, isMutualFriend: false);
              return {'__typename': 'mutation_root', 'userVote': 0};
            case 'UserBlock':
              wireProfile = null;
              return {'__typename': 'mutation_root', 'userBlock': true};
            case 'UserUnblock':
              wireProfile = profile.copyWith(myVote: 0, score: 0);
              return {'__typename': 'mutation_root', 'userUnblock': true};
            case 'UserFetchById':
              final result = wireProfile;
              return result == null
                  ? {'__typename': 'query_root', 'user_by_pk': null}
                  : profileReachWire(result);
            default:
              // Connection facts can still lag a successful trust write.
              return responses[request.operationName]!;
          }
        },
        errorFor: (request) async {
          if (request.operationName == 'UserVote' && !acceptWithdrawal) {
            if (!voteRequested.isCompleted) voteRequested.complete();
            await releaseVote.future;
            return {'message': 'Trust update temporarily unavailable'};
          }
          if (request.operationName == 'PersonTagsOf' && rejectsFacts) {
            return {'message': 'Connection facts temporarily unavailable'};
          }
          return null;
        },
      );
    });
  }
}

// Record at the repository boundary: Ferry can coalesce identical pending
// requests, so counting HTTP calls alone could miss a double submission.
final class _RecordingLikes extends LikeRemoteRepository {
  _RecordingLikes({
    required super.remoteApiService,
    required super.log,
    required this.writes,
  });

  final List<(String, int)> writes;

  @override
  Future<T> setLike<T extends Likable>(
    T entity, {
    required int amount,
    bool confirmTrustLoss = false,
  }) {
    writes.add((entity.id, amount));
    return super.setLike(
      entity,
      amount: amount,
      confirmTrustLoss: confirmTrustLoss,
    );
  }
}

final class _ViewerCubit extends Fake implements ProfileCubit {
  @override
  ProfileState get state =>
      const ProfileState(profile: Profile(id: 'Uviewer000001'));

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}
