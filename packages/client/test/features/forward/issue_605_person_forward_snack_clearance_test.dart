// #605 (#406 on the person forward dialog): an error bar must not cover Send.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/person_forward_row.dart';
import 'package:tentura/features/forward/ui/bloc/person_forward_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../../support/profile_screen_harness.dart' show LoadedOwnProfile;
import '../../ui/effect/fake_ui_effect_port.dart';
import '../../ui/snack_bar_clearance_support.dart';
import 'support/person_forward_dialog_host.dart';

final _bodyKey = GlobalKey(debugLabel: 'person forward body');

Future<void> _pump(
  WidgetTester tester, {
  required Size size,
  required Locale locale,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  if (!GetIt.I.isRegistered<Logger>()) {
    GetIt.I.registerSingleton<Logger>(Logger('test'));
    addTearDown(GetIt.I.reset);
  }
  final cubit = PersonForwardCubit(
    personId: 'U-target',
    debugSkipInitialLoad: true,
    effects: FakeUiEffectPort(),
  );
  addTearDown(cubit.close);
  final screen = ScreenCubit(FakeUiEffectPort());
  addTearDown(screen.close);
  cubit.emit(
    PersonForwardState(
      personId: 'U-target',
      person: const Profile(
        id: 'U-target',
        displayName: 'Q1031 Frank',
        score: 1,
        rScore: 1,
      ),
      rows: [
        for (var i = 0; i < 10; i++)
          PersonForwardRow(
            beacon: Beacon.empty.copyWith(
              id: 'B$i',
              title: 'Request $i',
              author: const Profile(id: 'U-me'),
            ),
            involvement: CandidateInvolvement.unseen,
          ),
      ],
      selectedBeaconId: 'B0',
      status: const StateIsSuccess(),
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      scaffoldMessengerKey: snackbarKey,
      locale: locale,
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: MultiBlocProvider(
          providers: [
            BlocProvider<PersonForwardCubit>.value(value: cubit),
            BlocProvider<ScreenCubit>.value(value: screen),
            BlocProvider<ProfileCubit>(
              create: (_) => LoadedOwnProfile(const Profile(id: 'U-me')),
            ),
          ],
          child: PersonForwardDialogHost(key: _bodyKey),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  // QA's repro scrolls to the end of the list, where the CTA was.
  final list = tester.state<ScrollableState>(
    find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  list.position.jumpTo(list.position.maxScrollExtent);
  await tester.pumpAndSettle();
}

Future<void> _showBar(
  WidgetTester tester,
  String text, {
  bool isError = false,
}) async {
  showSnackBar(
    tester.element(find.byKey(_bodyKey)),
    text: text,
    isError: isError,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 750));
}

void main() {
  for (final (size, locale) in [
    (const Size(375, 667), const Locale('ru')),
    (const Size(1280, 800), const Locale('en')),
    (const Size(667, 375), const Locale('ru')),
  ]) {
    testWidgets('${size.width.round()}x${size.height.round()}: an error bar '
        'clears Send', (tester) async {
      await _pump(tester, size: size, locale: locale);
      const message =
          'Could not send the request to Q1031 Frank. Check your connection '
          'and try again.';
      await _showBar(tester, message, isError: true);
      expectSnackBarClearsButton(
        tester,
        message: message,
        button: find.widgetWithText(
          FilledButton,
          lookupL10n(locale).beaconForwardPersonSend,
        ),
      );
    });
  }
}
