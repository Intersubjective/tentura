// Request first load: GraphQLNoDataException through BeaconViewCase → cubit →
// shared load-error panel copy, without leaking OperationResponse text (#1436).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/data/service/remote_api_client/exception.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/screen_load_error_panel.dart';

import '../../support/burst_coalescer_test_timing.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';
import 'beacon_view_case_test_support.dart';

const _beaconId = 'Bnodata01';
const _myProfile = Profile(id: 'Uviewer', displayName: 'Viewer');

void main() {
  testWidgets(
    'Request load failure from GraphQLNoDataException hides internals at '
    '375×667 in Russian (#1436)',
    (tester) async {
      await usePhoneSurface(tester);
      final beaconRepo = TrackingBeaconRepository()
        ..fetchByIdHandler = (_) => throw const GraphQLNoDataException(
          label: 'BeaconFetchById',
        );
      final case_ = buildTestBeaconViewCase(beaconRepo: beaconRepo);
      final cubit = BeaconViewCubit(
        id: _beaconId,
        myProfile: _myProfile,
        beaconViewCase: case_,
        effects: FakeUiEffectPort(),
      );
      addTearDown(cubit.close);

      await _pumpUntil(cubit.stream, () => cubit.state.hasError);
      final error = cubit.state.loadError;
      expect(error, isA<GraphQLNoDataException>());

      final l10n = await L10n.delegate.load(const Locale('ru'));
      final details = describeScreenLoadError(error: error!, l10n: l10n);
      await tester.pumpWidget(
        MaterialApp(
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          locale: const Locale('ru'),
          home: Scaffold(
            body: ScreenLoadErrorPanel(
              details: details,
              onRetry: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('OperationResponse'), findsNothing);
      expect(find.textContaining('BeaconFetchById'), findsNothing);
      expect(tester.takeException(), isNull);

      final clipboard = screenLoadErrorSupportClipboardText(
        details: details,
        l10n: l10n,
      );
      expect(clipboard, contains('OperationResponse'));
    },
  );
}

Future<void> _pumpUntil(
  Stream<BeaconViewState> stream,
  bool Function() condition, {
  Duration? timeout,
}) async {
  if (condition()) return;
  await stream
      .timeout(timeout ?? burstCoalescerSettleTimeout)
      .firstWhere((_) => condition());
}
