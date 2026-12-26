import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/forward_reach.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/self_aware_profile_avatar.dart';

import '../../support/phone_surface.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

ForwardCandidate _candidate({
  required String id,
  required String name,
  ForwardReach? reach,
  int myVote = 0,
}) => ForwardCandidate(
  profile: Profile(
    id: id,
    displayName: name,
    score: 10,
    rScore: 1,
    myVote: myVote,
    subjectExplicitlyTrustsViewer: true,
    sharesActiveContext: true,
  ),
  reach: reach ?? const ForwardReach(kind: ForwardReachKind.wider),
);

Future<void> _pumpRow(
  WidgetTester tester, {
  required ForwardCandidate candidate,
  ForwardRecipientRowHost host = ForwardRecipientRowHost.pickerStandard,
  VoidCallback? onToggle,
  VoidCallback? onOpenDetails,
  Locale locale = const Locale('en'),
  bool peopleTagsEnabled = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: BlocProvider<ProfileCubit>.value(
        value: _MockProfileCubit(),
        child: Scaffold(
          body: ForwardRecipientRow(
            host: host,
            candidate: candidate,
            isSelected: false,
            onToggle: onToggle,
            onOpenDetails: onOpenDetails,
            peopleTagsEnabled: peopleTagsEnabled,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('pickerStandard: name tap toggles without opening details', (
    tester,
  ) async {
    var toggles = 0;
    var opens = 0;
    await _pumpRow(
      tester,
      candidate: _candidate(id: 'u1', name: 'Alex'),
      onToggle: () => toggles++,
      onOpenDetails: () => opens++,
    );

    await tester.tap(find.text('Alex'));
    await tester.pump();

    expect(toggles, 1);
    expect(opens, 0);
  });

  testWidgets('pickerStandard: avatar tap opens details without toggling', (
    tester,
  ) async {
    var toggles = 0;
    var opens = 0;
    await _pumpRow(
      tester,
      candidate: _candidate(id: 'u1', name: 'Alex'),
      onToggle: () => toggles++,
      onOpenDetails: () => opens++,
    );

    await tester.tap(find.byType(SelfAwareAvatar));
    await tester.pump();

    expect(opens, 1);
    expect(toggles, 0);
  });

  testWidgets('375x667 RU: secondary click opens the person menu only', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    const locale = Locale('ru');
    var opens = 0;
    var toggles = 0;
    await _pumpRow(
      tester,
      locale: locale,
      candidate: _candidate(id: 'u1', name: 'Алекс'),
      onToggle: () => toggles++,
      onOpenDetails: () => opens++,
    );

    await tester.tap(
      find.text('Алекс'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();

    expect(opens, 0, reason: 'The secondary click belongs to the person menu');
    expect(toggles, 0);
    expect(find.text(lookupL10n(locale).peopleTagsAddToTag), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('secondary click opens details when the person menu is off', (
    tester,
  ) async {
    var opens = 0;
    await _pumpRow(
      tester,
      candidate: _candidate(id: 'u1', name: 'Alex'),
      onOpenDetails: () => opens++,
      peopleTagsEnabled: false,
    );

    await tester.tap(
      find.text('Alex'),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();

    expect(opens, 1);
  });

  testWidgets('375x667 RU: the avatar is announced as the details button', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    var opens = 0;
    await _pumpRow(
      tester,
      locale: const Locale('ru'),
      candidate: _candidate(id: 'u1', name: 'Алекс'),
      onToggle: () {},
      onOpenDetails: () => opens++,
    );

    final details = find.byKey(
      TestIds.key(TestIds.forwardRecipientDetails('u1')),
    );
    expect(find.bySemanticsLabel('Алекс: Открыть профиль'), findsOneWidget);
    expect(tester.getSize(details), const Size.square(48));
    await tester.tap(details);
    expect(opens, 1);
  });
}
