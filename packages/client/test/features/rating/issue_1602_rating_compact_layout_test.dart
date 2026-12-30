import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/rating/ui/bloc/rating_cubit.dart';
import 'package:tentura/features/rating/ui/screen/rating_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/typography_expectations.dart';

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

const _viewportRightGutter = 359;

void main() {
  setUpAll(loadBundledBodyFont);

  for (final locale in const [Locale('en'), Locale('ru')]) {
    testWidgets(
      'rating keeps the name and class columns inside the gutter '
      '(${locale.languageCode} 375×667 #1602)',
      (tester) async {
        await tester.runAsync(loadBundledBodyFont);
        await _pumpRating(tester, locale: locale);
        final l10n = L10n.of(tester.element(find.byType(RatingScreen)))!;
        final name = find.text('Jasper');
        expect(name, findsOneWidget);
        final nameParagraph = tester.renderObject<RenderParagraph>(name);
        expect(nameParagraph.didExceedMaxLines, isFalse);

        final scoreHeader = find.text(l10n.rankFromYouCompact);
        expect(scoreHeader, findsOneWidget);
        expect(
          tester.getRect(name).right,
          lessThanOrEqualTo(tester.getRect(scoreHeader).left + 0.5),
        );

        final classHeader = find.text(l10n.classLabel);
        expect(tester.getRect(classHeader).right, lessThanOrEqualTo(_viewportRightGutter));

        final rowClass = find.text(l10n.classOneWayOut);
        expect(tester.getRect(rowClass).right, lessThanOrEqualTo(_viewportRightGutter));
        expect(tester.takeException(), isNull);
      },
    );
  }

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
