// Refs #1672: embedded Recipients rows keep names readable at 375×667 RU.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/entity/forward_reach.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _name = 'QA-FX 1615 Recipient';

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

ForwardCubit _embeddedCubit() {
  return ForwardCubit(
    beaconId: 'draft-1672',
    debugSkipInitialLoad: true,
    embedded: true,
    effects: FakeUiEffectPort(),
  )..emit(
    ForwardState(
      beaconId: 'draft-1672',
      beacon: Beacon.empty.copyWith(id: 'draft-1672', title: 'Draft'),
      candidates: const [
        ForwardCandidate(
          profile: Profile(
            id: 'r1',
            displayName: _name,
            rScore: 1,
            score: 90,
            myVote: 1,
          ),
          reach: ForwardReach(kind: ForwardReachKind.direct),
        ),
      ],
      candidatesLoad: const ForwardCandidatesReady(),
    ),
  );
}

void _expectNameReadable(
  WidgetTester tester,
  String name, {
  required double viewportWidth,
}) {
  final finder = find.text(name);
  expect(finder, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: finder, matching: find.byType(RichText)),
  );
  expect(paragraph.text.toPlainText(), name);
  expect(paragraph.didExceedMaxLines, isFalse);
  expect(paragraph.constraints.maxWidth, greaterThanOrEqualTo(120));
  expect(
    paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: name.length),
    ),
    isNotEmpty,
    reason: 'name not laid out',
  );
  final nameRect = tester.getRect(finder);
  final checkbox = find.byKey(
    TestIds.key(TestIds.forwardRecipientCheckbox('r1')),
  );
  final boxRect = tester.getRect(checkbox);
  expect(nameRect.right, lessThanOrEqualTo(boxRect.left + 0.5));
  expect(boxRect.right, lessThanOrEqualTo(viewportWidth + 0.5));
}

Future<void> _pumpPicker(WidgetTester tester, Size surface) async {
  final cubit = _embeddedCubit();
  addTearDown(cubit.close);
  if (surface == kPhoneSurface) {
    await usePhoneSurface(tester);
  } else {
    await useNarrowPhoneSurface(tester);
  }
  await tester.runAsync(loadBundledBodyFont);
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
        child: const Scaffold(
          body: ForwardRecipientPicker(
            beaconId: 'draft-1672',
            embedded: true,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadBundledBodyFont);

  for (final surface in [kPhoneSurface, const Size(320, 568)]) {
    testWidgets(
      'embedded picker keeps the full recipient name at '
      '${surface.width.toInt()}×${surface.height.toInt()} RU',
      (tester) async {
        await _pumpPicker(tester, surface);
        _expectNameReadable(tester, _name, viewportWidth: surface.width);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
