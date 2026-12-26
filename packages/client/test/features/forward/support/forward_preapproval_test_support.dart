import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/domain/use_case/forward_case.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/screen/forward_beacon_screen.dart';
import 'package:tentura/features/invitation/data/repository/invitation_repository.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/effect/ui_effect_port.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../../support/people_tags_widget_harness.dart';
import '../../../ui/effect/fake_ui_effect_port.dart';
import '../../beacon_threads/support/room_body_harness.dart';
import 'forward_send_form_driver.dart';

const preapprovalRequestId = 'B000000000063';
const preapprovalAuthor = Profile(id: 'U000000000001', displayName: 'Анна');
const preapprovalViewer = Profile(id: 'U000000000002', displayName: 'Борис');
const preapprovalRecipients = ['U000000000003', 'U000000000004'];
const preapprovalLabelEn = 'Let them in when they offer help';
const preapprovalLabelRu = 'Принять, когда предложат помощь';

class UnusedBeaconRepository extends Fake implements BeaconRepository {}

class _Invitations extends Fake implements InvitationRepository {
  @override
  Stream<void> get changes => const Stream.empty();
}

const preapprovalShareResponses = <String, Map<String, dynamic>>{
  'ForwardInboundSources': {'beaconEligibleInboundForwards': <Object>[]},
  'ForwardBeacon': {
    'beaconForward': {
      '__typename': 'v2_ForwardDeliveryResult',
      'batchId': 'batch-1',
      // A server-side availability change after the picker loaded. There is
      // still a real batch request, but no second picker load is needed.
      'deliveredRecipientIds': <String>[],
      'availabilitySkippedRecipientIds': preapprovalRecipients,
      'alreadyForwardedRecipientIds': <String>[],
      'blockedSkippedRecipientIds': <String>[],
    },
  },
};

Future<void> pumpPreapprovalForwardScreen(
  WidgetTester tester, {
  Profile viewer = preapprovalAuthor,
  Locale locale = const Locale('en'),
  ForwardCase? forwardCase,
}) async {
  if (!GetIt.I.isRegistered<InvitationRepository>()) {
    GetIt.I.registerSingleton<InvitationRepository>(_Invitations());
    addTearDown(() => GetIt.I.unregister<InvitationRepository>());
  }
  if (!GetIt.I.isRegistered<UiEffectPort>()) {
    GetIt.I.registerSingleton<UiEffectPort>(FakeUiEffectPort());
    addTearDown(() => GetIt.I.unregister<UiEffectPort>());
  }
  final cubit = ForwardCubit(
    beaconId: preapprovalRequestId,
    forwardCase: forwardCase,
    debugSkipInitialLoad: true,
    effects: FakeUiEffectPort(),
    debugInitialState: ForwardState(
      beaconId: preapprovalRequestId,
      beacon: Beacon.empty.copyWith(
        id: preapprovalRequestId,
        title: 'Встреча',
        status: BeaconStatus.open,
        author: preapprovalAuthor,
        viewerCanForward: true,
      ),
      viewerIsAuthor: viewer.id == preapprovalAuthor.id,
      candidatesLoad: const ForwardCandidatesReady(),
      note: 'Можете помочь?',
      perRecipientNotes: {
        for (final id in preapprovalRecipients) id: 'Можете помочь?',
      },
      candidates: [
        ForwardCandidate(
          profile: Profile(
            id: preapprovalRecipients[0],
            displayName: 'Ира',
            rScore: 1,
            sharesActiveContext: true,
            score: 70,
          ),
        ),
        ForwardCandidate(
          profile: Profile(
            id: preapprovalRecipients[1],
            displayName: 'Лев',
            rScore: 1,
            sharesActiveContext: true,
            score: 60,
          ),
        ),
      ],
    ),
  );
  final profile = RoomBodyHarnessProfileCubit(viewer);
  addTearDown(cubit.close);
  await tester.pumpPeopleTagsWidget(
    // Above the navigator, as in the app: the send form reads it too.
    BlocProvider<ProfileCubit>.value(
      value: profile,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: TenturaTheme.light(),
        home: MultiBlocProvider(
          providers: [
            BlocProvider.value(value: cubit),
          ],
          child: const ForwardBeaconScreen(beaconId: preapprovalRequestId),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Picks everyone and opens the send form, where the option is.
Future<void> openPreapprovalForm(WidgetTester tester) async {
  for (final id in preapprovalRecipients) {
    final recipient = find.byKey(
      TestIds.key(TestIds.forwardRecipientCheckbox(id)),
    );
    expect(recipient, findsOneWidget);
    await tester.ensureVisible(recipient);
    await tester.pump();
    await tester.tap(recipient);
    await tester.pumpAndSettle();
  }
  await openForwardSendForm(tester);
}

Finder _checkboxTile(Finder label) => find.ancestor(
  of: label,
  matching: find.byType(CheckboxListTile),
);

Finder _checkboxBeside(Finder label) => find.descendant(
  of: find.ancestor(
    of: label,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Row && widget.children.any((child) => child is Checkbox),
    ),
  ),
  matching: find.byType(Checkbox),
);

bool? preapprovalCheckboxValue(WidgetTester tester, Finder label) {
  final tile = _checkboxTile(label);
  if (tile.evaluate().isNotEmpty) {
    return tester.widget<CheckboxListTile>(tile).value;
  }
  final checkbox = _checkboxBeside(label);
  return checkbox.evaluate().isEmpty
      ? null
      : tester.widget<Checkbox>(checkbox).value;
}

Future<void> checkPreapprovalOption(WidgetTester tester, Finder label) async {
  expect(label, findsOneWidget);
  final tile = _checkboxTile(label);
  final control = tile.evaluate().isEmpty ? _checkboxBeside(label) : tile;
  expect(control, findsOneWidget);
  await tester.ensureVisible(control);
  await tester.pump();
  await tester.tap(control);
  await tester.pumpAndSettle();
  expect(preapprovalCheckboxValue(tester, label), isTrue);
}
