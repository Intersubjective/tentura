import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/widget/overlapping_people_avatars.dart';

class _Presence extends Mock implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {
    'b': UserPresenceStatus.online,
  };

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => const Stream.empty();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a presence pile has one localized browser accessibility label', (
    tester,
  ) async {
    const locale = Locale('ru');
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Center(
            child: BlocProvider<PresenceCubit>.value(
              value: _Presence(),
              child: const OverlappingPeopleAvatars(
                profiles: [
                  Profile(id: 'a', displayName: 'Анна'),
                  Profile(id: 'b', displayName: 'Борис'),
                  Profile(id: 'c', displayName: 'Вера'),
                ],
                showPresence: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final pile = find.byType(OverlappingPeopleAvatars);
    final nodes = <int, SemanticsNode>{};
    void visit(Element element) {
      final node = element.renderObject?.debugSemantics;
      if (node != null && !node.isMergedIntoParent) nodes[node.id] = node;
      element.visitChildren(visit);
    }

    visit(tester.element(pile));
    final browserNodes = [
      for (final id in nodes.keys)
        ?web.document.getElementById('flt-semantic-node-$id'),
    ];
    expect(browserNodes, hasLength(1));
    expect(browserNodes.single.querySelector('flt-semantics'), isNull);
    final l10n = lookupL10n(locale);
    expect(
      browserNodes.single.getAttribute('aria-label') ??
          browserNodes.single.textContent,
      '${l10n.facepileSemantics(3, 0)}, ${l10n.facepileOnlineCount(1)}',
    );
  });
}
