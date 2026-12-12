import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_status_bottom_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/confirm_flow.dart';
import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_case_test_support.dart';

const _requestId = 'Brequest00001';
const _author = Profile(id: 'Uviewer000001', displayName: 'Алиса');
const _emptyOffers = {
  '__typename': 'beacon_help_offer_aggregate',
  'aggregate': null,
};

Map<String, dynamic> _draftResponse() => {
  '__typename': 'query_root',
  'beacon_by_pk': {
    '__typename': 'beacon',
    'id': _requestId,
    'title': 'Принести лестницу',
    'description': '',
    'needs': '',
    'tags': '',
    'created_at': '2026-06-01T12:00:00Z',
    'updated_at': '2026-06-01T12:00:00Z',
    'status': BeaconStatus.draft.smallintValue,
    'kind': 0,
    'forward_policy': 1,
    'cover_source': 0,
    'viewer_can_forward': false,
    'is_discoverable': false,
    'author': {
      '__typename': 'user',
      'id': _author.id,
      'display_name': _author.displayName,
      'description': '',
    },
    'beacon_images': <Object>[],
    'post_draft_attachments': <Object>[],
    'active_help_offers': <Object>[],
    'participant_help_offers': <Object>[],
    'admitted_helpers': <Object>[],
    'help_offers_aggregate': _emptyOffers,
    'unanswered_help_offers': _emptyOffers,
    'admitted_helpers_aggregate': _emptyOffers,
  },
};

void main() {
  testWidgets('draft status sheet does not overflow at 375×667 in Russian', (
    tester,
  ) async {
    await useConfirmPhone(tester);
    final realtime = buildTestRealtimeSync();
    addTearDown(realtime.port.dispose);
    late BeaconViewCubit cubit;
    await tester.runAsync(() async {
      await withRemoteWire(
        {'BeaconFetchById': _draftResponse()},
        <WireSent>[],
        (remote) async {
          final repository = BeaconRepository(remote, realtime.port);
          addTearDown(repository.dispose);
          cubit = BeaconViewCubit(
            id: _requestId,
            myProfile: _author,
            beaconViewCase: buildTestBeaconViewCase(
              beaconRepo: repository,
              realtimeSyncCase: realtime.case_,
            ),
            effects: FakeUiEffectPort(),
          );
          addTearDown(cubit.close);
          if (!cubit.state.beaconContextLoaded) {
            await cubit.stream
                .firstWhere((state) => state.beaconContextLoaded)
                .timeout(const Duration(seconds: 10));
          }
        },
      );
    });
    expect(cubit.state.beacon.status, BeaconStatus.draft);
    expect(cubit.state.isBeaconMine, isTrue);

    const openKey = Key('open-status-sheet');
    await tester.pumpWidget(
      confirmFlowApp(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: openKey,
              onPressed: () => showBeaconViewUpdateStatusSheet(
                context,
                cubit.state,
                cubit,
              ),
              child: const Text('Open status sheet'),
            ),
          ),
        ),
      ),
    );
    await tapAndSettle(tester, find.byKey(openKey));
    expect(tester.takeException(), isNull);

    final l10n = lookupL10n(const Locale('ru'));
    expect(find.text(l10n.beaconStatusSheetTitle), findsOneWidget);
    expect(find.text(l10n.beaconStatusSheetAdvancedHint), findsOneWidget);
    expect(find.text(l10n.beaconStatusRowDraft), findsOneWidget);
    expect(
      find.text(l10n.beaconStatusRowPublish).hitTestable(),
      findsOneWidget,
    );
    expect(find.text(l10n.beaconStatusRowCancelled), findsOneWidget);
  });
}
