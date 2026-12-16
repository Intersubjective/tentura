import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/features/closure/data/repository/closure_repository.dart';
import 'package:tentura/features/closure/domain/entity/closure_member.dart';
import 'package:tentura/features/closure/domain/entity/closure_role.dart';
import 'package:tentura/features/closure/domain/entity/closure_state.dart';
import 'package:tentura/features/closure/domain/use_case/closure_case.dart';
import 'package:tentura/features/closure/ui/bloc/closure_author_cubit.dart';

import '../../support/transparency_hint_expectations.dart';
import 'support/closure_transparency_harness.dart';

class _OneHelper extends Fake implements ClosureRepository {
  @override
  Future<ClosureState> fetchState(String beaconId) async => ClosureState(
    epoch: 1,
    status: 0,
    role: ClosureRole.author,
    members: const [ClosureMember(id: 'Uhelper000001', displayName: 'Ada')],
    outcomes: const {},
    closesAt: DateTime.utc(2030, 1, 10),
  );
}

void main() {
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
