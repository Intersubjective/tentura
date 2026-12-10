import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/domain/beacon_status_menu.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_status_bottom_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../../support/confirm_flow.dart';

class _Draft extends Fake implements BeaconViewCubit {
  static const _author = Profile(id: 'U1');

  int publications = 0;

  @override
  final state = BeaconViewState(
    myProfile: _author,
    beacon: Beacon.empty.copyWith(
      id: 'B1',
      author: _author,
      status: BeaconStatus.draft,
    ),
  );

  @override
  Stream<BeaconViewState> get stream => const Stream.empty();

  @override
  Future<void> publishBeacon() async => publications++;
}

void main() {
  testWidgets(
    'draft publication explains publishing and requires Yes after Cancel',
    (tester) async {
      await useConfirmPhone(tester);
      final draft = _Draft();
      final l10n = lookupL10n(const Locale('ru'));
      await tester.pumpWidget(
        confirmFlowApp(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => beaconViewDispatchStatusMenuAction(
                  context,
                  action: BeaconStatusMenuAction.publish,
                  state: draft.state,
                  cubit: draft,
                  l10n: l10n,
                ),
                child: Text(l10n.beaconStatusRowPublish),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tapAndSettle(tester, find.text(l10n.beaconStatusRowPublish));
      }

      await open();
      expect(find.text(l10n.confirmBeaconPublishing), findsOneWidget);
      expect(find.text(l10n.confirmBeaconPublishingHint), findsOneWidget);
      expect(find.text('Yes'), findsNothing);
      expect(find.text('Cancel'), findsNothing);
      final cancel = find.text(l10n.buttonCancel);
      final confirm = find.text(l10n.buttonYes);
      final confirmLast = confirmFollowsCancel(tester, cancel, confirm);
      final sharedDialog = find.byType(TenturaConfirmDialog).evaluate().length;
      await tapAndSettle(tester, cancel);
      expect(draft.publications, 0);
      await open();
      await tapAndSettle(tester, confirm);
      expect(draft.publications, 1);
      expect(find.text(l10n.confirmBeaconPublishing), findsNothing);
      expect(confirmLast, isTrue, reason: 'Cancel must appear before Yes');
      expect(sharedDialog, 1);
    },
  );
}
