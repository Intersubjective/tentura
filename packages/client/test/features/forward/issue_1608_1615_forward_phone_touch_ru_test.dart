// Refs #1608 / #1615: Forward picker avatar, send bar and invite row at 375×667 RU.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/features/forward/ui/widget/forward_bottom_composer.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

import '../../support/min_interactive_hit.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _candidate = ForwardCandidate(
  profile: Profile(id: 'peer', displayName: 'Мария', rScore: 1, score: 10),
);

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

Future<void> _pumpPhone(
  WidgetTester tester,
  Widget body,
) async {
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: BlocProvider<ProfileCubit>.value(
        value: _MockProfileCubit(),
        child: Scaffold(body: body),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'RU phone: forward row avatar opens details from the top edge of a 48 dp hit',
    (tester) async {
      var opened = 0;
      await _pumpPhone(
        tester,
        ForwardRecipientRow(
          host: ForwardRecipientRowHost.pickerStandard,
          candidate: _candidate,
          isSelected: false,
          onToggle: () {},
          onOpenDetails: () => opened++,
        ),
      );
      final avatarSlot = find.ancestor(
        of: find.descendant(
          of: find.byType(ForwardRecipientRow),
          matching: find.byType(SelfAwareAvatar),
        ),
        matching: find.byWidgetPredicate(
          (w) =>
              w is SizedBox &&
              w.width == kMinInteractiveDimension &&
              w.height == kMinInteractiveDimension,
        ),
      );
      expect(avatarSlot, findsOneWidget);
      expectMinInteractiveHit(tester, avatarSlot);
      await tapNearTopEdge(tester, avatarSlot);
      await tester.pump();
      expect(opened, 1);
      opened = 0;
      await tapNearBottomEdge(tester, avatarSlot);
      await tester.pump();
      expect(opened, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'RU phone: «Отправить» sends once per top- and bottom-edge tap',
    (tester) async {
      var forwards = 0;
      await _pumpPhone(
        tester,
        ForwardBottomComposer(
          selectedIds: const {'peer'},
          onForward: () => forwards++,
        ),
      );
      final send = find.byKey(TestIds.key(TestIds.forwardSubmit));
      expectMinInteractiveHitDispatch(tester, send);
      await tapNearTopEdge(tester, send);
      await tester.pump();
      expect(forwards, 1);
      await tapNearBottomEdge(tester, send);
      await tester.pump();
      expect(forwards, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'RU phone: «Пригласить нового человека» invite row is 48 dp tall',
    (tester) async {
      final cubit = ForwardCubit(
        beaconId: 'b1',
        debugSkipInitialLoad: true,
        embedded: true,
        effects: FakeUiEffectPort(),
        debugInitialState: ForwardState(
          beaconId: 'b1',
          beacon: Beacon.empty.copyWith(id: 'b1', viewerCanForward: true),
          candidates: const [_candidate],
          candidatesLoad: const ForwardCandidatesReady(),
        ),
      );
      addTearDown(cubit.close);
      await _pumpPhone(
        tester,
        BlocProvider<ForwardCubit>.value(
          value: cubit,
          child: const ForwardRecipientPicker(beaconId: 'b1', embedded: true),
        ),
      );
      final invite = find.byKey(TestIds.key(TestIds.forwardInviteNewPerson));
      expectMinInteractiveHitDispatch(tester, invite);
      expect(tester.takeException(), isNull);
    },
  );
}
