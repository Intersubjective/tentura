import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/exception/generic_exception.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/profile/ui/widget/profile_identity_header.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/browser_graphql_transport_probe.dart';
import 'support/e2e_test_helpers.dart';

web.Element? _focusedElement() {
  var element = web.document.activeElement;
  var nested = element?.shadowRoot?.activeElement;
  while (nested != null) {
    element = nested;
    nested = element.shadowRoot?.activeElement;
  }
  return element;
}

void _pressEnter(web.Element input) {
  input.dispatchEvent(
    web.KeyboardEvent(
      'keydown',
      web.KeyboardEventInit(
        key: 'Enter',
        code: 'Enter',
        keyCode: 13,
        bubbles: true,
        cancelable: true,
        composed: true,
      ),
    ),
  );
  input.dispatchEvent(
    web.KeyboardEvent(
      'keyup',
      web.KeyboardEventInit(
        key: 'Enter',
        code: 'Enter',
        keyCode: 13,
        bubbles: true,
        composed: true,
      ),
    ),
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Enter submits a contact rename and retries a rejected save', (
    tester,
  ) async {
    await launchApp(app.main);
    final fixture = await bootstrapFixture(runId: uniqueRunId('rename-enter'));
    await logout(tester);
    await loginAs(tester, fixture.authorEmail);
    await goToPath(tester, kPathPeople);
    await tapAndSettle(
      tester,
      find
          .byWidgetPredicate(
            (widget) =>
                widget is NetworkPersonCard &&
                widget.profile.id == fixture.helperUserId,
            description: 'the known person in People',
          )
          .first,
    );

    // Before scrolling, the name is in the identity header, not the top bar.
    final profile = find.byType(ProfileViewScreen);
    final identity = find.descendant(
      of: profile,
      matching: find.byType(ProfileIdentityHeader),
    );
    await pumpUntilVisible(tester, identity);
    final copy = L10n.of(tester.element(identity))!;
    final profileBar = find.descendant(
      of: profile,
      matching: find.byType(TenturaTopBar),
    );
    await tapAndSettle(
      tester,
      find.descendant(of: profileBar, matching: find.byIcon(Icons.more_vert)),
    );
    await tapAndSettle(tester, find.text(copy.renameContactMenuItem));

    final dialog = find.byType(AlertDialog);
    final field = find.descendant(of: dialog, matching: find.byType(TextField));
    await tapAndSettle(tester, field);
    await pumpUntil(
      tester,
      () => _focusedElement()?.localName == 'input',
      label: 'browser focus on the single-line contact name',
    );
    final input = _focusedElement()! as web.HTMLInputElement;
    const updatedName = 'Alex from the workshop';
    input.value = updatedName;
    input.dispatchEvent(web.Event('input', web.EventInit(bubbles: true)));
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, updatedName);

    final transport = BrowserGraphqlTransportProbe()..install();
    addTearDown(transport.dispose);
    List<Map<String, dynamic>> writes() => transport.entries
        .where((entry) => entry['operation'] == 'ContactSet')
        .toList();

    transport.goOffline();
    _pressEnter(input);
    await pumpUntil(
      tester,
      () => writes().any((entry) => entry['failed'] == true),
      label: 'Enter sends the rename to GraphQL',
    );
    await pumpSettleBounded(tester);
    expect(find.text(copy.renameContactTitle), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, updatedName);
    final inlineError = find
        .descendant(
          of: dialog,
          matching: find.text(
            const ConnectionUplinkException().toL10n(copy.localeName),
            findRichText: true,
          ),
        )
        .evaluate()
        .isNotEmpty;

    transport.restoreNetwork();
    await tapAndSettle(tester, field);
    _pressEnter(_focusedElement()!);
    await pumpUntilVisible(
      tester,
      find.descendant(of: identity, matching: find.text(updatedName)),
      label: 'the renamed contact on the profile after retrying with Enter',
    );
    await pumpUntil(
      tester,
      () => find.text(copy.renameContactTitle).evaluate().isEmpty,
      label: 'the rename dialog finishes closing',
    );
    expect(writes(), hasLength(2));
    expect(
      writes().map((entry) => entry['variables']),
      everyElement({
        'subjectUserId': fixture.helperUserId,
        'contactName': updatedName,
      }),
    );
    expect(
      inlineError,
      isTrue,
      reason: 'The failed save is explained inside the open rename dialog.',
    );
  });
}
