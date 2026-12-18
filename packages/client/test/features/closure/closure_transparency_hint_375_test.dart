import 'dart:ui' show Locale, Offset, SemanticsAction, Size;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show TextSelection;
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/entity/closure_member.dart';
import 'package:tentura/features/closure/domain/entity/closure_outcome.dart';
import 'package:tentura/features/closure/domain/entity/closure_role.dart';
import 'package:tentura/features/closure/domain/entity/closure_state.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';
import 'package:tentura/features/closure/ui/bloc/closure_author_cubit.dart';

import '../../support/transparency_hint_expectations.dart';
import 'support/closure_transparency_harness.dart';

class _OneHelper extends Fake implements ClosureRepository {
  _OneHelper({this.outcome});

  final ClosureOutcome? outcome;

  @override
  Future<ClosureState> fetchState(String beaconId) async => ClosureState(
    epoch: 1,
    status: 0,
    role: ClosureRole.author,
    members: const [ClosureMember(id: 'Uhelper000001', displayName: 'Ada')],
    outcomes: {if (outcome != null) 'Uhelper000001': outcome!},
    closesAt: DateTime.utc(2030, 1, 10),
  );
}

void main() {
  testWidgets(
    'confirmation attribution labels fit and have 48 px targets at 375 px',
    (tester) async {
      const surface = Size(375, 812);
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = surface;
      addTearDown(tester.view.reset);
      final cubit = ClosureAuthorCubit(
        ClosureCase(_OneHelper(outcome: ClosureOutcome.done)),
        beaconId: closureRequestId,
      );
      addTearDown(cubit.close);
      await pumpClosureTransparencyPage(tester, cubit);
      expectClosureOptionSelected(tester, find.text('Done'), selected: true);
      expect(tester.takeException(), isNull);

      final first = find.text(showMyNameCopy);
      expect(first, findsOneWidget);
      await tester.ensureVisible(first);
      await tester.pumpAndSettle();
      for (final copy in confirmationAttributionOptions) {
        final label = find.text(copy);
        expect(label.hitTestable(), findsOneWidget);
        final paragraph = tester.renderObject<RenderParagraph>(label);
        expect(paragraph.didExceedMaxLines, isFalse, reason: copy);
        final viewport = (Offset.zero & surface).intersect(
          tester.getRect(label),
        );
        // Check the actual laid-out glyph boxes as well as maxLines: clip or
        // fade overflow can hide part of a label without throwing an error.
        for (var i = 0; i < copy.length; i++) {
          if (copy[i] == ' ') continue;
          final glyphs = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: i, extentOffset: i + 1),
          );
          expect(glyphs, isNotEmpty, reason: 'Missing character $i of $copy');
          for (final glyph in glyphs) {
            final topLeft = paragraph.localToGlobal(glyph.toRect().topLeft);
            final bottomRight = paragraph.localToGlobal(
              glyph.toRect().bottomRight,
            );
            expect(
              viewport.inflate(0.5).contains(topLeft),
              isTrue,
              reason: copy,
            );
            expect(
              viewport.inflate(0.5).contains(bottomRight),
              isTrue,
              reason: copy,
            );
          }
        }

        final target = tester.getSemantics(label);
        expect(
          target.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
        expect(target.rect.height, greaterThanOrEqualTo(48), reason: copy);
        expect(target.rect.width, greaterThanOrEqualTo(48), reason: copy);
      }
      expect(tester.takeException(), isNull);
    },
  );

  for (final language in ['en', 'ru']) {
    testWidgets(
      'confirmation visibility disclosure fits at 375 px ($language)',
      (tester) async {
        useDisclosurePhoneSurface(tester);
        final cubit = ClosureAuthorCubit(
          ClosureCase(_OneHelper()),
          beaconId: closureRequestId,
        );
        addTearDown(cubit.close);
        await pumpClosureTransparencyPage(
          tester,
          cubit,
          locale: Locale(language),
        );
        expect(find.text('Ada'), findsOneWidget);
        await expectVisibilityDisclosureFits(
          tester,
          english: confirmationVisibilityCopy,
          language: language,
        );
      },
    );
  }
}
