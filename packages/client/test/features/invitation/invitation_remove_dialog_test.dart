@Tags(['repo-files'])
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/l10n/l10n_en.dart';

import '../../support/confirm_flow.dart';
import '../friends/people_without_accounts_test.dart';

// Distinct strings catch both hard-coded EN/RU copy and use of generic
// Remove/Cancel getters that happen to match a shipped translation.
class _InviteCopy extends L10nEn {
  @override
  String get confirmInvitationRemovalTitle => 'Disable this link?';

  @override
  String get confirmInvitationRemovalBody => 'The recipient cannot use it.';

  @override
  String get buttonRemoveInvite => 'Revoke';

  @override
  String get buttonKeepInvite => 'Keep active';
}

class _InviteCopyDelegate extends LocalizationsDelegate<L10n> {
  const _InviteCopyDelegate(this.copy);

  final L10n copy;

  @override
  bool isSupported(Locale locale) => locale.languageCode == 'en';

  @override
  Future<L10n> load(Locale locale) => SynchronousFuture(copy);

  @override
  bool shouldReload(_InviteCopyDelegate old) => copy != old.copy;
}

void main() {
  for (final (language, override) in [
    ('en', false),
    ('ru', false),
    ('en', true),
  ]) {
    final variant = override ? 'updated translations' : language;
    testWidgets(
      'pending invite offers Keep before destructive Remove ($variant)',
      (tester) async {
        final locale = Locale(language);
        final l10n = override ? _InviteCopy() : lookupL10n(locale);
        final title = l10n.confirmInvitationRemovalTitle;
        final body = l10n.confirmInvitationRemovalBody;
        final remove = l10n.buttonRemoveInvite;
        final keep = l10n.buttonKeepInvite;
        await withRemovablePendingInvite(
          tester,
          locale: locale,
          localizationsOverride: override ? _InviteCopyDelegate(l10n) : null,
          exercise: (name, id, sent) async {
            final row = find
                .ancestor(of: name, matching: find.byType(ListTile))
                .first;
            final delete = find.descendant(
              of: row,
              matching: find.byTooltip(l10n.buttonDelete),
            );
            final writes = sent.where(
              (call) => call.operationName == 'InvitationDeleteById',
            );
            final cancel = find.text(keep);
            final confirm = find.text(remove);
            await tapAndSettle(tester, delete);
            expect(find.text(title), findsOneWidget);
            expect(find.text(body), findsOneWidget);
            expect(confirm, findsOneWidget);
            expect(cancel, findsOneWidget);
            // Keep the original EN/RU wording regression independent of
            // how the prompt uses a changed translation.
            if (!override) {
              expect(
                (title, body, remove, keep),
                switch (language) {
                  'ru' => (
                    'Удалить приглашение?',
                    'Ссылка перестанет работать.',
                    'Удалить',
                    'Оставить приглашение',
                  ),
                  _ => (
                    'Remove this invite?',
                    'The link will stop working.',
                    'Remove',
                    'Keep invite',
                  ),
                },
              );
            }
            final confirmLast = confirmFollowsCancel(tester, cancel, confirm);
            final sharedDialog = find
                .byType(TenturaConfirmDialog)
                .evaluate()
                .length;
            final style = captureDestructiveColors(tester, remove);
            final keepColor = DefaultTextStyle.of(
              tester.element(cancel),
            ).style.color;
            expect(keepColor, isNot(tester.element(cancel).tt.danger));
            expect(tester.takeException(), isNull);

            await tapAndSettle(tester, cancel);
            expect(writes, isEmpty);
            expect(name, findsOneWidget);
            expect(find.text(title), findsNothing);

            await tapAndSettle(tester, delete);
            await tapAndSettle(tester, confirm);
            for (var i = 0; i < 50 && name.evaluate().isNotEmpty; i++) {
              await tester.pump(const Duration(milliseconds: 20));
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
            expect(writes.map((call) => call.variables), [
              {'id': id},
            ]);
            expect(name, findsNothing);
            expect(find.text(title), findsNothing);
            expect(
              style.actual,
              style.expected,
              reason: 'Remove must be filled with the error colors',
            );
            expect(confirmLast, isTrue);
            expect(sharedDialog, 1);
          },
        );
      },
    );
  }
}
