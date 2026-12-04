import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/attention/attention_case.dart';
import 'package:tentura/features/beacon_view/ui/widget/unified_forward_row.dart';
import 'package:tentura/features/inbox/ui/bloc/activity_offers_cubit.dart';
import 'package:tentura/features/inbox/ui/widget/activity_stream_view.dart';
import 'package:tentura/features/inbox/ui/widget/linked_person_forward_card.dart';
import 'package:tentura/features/inbox/ui/widget/request_attention_card.dart';
import 'package:tentura/features/phantoms/domain/port/phantom_repository_port.dart';
import 'package:tentura/features/profile/domain/port/profile_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/updates/ui/bloc/updates_feed_cubit.dart';
import 'package:tentura/main.dart' as app;
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:web/web.dart' as web;

import 'support/e2e_test_helpers.dart';

const _phone = Size(375, 667);

const _inspectionTab = 'forward-offer-inspection';
const _snapshotHook = 'forwardOfferSnapshot';
const _openForwardsHook = 'openForwardOfferPeople';
const _reloadMarker = 'data-before-forward-offer-reload';

Future<void> main() async {
  final inspectionLanguage = Uri.base.queryParameters[_inspectionTab];
  if (inspectionLanguage != null) {
    await _launchInspectionTab(lookupL10n(Locale(inspectionLanguage)));
    return;
  }

  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final language in ['en', 'ru']) {
    testWidgets(
      'Yes sends the Request from the $language phone prompt',
      (tester) async {
        await launchApp(app.main);
        await _exerciseOffer(tester, language, sendLater: false);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets(
      'Not now saves the Request from the $language phone prompt for People',
      (tester) async {
        await launchApp(app.main);
        final recipient = await _exerciseOffer(
          tester,
          language,
          sendLater: true,
        );

        expect(
          recipient,
          'Viewer2',
          reason: 'People identifies the linked recipient of the saved forward',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}

Future<String?> _exerciseOffer(
  WidgetTester tester,
  String language, {
  required bool sendLater,
}) async {
  final accounts = await bootstrapFixture(runId: uniqueRunId('linked-forward'));
  await logout(tester);
  await loginAs(tester, accounts.helperEmail);
  await _rename(accounts.helperUserId, 'Viewer2');
  await logout(tester);
  await loginAs(tester, accounts.authorEmail);
  await _rename(accounts.authorUserId, 'Off');
  await GetIt.I<SettingsCubit>().setLocalePreference(language);
  final l10n = lookupL10n(Locale(language));

  const title = 'Fix the bike';
  final request = await createPublishedBeacon(title: title);
  final phantoms = GetIt.I<PhantomRepositoryPort>();
  final unrelated = await bootstrapFixture(
    runId: uniqueRunId('linked-without-forward'),
    authorEmail: accounts.authorEmail,
  );
  final empty = await phantoms.create(name: 'Cycle mechanic');
  await phantoms.link(phantomId: empty, userId: unrelated.helperUserId);
  await _loadActivity(tester);
  expect(
    find.byType(LinkedPersonForwardCard),
    findsNothing,
    reason: 'Linking a placeholder without a pending forward shows no prompt',
  );

  final placeholder = await phantoms.create(name: 'Neighbour');
  await phantoms.forwardRequest(phantomId: placeholder, beaconId: request);
  await goToPath(tester, kPathConstellation);
  await phantoms.link(phantomId: placeholder, userId: accounts.helperUserId);

  await goToPath(tester, kPathInbox);
  final prompt = find.text(
    language == 'en'
        ? 'Forward «$title» to Viewer2 now?'
        : 'Переслать «$title» для Viewer2 сейчас?',
  );
  final notNow = find.text(language == 'en' ? 'Not now' : 'Не сейчас');
  final yes = find.text(language == 'en' ? 'Yes' : 'Да');
  await pumpUntilVisible(tester, prompt);
  final viewport = MediaQuery.sizeOf(tester.element(prompt));
  expect(
    viewport,
    _phone,
    reason: 'Chrome uses a 375x806 outer window for a 375x667 app viewport',
  );
  final screen = Offset.zero & viewport;
  for (final part in [prompt, notNow, yes]) {
    expect(part.hitTestable(), findsOneWidget);
    final bounds = tester.getRect(part);
    expect(bounds.intersect(screen), bounds);
    expect(
      tester.renderObject<RenderParagraph>(part).didExceedMaxLines,
      isFalse,
    );
  }
  expect(tester.takeException(), isNull);

  await tester.tap((sendLater ? notNow : yes).hitTestable());
  await pumpUntil(
    tester,
    () => prompt.evaluate().isEmpty,
    label: 'the answered prompt leaves Activity',
  );
  await _expectAfterDocumentReload(language, request, saved: sendLater);

  final inboxCard = find.bySemanticsIdentifier(TestIds.activityOffer(request));
  String? savedRecipient;
  if (sendLater) {
    await logout(tester);
    await loginAs(tester, accounts.helperEmail);
    await _continueMapReview(tester);
    await _loadActivity(tester);
    expect(inboxCard, findsNothing, reason: 'Saving sends no forward');

    await logout(tester);
    await loginAs(tester, accounts.authorEmail);
    await GetIt.I<SettingsCubit>().setLocalePreference(language);
    await _loadActivity(tester);
    expect(
      prompt,
      findsNothing,
      reason: 'The saved prompt stays gone after signing back in',
    );

    await _openForwards(tester, title, l10n);
    await pumpUntilVisible(tester, find.text(l10n.placeholderForwardOffered));
    savedRecipient = _readyRecipient(l10n);
    final send = find.text(l10n.linkedPersonForwardNow);
    expect(send, findsOneWidget);
    await tapAndSettle(tester, send);
  }
  await _openForwards(tester, title, l10n);
  await pumpUntilVisible(tester, find.byType(UnifiedForwardRow));
  expect(find.text(l10n.placeholderForwardOffered), findsNothing);
  expect(find.text(l10n.linkedPersonForwardNow), findsNothing);
  await _loadActivity(tester);
  expect(
    prompt,
    findsNothing,
    reason: 'A new Activity fetch after delivery has no prompt',
  );

  await logout(tester);
  await loginAs(tester, accounts.helperEmail);
  if (!sendLater) await _continueMapReview(tester);
  await _loadActivity(tester);
  await pumpUntilVisible(tester, inboxCard);
  final offer = tester.widget<RequestAttentionCard>(
    find.descendant(of: inboxCard, matching: find.byType(RequestAttentionCard)),
  );
  expect(offer.beacon.id, request);
  expect(
    offer.provenance.senders.map((sender) => sender.id),
    contains(accounts.authorUserId),
  );
  return savedRecipient;
}

Future<void> _continueMapReview(WidgetTester tester) => tapAndSettle(
  tester,
  find.textContaining(RegExp(r'^(Continue|Продолжить)$')),
);

Future<void> _rename(String id, String name) async {
  final profiles = GetIt.I<ProfileRepositoryPort>();
  await profiles.update(await profiles.fetchById(id), displayName: name);
}

Future<void> _loadActivity(WidgetTester tester) async {
  await goToPath(tester, kPathInbox);
  await pumpUntilVisible(tester, find.byType(ActivityStreamView));
  final activity = tester.element(find.byType(ActivityStreamView));
  final stream = activity.read<UpdatesFeedCubit>();
  final offers = activity.read<ActivityOffersCubit>();
  await GetIt.I<AttentionCase>().refresh();
  await offers.loadFirst();
  await pumpUntil(
    tester,
    () => offers.state.firstLoadDone && stream.state.firstLoadDone,
    label: 'Activity finishes loading prompts and incoming forwards',
  );
  expect(offers.state.pageLoadError, isNull);
  expect(stream.state.refreshError, isNull);
  await tester.pump();
}

Future<void> _openForwards(WidgetTester tester, String title, L10n l10n) async {
  await openRequestFromMyWork(tester, requestTitle: title);
  await tapAndSettle(tester, find.byKey(TestIds.key(TestIds.beaconTabPeople)));
  await tapAndSettle(tester, _forwardsLabel(l10n));
}

Finder _forwardsLabel(L10n l10n) => find.textContaining(
  RegExp(
    '^${RegExp.escape(l10n.labelForwards)}'
    r'(?: \(\d+\))?$',
  ),
);

String? _readyRecipient(L10n l10n) {
  final ready = find.text(l10n.placeholderForwardOffered);
  if (ready.evaluate().isEmpty) return null;
  final label = ready.evaluate().single.findAncestorWidgetOfExactType<Column>();
  final name = find.descendant(
    of: find.byWidgetPredicate((widget) => identical(widget, label)),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Text &&
          widget.data != null &&
          widget.data != l10n.placeholderForwardOffered,
    ),
  );
  return (name.evaluate().single.widget as Text).data;
}

Future<void> _launchInspectionTab(L10n l10n) async {
  await app.main();
  final binding = WidgetsBinding.instance..ensureSemantics();
  final controller = LiveWidgetController(binding);
  globalContext[_snapshotHook] = (() {
    final activity = find.byType(ActivityStreamView).evaluate().firstOrNull;
    final stream = activity?.read<UpdatesFeedCubit>().state;
    final offers = activity?.read<ActivityOffersCubit>().state;
    final view = binding.platformDispatcher.views.single;
    final size = view.physicalSize / view.devicePixelRatio;
    return jsonEncode({
      'activityReady':
          stream?.firstLoadDone == true &&
          offers?.firstLoadDone == true &&
          stream?.refreshError == null &&
          offers?.pageLoadError == null,
      'prompt': find.byType(LinkedPersonForwardCard).evaluate().isNotEmpty,
      'width': size.width,
      'height': size.height,
      'forwardsVisible': _forwardsLabel(l10n).evaluate().isNotEmpty,
      'readyRecipient': _readyRecipient(l10n),
      'forwardNow': find
          .text(l10n.linkedPersonForwardNow)
          .evaluate()
          .isNotEmpty,
      'deliveredRow': find.byType(UnifiedForwardRow).evaluate().isNotEmpty,
    }).toJS;
  }).toJS;
  globalContext[_openForwardsHook] = (() {
    Future<void> open() async {
      final label = _forwardsLabel(l10n);
      await controller.ensureVisible(label);
      await controller.tap(label);
    }

    return open().then<JSAny?>((_) => null).toJS;
  }).toJS;
}

Future<void> _expectAfterDocumentReload(
  String language,
  String request, {
  required bool saved,
}) async {
  // Reload a second tab so the test driver's document stays connected.
  final location = Uri.parse(web.window.location.href).replace(
    queryParameters: {_inspectionTab: language},
    fragment: kPathInbox,
  );
  final tab = web.window.open(location.toString(), '_blank');
  if (tab == null) fail('Chrome could not open the Activity inspection tab');
  void closeInspectionTab() => tab.close();
  addTearDown(closeInspectionTab);

  Map<String, Object?> snapshot() {
    final hook = tab.getProperty<JSFunction?>(_snapshotHook.toJS);
    final raw = hook?.callAsFunction() as JSString?;
    return raw == null ? {} : jsonDecode(raw.toDart) as Map<String, Object?>;
  }

  Future<void> waitFor(String label, bool Function() condition) async {
    final deadline = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(deadline)) {
      if (condition()) return;
      tab.focus();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw TimeoutException(
      'Waiting for $label at ${tab.location.hash}: ${snapshot()}',
    );
  }

  await waitFor(
    'Activity to load before reload',
    () => snapshot()['activityReady'] == true,
  );
  tab.document.documentElement!.setAttribute(_reloadMarker, '');
  tab.location.reload();
  await waitFor(
    'Activity to load in the reloaded document',
    () =>
        tab.document.documentElement?.hasAttribute(_reloadMarker) == false &&
        snapshot()['activityReady'] == true,
  );
  final activity = snapshot();
  expect(
    Size(
      (activity['width']! as num).toDouble(),
      (activity['height']! as num).toDouble(),
    ),
    _phone,
  );
  expect(activity['prompt'], isFalse);

  tab.location.hash = '$kPathBeaconView/$request?$kQueryBeaconViewTab=people';
  await waitFor(
    'the Request People tab to render',
    () => snapshot()['forwardsVisible'] == true,
  );
  await tab.callMethod<JSPromise<JSAny?>>(_openForwardsHook.toJS).toDart;
  await waitFor('People to render the forward row', () {
    final people = snapshot();
    return saved
        ? people['readyRecipient'] != null
        : people['deliveredRow'] == true;
  });
  final people = snapshot();
  expect(people['readyRecipient'], saved ? 'Viewer2' : isNull);
  expect(people['forwardNow'], saved);
  tab.close();
  web.window.focus();
}
