import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field.dart';
import 'package:tentura/features/graph/domain/entity/node_details.dart';
import 'package:tentura/features/graph/ui/widget/graph_node_widget.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/avatar_ring_matchers.dart';
import '../../support/phone_surface.dart';

const _peer = Profile(id: 'Upeer', displayName: 'Анна Волкова');
const _helpOfferer = UserNode(user: _peer, isHelpOfferer: true);

class _ViewerProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: Profile(id: 'Uviewer'));

  @override
  Stream<ProfileState> get stream => const Stream.empty();
}

Future<void> _pumpNode(WidgetTester tester, GraphNodeWidget node) async {
  final theme = TenturaTheme.light();
  await tester.pumpWidget(
    MaterialApp(
      theme: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(tertiary: Colors.orange),
        extensions: [
          for (final extension in theme.extensions.values)
            if (extension is TenturaFieldColors)
              extension.copyWith(
                edgeHelp: Colors.green,
                selectionRing: Colors.blue,
              )
            else
              extension,
        ],
      ),
      locale: const Locale('ru'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: BlocProvider<ProfileCubit>.value(
        value: _ViewerProfileCubit(),
        child: TenturaResponsiveScope(child: Center(child: node)),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  final node = find.byType(GraphNodeWidget);

  testWidgets('non-self origin has one 3 px circular primary ring', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await _pumpNode(
      tester,
      const GraphNodeWidget(nodeDetails: UserNode(user: _peer), isOrigin: true),
    );

    expect(
      node,
      paintsCircularAvatarRing(
        tester.getSize(node),
        color: Theme.of(tester.element(node)).colorScheme.primary,
        stroke: 3,
        inset: 0,
      ),
    );
    expect(avatarRingsIn(node), findsOneWidget);
  });

  testWidgets('help offerer has one 3 px circular Field help ring', (
    tester,
  ) async {
    await usePhoneSurface(tester);
    await _pumpNode(tester, const GraphNodeWidget(nodeDetails: _helpOfferer));

    final context = tester.element(node);
    final edgeHelp = context.fieldColors.edgeHelp;
    expect(edgeHelp, isNot(Theme.of(context).colorScheme.tertiary));
    expect(
      node,
      paintsCircularAvatarRing(
        tester.getSize(node),
        color: edgeHelp,
        stroke: 3,
        inset: 0,
      ),
    );
    expect(avatarRingsIn(node), findsOneWidget);
  });

  for (final (label, details) in [
    (
      'Request graph node',
      BeaconNode(
        beacon: Beacon.empty.copyWith(id: 'Btools', title: 'Нужны инструменты'),
        size: 40,
      ),
    ),
    (
      'Request Field node',
      const FieldBeaconNode(
        request: ConstellationRequest(
          id: 'Btools',
          authorId: 'Upeer',
          title: 'Нужны инструменты',
          status: 0,
        ),
        size: 50,
      ),
    ),
  ]) {
    testWidgets('selected $label has one inset rounded-square ring', (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await _pumpNode(
        tester,
        GraphNodeWidget(nodeDetails: details, isFocused: true),
      );

      final size = tester.getSize(node);
      expect(
        node,
        paintsRoundedSquareAvatarRing(
          size,
          color: tester.element(node).fieldColors.selectionRing,
          stroke: 3,
          inset: 4,
          cornerRadius: size.shortestSide * 0.2,
        ),
      );
      expect(avatarRingsIn(node), findsOneWidget);
    });
  }

  testWidgets(
    'selecting a help offerer keeps its outer ring and adds an inset ring',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      await _pumpNode(tester, const GraphNodeWidget(nodeDetails: _helpOfferer));
      final context = tester.element(node);
      final size = tester.getSize(node);
      final helpStroke = paintsCircularAvatarRing(
        size,
        color: context.fieldColors.edgeHelp,
        stroke: 3,
        inset: 0,
      );
      final selectionStroke = paintsCircularAvatarRing(
        size,
        color: context.fieldColors.selectionRing,
        stroke: 3,
        inset: 4,
      );
      expect(node, allOf(helpStroke, isNot(selectionStroke)));
      final before = avatarRingsIn(node).evaluate().length;

      await _pumpNode(
        tester,
        const GraphNodeWidget(nodeDetails: _helpOfferer, isFocused: true),
      );
      expect(node, allOf(helpStroke, selectionStroke));
      expect([before, avatarRingsIn(node).evaluate().length], [1, 2]);
    },
  );
}
