import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/rating/ui/bloc/rating_cubit.dart';
import 'package:tentura/features/rating/ui/screen/rating_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';


class _RatingCubitStub extends Mock implements RatingCubit {
  _RatingCubitStub(this._state);

  final RatingState _state;

  @override
  RatingState get state => _state;

  @override
  Stream<RatingState> get stream => const Stream<RatingState>.empty();
}

class _ProfileCubitStub extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => const Stream<ProfileState>.empty();
}

class _NavRouter extends Mock implements StackRouter {
  @override
  PagelessRoutesObserver get pagelessRoutesObserver => PagelessRoutesObserver();

  @override
  bool canPop({
    bool ignoreChildRoutes = false,
    bool ignoreParentRoutes = false,
    bool ignorePagelessRoutes = false,
  }) => false;
}

const _profiles = [
  Profile(id: 'u-out', displayName: 'Jasper', score: 94),
];

Future<void> _pumpRating(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = const Size(375, 667);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = _NavRouter();
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: TenturaResponsiveScope(
        child: RouterScope(
          controller: router,
          stateHash: 0,
          inheritableObserversBuilder: () => const [],
          child: StackRouterScope(
            controller: router,
            stateHash: 0,
            child: MultiBlocProvider(
              providers: [
                BlocProvider<RatingCubit>.value(
                  value: _RatingCubitStub(const RatingState(items: _profiles)),
                ),
                BlocProvider<ProfileCubit>.value(value: _ProfileCubitStub()),
              ],
              child: const RatingScreen(),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'EN 375×667 puts search under the bar and uses short rank headers (#1602)',
    (tester) async {
      await _pumpRating(tester);
      final l10n = L10n.of(tester.element(find.byType(RatingScreen)))!;
      expect(find.byType(TenturaSearchField), findsOneWidget);
      expect(find.text(l10n.rankFromYouCompact), findsOneWidget);
      expect(find.text(l10n.rankToYouCompact), findsOneWidget);
      expect(find.text(l10n.searchBy), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'RU 375×667 rank headers and search render without overflow (#1602)',
    (tester) async {
      await _pumpRating(tester, locale: const Locale('ru'));
      expect(find.byType(TenturaSearchField), findsOneWidget);
      expect(find.text('Jasper'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
