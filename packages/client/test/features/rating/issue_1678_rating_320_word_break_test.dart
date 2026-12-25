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
  Profile(
    id: 'boris',
    displayName: 'Boris QA1602',
    score: 50,
    rScore: 12,
  ),
];

void _expectOneWholeLine(WidgetTester tester, Finder scope, String label) {
  final finder = find.descendant(
    of: scope,
    matching: find.text(label),
  );
  expect(finder, findsOneWidget, reason: label);
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  final painter = TextPainter(
    text: paragraph.text,
    textDirection: TextDirection.ltr,
    textScaler: paragraph.textScaler,
    locale: paragraph.locale,
    maxLines: paragraph.maxLines,
    ellipsis: '…',
  )..layout(maxWidth: paragraph.constraints.maxWidth);
  addTearDown(painter.dispose);
  expect(
    painter.computeLineMetrics().length,
    1,
    reason: '$label should stay on one line at 320 px',
  );
}

void _expectNoMidWordLineBreaks(RenderParagraph paragraph) {
  final plain = paragraph.text.toPlainText();
  final painter = TextPainter(
    text: paragraph.text,
    textDirection: paragraph.textDirection ?? TextDirection.ltr,
    textScaler: paragraph.textScaler,
    locale: paragraph.locale,
    maxLines: paragraph.maxLines,
    ellipsis: '…',
  )..layout(maxWidth: paragraph.constraints.maxWidth);
  addTearDown(painter.dispose);
  final metrics = painter.computeLineMetrics();
  if (metrics.length < 2) {
    return;
  }
  for (var i = 0; i < metrics.length - 1; i++) {
    final lineEnd = painter
        .getPositionForOffset(
          Offset(metrics[i].width - 0.01, metrics[i].baseline),
        )
        .offset;
    if (lineEnd > 0 &&
        lineEnd < plain.length &&
        plain[lineEnd - 1] != ' ' &&
        plain[lineEnd] != ' ') {
      fail(
        'mid-word break in "$plain" between indices ${lineEnd - 1} and $lineEnd',
      );
    }
  }
}

Future<void> _pumpTile(
  WidgetTester tester,
  Profile profile, {
  Locale locale = const Locale('ru'),
}) async {
  await useNarrowPhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: MediaQuery(
        data: const MediaQueryData(size: kNarrowPhoneSurface),
        child: TenturaResponsiveScope(
          child: BlocProvider<ProfileCubit>.value(
          value: _ProfileCubitStub(),
          child: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: RatingListTile(profile: profile),
            ),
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
    'RU 320×568 mutual class and person names avoid mid-word breaks (#1678)',
    (tester) async {
      final l10n = lookupL10n(const Locale('ru'));
      for (final profile in _profiles) {
        await _pumpTile(tester, profile);
        final tile = find.byType(RatingListTile);
        expect(tile, findsOneWidget);

        if (profile.score > 10 && profile.rScore > 10) {
          _expectOneWholeLine(tester, tile, l10n.classMutual);
        }

        final nameFinder = find.descendant(
          of: tile,
          matching: find.textContaining(
            profile.displayName.split(' ').first.substring(0, 5),
          ),
        );
        expect(nameFinder, findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(nameFinder);
        _expectNoMidWordLineBreaks(paragraph);

        expect(tester.takeException(), isNull);
      }
    },
  );
}