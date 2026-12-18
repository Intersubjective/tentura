import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_view/data/gql/_g/beacon_help_offer_accept.req.gql.dart';
import 'package:tentura/features/beacon_view/ui/screen/beacon_view_screen.dart';
import 'package:tentura/features/constellation/domain/entity/constellation_field_target_kind.dart';
import 'package:tentura/features/constellation/domain/use_case/constellation_field_hide_case.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_body.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_field_preview_people_rows.dart';
import 'package:tentura/features/forward/data/gql/_g/beacon_offer_help.req.gql.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/phantoms/ui/widget/person_notes_block.dart';
import 'package:tentura/features/phantoms/ui/widget/phantom_context_panel.dart';
import 'package:tentura/features/profile_view/domain/port/person_shared_context_port.dart';
import 'package:tentura/features/post_view/ui/screen/post_view_screen.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:web/web.dart' as web;

import '../test/features/constellation/ui/constellation_field_hidden_by_you_test.dart'
    show exerciseHiddenFieldRows, hiddenFieldRow, withHiddenField;
import '../test/features/constellation/constellation_preview_test.dart'
    show exercisePreviewControls, exercisePreviewFooter;
import '../test/features/phantoms/shared_map_placeholder_actions_test.dart'
    show exerciseHiddenSharedRows;
import '../test/support/field_sheet_checks.dart';
import '../test/support/phone_surface.dart';
import '../test/support/remote_wire_harness.dart';
import 'support/browser_history.dart';
import 'support/e2e_test_helpers.dart';

Future<void> _dispatch(
  WidgetTester tester,
  Offset point,
  Iterable<web.Event> Function(int, int) events,
) async {
  final view = web.document.querySelector('flutter-view')!;
  final bounds = view.getBoundingClientRect();
  final binding = tester.binding;
  final previous = binding.shouldPropagateDevicePointerEvents;
  binding.shouldPropagateDevicePointerEvents = true;
  try {
    for (final event in events(
      (point.dx + bounds.left).round(),
      (point.dy + bounds.top).round(),
    )) {
      view.dispatchEvent(event);
      await tester.pump();
    }
  } finally {
    binding.shouldPropagateDevicePointerEvents = previous;
  }
}

Future<void> _wheel(WidgetTester tester, Offset point, double delta) =>
    _dispatch(tester, point, (x, y) sync* {
      yield web.WheelEvent(
        'wheel',
        web.WheelEventInit(
          bubbles: true,
          cancelable: true,
          composed: true,
          clientX: x,
          clientY: y,
          deltaY: delta,
        ),
      );
    });

Future<void> Function(WidgetTester, Finder) _tap(String device) =>
    (tester, target) {
      if (device == 'touch') return _touch(tester, target);
      expect(target.hitTestable(), findsOneWidget);
      return _dispatch(tester, tester.getCenter(target), (x, y) sync* {
        for (final down in [true, false]) {
          yield web.PointerEvent(
            down ? 'pointerdown' : 'pointerup',
            web.PointerEventInit(
              bubbles: true,
              cancelable: true,
              composed: true,
              clientX: x,
              clientY: y,
              buttons: down ? 1 : 0,
              pointerId: 7,
              pointerType: device,
              isPrimary: true,
            ),
          );
        }
      });
    };

Future<void> _touch(WidgetTester tester, Finder target) async {
  expect(target.hitTestable(), findsOneWidget);
  final view = web.document.querySelector('flutter-view')!;
  final bounds = view.getBoundingClientRect();
  final point = tester.getCenter(target);
  final x = (point.dx + bounds.left).round();
  final y = (point.dy + bounds.top).round();
  final contacts = <(String, int, int)>[];
  final record = ((web.TouchEvent event) {
    final contact = event.changedTouches.item(0);
    if (event.isTrusted && contact != null) {
      contacts.add((
        event.type,
        contact.clientX.round(),
        contact.clientY.round(),
      ));
    }
  }).toJS;
  final binding = tester.binding as IntegrationTestWidgetsFlutterBinding;
  final previous = binding.shouldPropagateDevicePointerEvents;
  view
    ..addEventListener('touchstart', record, true.toJS)
    ..addEventListener('touchend', record, true.toJS);
  binding.shouldPropagateDevicePointerEvents = true;
  try {
    await binding
        .takeScreenshot('touch-sheet-control', {'x': x, 'y': y})
        .timeout(const Duration(seconds: 15));
    await tester.pump();
    expect(contacts, [('touchstart', x, y), ('touchend', x, y)]);
  } finally {
    view
      ..removeEventListener('touchstart', record, true.toJS)
      ..removeEventListener('touchend', record, true.toJS);
    binding.shouldPropagateDevicePointerEvents = previous;
  }
}

// Profile builds strip Flutter's diagnostic tree; keep browser failures readable.
class _BrowserFailureDetails extends FlutterErrorDetails {
  _BrowserFailureDetails(FlutterErrorDetails details)
    : super(exception: details.exception, stack: details.stack);

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '${exceptionAsString()}\n$stack';
}

@JS('eval')
external JSFunction _installSessionFixture(JSString source);

void _stubBrowserSession() {
  // The GraphQL fixture uses http.runWithClient. On web the cookie-session
  // endpoint deliberately bypasses package:http and calls window.fetch.
  final restore = _installSessionFixture(
    '''
(() => {
    const fetch = window.fetch;
    window.fetch = function(input, init) {
      if (new URL(input, location.href).pathname === '/api/v2/session/access-token') {
        return Promise.resolve(Response.json({
          subject: 'Uviewer000001', access_token: 'test-token', expires_in: 3600,
        }));
      }
      return fetch.call(this, input, init);
    };
    return () => { window.fetch = fetch; };
  })()'''
        .toJS,
  );
  void restoreSession() {
    restore.callAsFunction();
  }

  addTearDown(restoreSession);
}

Future<void> _openDetailAndReturn(
  WidgetTester tester, {
  required bool post,
  required Size window,
  required String locale,
  required String device,
}) async {
  await launchApp(app.main);
  final fixture = await bootstrapFixture(runId: uniqueRunId('field-preview'));
  await logout(tester);
  await loginAs(tester, fixture.authorEmail);
  final settings = GetIt.I<SettingsCubit>();
  final previous = settings.state.localePreference;
  addTearDown(() => GetIt.I<SettingsCubit>().setLocalePreference(previous));
  await settings.setLocalePreference(locale);
  // Published Requests accept at most 60 characters; the short suffix
  // leaves room for a title long enough to wrap on the compact preview.
  final title =
      '${locale == 'ru' ? 'Перенести тяжёлые коробки и мебель из дома' : 'Help carry heavy boxes from the old house'} '
      '${DateTime.now().microsecondsSinceEpoch % 1000000}';
  final id = post
      ? await createPublishedPost(
          body: title,
          recipientIds: [fixture.helperUserId],
        )
      : await createPublishedBeacon(title: title);
  await upsertConstellationAnchor(
    targetKind: 'PERSON',
    targetId: fixture.helperUserId,
    xUnits: -2,
    yUnits: 0,
  );

  if (post) {
    await upsertConstellationAnchor(
      targetKind: 'BEACON',
      targetId: id,
      xUnits: 2,
      yUnits: 0,
    );
  }

  // Cold boot after emulation. Start from Work so opening Field and then
  // detail records real browser history entries in this fresh app session.
  // Leave the browser state owned by Flutter, including its history serial.
  await goToPath(tester, kPathMyWork);
  await pumpUntil(tester, () => browserRoute().path == kPathMyWork);
  await tester.pumpWidget(const SizedBox.shrink());
  await pumpBounded(tester, frames: 8);
  addTearDown(tester.view.resetPhysicalSize);
  tester.view.physicalSize = window * tester.view.devicePixelRatio;
  final dispatcher = tester.binding.platformDispatcher
    ..defaultRouteNameTestValue = kPathMyWork;
  addTearDown(dispatcher.clearDefaultRouteNameTestValue);
  await launchApp(app.main);
  await openConstellation(tester);
  final body = find.byType(ConstellationBody);
  final context = tester.element(body);
  expect(MediaQuery.sizeOf(context), window);
  expect(Localizations.localeOf(context).languageCode, locale);
  final strings = L10n.of(context)!;
  final cubit = readConstellationCubit(tester);
  expect(cubit.viewerId, fixture.authorUserId);
  expect(
    post ? cubit.postById(id)?.rootExcerpt : cubit.requestById(id)?.title,
    title,
  );
  await setConstellationViewMode(tester, ConstellationViewMode.map);
  await tapConstellationControl(
    tester,
    find.byKey(TestIds.key(TestIds.constellationFitAll)),
  );

  final node = find.byKey(TestIds.key(TestIds.graphNode(id)));
  await pumpUntilVisible(tester, node.hitTestable(), label: 'live Field item');
  final fittedScale = cubit.graphController.cameraScale;
  await _wheel(tester, tester.getCenter(node), -90);
  await pumpSettleBounded(tester);
  expect(cubit.graphController.cameraScale, greaterThan(fittedScale));
  await _tap(device)(tester, node);
  final sheet = find.byKey(
    Key('constellation.${post ? 'post' : 'request'}_preview'),
  );
  Finder inPreview(Finder matching) =>
      find.descendant(of: sheet, matching: matching);
  await pumpUntilVisible(tester, sheet, label: 'selected item preview');
  await pumpSettleBounded(tester);
  expect(cubit.state.selectedRequestId, id);
  expect(inPreview(find.text(title)), findsOneWidget);
  final fieldUrl = browserRoute();
  expect(fieldUrl.path, kPathConstellation);
  final viewer = find.descendant(
    of: body,
    matching: find.byType(InteractiveViewer),
  );
  List<double> camera() => tester
      .widget<InteractiveViewer>(viewer)
      .transformationController!
      .value
      .storage
      .toList();
  final before = camera();

  final open = inPreview(
    find.text(post ? strings.constellationOpenPost : strings.openBeacon),
  );
  await _tap(device)(tester, open);
  final detail = find.byWidgetPredicate(
    (widget) => post
        ? widget is PostViewScreen && widget.id == id
        : widget is BeaconViewScreen && widget.id == id,
  );
  // Existing Post deep links also work through the Beacon detail alias.
  final detailPaths = {'$kPathBeaconView/$id', if (post) '$kPathPostView/$id'};
  await pumpUntil(
    tester,
    () => detailPaths.contains(browserRoute().path) && finderHasMatch(detail),
    label: 'real ${post ? 'Post' : 'Request'} detail $id',
  );
  expect(browserRoute().queryParameters, isNot(contains(kQueryBeaconViewTab)));
  expect(sheet.hitTestable(), findsNothing);

  await browserBack(tester);
  await pumpUntil(
    tester,
    () => browserRoute() == fieldUrl && !finderHasMatch(detail),
    label: 'browser Back to the Field',
  );
  await pumpSettleBounded(tester);
  expect(readConstellationCubit(tester).state.selectedRequestId, id);
  expect(inPreview(find.text(title)), findsOneWidget);
  expect(open.hitTestable(), findsOneWidget);
  expect(camera(), orderedEquals(before.map((value) => closeTo(value, 0.01))));
  // The returned preview is still the first stop, not the old action sheet.
  if (!post) {
    expect(
      inPreview(find.text(locale == 'ru' ? 'Не указано' : 'Unspecified')),
      findsNothing,
    );
  }
  expect(
    _previewAuthorAvatar(sheet, fixture.authorUserId).hitTestable(),
    findsOneWidget,
  );
}

Finder _previewAuthorAvatar(Finder sheet, String author) => find.descendant(
  of: sheet,
  matching: find.byElementPredicate((element) {
    final widget = element.widget;
    if (widget is! TenturaAvatar || widget.profile.id != author) return false;
    // These faces are shortcuts to the People rows, not the author control.
    var isPeopleRowFace = false;
    element.visitAncestorElements((ancestor) {
      isPeopleRowFace = ancestor.widget is ConstellationFieldPreviewAvatarRow;
      return !isPeopleRowFace;
    });
    return !isPeopleRowFace;
  }),
);

void _initializeBrowserTests() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    final view = binding.platformDispatcher.views.single;
    expect(
      view.physicalSize / view.devicePixelRatio,
      kPhoneSurface,
      reason: 'Sheet bounds require a real 375×667 browser viewport.',
    );
  });
  final report = reportTestException;
  reportTestException = (details, name) =>
      report(_BrowserFailureDetails(details), name);
}

Future<void> main() async {
  if (Uri.base.queryParameters.containsKey(_previewInspection)) {
    return _inspectReloadedPreview();
  }
  _initializeBrowserTests();
  for (final post in [true, false]) {
    final kind = post ? 'Post' : 'Request';
    for (final height in [167.0, 168.0, 169.0]) {
      testWidgets(
        '$kind body wheel respects the footer boundary at $height',
        (tester) => exercisePreviewFooter(
          tester,
          post: post,
          height: height,
          scroll: _wheel,
          tapAction: _tap('touch'),
        ),
      );
    }
    for (final device in ['mouse', 'touch']) {
      testWidgets(
        '$kind preview phone controls respond to $device at their existing bounds',
        (tester) => exercisePreviewControls(
          tester,
          post: post,
          tapAction: _tap(device),
        ),
      );
    }
  }
  _registerActionableFieldPreviews();
  group('Hidden Field sheets', () {
    setUp(_stubBrowserSession);
    for (final device in ['mouse', 'touch']) {
      for (final (row, label) in ['first', 'second'].indexed) {
        testWidgets(
          'Field filter opens and Show restores the $label row with $device',
          (tester) => exerciseHiddenFieldRows(
            tester,
            locale: const Locale('ru'),
            rowIndex: row,
            tapAction: _tap(device),
          ),
        );
        testWidgets(
          'Shared filter opens and Show again restores the $label row with $device',
          (tester) => exerciseHiddenSharedRows(
            tester,
            locale: const Locale('ru'),
            rowIndex: row,
            tapAction: _tap(device),
          ),
        );
      }
    }
    testWidgets(
      'wheeling near the end keeps Field rows visible while loading another page',
      (tester) async {
        await useFieldSheetPhone(tester);
        final nextPage = Completer<Map<String, dynamic>>();
        final firstPage = List.generate(25, hiddenFieldRow);
        await withHiddenField(
          tester,
          (request) async => request.variables['cursor'] == null
              ? {'fieldHiddenItems': firstPage}
              : nextPage.future,
          (sent) async {
            await tester.pumpAndSettle();
            final list = find.descendant(
              of: topBottomSheet,
              matching: find.byType(ListView),
            );
            final trailing = find.text('Post 24');
            final spinner = find.byType(TenturaCircularProgress);
            expect(find.text('Borrow a drill').hitTestable(), findsOneWidget);
            final cursor = firstPage.last['hiddenAt'];
            Iterable<WireSent> pages() =>
                sent.where((request) => request.variables['cursor'] != null);
            expect(pages(), isEmpty);
            final point = tester.getCenter(list);
            final position = tester
                .state<ScrollableState>(
                  find.descendant(
                    of: list,
                    matching: find.byType(Scrollable),
                  ),
                )
                .position;
            // Approach from outside the paging zone. Use small steps at the
            // boundary so a request at 100 px or 300 px cannot pass this check.
            for (var step = 0; step < 32; step++) {
              final endOfFirstPage = position.maxScrollExtent;
              final remaining = endOfFirstPage - position.pixels;
              expect(remaining, greaterThan(200));
              expect(pages(), isEmpty);
              final delta = (remaining - 220).clamp(8.0, 200.0);
              await _wheel(tester, point, delta);
              // Measure against the first page: once paging starts, the
              // trailing spinner itself changes the list's scroll extent.
              final remainingAfter =
                  (pages().isEmpty
                      ? position.maxScrollExtent
                      : endOfFirstPage) -
                  position.pixels;
              if (remainingAfter <= 200) {
                expect(remainingAfter, greaterThanOrEqualTo(192));
                expect(pages(), hasLength(1));
                break;
              }
              expect(
                pages(),
                isEmpty,
                reason: 'Still $remainingAfter px from the end',
              );
            }
            expect(pages(), hasLength(1));
            for (
              var step = 0;
              step < 16 && spinner.hitTestable().evaluate().isEmpty;
              step++
            ) {
              await _wheel(tester, point, 280);
            }
            expect(pages().single.variables, containsPair('cursor', cursor));
            expect(trailing.hitTestable(), findsOneWidget);
            expect(spinner.hitTestable(), findsOneWidget);
            expect(
              tester.getTopLeft(spinner).dy,
              greaterThan(tester.getBottomLeft(trailing).dy),
            );
            nextPage.complete({
              'fieldHiddenItems': [hiddenFieldRow(25)],
            });
            await tester.pumpAndSettle();
            await _wheel(tester, point, 280);
            expect(trailing.hitTestable(), findsOneWidget);
            expect(find.text('Post 25').hitTestable(), findsOneWidget);
            expect(spinner, findsNothing);
            expect(
              sheetPart('FieldHiddenItemsSheetFrame', topBottomSheet),
              findsOneWidget,
            );
          },
          locale: const Locale('ru'),
          tapEntry: _tap('mouse'),
        );
      },
    );
  });
}

// flutter drive selects an entry point, not individual test names.
Future<void> runActionableFieldPreviewBrowserTests() async {
  if (Uri.base.queryParameters.containsKey(_previewInspection)) {
    return _inspectReloadedPreview();
  }
  _initializeBrowserTests();
  _registerActionableFieldPreviews();
}

void _registerActionableFieldPreviews() {
  group('Browser Back from Field item detail', () {
    for (final (window, locale, device) in const [
      (Size(320, 568), 'ru', 'touch'),
      (Size(375, 667), 'ru', 'mouse'),
      (Size(1280, 800), 'en', 'mouse'),
    ]) {
      for (final post in [false, true]) {
        testWidgets(
          'returns to the same ${post ? 'anchored Post' : 'Request'} preview and camera '
          'after $device Open at ${window.width.toInt()} px in $locale',
          (tester) => _openDetailAndReturn(
            tester,
            post: post,
            window: window,
            locale: locale,
            device: device,
          ),
        );
      }
    }
  });
  group('Field preview actions after document reload', () {
    for (final (window, locale, device) in const [
      (Size(320, 568), 'ru', 'touch'),
      (Size(375, 667), 'ru', 'mouse'),
      (Size(1280, 800), 'en', 'mouse'),
    ]) {
      for (final post in [false, true]) {
        final kind = post ? 'Post' : 'Request';
        testWidgets(
          '$kind Open and author profile navigate after reload at '
          '${window.width.toInt()} px in $locale with $device',
          (tester) => _checkReloadedActions(
            tester,
            window: window,
            locale: locale,
            device: device,
            post: post,
          ),
          timeout: const Timeout(Duration(minutes: 4)),
        );
      }
    }
  });
}

// A separate drive entry point keeps this journey independent of preview tests.
Future<void> runSharedWorkBrowserTests() async {
  if (Uri.base.queryParameters.containsKey(_previewInspection)) {
    return _inspectReloadedPreview();
  }
  _initializeBrowserTests();
  for (final (window, locale, device) in const [
    (Size(320, 568), 'ru', 'touch'),
    (Size(375, 667), 'ru', 'touch'),
    (Size(1280, 800), 'en', 'mouse'),
  ]) {
    testWidgets(
      'After reload, Back restores shared work and person controls at $window in $locale with $device',
      (tester) => _checkReloadedActions(
        tester,
        window: window,
        locale: locale,
        device: device,
        post: false,
        personPanel: true,
      ),
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }
}

// A delivery alone is not shared work. Require the server to confirm the
// admission before taking the Request off the map via the viewer's Hide.
Future<String> _seedSharedWork(IntegrationFixture fixture, String id) async {
  final offer = await postGraphQlAsUser(
    email: fixture.helperEmail,
    restoreEmail: fixture.helperEmail,
    request: GBeaconOfferHelpReq((b) => b.vars.beaconId = id),
  );
  expect(offer['data'], containsPair('beaconOfferHelp', true));
  Future<bool> admitted() async =>
      (await GetIt.I<PersonSharedContextPort>().fetchSharedContexts(
        fixture.authorUserId,
      )).any((row) => row.beaconId == id);
  if (!await admitted()) {
    await postGraphQlAsUser(
      email: fixture.authorEmail,
      restoreEmail: fixture.helperEmail,
      request: GAcceptHelpOfferReq(
        (b) => b.vars
          ..beaconId = id
          ..offerUserId = fixture.helperUserId,
      ),
    );
  }
  expect(
    await admitted(),
    isTrue,
    reason: 'The QA Request must be shared, not merely forwarded',
  );
  await GetIt.I<ConstellationFieldHideCase>().hide(
    targetKind: ConstellationFieldTargetKind.request.wireValue,
    targetId: id,
  );
  return GetIt.I<PhantomRepositoryPort>().create(name: 'Orchard neighbour');
}

const _previewInspection = 'fieldPreviewInspection';
const _previewResult = 'fieldPreviewResult';
const _previewPointer = 'fieldPreviewPointer';

Future<void> _checkReloadedActions(
  WidgetTester tester, {
  required Size window,
  required String locale,
  required String device,
  required bool post,
  bool personPanel = false,
}) async {
  await launchApp(app.main);
  final fixture = await bootstrapFixture(
    runId: uniqueRunId('field-preview-guest'),
  );
  await logout(tester);
  await loginAs(tester, fixture.authorEmail);
  final title = locale == 'ru'
      ? 'Перенести тяжёлые коробки и мебель из старого дома'
      : 'Help carry heavy boxes and furniture from the old house';
  final id = post
      ? await createPublishedPost(
          body: title,
          recipientIds: [fixture.helperUserId],
        )
      : await createPublishedBeacon(title: title);
  if (!post) {
    final delivery = await deliverFieldRequest(
      requestId: id,
      recipientId: fixture.helperUserId,
      senderEmail: fixture.authorEmail,
    );
    expect(
      delivery['data'],
      containsPair(
        'beaconForward',
        containsPair('deliveredRecipientIds', [fixture.helperUserId]),
      ),
    );
  }
  await logout(tester);
  await loginAs(tester, fixture.helperEmail);
  final phantom = personPanel ? await _seedSharedWork(fixture, id) : null;
  final settings = GetIt.I<SettingsCubit>();
  final previous = settings.state.localePreference;
  addTearDown(() => settings.setLocalePreference(previous));
  await settings.setLocalePreference(locale);
  await tester.pumpWidget(const SizedBox.shrink());
  await pumpBounded(tester);

  final frame = web.HTMLIFrameElement()
    ..style.cssText =
        'position:fixed;top:0;left:0;border:0;z-index:1000;'
        'width:${window.width}px;height:${window.height}px'
    ..src = Uri.base
        .replace(
          queryParameters: {
            _previewInspection: jsonEncode({
              'id': id,
              'title': title,
              'post': post,
              'author': fixture.authorUserId,
              'viewer': fixture.helperUserId,
              'device': device,
              'phantom': ?phantom,
            }),
          },
          fragment: kPathConstellation,
        )
        .toString();
  web.document.body!.appendChild(frame);
  addTearDown(() {
    web.document.body!.removeChild(frame);
  });
  final child = frame.contentWindow!;
  String? read(String key) => child.getProperty<JSString?>(key.toJS)?.toDart;
  await pumpUntil(
    tester,
    () => read(_previewResult) == 'ready',
    timeout: const Duration(seconds: 45),
    label: 'Field preview document ready',
  );
  expect(child.innerWidth, window.width);
  expect(child.innerHeight, window.height);
  const marker = 'data-preview-before-reload';
  child.document.documentElement!.setAttribute(marker, '');
  child.location.reload();
  final binding = tester.binding as IntegrationTestWidgetsFlutterBinding;
  var sent = 0;
  const navigationDeadline = Duration(seconds: 100);
  final deadline = DateTime.now().add(navigationDeadline);
  String? report;
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (child.document.documentElement?.hasAttribute(marker) != false) continue;
    report = read(_previewResult);
    if (report != null && report != 'ready') break;
    final pending = read(_previewPointer);
    if (pending == null) continue;
    final pointer = jsonDecode(pending) as Map<String, dynamic>;
    if (pointer['step'] == sent) continue;
    sent = pointer['step'] as int;
    if (pointer['type'] == 'keyboard') {
      await binding
          .takeScreenshot('type-field-query', {'replacement': 'orchard'})
          .timeout(const Duration(seconds: 15));
      continue;
    }
    // The host Chrome viewport can be smaller than the reloaded document.
    // Pan the iframe, not its contents, to dispatch trusted input inside the
    // host while preserving the original child coordinates and dimensions.
    final x = pointer['x'] as num;
    final y = pointer['y'] as num;
    frame.style
      ..left =
          '${x < web.window.innerWidth ? 0 : web.window.innerWidth ~/ 2 - x}px'
      ..top =
          '${y < web.window.innerHeight ? 0 : web.window.innerHeight ~/ 2 - y}px';
    final bounds = frame.getBoundingClientRect();
    await binding
        .takeScreenshot('tap-reloaded-field-preview', {
          'device': device,
          'x': (bounds.left + x).round(),
          'y': (bounds.top + y).round(),
        })
        .timeout(const Duration(seconds: 15));
  }
  expect(
    report,
    isNot(anyOf(isNull, 'ready')),
    reason: 'Reloaded Field did not report a journey result',
  );
  final result = jsonDecode(report!) as Map<String, dynamic>;
  expect(result['error'], isNull, reason: 'Reloaded Field setup failed');
  expect(result['navigation'], 'reload');
  expect(result['width'], window.width);
  expect(result['height'], window.height);
  expect(result['locale'], locale);
  expect(result['viewer'], fixture.helperUserId);
  if (personPanel) {
    expect(result['restoredPerson'], fixture.authorUserId);
    expect(result['avatar'], '$kPathProfileView/${fixture.authorUserId}');
    expect(result['note'], 'orchard');
    expect(result['phantom'], phantom);
  }
  expect(
    result,
    allOf(
      containsPair(
        'detail',
        isIn({'$kPathBeaconView/$id', if (post) '$kPathPostView/$id'}),
      ),
      containsPair('profile', '$kPathProfileView/${fixture.authorUserId}'),
    ),
  );
}

Future<void> _inspectReloadedPreview() async {
  void publish(String key, Object value) =>
      web.window.setProperty(key.toJS, jsonEncode(value).toJS);
  final navigation =
      web.window.performance.getEntriesByType('navigation').toDart.single
          as web.PerformanceNavigationTiming;
  if (navigation.type != 'reload') {
    web.window.setProperty(_previewResult.toJS, 'ready'.toJS);
    return;
  }
  try {
    final data =
        jsonDecode(Uri.base.queryParameters[_previewInspection]!)
            as Map<String, dynamic>;
    final id = data['id'] as String;
    final author = data['author'] as String;
    final title = data['title'] as String;
    final post = data['post'] as bool;
    final device = data['device'] as String;
    final phantom = data['phantom'] as String?;
    final overflows = <String>[];
    if (phantom != null) {
      final report = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('overflowed')) {
          overflows.add(details.exceptionAsString());
        }
        report?.call(details);
      };
    }
    await app.main();
    final live = LiveWidgetController(WidgetsBinding.instance);
    Future<void> waitFor(String label, bool Function() ready) async {
      final deadline = DateTime.now().add(const Duration(seconds: 20));
      do {
        await live.pump(const Duration(milliseconds: 100));
        if (ready()) return;
      } while (DateTime.now().isBefore(deadline));
      throw StateError('Timed out waiting for $label at ${browserRoute()}');
    }

    final body = find.byType(ConstellationBody);
    ConstellationCubit? field() =>
        body.evaluate().firstOrNull?.read<ConstellationCubit>();
    await waitFor('live Field snapshot for $id', () {
      final cubit = field();
      if (phantom != null) {
        return cubit != null &&
            cubit.viewerId == data['viewer'] &&
            cubit.fieldPersonById(author) != null &&
            (cubit.shownField?.phantoms.any((p) => p.id == phantom) ?? false);
      }
      return cubit?.viewerId == data['viewer'] &&
          (post
                  ? cubit?.postById(id)?.rootExcerpt
                  : cubit?.requestById(id)?.title) ==
              title;
    });
    final context = live.element(body);
    final size = MediaQuery.sizeOf(context);
    final locale = Localizations.localeOf(context).languageCode;
    final strings = L10n.of(context)!;
    final viewerId = field()!.viewerId;
    field()!
      ..setViewMode(ConstellationViewMode.map)
      ..dismissFieldHoldHint();

    final fit = find.byKey(TestIds.key(TestIds.constellationFitAll));
    final node = find.byKey(TestIds.key(TestIds.graphNode(id)));
    final sheet = find.byKey(
      Key('constellation.${post ? 'post' : 'request'}_preview'),
    );
    Finder inside(Finder matching) =>
        find.descendant(of: sheet, matching: matching);
    Future<void> selectItem() async {
      await waitFor('Fit all control', () => finderHasMatch(fit.hitTestable()));
      await live.tap(fit);
      await waitFor(
        'tappable Field node $id',
        () => finderHasMatch(node.hitTestable()),
      );
      await live.tap(node);
      await waitFor(
        'preview for $title',
        () => finderHasMatch(inside(find.text(title))),
      );
      await live.pump(const Duration(milliseconds: 300));
    }

    var step = 0;
    Future<void> tapControl(Finder control, String label) async {
      if (control.hitTestable().evaluate().length != 1) {
        throw StateError(
          'Expected one reachable $label at the first preview stop',
        );
      }
      final view = web.document.querySelector('flutter-view')!;
      final bounds = view.getBoundingClientRect();
      final point = live.getCenter(control);
      final x = (bounds.left + point.dx).round();
      final y = (bounds.top + point.dy).round();
      final events = device == 'touch'
          ? ['touchstart', 'touchend']
          : ['pointerdown', 'pointerup'];
      final received = <String>[];
      final record = ((web.Event event) {
        if (!event.isTrusted) return;
        if (device == 'touch') {
          final contact = (event as web.TouchEvent).changedTouches.item(0);
          if (contact == null ||
              contact.clientX.round() != x ||
              contact.clientY.round() != y) {
            return;
          }
        } else {
          final pointer = event as web.PointerEvent;
          if (pointer.pointerType != 'mouse' ||
              pointer.clientX != x ||
              pointer.clientY != y) {
            return;
          }
        }
        received.add(event.type);
      }).toJS;
      for (final event in events) {
        view.addEventListener(event, record, true.toJS);
      }
      try {
        publish(_previewPointer, {'step': ++step, 'x': x, 'y': y});
        await waitFor(
          'trusted $device input on $label',
          () => listEquals(received, events),
        );
      } finally {
        for (final event in events) {
          view.removeEventListener(event, record, true.toJS);
        }
      }
    }

    if (phantom != null) {
      final result = await _exerciseSharedWork(
        live,
        field: () => field()!,
        author: author,
        phantom: phantom,
        id: id,
        title: title,
        strings: strings,
        waitFor: waitFor,
        tap: tapControl,
        typeNote: () =>
            publish(_previewPointer, {'step': ++step, 'type': 'keyboard'}),
      );
      if (overflows.isNotEmpty) throw StateError(overflows.join('\n'));
      publish(_previewResult, {
        'navigation': navigation.type,
        'width': size.width,
        'height': size.height,
        'locale': locale,
        'viewer': viewerId,
        ...result,
      });
      return;
    }
    await selectItem();
    final details = <String, Object>{};
    try {
      final avatar = _previewAuthorAvatar(sheet, author);
      await tapControl(avatar, 'author avatar');
      final profile = find.byWidgetPredicate(
        (widget) => widget is ProfileViewScreen && widget.id == author,
      );
      await waitFor(
        'the author profile $author',
        () =>
            browserRoute().path == '$kPathProfileView/$author' &&
            finderHasMatch(profile),
      );
      details['profile'] = browserRoute().path;
    } catch (error) {
      details['profile'] = '$error';
    }
    if (browserRoute().path != kPathConstellation) {
      web.window.history.back();
      await waitFor(
        'Field after profile Back',
        () => browserRoute().path == kPathConstellation && finderHasMatch(body),
      );
      if (!finderHasMatch(inside(find.text(title)))) await selectItem();
    }
    try {
      final open = inside(
        find.text(post ? strings.constellationOpenPost : strings.openBeacon),
      );
      await tapControl(open, 'Open');
      final detail = find.byWidgetPredicate(
        (widget) => post
            ? widget is PostViewScreen && widget.id == id
            : widget is BeaconViewScreen && widget.id == id,
      );
      final paths = {'$kPathBeaconView/$id', if (post) '$kPathPostView/$id'};
      await waitFor(
        'detail for $id',
        () => paths.contains(browserRoute().path) && finderHasMatch(detail),
      );
      if (browserRoute().queryParameters.containsKey(kQueryBeaconViewTab)) {
        throw StateError('Open forced a detail tab at ${browserRoute()}');
      }
      details['detail'] = browserRoute().path;
    } catch (error) {
      details['detail'] = '$error';
    }
    publish(_previewResult, {
      'navigation': navigation.type,
      'width': size.width,
      'height': size.height,
      'locale': locale,
      'viewer': viewerId,
      ...details,
    });
  } catch (error, stack) {
    publish(_previewResult, {'error': '$error\n$stack'});
  }
}

Future<Map<String, Object>> _exerciseSharedWork(
  LiveWidgetController live, {
  required ConstellationCubit Function() field,
  required String author,
  required String phantom,
  required String id,
  required String title,
  required L10n strings,
  required Future<void> Function(String, bool Function()) waitFor,
  required Future<void> Function(Finder, String) tap,
  required VoidCallback typeNote,
}) async {
  Finder control(String key) => find.byKey(TestIds.key(key));
  final panel = control(TestIds.graphPersonContextPanel);
  Finder inside(Finder target) => find.descendant(of: panel, matching: target);
  final row = inside(find.byKey(Key('constellation.person_items.row.$id')));
  final tabs = inside(find.byKey(const Key('constellation.person_items.tabs')));
  Future<void> press(Finder target, String label) async {
    await waitFor(label, () => target.evaluate().length == 1);
    await Scrollable.ensureVisible(live.element(target), alignment: 0.5);
    await live.pump(const Duration(milliseconds: 350));
    await waitFor(
      'reachable $label',
      () => finderHasMatch(target.hitTestable()),
    );
    await tap(target, label);
  }

  bool personOpen() =>
      finderHasMatch(panel) && field().state.selectedPersonId == author;
  Future<void> openPerson() async {
    if (!personOpen()) field().selectPerson(author);
    await waitFor('author panel', personOpen);
    await waitFor(
      'shared Request $title before authored tabs',
      () =>
          finderHasMatch(row) &&
          finderHasMatch(inside(find.text(title))) &&
          finderHasMatch(tabs) &&
          live.getBottomLeft(row).dy < live.getTopLeft(tabs).dy,
    );
  }

  await openPerson();
  if (field().requestById(id) != null || field().postById(id) != null) {
    throw StateError('The hidden Request must not have a Field preview');
  }
  await press(row, 'off-map shared Request');
  await waitFor(
    'full Request detail',
    () =>
        browserRoute().path == '$kPathBeaconView/$id' &&
        finderHasMatch(
          find.byWidgetPredicate((w) => w is BeaconViewScreen && w.id == id),
        ),
  );
  final detail = browserRoute().path;
  web.window.history.back();
  // Do not reselect the person here: Back itself must restore the panel.
  await waitFor(
    'same person and shared row after Back',
    () =>
        browserRoute().path == kPathConstellation &&
        personOpen() &&
        finderHasMatch(row),
  );
  final restored = field().state.selectedPersonId!;
  Future<String> profile(Finder target, String label) async {
    await press(target, label);
    await waitFor(
      'profile of $author from $label',
      () =>
          browserRoute().path == '$kPathProfileView/$author' &&
          finderHasMatch(
            find.byWidgetPredicate(
              (w) => w is ProfileViewScreen && w.id == author,
            ),
          ),
    );
    final route = browserRoute().path;
    web.window.history.back();
    await waitFor(
      'Field after profile',
      () =>
          browserRoute().path == kPathConstellation &&
          finderHasMatch(find.byType(ConstellationBody)),
    );
    await openPerson();
    return route;
  }

  final avatar = await profile(
    inside(
      find.byWidgetPredicate(
        (w) => w is TenturaAvatar && w.profile.id == author,
      ),
    ),
    'person avatar',
  );
  final view = await profile(
    control(TestIds.graphPersonContextViewProfile),
    'View profile',
  );
  final note = find.descendant(
    of: inside(find.byType(PersonNotesBlock)),
    matching: find.byType(EditableText),
  );
  await press(note, 'private note');
  await waitFor(
    'focused note',
    () => live.widget<EditableText>(note).focusNode.hasPrimaryFocus,
  );
  typeNote();
  await waitFor(
    'browser keyboard input in note',
    () => live.widget<EditableText>(note).controller.text == 'orchard',
  );
  final draft = live.widget<EditableText>(note).controller.text;
  await press(control(TestIds.constellationPinTarget), 'pin person');
  await waitFor(
    'person can now be unpinned',
    () => finderHasMatch(control(TestIds.constellationUnpinTarget)),
  );
  final trust = control(TestIds.graphPersonContextTrust);
  final trusted = live.widget<Switch>(trust).value;
  await press(trust, 'trust switch');
  if (trusted) {
    await waitFor(
      'trust removal confirmation',
      () => finderHasMatch(find.text(strings.removeFromMyField)),
    );
    await press(find.text(strings.buttonCancel), 'cancel trust removal');
    await waitFor(
      'trust retained after cancel',
      () =>
          !finderHasMatch(find.text(strings.removeFromMyField)) &&
          live.widget<Switch>(trust).value,
    );
  } else {
    await waitFor('trust enabled', () => live.widget<Switch>(trust).value);
  }
  await press(control(TestIds.graphPersonContextClose), 'close person');
  await waitFor('closed person panel', () => !finderHasMatch(panel));
  field().selectPhantom(phantom);
  final entry = find.byType(PhantomContextPanel);
  await press(
    find.descendant(
      of: entry,
      matching: find.text(strings.renameContactMenuItem),
    ),
    'rename private entry',
  );
  await waitFor(
    'private entry name editor',
    () => finderHasMatch(
      find.byWidgetPredicate(
        (w) => w is EditableText && w.controller.text == 'Orchard neighbour',
      ),
    ),
  );
  return {
    'detail': detail,
    'restoredPerson': restored,
    'profile': view,
    'avatar': avatar,
    'note': draft,
    'phantom': field().state.selectedPhantomId!,
  };
}
