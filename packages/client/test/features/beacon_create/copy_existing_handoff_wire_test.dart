// «Copy an existing one» replaces the blank create form with a copy. Whatever
// the form was opened with — preselected recipients and their notes, the
// `forward_to` person, the «recipients changed» and «published» callbacks —
// still applies to the copy, and no blank form is left behind it.
//
// That dismissing the source picker or the facts sheet keeps the blank form is
// covered by copy_existing_action_wire_test.dart.
//
// Runs the real router, create screens, cubits and repositories; only the HTTP
// transport is faked.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/beacon_detail_path.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/features/beacon_create/ui/bloc/beacon_create_cubit.dart';
import 'package:tentura/features/beacon_create/ui/screen/beacon_create_screen.dart';
import 'package:tentura/features/beacon_plan/ui/widget/plan_copy_sheet.dart';
import 'package:tentura/features/constellation/ui/bloc/constellation_composer_cubit.dart';
import 'package:tentura/features/constellation/ui/widget/constellation_composer_sheet.dart';
import 'package:tentura/features/forward/ui/bloc/forward_cubit.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/test_ids.dart';

import '../../support/remote_wire_harness.dart';
import '../beacon/copy_source_picker_test_support.dart' show waitForPicker;
import 'copy_existing_action_test_support.dart';

const _people = {'Ua': 'Anna', 'Ub': 'Boris', 'U-target': 'Target'};
const _factId = 'Fparcel00001';

/// The copy wire plus the answers needed to pick recipients and publish.
class _HandoffWire extends CopyEditorWire {
  _HandoffWire({super.withFact});

  @override
  Future<Map<String, dynamic>> respond(WireSent call) async =>
      switch (call.operationName) {
        'ForwardCandidatesFetch' => {
          'forwardCandidates': [
            for (final MapEntry(key: id, value: name) in _people.entries)
              {
                '__typename': 'v2_user',
                'id': id,
                'displayName': name,
                'handle': null,
                'description': '',
                'my_vote': 1,
                'trusts_viewer': true,
                'is_mutual_friend': true,
                'shares_active_context': true,
                'scores': <Object>[],
                'image': null,
                'user_presence': null,
                'user_availability': null,
              },
          ],
        },
        'BeaconUpdateDraft' => {
          'beaconUpdateDraft': {
            '__typename': 'v2_Beacon',
            'id': call.variables['id'],
          },
        },
        'BeaconSetMedia' => {
          'beaconSetMedia': {
            '__typename': 'v2_Beacon',
            'id': call.variables['id'],
            'primaryNeedSlug': null,
            'coverImageId': null,
            'coverThumbImageId': null,
            'coverSource': 0,
          },
        },
        'BeaconPublish' => {
          'beaconPublish': {
            '__typename': 'v2_Beacon',
            'id': call.variables['id'],
          },
        },
        'PostPublish' => {
          'postPublish': {
            '__typename': 'v2_PostPublishResult',
            'phantomHandoverLinks': <Object>[],
            'beaconId': call.variables['id'],
            'rootMessageId': 'Mnewroot0001',
            'expiresAt': null,
          },
        },
        _ => await super.respond(call),
      };
}

/// What the screen that opened the composer hears back from it.
class _Opener {
  final returned = <Set<String>>[];
  int published = 0;

  void onRecipientsChanged(Set<String> ids, Map<String, String> notes) =>
      returned.add(ids);

  void onPublished() => published++;
}

Future<void> _openBlank(
  WidgetTester tester,
  BeaconKind kind,
  Future<void> Function() open,
) async {
  unawaited(open());
  await settleEditor(tester);
  expectEmptyEditor(tester, kind);
}

/// Opens the Post composer on [router], counting how often the «published»
/// callback the Field handed over is run.
class _ListeningNavigator extends Fake implements AppNavigator {
  _ListeningNavigator(this.router);

  final RootRouter router;
  int published = 0;

  @override
  Future<void> createPost({
    String draftId = '',
    String forwardToUserId = '',
    Set<String> initialRecipientIds = const {},
    void Function(Set<String>, Map<String, String>)? onRecipientsChanged,
    VoidCallback? onPublished,
  }) => router.createPost(
    draftId: draftId,
    forwardToUserId: forwardToUserId,
    initialRecipientIds: initialRecipientIds,
    onRecipientsChanged: onRecipientsChanged,
    onPublished: onPublished == null
        ? null
        : () {
            published++;
            onPublished();
          },
  );
}

/// Presses «Create» on the Field's composer sheet and opens the full form the
/// way the Field does: with whatever the sheet itself hands over.
Future<void> _createFromComposerSheet(
  WidgetTester tester,
  RootRouter router,
  AppNavigator navigator,
  ConstellationComposerCubit composer,
) async {
  late final OverlayEntry sheet;
  sheet = OverlayEntry(
    builder: (_) => ConstellationComposerSheet(
      composer: composer,
      onOpenFullForm: (open) {
        sheet
          ..remove()
          ..dispose();
        unawaited(open(navigator));
      },
    ),
  );
  router.navigatorKey.currentState!.overlay!.insert(sheet);
  await settleEditor(tester);
  await tester.tap(
    find.byKey(const Key('constellation.composer.create_button')),
  );
}

/// Waits until the copy shows the source's content.
Future<void> _waitForCopy(WidgetTester tester, BeaconKind kind) async {
  final field = kind == BeaconKind.post ? postBodyField : requestTitleField;
  final expected = kind == BeaconKind.post
      ? postSourceBody
      : 'Copy of $parcelTitle';
  await waitForEditorState(
    tester,
    () => field.evaluate().length == 1 && fieldText(tester, field) == expected,
    description: 'The copy should show the chosen source',
  );
  await settleEditor(tester);
  expect(pickerTitle, findsNothing);
}

Future<void> _copySource(WidgetTester tester, BeaconKind kind) async {
  await pickSource(tester, kind);
  await _waitForCopy(tester, kind);
}

ForwardCubit _forwardCubit(WidgetTester tester) =>
    BlocProvider.of<ForwardCubit>(
      tester.element(find.byType(ForwardRecipientPicker)),
    );

/// From the form step to the recipients step, with the people loaded.
Future<void> _goToRecipients(WidgetTester tester, BeaconKind kind) async {
  final next = kind == BeaconKind.post
      ? postNextButton
      : find.byKey(TestIds.key(TestIds.requestRecipientsTab));
  await tester.ensureVisible(next);
  await tester.tap(next);
  final picker = find.byType(ForwardRecipientPicker);
  await waitForEditorState(
    tester,
    () =>
        picker.evaluate().length == 1 &&
        _forwardCubit(tester).state.candidatesLoad.isLoaded &&
        find.text('Anna').evaluate().isNotEmpty,
    description: 'The recipients step should list the people',
  );
  await settleEditor(tester);
}

/// Ticks [id] the way the user does, unless the form already had them picked.
Future<void> _ensureSelected(WidgetTester tester, String id) async {
  if (!_forwardCubit(tester).state.selectedIds.contains(id)) {
    final row = find.byKey(TestIds.key(TestIds.forwardRecipient(id)));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await settleEditor(tester);
  }
  expect(_forwardCubit(tester).state.selectedIds, contains(id));
}

Future<void> _sendPost(
  WidgetTester tester,
  CopyEditorWire wire,
  L10n l10n,
) async {
  final count = _forwardCubit(tester).state.selectedIds.length;
  final send = find.text(l10n.postCreateSendToCount(count));
  await tester.ensureVisible(send);
  await tester.tap(send);
  await waitForEditorState(
    tester,
    () => find.text(publishedScreenText).evaluate().isNotEmpty,
    description: 'Sending the Post should open the published Post',
  );
  await settleEditor(tester);
  expect(wire.calls('PostPublish'), hasLength(1));
}

/// «Publish without sending» on the Request's recipients step.
Future<void> _publishRequest(WidgetTester tester, CopyEditorWire wire) async {
  final publish = find.byKey(TestIds.key(TestIds.requestMakeLive));
  await tester.ensureVisible(publish);
  await tester.tap(publish);
  await waitForEditorState(
    tester,
    () => find.text(publishedScreenText).evaluate().isNotEmpty,
    description: 'Publishing should open the published Request',
  );
  await settleEditor(tester);
  expect(wire.calls('BeaconPublish'), hasLength(1));
}

Future<void> _closeCopy(WidgetTester tester) async {
  await tester.tap(editorCloseControl(tester));
  await settleEditor(tester);
}

void _expectBackOnOpener(RootRouter router, BeaconKind kind) {
  expect(router.stack.map((page) => page.routeData.name), ['TestHome']);
  expect(editorFor(kind), findsNothing);
}

/// Collects what the app reports to the browser's address bar and history.
List<Map<Object?, Object?>> _recordBrowserReports(WidgetTester tester) {
  final reports = <Map<Object?, Object?>>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.navigation,
    (call) async {
      if (call.method == 'routeInformationUpdated') {
        reports.add(call.arguments as Map<Object?, Object?>);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.navigation,
      null,
    ),
  );
  return reports;
}

/// Replays the reports as a browser would: replace or add an entry.
List<String> _browserHistory(List<Map<Object?, Object?>> reports) {
  final history = <String>[];
  for (final report in reports) {
    final uri = report['uri'].toString();
    if (report['replace'] == true && history.isNotEmpty) {
      history.last = uri;
    } else {
      history.add(uri);
    }
  }
  return history;
}

/// The address the app is on before the composer is opened.
String _openerUrl(List<Map<Object?, Object?>> reports) {
  final history = _browserHistory(reports);
  expect(history, isNotEmpty, reason: 'The app should report its first page');
  return history.last;
}

/// The published screen sits directly on the opening one, in the browser
/// history and in the app.
Future<void> _expectOneBackToOpener(
  WidgetTester tester,
  RootRouter router,
  BeaconKind kind,
  List<Map<Object?, Object?>> reports, {
  required String openerUrl,
}) async {
  final composerPath = kind == BeaconKind.post ? kPathPostNew : kPathBeaconNew;
  final history = _browserHistory(reports);
  expect(history.length, greaterThan(1), reason: '$history');
  // A published Post has two spellings of its address: the app may open it as
  // /post/view directly, or open /beacon/view and let the screen rewrite it.
  final published = Uri.parse(history.last).path;
  expect(
    beaconDetailPathIsRequest(published) ||
        (kind == BeaconKind.post && beaconDetailPathIsPost(published)),
    isTrue,
    reason: '$history',
  );
  expect(history[history.length - 2], openerUrl, reason: '$history');
  expect(
    history.where((uri) => uri.startsWith(composerPath)),
    isEmpty,
    reason: '$history',
  );
  unawaited(router.maybePop());
  await settleEditor(tester);
  expect(find.text(publishedScreenText), findsNothing);
  _expectBackOnOpener(router, kind);
}

void main() {
  final en = lookupL10n(const Locale('en'));

  group('a copy of a Post keeps what the blank form was opened with', () {
    testWidgets('preselected recipients are selected on the copy', (
      tester,
    ) async {
      final wire = _HandoffWire();
      await withCopyEditor(tester, wire, (router) async {
        await _openBlank(
          tester,
          BeaconKind.post,
          () => router.createPost(initialRecipientIds: {'Ua', 'Ub'}),
        );
        await _copySource(tester, BeaconKind.post);
        expect(fieldText(tester, postBodyField), postSourceBody);
        await _goToRecipients(tester, BeaconKind.post);
        expect(_forwardCubit(tester).state.selectedIds, {'Ua', 'Ub'});
      });
    });

    testWidgets('the forward_to person is the one the copy is sent to', (
      tester,
    ) async {
      final wire = _HandoffWire();
      await withCopyEditor(tester, wire, (router) async {
        await _openBlank(
          tester,
          BeaconKind.post,
          () => router.openPath(
            '$kPathPostNew?$kQueryBeaconForwardTo=U-target',
          ),
        );
        await _copySource(tester, BeaconKind.post);
        await _goToRecipients(tester, BeaconKind.post);
        expect(_forwardCubit(tester).state.selectedIds, {'U-target'});
        await _sendPost(tester, wire, en);
        expect(
          wire.calls('PostPublish').single.variables['recipientIds'],
          ['U-target'],
        );
      });
    });

    testWidgets(
      'closing the untouched copy returns the recipients once and shows the '
      'screen that opened the composer',
      (tester) async {
        final wire = _HandoffWire();
        final opener = _Opener();
        await withCopyEditor(tester, wire, (router) async {
          await _openBlank(
            tester,
            BeaconKind.post,
            () => router.createPost(
              initialRecipientIds: {'Ua', 'Ub'},
              onRecipientsChanged: opener.onRecipientsChanged,
              onPublished: opener.onPublished,
            ),
          );
          await _copySource(tester, BeaconKind.post);
          await _closeCopy(tester);
          expect(opener.returned, [
            {'Ua', 'Ub'},
          ]);
          expect(opener.published, 0);
          _expectBackOnOpener(router, BeaconKind.post);
        });
      },
    );

    testWidgets('publishing the copy reports «published» exactly once', (
      tester,
    ) async {
      final wire = _HandoffWire();
      final opener = _Opener();
      await withCopyEditor(tester, wire, (router) async {
        await _openBlank(
          tester,
          BeaconKind.post,
          () => router.createPost(onPublished: opener.onPublished),
        );
        await _copySource(tester, BeaconKind.post);
        await _goToRecipients(tester, BeaconKind.post);
        await _ensureSelected(tester, 'Ua');
        expect(opener.published, 0);
        await _sendPost(tester, wire, en);
        expect(opener.published, 1);
      });
    });

    testWidgets(
      'publishing the copy of a Post handed off from the Field composer runs '
      'its «published» callback once and resets the composer',
      (tester) async {
        final wire = _HandoffWire();
        await withCopyEditor(tester, wire, (router) async {
          final composer = ConstellationComposerCubit(
            positions: const {},
            eligible: const {'Ua', 'Ub'},
            createCubitFactory: (kind) => BeaconCreateCubit(kind: kind),
            forwardCubitFactory: (id) =>
                ForwardCubit(beaconId: id, embedded: true),
          )..start(BeaconKind.post, Offset.zero);
          await composer.toggle('Ua');
          expect(composer.selection.manualAdded, {'Ua'});
          final field = _ListeningNavigator(router);
          await _createFromComposerSheet(tester, router, field, composer);
          await settleEditor(tester);
          expectEmptyEditor(tester, BeaconKind.post);
          await _copySource(tester, BeaconKind.post);
          await _goToRecipients(tester, BeaconKind.post);
          // Kept recipients are pinned by their own test; this one only needs
          // someone to send to.
          await _ensureSelected(tester, 'Ua');
          expect(composer.selection.manualAdded, {'Ua'});
          expect(composer.createCubit, isNotNull);
          expect(field.published, 0);
          await _sendPost(tester, wire, en);
          expect(field.published, 1);
          expect(composer.selection.manualAdded, isEmpty);
          expect(composer.selection.selected, isEmpty);
          expect(composer.createCubit, isNull);
          await composer.close();
        });
      },
    );

    testWidgets(
      'after publishing the copy one Back returns to the screen the composer '
      'was opened from',
      (tester) async {
        final reports = _recordBrowserReports(tester);
        final wire = _HandoffWire();
        await withCopyEditor(tester, wire, (router) async {
          final openerUrl = _openerUrl(reports);
          await _openBlank(
            tester,
            BeaconKind.post,
            () => router.createPost(initialRecipientIds: {'Ua', 'Ub'}),
          );
          await _copySource(tester, BeaconKind.post);
          await _goToRecipients(tester, BeaconKind.post);
          await _ensureSelected(tester, 'Ua');
          await _sendPost(tester, wire, en);
          await _expectOneBackToOpener(
            tester,
            router,
            BeaconKind.post,
            reports,
            openerUrl: openerUrl,
          );
        });
      },
    );
  });

  group('a copy of a Request keeps what the blank form was opened with', () {
    testWidgets('preselected recipients and their notes are on the copy', (
      tester,
    ) async {
      final wire = _HandoffWire();
      await withCopyEditor(tester, wire, (router) async {
        await _openBlank(
          tester,
          BeaconKind.request,
          () => router.createBeacon(
            initialRecipientIds: {'Ua', 'Ub'},
            initialNotes: {'Ua': 'hi'},
          ),
        );
        await _copySource(tester, BeaconKind.request);
        expect(fieldText(tester, requestTitleField), 'Copy of $parcelTitle');
        await _goToRecipients(tester, BeaconKind.request);
        final state = _forwardCubit(tester).state;
        expect(state.selectedIds, {'Ua', 'Ub'});
        expect(state.perRecipientNotes, {'Ua': 'hi'});
      });
    });

    testWidgets('the forward_to person is selected on the copy', (
      tester,
    ) async {
      final wire = _HandoffWire();
      await withCopyEditor(tester, wire, (router) async {
        await _openBlank(
          tester,
          BeaconKind.request,
          // The path a profile's «create a request» opens.
          () => router.openPath(
            '$kPathBeaconNew?$kQueryBeaconForwardTo=U-target',
          ),
        );
        await _copySource(tester, BeaconKind.request);
        await _goToRecipients(tester, BeaconKind.request);
        expect(_forwardCubit(tester).state.selectedIds, {'U-target'});
      });
    });

    testWidgets(
      'closing the untouched copy returns the recipients once and shows the '
      'screen that opened the composer',
      (tester) async {
        final wire = _HandoffWire();
        final opener = _Opener();
        await withCopyEditor(tester, wire, (router) async {
          await _openBlank(
            tester,
            BeaconKind.request,
            () => router.createBeacon(
              initialRecipientIds: {'Ua', 'Ub'},
              onRecipientsChanged: opener.onRecipientsChanged,
              onPublished: opener.onPublished,
            ),
          );
          await _copySource(tester, BeaconKind.request);
          await _closeCopy(tester);
          expect(opener.returned, [
            {'Ua', 'Ub'},
          ]);
          expect(opener.published, 0);
          _expectBackOnOpener(router, BeaconKind.request);
        });
      },
    );

    testWidgets('publishing the copy reports «published» exactly once', (
      tester,
    ) async {
      final wire = _HandoffWire();
      final opener = _Opener();
      await withCopyEditor(tester, wire, (router) async {
        await _openBlank(
          tester,
          BeaconKind.request,
          () => router.createBeacon(onPublished: opener.onPublished),
        );
        await _copySource(tester, BeaconKind.request);
        await _goToRecipients(tester, BeaconKind.request);
        expect(opener.published, 0);
        await _publishRequest(tester, wire);
        expect(opener.published, 1);
      });
    });

    testWidgets(
      'after publishing the copy one Back returns to the screen the composer '
      'was opened from',
      (tester) async {
        final reports = _recordBrowserReports(tester);
        final wire = _HandoffWire();
        await withCopyEditor(tester, wire, (router) async {
          final openerUrl = _openerUrl(reports);
          await _openBlank(
            tester,
            BeaconKind.request,
            () => router.createBeacon(initialRecipientIds: {'Ua', 'Ub'}),
          );
          await _copySource(tester, BeaconKind.request);
          await _goToRecipients(tester, BeaconKind.request);
          await _publishRequest(tester, wire);
          await _expectOneBackToOpener(
            tester,
            router,
            BeaconKind.request,
            reports,
            openerUrl: openerUrl,
          );
        });
      },
    );
  });

  group('copying a Request after choosing facts to bring', () {
    Future<void> openAndBringFact(
      WidgetTester tester,
      RootRouter router,
      _Opener opener,
    ) async {
      await _openBlank(
        tester,
        BeaconKind.request,
        () => router.createBeacon(
          initialRecipientIds: {'Ua', 'Ub'},
          initialNotes: {'Ua': 'hi'},
          onRecipientsChanged: opener.onRecipientsChanged,
          onPublished: opener.onPublished,
        ),
      );
      await pickSource(tester, BeaconKind.request);
      final fact = find.text(readableFact);
      await waitForPicker(tester, fact);
      await tester.tap(fact);
      await tester.pump();
      await tester.ensureVisible(find.byKey(PlanCopySheet.confirmKey));
      await tester.tap(find.byKey(PlanCopySheet.confirmKey));
      await _waitForCopy(tester, BeaconKind.request);
      final copy = tester.widget<BeaconCreateScreen>(
        editorFor(BeaconKind.request),
      );
      expect(copy.forkFactIds, [_factId]);
      expect(copy.initialRecipientIds, {'Ua', 'Ub'});
    }

    testWidgets('closing the copy still returns the recipients once', (
      tester,
    ) async {
      final wire = _HandoffWire(withFact: true);
      final opener = _Opener();
      await withCopyEditor(tester, wire, (router) async {
        await openAndBringFact(tester, router, opener);
        await _closeCopy(tester);
        expect(opener.returned, [
          {'Ua', 'Ub'},
        ]);
        expect(opener.published, 0);
        _expectBackOnOpener(router, BeaconKind.request);
      });
    });

    testWidgets('publishing the copy still reports «published» once', (
      tester,
    ) async {
      final wire = _HandoffWire(withFact: true);
      final opener = _Opener();
      await withCopyEditor(tester, wire, (router) async {
        await openAndBringFact(tester, router, opener);
        await _goToRecipients(tester, BeaconKind.request);
        expect(_forwardCubit(tester).state.selectedIds, {'Ua', 'Ub'});
        expect(_forwardCubit(tester).state.perRecipientNotes, {'Ua': 'hi'});
        await _publishRequest(tester, wire);
        expect(opener.published, 1);
        expect(wire.calls('BeaconFork').single.variables['factIds'], [_factId]);
      });
    });
  });
}
