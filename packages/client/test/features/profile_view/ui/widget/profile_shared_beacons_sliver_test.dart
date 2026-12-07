import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/profile_view/data/repository/profile_shared_beacons_repository.dart'
    show ProfileSharedBeaconsRepository;
import 'package:tentura/features/profile_view/domain/use_case/profile_shared_beacons_case.dart';
import 'package:tentura/features/profile_view/ui/bloc/profile_shared_beacons_cubit.dart';
import 'package:tentura/features/profile_view/ui/widget/profile_shared_beacons_sliver.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../../../support/phone_surface.dart';
import '../../../../support/remote_wire_harness.dart';
import '../../../../support/semantic_color_test_theme.dart';
import '../../../../support/test_realtime_sync.dart';

const _title = 'Принести лестницу';
const _targetId = 'Uhelper000001';
const _createdAt = '2026-06-30T12:00:00Z';
const _emptyOffers = {
  '__typename': 'beacon_help_offer_aggregate',
  'aggregate': null,
};

Map<String, Map<String, dynamic>> _sharedRequestResponse() => {
  'ProfileForwardedToUser': {
    '__typename': 'query_root',
    'beacon_forward_edge': [
      {
        '__typename': 'beacon_forward_edge',
        'id': 'Fforward00001',
        'note': '',
        'recipient_rejected': false,
        'recipient_rejection_message': '',
        'created_at': _createdAt,
        'beacon': {
          '__typename': 'beacon',
          'id': 'Brequest00001',
          'title': _title,
          'description': '',
          'needs': '',
          'tags': '',
          'created_at': _createdAt,
          'updated_at': _createdAt,
          'status': BeaconStatus.open.smallintValue,
          'kind': 0,
          'forward_policy': 1,
          'cover_source': 0,
          'is_discoverable': true,
          'can_read_content': true,
          'author': {
            '__typename': 'user',
            'id': 'Uviewer000001',
            'display_name': 'Анна',
            'description': '',
          },
          'beacon_images': <Object>[],
          'help_offers_aggregate': {
            '__typename': 'beacon_help_offer_aggregate',
            'aggregate': {
              '__typename': 'beacon_help_offer_aggregate_fields',
              'count': 1,
            },
          },
          'active_help_offers': [
            {'__typename': 'beacon_help_offer', 'user_id': _targetId},
          ],
          'participant_help_offers': <Object>[],
          'unanswered_help_offers': _emptyOffers,
          'admitted_helpers_aggregate': _emptyOffers,
          'help_offers': [
            {'__typename': 'beacon_help_offer', 'user_id': _targetId},
          ],
          'forward_edges': <Object>[],
        },
      },
    ],
  },
  'ProfileCoCommitted': {'__typename': 'query_root', 'beacon': <Object>[]},
};

void main() {
  group('Semantic colors', () {
    testWidgets('keep a shared Request’s help-offered icon and label green', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final realtime = buildTestRealtimeSync();
      addTearDown(realtime.port.dispose);
      final sent = <WireSent>[];
      const timeout = Duration(seconds: 10);
      final cubit = (await tester.runAsync(() async {
        late ProfileSharedBeaconsCubit loaded;
        await withRemoteWire(_sharedRequestResponse(), sent, (remote) async {
          loaded = ProfileSharedBeaconsCubit(
            meId: 'Uviewer000001',
            targetId: _targetId,
            profileSharedBeaconsCase: ProfileSharedBeaconsCase(
              ProfileSharedBeaconsRepository(remote),
              realtime.case_,
            ),
          );
          addTearDown(loaded.close);
          if (loaded.state.isLoading) {
            await loaded.stream
                .firstWhere((s) => !s.isLoading)
                .timeout(timeout);
          }
        }).timeout(timeout);
        return loaded;
      }))!;
      expect(cubit.state.loadError, isNull);
      expect(
        sent.map((request) => request.operationName),
        unorderedEquals([
          'ProfileForwardedToUser',
          'ProfileCoCommitted',
        ]),
      );

      final l10n = lookupL10n(const Locale('ru'));
      final observed = <({Color? icon, Color? text})>[];
      for (final theme in [TenturaTheme.light(), TenturaTheme.dark()]) {
        for (final variant in [theme, withRemappedSemanticColors(theme)]) {
          await pumpSemanticColorSurface(
            tester,
            variant,
            BlocProvider.value(
              value: cubit,
              child: const CustomScrollView(
                slivers: [ProfileSharedBeaconsSliver()],
              ),
            ),
          );
          expect(find.text(_title), findsOneWidget);
          final label = find.text(l10n.forwardReactionHelpOffered);
          final marker = find.byIcon(Icons.check_circle_outline);
          expect(label, findsOneWidget);
          expect(marker, findsOneWidget);
          observed.add((
            icon: tester.widget<Icon>(marker).color,
            text: tester.widget<Text>(label).style?.color,
          ));
          expect(tester.takeException(), isNull);
        }
      }

      const light = Color(0xFF047857);
      const dark = Color(0xFF7DDB9E);
      expect(observed, const [
        (icon: light, text: light),
        (icon: light, text: light),
        (icon: dark, text: dark),
        (icon: dark, text: dark),
      ]);
      expectNoSemanticColorSentinel(find.byType(ProfileSharedBeaconsSliver));
    });
  });
}
