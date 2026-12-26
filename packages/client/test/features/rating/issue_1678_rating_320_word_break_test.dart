import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/rating/ui/widget/rating_list_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/typography_expectations.dart';

class _ProfileCubitStub extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => const Stream<ProfileState>.empty();
}

const _profiles = [
  Profile(
    id: 'alex',
    displayName: 'Alexandra Konstantinopolskaya',
    score: 94,
    rScore: 92,
  ),
  Profile(id: 'svetlana', displayName: 'Svetlana Morozova', score: 94),
  Profile(id: 'boris', displayName: 'Boris QA1602', rScore: 92),
];

/// Every word of [text] sits on one line (or is cut by the ellipsis).
void _expectWholeWords(WidgetTester tester, String text) {
  final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
  var start = 0;
  for (final word in text.split(' ')) {
    final lines = {
      for (final box in paragraph.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + word.length),
      ))
        box.top.round(),
    };
    expect(
      lines.length,
      lessThanOrEqualTo(1),
      reason: '«$word» of «$text» breaks across lines',
    );
    start += word.length + 1;
  }
}

Future<void> _pumpTiles(
  WidgetTester tester, {
  required Size size,
  required Locale locale,
  double textScale = 1,
}) async {
  await tester.runAsync(loadBundledBodyFont);
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: TenturaResponsiveScope(
        child: BlocProvider<ProfileCubit>.value(
          value: _ProfileCubitStub(),
          child: Scaffold(
            body: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final profile in _profiles)
                  RatingListTile(profile: profile),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final (size, locale, textScale) in const [
    (kNarrowPhoneSurface, Locale('ru'), 1.0),
    (kNarrowPhoneSurface, Locale('en'), 1.0),
    (kNarrowPhoneSurface, Locale('ru'), 2.0),
    (kPhoneSurface, Locale('ru'), 1.0),
  ]) {
    testWidgets(
      '${locale.languageCode} ${size.width.toInt()}×${size.height.toInt()} '
      'x$textScale class labels and names never break inside a word (#1678)',
      (tester) async {
        await _pumpTiles(
          tester,
          size: size,
          locale: locale,
          textScale: textScale,
        );
        final l10n = lookupL10n(locale);
        for (final label in [
          l10n.classMutual,
          l10n.classOneWayOut,
          l10n.classOneWayIn,
        ]) {
          _expectWholeWords(tester, label);
          expect(
            tester
                .renderObject<RenderParagraph>(find.text(label))
                .didExceedMaxLines,
            isFalse,
            reason: '«$label» is cut',
          );
        }
        for (final profile in _profiles) {
          _expectWholeWords(tester, profile.displayName);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    '375×667 still wraps a two-word name instead of cutting it (#1678)',
    (tester) async {
      await _pumpTiles(
        tester,
        size: kPhoneSurface,
        locale: const Locale('ru'),
      );
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('Svetlana Morozova'))
            .didExceedMaxLines,
        isFalse,
      );
    },
  );
}
