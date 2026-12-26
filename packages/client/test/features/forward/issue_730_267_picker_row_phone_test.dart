// #730 / #267 on a 375 px phone (iPhone SE), in the app font: the row's one
// caption line shows the whole status and the whole pause date.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:mockito/mockito.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/availability.dart';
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

final _todayUtc = DateTime.utc(2026, 10, 26);

const _dismissed = ForwardCandidate(
  profile: Profile(id: 'carol', displayName: 'Carol', rScore: 1, score: 40),
  involvement: CandidateInvolvement.declined,
);

final _paused = ForwardCandidate(
  profile: Profile(
    id: 'dave',
    displayName: 'Dave',
    rScore: 1,
    score: 30,
    availability: Availability(resumeOn: DateTime.utc(2036, 11, 18)),
  ),
);

Future<void> _pumpPhoneRow(
  WidgetTester tester, {
  required ForwardCandidate candidate,
  Locale locale = const Locale('en'),
}) async {
  tester.view
    ..physicalSize = const Size(375, 667)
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
            candidate: candidate,
            isSelected: false,
            onToggle: () {},
            onOpenDetails: () {},
            todayUtc: _todayUtc,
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

String _pausedLine(Locale locale) => forwardRecipientCaption(
  candidate: _paused,
  host: ForwardRecipientRowHost.pickerStandard,
  todayUtc: _todayUtc,
  l10n: lookupL10n(locale),
)!.text;

void main() {
  setUpAll(() async {
    await loadBundledBodyFont();
    await initializeDateFormatting('en');
    await initializeDateFormatting('ru');
  });

  group('#730 a dismissed person on a 375 px row', () {
    testWidgets('English', (tester) async {
      await _pumpPhoneRow(tester, candidate: _dismissed);
      _expectWhole(tester, 'Dismissed this request');
    });

    testWidgets('Russian', (tester) async {
      await _pumpPhoneRow(
        tester,
        candidate: _dismissed,
        locale: const Locale('ru'),
      );
      _expectWhole(tester, 'Убрал(а) этот запрос');
    });
  });

  group('#267 the availability line on a 375 px row', () {
    testWidgets('English: the date is shown', (tester) async {
      const locale = Locale('en');
      final line = _pausedLine(locale);
      expect(line, startsWith('Not taking requests until '));
      await _pumpPhoneRow(tester, candidate: _paused);
      _expectWhole(tester, line);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Russian: the date is shown', (tester) async {
      const locale = Locale('ru');
      final line = _pausedLine(locale);
      expect(line, startsWith('Не берёт запросы до '));
      await _pumpPhoneRow(tester, candidate: _paused, locale: locale);
      _expectWhole(tester, line);
      expect(tester.takeException(), isNull);
    });
  });
}
