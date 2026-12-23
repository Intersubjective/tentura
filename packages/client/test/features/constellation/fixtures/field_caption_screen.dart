import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/data/repository/constellation_repository.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/screen/constellation_screen.dart';
import 'package:tentura/features/home/ui/bloc/home_tab_reselect_cubit.dart';
import 'package:tentura/features/home/ui/widget/home_bottom_navigation_bar.dart';
import 'package:tentura/features/home/ui/widget/home_nav_destinations.dart';
import 'package:tentura/features/home/ui/widget/home_rail_layout.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/home_tab.dart';

import '../../../support/constellation_field_wire_fixture.dart';
import '../../../support/constellation_store_fixture.dart';
import '../../../support/phone_surface.dart';
import '../../../support/remote_wire_harness.dart';
import 'constellation_reference_fixture.dart' show pumpConstellationBody;

const captionViewer = Profile(id: 'bob', displayName: 'Боб');

/// First-degree mutual contacts. The optional saved arrangement puts the
/// phone fit in overview without relying on the automatic layout's spacing.
Map<String, dynamic> captionContacts(
  int count, {
  bool placed = false,
  double spacing = 1,
}) {
  const names = [
    'Bob Vance',
    'Eva Chen',
    'Dan Miller',
    'Alice Park',
    'Clara Oswald',
  ];
  // A wide, saved arrangement fits 60 people above the caption cutoff on
  // the short landscape map. Leave a gap for the viewer in the centre.
  final positions = count == 60
      ? [
          for (var row = 0; row < 5; row++)
            for (var col = 0; col < 12; col++)
              Offset((col - 5.5) * 0.56, (row - 2) * 0.46),
        ]
      : const [
          Offset(-1.7, -1.4),
          Offset(1.7, -1.4),
          Offset(-1.7, 1.4),
          Offset(1.7, 1.4),
          Offset(0, 1.4),
        ];
  final now = DateTime.utc(2026, 12);
  final contacts = {
    for (var i = 0; i < count; i++)
      'peer$i': count == 5 ? names[i] : '${names[i % names.length]} ${i + 1}',
  };
  final response = constellationFieldWire(
    now: now,
    viewerId: captionViewer.id,
    phantoms: const [],
    contacts: contacts,
    anchors: [
      if (placed)
        for (final (id, point) in [
          (captionViewer.id, Offset.zero),
          for (final (i, point) in positions.indexed) ('peer$i', point),
        ])
          {
            '__typename': 'v2_ConstellationAnchor',
            'targetKind': 'PERSON',
            'targetId': id,
            'xUnits': point.dx * spacing,
            'yUnits': point.dy * spacing,
            'coordinateSpaceVersion': 1,
            'revision': '1',
            'placedAt': now.toIso8601String(),
          },
    ],
  );
  final field = response['constellationField'] as Map<String, dynamic>;
  field['edges'] = [
    ...field['edges'] as List<Object?>,
    for (final id in contacts.keys)
      {
        '__typename': 'v2_ConstellationEdge',
        'src': id,
        'dst': captionViewer.id,
        'tier': 1,
      },
  ];
  return response;
}

/// Keep the same screen and cubit mounted across Home breakpoints.
Widget _home() => fieldHomeChrome(
  selectedTab: HomeTabSpec.forTab(HomeTab.constellation).index,
  child: BlocProvider(
    key: GlobalKey(),
    create: (_) => HomeTabReselectCubit(),
    child: const ConstellationScreen(),
  ),
);

/// Home's rail (wide) or bottom bar (compact) around a tab's [child].
Widget fieldHomeChrome({
  required int selectedTab,
  required Widget child,
  ValueChanged<int>? onTabSelected,
}) => Builder(
  builder: (context) {
    if (context.windowClass != WindowClass.compact) {
      return Material(
        color: context.tt.frame,
        child: HomeRailLayout(
          selectedTabIndex: selectedTab,
          onTabSelected: onTabSelected ?? (_) {},
          badged: false,
          child: Scaffold(resizeToAvoidBottomInset: false, body: child),
        ),
      );
    }
    return HomeRailLayout.compact(
      bottomBar: HomeBottomNavigationBar(
        selectedIndex: HomeTabSpec.destinationIndexFor(selectedTab),
        onDestinationSelected: onTabSelected ?? (_) {},
        destinations: [
          for (final d in homeNavDestinations(
            L10n.of(context)!,
            badged: false,
          ))
            HomeNavDestination(
              icon: d.icon,
              selectedIcon: d.selectedIcon,
              label: d.label,
            ),
        ],
      ),
      child: child,
    );
  },
);

Future<void> withCaptionScreen(
  WidgetTester tester,
  Size surface,
  Map<String, dynamic> response,
  FutureOr<void> Function(ConstellationCubit) check, {
  bool liveResize = false,
}) async {
  if (!kIsWeb) {
    if (surface == kPhoneSurface) await usePhoneSurface(tester);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = surface;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  }
  await withRemoteWire(
    {'ConstellationFieldFetch': response},
    [],
    (remote) async {
      final store = ConstellationStoreFixture(
        ConstellationRepository(remote),
        accountId: captionViewer.id,
      );
      final cubit = store.createCubit(viewer: captionViewer);
      try {
        final loaded = cubit.stream.firstWhere(
          (s) => s.status is StateIsSuccess,
        );
        unawaited(cubit.load());
        await tester.runAsync(
          () => loaded.timeout(const Duration(seconds: 10)),
        );
        await pumpConstellationBody(
          tester,
          cubit,
          size: surface,
          stabilizeFieldChrome: false,
          wrapBody: (_) => liveResize
              ? MediaQuery.fromView(
                  view: tester.view,
                  child: TenturaResponsiveScope(child: _home()),
                )
              : _home(),
        );
        if (liveResize) await tester.binding.setSurfaceSize(null);
        await tester.pumpAndSettle();
        final context = tester.element(find.byType(ConstellationScreen));
        expect(Localizations.localeOf(context).languageCode, 'ru');
        expect(Theme.of(context).brightness, Brightness.light);
        await check(cubit);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await cubit.close();
        await tester.pump();
      }
    },
    useSeedAuth: kIsWeb,
  );
}
