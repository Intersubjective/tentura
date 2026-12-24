// Refs #1614: pinned invite setup tonal action keeps a 48 dp hit at 375×667 RU.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/capability/invite_seed_prompt_state.dart';
import 'package:tentura/domain/capability/prompt_state_value.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/domain/entity/prompt_projection.dart';
import 'package:tentura/features/updates/domain/use_case/invite_accepted_setup_case.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_receipt_card.dart';
import 'package:tentura/features/updates/ui/widget/invite_accepted_setup_sheet.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/activity_stream_row_fixtures.dart';
import '../../support/min_interactive_hit.dart';
import '../../support/phone_surface.dart';

final class _Setup extends Fake implements InviteAcceptedSetupPort {
  Profile profile = activityJoiner;

  @override
  Future<Profile> fetchProfile(String subjectId) async => profile;
}

Future<void> _pumpPinned(
  WidgetTester tester,
  _Setup setup,
) async {
  await usePhoneSurface(tester);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ru'),
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: TenturaResponsiveScope(
        child: Scaffold(
          body: SingleChildScrollView(
            child: InviteAcceptedReceiptCard(
              receipt: activityInviteReceipt(DateTime.utc(2030)).copyWith(
                presentationPayloadJson: '{"inviteOrigin":"new_account"}',
              ),
              setupCase: setup,
              activityOfferBoundedShell: true,
              promptProjection: PromptProjection.known(
                InviteSeedPromptState(
                  inviterUserId: 'Uinviter001',
                  inviteeUserId: activityJoiner.id,
                  state: PromptStateValue.pending,
                ),
              ),
              onTap: () {},
              onMarkSeen: () async {},
              onMarkUnseen: () {},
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
    'RU phone: pinned setup tonal opens the sheet from the top edge at 48 dp',
    (tester) async {
      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('overflowed')) return;
        previousOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = previousOnError);

      final setup = _Setup();
      await _pumpPinned(tester, setup);
      final l10n = lookupL10n(const Locale('ru'));
      final action = find.widgetWithText(
        FilledButton,
        l10n.activityPromptSetupAccess,
      );
      expect(action, findsOneWidget);
      expectMinSemanticsHit(tester, action);
      await tapNearTopEdge(tester, action);
      await tester.pumpAndSettle();
      expect(find.byType(InviteAcceptedSetupSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
