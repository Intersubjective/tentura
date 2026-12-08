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

Map<String, Object?> _request(String id, String title) => {
  '__typename': 'beacon',
  'id': id,
  'title': title,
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
};

Map<String, Map<String, dynamic>> _sharedRequestResponse({
  bool includeCoHelp = false,
}) => {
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
          ..._request('Brequest00001', _title),
          'help_offers': [
            {'__typename': 'beacon_help_offer', 'user_id': _targetId},
          ],
          'forward_edges': <Object>[],
        },
      },
    ],
  },
  'ProfileCoCommitted': {
    '__typename': 'query_root',
    'beacon': [
      if (includeCoHelp)
        {
          ..._request('Brequest00002', 'Принести инструменты'),
          'help_offers': [
            {
              '__typename': 'beacon_help_offer',
              'user_id': _targetId,
              'message': '',
              'help_type': null,
            },
          ],
        },
    ],
  },
};

Future<ProfileSharedBeaconsCubit> _loadSharedRequests(
  WidgetTester tester, {
  bool includeCoHelp = false,
}) async {
  final realtime = buildTestRealtimeSync();
  addTearDown(realtime.port.dispose);
  final sent = <WireSent>[];
  const timeout = Duration(seconds: 10);
  final cubit = (await tester.runAsync(() async {
    late ProfileSharedBeaconsCubit loaded;
    await withRemoteWire(
      _sharedRequestResponse(includeCoHelp: includeCoHelp),
      sent,
      (remote) async {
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
          await loaded.stream.firstWhere((s) => !s.isLoading).timeout(timeout);
        }
      },
    ).timeout(timeout);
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

  return cubit;
}

void main() {
  testWidgets(
    'shared profile Requests have separate forwarded and co-help headings',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final cubit = await _loadSharedRequests(tester, includeCoHelp: true);
      await pumpSemanticColorSurface(
        tester,
        TenturaTheme.light(),
        BlocProvider.value(
          value: cubit,
          child: const CustomScrollView(
            slivers: [ProfileSharedBeaconsSliver()],
          ),
        ),
      );
      expect(find.text(_title), findsOneWidget);
      expect(find.text('Принести инструменты'), findsOneWidget);
      final l10n = lookupL10n(const Locale('ru'));
      for (final label in [
        l10n.profileSharedBeaconsForwardedSection,
        l10n.profileSharedBeaconsCoHelpOfferedSection,
      ]) {
        final title = find.text(label.toUpperCase());
        final sliver = find.byType(ProfileSharedBeaconsSliver);
        final heading = find.descendant(
          of: sliver,
          matching: find.byType(TenturaSectionHeader),
        );
        expect(find.descendant(of: heading, matching: title), findsOneWidget);
        await tester.ensureVisible(title);
        await tester.pump();
        expect(
          tester
              .getSemantics(title)
              .getSemanticsData()
              .flagsCollection
              .isHeader,
          isTrue,
        );
      }
    },
  );

  group('Semantic colors', () {
    testWidgets('keep a shared Request’s help-offered icon and label green', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      final cubit = await _loadSharedRequests(tester);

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
