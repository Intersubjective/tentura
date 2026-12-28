import 'dart:ui' show Locale, Size;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/entity/closure_member.dart';
import 'package:tentura/features/closure/domain/entity/closure_outcome.dart';
import 'package:tentura/features/closure/domain/entity/closure_role.dart';
import 'package:tentura/features/closure/domain/entity/closure_state.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';
import 'package:tentura/features/closure/ui/bloc/closure_author_cubit.dart';

import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/transparency_hint_expectations.dart';
import 'support/closure_transparency_harness.dart';

class _OneHelper extends Fake implements ClosureRepository {
  @override
  Future<ClosureState> fetchState(String beaconId) async => ClosureState(
    epoch: 1,
    status: 0,
    role: ClosureRole.author,
    members: const [ClosureMember(id: 'Uhelper000001', displayName: 'Ada')],
    outcomes: const {'Uhelper000001': ClosureOutcome.done},
    closesAt: DateTime.utc(2030, 1, 10),
  );
}

void main() {
  for (final locale in [const Locale('en'), const Locale('ru')]) {
    testWidgets('outcome privacy hint fits a 375 px phone ($locale)', (
      tester,
    ) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(375, 667);
      addTearDown(tester.view.reset);
      final cubit = ClosureAuthorCubit(
        ClosureCase(_OneHelper()),
        beaconId: closureRequestId,
      );
      addTearDown(cubit.close);
      await pumpClosureTransparencyPage(tester, cubit, locale: locale);
      final l10n = lookupL10n(locale);
      final hint = find.text(l10n.closureOutcomePrivacyHint);
      expect(hint, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(hint).didExceedMaxLines,
        isFalse,
      );
      for (final copy in retiredClosureCopy) {
        expect(find.text(copy), findsNothing);
      }
      expect(
        find.text(
          l10n.localeName == 'ru' ? 'Кто это видит' : 'Who can see this',
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
