// The icon and color of a cover in a real browser: chosen with the keyboard,
// focus given back to the control that opened the sheet, and restored by the
// server when the draft's address is loaded again.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/post_create_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/test_ids.dart';

import '../test/support/cover_choices.dart';
import '../test/support/keyboard_focus.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';
import 'support/statement_browser_support.dart' show resizeViewport;

const _body = 'The lower hinge of the garden gate is broken.';

final _requestTitle = find.byKey(TestIds.key(TestIds.requestTitle));
final _requestBody = find.byKey(TestIds.key(TestIds.requestDescription));
final _postBody = find.byKey(PostCreateScreen.textFieldKey);
final _coverRow = find.byKey(const Key('BeaconCreate.CoverRow'));
final _opener = find.byKey(const Key('BeaconCover.SourceSymbol'));

BeaconCreateCubit _editor(WidgetTester tester, Finder field) =>
    tester.element(field).read<BeaconCreateCubit>();

/// Presses Tab until [reached], as somebody without a mouse would.
Future<void> _tabUntil(
  WidgetTester tester,
  bool Function() reached,
  String target,
) async {
  for (var stop = 0; stop < 40; stop++) {
    if (reached()) return;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await pumpBounded(tester, frames: 3);
  }
  fail('Tab never reaches $target');
}

Future<void> _pressSpace(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.space);
  await pumpSettleBounded(tester);
}

bool _offers(String name) => spokenButton({name}).evaluate().isNotEmpty;

/// The control that opens the choices; a Request keeps it in its cover panel.
Future<void> _showOpener(WidgetTester tester) async {
  if (_coverRow.evaluate().isNotEmpty) {
    await tester.ensureVisible(_coverRow);
    await tapAndSettle(tester, _coverRow);
  }
  await pumpUntilVisible(tester, _opener);
  await tester.ensureVisible(_opener);
  await pumpSettleBounded(tester);
}

Future<void> _expectRestored(WidgetTester tester) async {
  await _showOpener(tester);
  await tapAndSettle(tester, _opener);
  await pumpUntil(tester, () => _offers('Heart'), label: 'the cover choices');
  expect(chosenCover(tester), {'Heart', 'Green'});
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, path, field, write) in [
    (
      'a Request',
      kPathBeaconNew,
      _requestTitle,
      (WidgetTester tester) async {
        final title = uniqueRequestTitle('Covers');
        await tester.enterText(_requestTitle, title);
        await tester.enterText(_requestBody, _body);
        syncBeaconCreateDraftFields(tester, title: title, description: _body);
      },
    ),
    (
      'a Post',
      kPathPostNew,
      _postBody,
      (WidgetTester tester) async {
        await tester.enterText(_postBody, _body);
        syncPostCreateDraftContent(tester, body: _body);
      },
    ),
  ]) {
    testWidgets(
      'the cover of $name is chosen with the keyboard and survives a reload '
      'of the draft address',
      (tester) async {
        await launchApp(app.main);
        await resizeViewport(tester, const Size(375, 667));
        await pumpSettleBounded(tester);
        final fixture = await bootstrapFixture(runId: uniqueRunId('covers'));
        await loginAs(tester, fixture.authorEmail);
        await GetIt.I<SettingsCubit>().setLocalePreference(kLocalePreferenceEn);
        await pumpBounded(tester);
        await goToPath(tester, path);
        await pumpUntilVisible(tester, field);
        await write(tester);
        await tester.pump();

        await _showOpener(tester);
        Focus.of(
          tester.element(
            find.descendant(of: _opener, matching: find.byType(RichText)).first,
          ),
        ).requestFocus();
        await tester.pump();
        expect(ownsPrimaryFocus(_opener), isTrue);
        await _pressSpace(tester);
        await pumpUntil(
          tester,
          () => _offers('Heart'),
          label: 'the cover sheet offers named icons',
        );
        for (final choice in ['Heart', 'Green']) {
          await _tabUntil(
            tester,
            () => _offers(choice) && isAnnouncedFocused(tester, choice),
            choice,
          );
          await _pressSpace(tester);
          expect(isAnnouncedChosen(tester, choice), isTrue);
        }
        await _tabUntil(
          tester,
          () => _offers('Done') && isAnnouncedFocused(tester, 'Done'),
          'Done',
        );
        await _pressSpace(tester);
        expect(_offers('Heart'), isFalse, reason: 'Done closes the sheet');
        expect(ownsPrimaryFocus(_opener), isTrue);

        final cubit = _editor(tester, field);
        await pumpUntil(
          tester,
          () => cubit.state.draftId?.isNotEmpty ?? false,
          timeout: const Duration(seconds: 30),
          label: 'the draft is saved',
        );
        final draftId = cubit.state.draftId!;
        // Past the autosave delay of the last choice.
        await Future<void>.delayed(const Duration(seconds: 3));
        await tester.pump();

        // The suite's cold start: nothing of the old app is reused, and the
        // draft's address is the first route the new one reads.
        final address = '$path?$kQueryBeaconDraftId=$draftId';
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpBounded(tester, frames: 8);
        web.window.history.replaceState(null, '', address);
        final dispatcher = tester.binding.platformDispatcher
          ..defaultRouteNameTestValue = address;
        addTearDown(dispatcher.clearDefaultRouteNameTestValue);
        await launchApp(app.main);
        await pumpUntilVisible(tester, field);
        await pumpUntil(
          tester,
          () {
            final state = _editor(tester, field).state;
            return state.draftId == draftId && !state.isLoading;
          },
          timeout: const Duration(seconds: 30),
          label: 'the draft is loaded again',
        );
        expect(
          browserRoute().queryParameters[kQueryBeaconDraftId],
          draftId,
        );
        await _expectRestored(tester);

        await deleteBeaconById(draftId);
      },
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
