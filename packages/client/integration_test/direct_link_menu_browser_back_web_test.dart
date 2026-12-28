import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:web/web.dart' as web;

import 'package:tentura/consts.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';

import 'support/e2e_test_helpers.dart';

const _document = 'direct-link-menu-document';
const _result = 'data-direct-link-menu-result';

enum _Surface { requests, post, people }

Future<void> main() async {
  // Drive from a separate tab so the test can report a cross-document Back
  // rather than being destroyed by it along with the app.
  final query = Uri.base.queryParameters;
  if (query.containsKey(_document)) {
    await app.main();
    final surface = _Surface.values.byName(query[_document]!);
    _snapshot = (() => _readScreen(surface, query['id']!).toJS).toJS;
    return;
  }

  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final (width, height, language, menu) in [
    (375, 667, 'ru', 'sheet'),
    (1440, 900, 'en', 'popup'),
  ]) {
    for (final surface in _Surface.values) {
      testWidgets(
        'Browser Back closes the ${surface.name} $menu without leaving its direct link',
        (tester) async {
          await launchApp(app.main);
          await logout(tester);
          final fixture = await bootstrapFixture(
            runId: uniqueRunId('direct-menu'),
          );
          await loginAs(tester, fixture.authorEmail);
          await GetIt.I<SettingsCubit>().setLocalePreference(language);

          final content = uniqueRequestTitle('Packing boxes');
          final id = switch (surface) {
            _Surface.requests => await createPublishedBeacon(title: content),
            _Surface.post => await createPublishedPost(
              body: content,
              recipientIds: [fixture.helperUserId],
            ),
            _Surface.people => fixture.helperUserId,
          };
          final path = switch (surface) {
            _Surface.requests => kPathMyWork,
            _Surface.post => '$kPathPostView/$id',
            _Surface.people => kPathHomePeopleAlias,
          };
          final link = Uri.base.replace(
            queryParameters: {_document: surface.name, 'id': id},
            fragment: path,
          );
          final root = web.document.documentElement!..removeAttribute(_result);
          await binding
              .takeScreenshot('direct-link-menu-tab', {
                'link': link.toString(),
                'width': width,
                'height': height,
                'language': language,
              })
              .timeout(const Duration(seconds: 80));
          final outcome =
              jsonDecode(root.getAttribute(_result)!) as Map<String, dynamic>;
          expect(outcome['setupError'], isNull, reason: '$outcome');
          expect(outcome['backError'], isNull, reason: '$outcome');
          final activeRoute = Uri.parse(
            Uri.parse(outcome['before'] as String).fragment,
          ).path;
          expect(
            activeRoute,
            isIn([path, if (surface == _Surface.people) kPathNetwork]),
          );
          expect(
            outcome['after'],
            outcome['before'],
            reason: 'Back must not leave the direct link',
          );
          expect(outcome['sameDocument'], isTrue);
          expect(outcome['menuOpen'], isFalse);
          expect(outcome['screenVisible'], isTrue);
        },
        timeout: const Timeout(Duration(minutes: 2)),
      );
    }
  }
}

@JS('window.directLinkMenuSnapshot')
external set _snapshot(JSFunction callback);

// Read live widget bounds from the inspection tab: Flutter's web semantics
// tree can merge the card and overflow into a single accessibility node.
// This probe never opens or closes the menu. Chrome performs both actions.
String _readScreen(_Surface surface, String id) {
  final trigger = switch (surface) {
    _Surface.requests => find.byWidgetPredicate(
      (widget) => widget is BeaconOverflowMenu && widget.beacon.id == id,
    ),
    _Surface.post => find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is PostViewScreen && widget.id == id,
      ),
      matching: find.widgetWithIcon(IconButton, Icons.more_vert),
    ),
    _Surface.people => find.byWidgetPredicate(
      (widget) => widget is PersonMenuButton && widget.personId == id,
    ),
  };
  final element = trigger.evaluate().firstOrNull;
  final box = element?.findRenderObject();
  if (element == null || box is! RenderBox || !box.hasSize) return '{}';
  final center = box.localToGlobal(box.size.center(Offset.zero));
  final l10n = L10n.of(element)!;
  final menuItem = switch (surface) {
    _Surface.requests => l10n.beaconCreateFromAction,
    _Surface.post => l10n.postMenuDetails,
    _Surface.people => l10n.peopleTagsAddToTag,
  };
  return jsonEncode({
    'trigger': [center.dx, center.dy],
    'locale': l10n.localeName,
    'menuOpen': find.text(menuItem).evaluate().isNotEmpty,
  });
}
