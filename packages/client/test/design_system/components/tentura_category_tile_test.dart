import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/features/auth/domain/port/auth_local_repository_port.dart';
import 'package:tentura/features/beacon/data/repository/beacon_repository.dart';
import 'package:tentura/features/beacon/domain/enum.dart';
import 'package:tentura/features/beacon/ui/bloc/beacon_cubit.dart';
import 'package:tentura/ui/widget/beacon_identity_tile.dart';
import 'package:tentura_root/domain/entity/beacon_cover_source.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/remote_wire_harness.dart';
import '../../support/test_realtime_sync.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import '../support/surface_widget_harness.dart';

const _authorId = 'Uviewer000001';
const _transportIcon = Icons.directions_car_rounded;

void main() {
  group('Request placeholder tiles', () {
    for (final (mode, theme) in surfaceThemes) {
      testWidgets('$mode old category draws the neutral tile', (tester) async {
        final request = await _loadRequest(tester, BeaconStatus.open);
        await pumpSurfaceWidget(
          tester,
          theme,
          BeaconIdentityTile(beacon: request),
        );

        expect(find.byIcon(_transportIcon), findsNothing);
        expect(
          _tileColors(tester, Icons.campaign_outlined),
          (
            fill: theme.colorScheme.surfaceContainerHighest,
            icon: theme.colorScheme.onSurfaceVariant,
          ),
        );
      });

      for (final (name, heroIconId, glyph) in [
        ('neutral', null, Icons.campaign_outlined),
        ('chosen', 'heart', Icons.favorite),
      ]) {
        testWidgets(
          '$mode finished Requests use the finished tile fill and icon colors '
          'on the $name icon',
          (tester) async {
            final open = await _loadRequest(
              tester,
              BeaconStatus.open,
              heroIconId: heroIconId,
            );
            final closed = await _loadRequest(
              tester,
              BeaconStatus.closed,
              heroIconId: heroIconId,
            );
            final tokens = theme.extension<TenturaTokens>()!;

            await pumpSurfaceWidget(
              tester,
              theme,
              BeaconIdentityTile(beacon: closed),
            );
            final finished = _tileColors(tester, glyph);

            await pumpSurfaceWidget(
              tester,
              theme,
              BeaconIdentityTile(beacon: open),
            );
            expect(
              _tileColors(tester, glyph).fill,
              isNot(tokens.finishedTile),
            );
            expect(
              finished,
              (fill: tokens.finishedTile, icon: tokens.onFinishedTile),
            );
          },
        );
      }
    }
  });
}

({Color fill, Color? icon}) _tileColors(WidgetTester tester, IconData glyph) {
  final icon = find.byIcon(glyph);
  expect(icon, findsOneWidget);
  final background = find.ancestor(
    of: icon,
    matching: find.descendant(
      of: find.byType(BeaconIdentityTile),
      matching: find.byType(ColoredBox),
    ),
  );
  return (
    fill: tester.widget<ColoredBox>(background.first).color,
    icon: tester.widget<Icon>(icon).color,
  );
}

class _CurrentAccount extends Fake implements AuthLocalRepositoryPort {
  @override
  Future<String> getCurrentAccountId() async => _authorId;
}

Future<Beacon> _loadRequest(
  WidgetTester tester,
  BeaconStatus status, {
  String? heroIconId,
}) async {
  final result = await tester.runAsync(() async {
    final sent = <WireSent>[];
    late Beacon request;
    await withRemoteWire(
      {
        'BeaconsFetchByUserId': {
          '__typename': 'query_root',
          'beacon': [
            {..._wireRequest(status), 'hero_icon_id': heroIconId},
          ],
        },
      },
      sent,
      (remote) async {
        final sync = TestRealtimeSyncPort();
        final repository = BeaconRepository(remote, sync);
        final cubit = BeaconCubit(
          profileId: _authorId,
          beaconRepository: repository,
          authLocalRepository: _CurrentAccount(),
          effects: FakeUiEffectPort(),
        );
        try {
          if (status.isFinished) {
            final loaded = cubit.stream.firstWhere(
              (state) => state.beacons.isNotEmpty || state.loadError != null,
            );
            cubit.setFilter(BeaconFilter.closed);
            await loaded.timeout(const Duration(seconds: 10));
          } else {
            await cubit.fetch().timeout(const Duration(seconds: 10));
          }
          expect(cubit.state.loadError, isNull);
          request = cubit.state.beacons.single;
        } finally {
          await cubit.close();
          await repository.dispose();
          await sync.dispose();
        }
      },
    );
    expect(
      sent.single.variables['active_states'],
      contains(status.smallintValue),
    );
    return request;
  });
  return result!;
}

Map<String, dynamic> _wireRequest(BeaconStatus status) => {
  '__typename': 'beacon',
  'id': 'Btransport001',
  'title': 'Нужна машина',
  'description': '',
  'kind': 0,
  'forward_policy': 0,
  'cover_source': BeaconCoverSource.symbol.wireValue,
  'primary_need_slug': 'transport',
  'needs': 'transport',
  'tags': '',
  'status': status.smallintValue,
  'created_at': '2026-11-09T12:00:00Z',
  'updated_at': '2026-11-09T12:00:00Z',
  'can_read_content': true,
  'is_discoverable': true,
  'beacon_images': <Object>[],
  'active_help_offers': <Object>[],
  'participant_help_offers': <Object>[],
  'author': {
    '__typename': 'user',
    'id': _authorId,
    'display_name': 'Олег',
    'description': '',
    'scores': <Object>[],
  },
  'help_offers_aggregate': {
    '__typename': 'beacon_help_offer_aggregate',
    'aggregate': null,
  },
  'unanswered_help_offers': {
    '__typename': 'beacon_help_offer_aggregate',
    'aggregate': null,
  },
  'admitted_helpers_aggregate': {
    '__typename': 'beacon_admitted_helper_aggregate',
    'aggregate': null,
  },
};
