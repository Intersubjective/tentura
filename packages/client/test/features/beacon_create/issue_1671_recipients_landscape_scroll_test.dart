// Refs #1671: landscape phone Recipients step keeps rows above the send footer.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _landscape = Size(667, 375);

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

ForwardCubit _cubit() {
  return ForwardCubit(
    beaconId: 'draft-1671',
    debugSkipInitialLoad: true,
    embedded: true,
    effects: FakeUiEffectPort(),
  )..emit(
    ForwardState(
      beaconId: 'draft-1671',
      beacon: Beacon.empty.copyWith(id: 'draft-1671', title: 'QA-FX 1615'),
      candidates: [
        for (var i = 1; i <= 8; i++)
          ForwardCandidate(
            profile: Profile(
              id: 'r$i',
              displayName: 'QA-FX 1615 Recipient $i',
              rScore: 1,
              score: (100 - i).toDouble(),
              myVote: 1,
            ),
          ),
      ],
      candidatesLoad: const ForwardCandidatesReady(),
    ),
  );
}

final _sendButton = find.byKey(TestIds.key(TestIds.forwardSubmit));

void main() {
  setUpAll(loadBundledBodyFont);

  testWidgets('667×375 RU: recipient rows scroll above the send footer', (
    tester,
  ) async {
    final cubit = _cubit();
    addTearDown(cubit.close);
    final l10n = lookupL10n(const Locale('ru'));

    await tester.runAsync(loadBundledBodyFont);
    await tester.binding.setSurfaceSize(_landscape);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() => tester.view.devicePixelRatio = 1.0);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: MultiBlocProvider(
          providers: [
            BlocProvider<ForwardCubit>.value(value: cubit),
            BlocProvider<ProfileCubit>.value(value: _MockProfileCubit()),
          ],
          child: Builder(
            builder: (context) {
              final tt = context.tt;
              return Scaffold(
                appBar: AppBar(title: Text(l10n.beaconRecipients)),
                body: ForwardRecipientPicker(
                  beaconId: 'draft-1671',
                  embedded: true,
                  onSendPressed: () {},
                  sendLabel: l10n.beaconCreateSendToCount,
                ),
                bottomNavigationBar: Material(
                  color: Theme.of(context).colorScheme.surface,
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        tt.screenHPadding,
                        tt.tightGap,
                        tt.screenHPadding,
                        tt.rowGap,
                      ),
                      child: TextButton(
                        onPressed: () {},
                        child: Text(l10n.beaconMakeLiveWithoutSending),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final picker = find.byType(ForwardRecipientPicker);
    final scrollView = find.descendant(
      of: picker,
      matching: find.byType(CustomScrollView),
    );
    final scrollable = find
        .descendant(of: scrollView, matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));

    position.jumpTo(position.maxScrollExtent);
    await tester.pump();

    const lastName = 'QA-FX 1615 Recipient 8';
    final lastRow = find.text(lastName);
    expect(lastRow, findsOneWidget);

    final rowRect = tester.getRect(lastRow);
    final sendTop = tester.getRect(_sendButton).top;
    final listBottom = tester.getRect(scrollView).bottom;

    expect(rowRect.bottom, lessThanOrEqualTo(sendTop));
    expect(rowRect.top, greaterThan(0));
    expect(listBottom, lessThanOrEqualTo(sendTop + 1));

    final paragraph = tester.renderObject<RenderParagraph>(
      find.descendant(of: lastRow, matching: find.byType(RichText)),
    );
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(paragraph.constraints.maxWidth, greaterThanOrEqualTo(120));
    final nameRect = tester.getRect(lastRow);
    final checkbox = find.byKey(
      TestIds.key(TestIds.forwardRecipientCheckbox('r8')),
    );
    final boxRect = tester.getRect(checkbox);
    expect(nameRect.right, lessThanOrEqualTo(boxRect.left + 0.5));
    expect(nameRect.left, greaterThanOrEqualTo(-0.5));
    expect(boxRect.right, lessThanOrEqualTo(_landscape.width + 0.5));
    expect(tester.takeException(), isNull);
  });
}
