import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/phantoms/data/repository/phantom_repository.dart';
import 'package:tentura/features/phantoms/ui/screen/joiner_review_screen.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../test/support/joiner_review_actions.dart';
import '../test/support/phone_surface.dart';
import '../test/support/remote_wire_harness.dart';

const _remove = 'PhantomLinkProposalRemoveMe';
Map<String, Map<String, dynamic>> _responses(int count, bool pending) => {
  'JoinerReview': {
    '__typename': 'query_root',
    'joinerReview': {
      '__typename': 'v2_JoinerReview',
      'acknowledged': false,
      'count': count,
      'owners': [
        {
          '__typename': 'v2_JoinerReviewOwner',
          'id': 'U000000000003',
          'title': 'Olga',
        },
        if (count == 2)
          {
            '__typename': 'v2_JoinerReviewOwner',
            'id': 'U000000000001',
            'title': 'Vera',
          },
      ],
      'pendingProposals': [
        if (pending)
          {
            '__typename': 'v2_JoinerReviewProposal',
            'id': 'LP000000000001',
            'ownerTitle': 'Ivan',
          },
      ],
    },
  },
  _remove: {'__typename': 'mutation_root', 'phantomLinkProposalRemoveMe': true},
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final language in ['en', 'ru']) {
    for (final input in ReviewInput.values) {
      for (final count in [1, 2]) {
        for (final pending in [false, true]) {
          testWidgets(
            'Removal explains the effect, preserves matches on Cancel and shows success after confirmation ($language, ${input.name}, owners: $count, pending: $pending)',
            (tester) async {
              final locale = Locale(language);
              final sent = <WireSent>[];
              await withRemoteWire(_responses(count, pending), sent, (
                remote,
              ) async {
                final repository = PhantomRepository(remote);
                final review = await repository.fetchJoinerReview();
                await tester.pumpWidget(
                  MaterialApp(
                    locale: locale,
                    localizationsDelegates: L10n.localizationsDelegates,
                    supportedLocales: L10n.supportedLocales,
                    theme: TenturaTheme.light(),
                    home: TenturaResponsiveScope(
                      child: JoinerReviewScreen(
                        review: review,
                        repository: repository,
                        onPendingChanged: (_) {},
                      ),
                    ),
                  ),
                );
                await tester.pumpAndSettle();
                final context = tester.element(find.byType(JoinerReviewScreen));
                expect(MediaQuery.sizeOf(context), kPhoneSurface);
                expect(Localizations.localeOf(context).languageCode, language);
                final l10n = L10n.of(context)!;
                final operations = sent.map((call) => call.operationName);
                for (final confirm in [false, true]) {
                  for (final title in [
                    'Olga',
                    if (count == 2) 'Vera',
                    if (pending) 'Ivan',
                  ]) {
                    expect(find.text(title).hitTestable(), findsOneWidget);
                  }
                  expect(
                    find.text(l10n.joinerReviewQuestion),
                    pending ? findsOneWidget : findsNothing,
                  );
                  await activateRemoval(tester, l10n, input);
                  expect(operations, [
                    'JoinerReview',
                  ], reason: 'Opening the prompt must not remove anyone');
                  expectRemovalExplanation(
                    tester,
                    l10n,
                    hasOwners: true,
                    hasPending: pending,
                  );
                  await decideRemoval(tester, input, confirm: confirm);
                  expect(operations, ['JoinerReview', if (confirm) _remove]);
                  if (confirm) {
                    expect(find.text(l10n.joinerReviewQuestion), findsNothing);
                    expectRemovalSuccess(tester, l10n);
                  }
                }
              }, useSeedAuth: true);
            },
          );
        }
      }
    }
  }
}
