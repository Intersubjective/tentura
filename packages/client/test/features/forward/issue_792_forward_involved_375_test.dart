// #792: on a 375 px phone the row of someone the viewer forwarded to shows the
// whole status with its read state, on one line. Edit and cancel live in the
// person card.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/forward/domain/entity/candidate_involvement.dart';
import 'package:tentura/features/forward/domain/entity/forward_candidate.dart';
import 'package:tentura/features/forward/ui/model/forward_recipient_row_host.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_row.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/typography_expectations.dart';

class _MockProfileCubit extends Mock implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState();

  @override
  Stream<ProfileState> get stream => Stream<ProfileState>.value(state);
}

const _phone = Size(375, 667);

const _forwarded = ForwardCandidate(
  profile: Profile(id: 'bob', displayName: 'Bob', rScore: 1, score: 40),
  involvement: CandidateInvolvement.forwardedByMe,
);

Future<void> _pumpRow(
  WidgetTester tester, {
  Locale locale = const Locale('en'),
}) async {
  tester.view
    ..physicalSize = _phone
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      theme: TenturaTheme.light(),
      home: BlocProvider<ProfileCubit>.value(
        value: _MockProfileCubit(),
        child: Scaffold(
          body: ForwardRecipientRow(
            host: ForwardRecipientRowHost.pickerStandard,
            candidate: _forwarded,
            isSelected: false,
            onToggle: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectWhole(WidgetTester tester, String text) {
  final finder = find.text(text);
  expect(finder, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(finder);
  expect(paragraph.text.toPlainText(), text);
  expect(paragraph.didExceedMaxLines, isFalse, reason: 'cut: $text');
}

int _lineCount(RenderParagraph paragraph) {
  final painter = TextPainter(
    text: paragraph.text,
    textDirection: TextDirection.ltr,
    textScaler: paragraph.textScaler,
    locale: paragraph.locale,
  )..layout(maxWidth: paragraph.size.width);
  final lines = painter.computeLineMetrics().length;
  painter.dispose();
  return lines;
}

void main() {
  setUpAll(loadBundledBodyFont);

  for (final locale in const [Locale('en'), Locale('ru')]) {
    testWidgets(
      '#792 forwarded row at 375 px (${locale.languageCode}): status in full',
      (tester) async {
        final l10n = lookupL10n(locale);
        final status =
            '${l10n.forwardInChain} · ${l10n.forwardChainFromYouNotRead}';

        await _pumpRow(tester, locale: locale);

        _expectWhole(tester, status);

        final statusParagraph = tester.renderObject<RenderParagraph>(
          find.text(status),
        );
        expect(
          _lineCount(statusParagraph),
          1,
        );

        expect(tester.takeException(), isNull);
      },
    );
  }
}
