import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/commitment_stake_state.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon/ui/widget/beacon_overflow_menu.dart';
import 'package:tentura/features/my_work/domain/derive_my_work_cards.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_card_view_model.dart';
import 'package:tentura/features/my_work/domain/entity/my_work_fetch_types.dart';
import 'package:tentura/features/my_work/ui/bloc/my_work_cubit.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_cards.dart';
import 'package:tentura/features/my_work/ui/widget/my_work_empty_body.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/fake_app_navigator.dart';
import 'requests_title_test_support.dart';

const _author = Profile(id: requestsTestViewerId, displayName: 'Desk owner');
const _neighbor = Profile(id: 'neighbor', displayName: 'Joris');

MyWorkCardViewModel _card(
  String id,
  BeaconStatus status, {
  bool helping = false,
  bool roomAccess = false,
  bool archived = false,
}) {
  final updatedAt = DateTime.now().subtract(
    const Duration(hours: 2, minutes: 15),
  );
  final beacon = Beacon.empty.copyWith(
    id: id,
    title: 'Garden project $id',
    author: helping ? _neighbor : _author,
    status: status,
    createdAt: updatedAt.subtract(const Duration(days: 3)),
    updatedAt: updatedAt,
    statusChangedAt: updatedAt,
    viewerCanForward: status.allowsForward,
    accessLevel: helping
        ? (roomAccess ? BeaconAccessLevel.member : BeaconAccessLevel.observer)
        : BeaconAccessLevel.author,
    // The viewer can already access chat as steward without their offer
    // having been accepted. The admitted bit would describe an accepted offer.
    accessReasons: helping
        ? (roomAccess ? BeaconAccessReason.steward : BeaconAccessReason.applied)
              .bit
        : BeaconAccessReason.author.bit,
    admittedHelperCount: status == BeaconStatus.enoughHelp ? 1 : 0,
    admittedHelperUsers: status == BeaconStatus.enoughHelp ? [_neighbor] : [],
  );
  final List<MyWorkHelpOfferedRow> offers = helping
      ? [
          (
            beacon: beacon,
            offerHelpMessage: 'I can bring paint',
            helpType: null,
            authorResponseType: null,
            stakeState: CommitmentStakeState.offered,
            forwarderSenders: const <Profile>[],
            helpOfferRowUpdatedAt: updatedAt,
            authorCoordinationUpdatedAt: null,
            coordinationAuthor: null,
          ),
        ]
      : const [];
  return (archived
          ? buildArchivedViewModels(
              authoredArchived: helping ? [] : [beacon],
              helpOfferedArchived: offers,
            )
          : buildNonArchivedViewModels(
              authoredNonArchived: helping ? [] : [beacon],
              helpOfferedNonArchived: offers,
            ))
      .single;
}

Finder _renderedCard(String id) => find.byWidgetPredicate(
  (widget) => widget is MyWorkCardRouter && widget.vm.beaconId == id,
);

// A Tentura action currently builds a TextButton. Count the public action
// once, also counting standalone Material buttons (but not the overflow).
Finder _actions(
  Finder scope,
  bool Function(Widget) isMaterialAction,
) => descendantOf(
  scope,
  find.byElementPredicate((element) {
    if (element.findAncestorWidgetOfExactType<BeaconOverflowMenu>() != null) {
      return false;
    }
    if (element.findAncestorWidgetOfExactType<TenturaTextAction>() != null) {
      return false;
    }
    return element.widget is TenturaTextAction ||
        isMaterialAction(element.widget);
  }),
);

Finder _controls(Finder card) =>
    _actions(card, (widget) => widget is ButtonStyleButton);

Finder _control(Finder card, String label) => find.ancestor(
  of: descendantOf(card, find.text(label)),
  matching: _controls(card),
);

Future<void> _mount(
  WidgetTester tester,
  List<MyWorkCardViewModel> cards, {
  MyWorkFilter filter = MyWorkFilter.active,
  Size size = requestsPhone,
  Brightness brightness = Brightness.light,
  Locale locale = const Locale('en'),
  double textScale = 1,
}) => mountRequests(
  tester,
  stubRequestsDesk(
    loadedRequests().copyWith(
      filter: filter,
      nonArchivedCards: cards.where((card) => !card.viewerArchived).toList(),
      archivedCards: cards.where((card) => card.viewerArchived).toList(),
      archivedCountHint: cards.where((card) => card.viewerArchived).length,
    ),
  ),
  size: size,
  brightness: brightness,
  locale: locale,
  textScale: textScale,
);

void main() {
  setUpRequestsTitleTests();

  testWidgets('a seeking Request has one tonal Forward action', (tester) async {
    await _mount(tester, [_card('seeking', BeaconStatus.open)]);
    final card = _renderedCard('seeking');
    expect(_controls(card), findsOneWidget);
    final forward = _control(card, 'Forward');
    expect(forward, findsOneWidget);
    final paint = descendantOf(forward, find.byType(Material)).first;
    expect(
      tester.widget<Material>(paint).color,
      tester.element(forward).tt.selection,
      reason: 'Forward uses the tonal surface',
    );
  });

  testWidgets('an arranged Request offers only Open chat and opens its chat', (
    tester,
  ) async {
    final navigator = registerFakeAppNavigator();
    await _mount(tester, [_card('arranged', BeaconStatus.enoughHelp)]);
    final card = _renderedCard('arranged');
    final chat = _control(card, 'Open chat');
    expect(_controls(card), findsOneWidget);
    expect(chat, findsOneWidget);
    expect(descendantOf(card, find.text('Forward')), findsNothing);
    await tester.tap(chat);
    await tester.pump();
    final intent = navigator.intents.single;
    expect(intent.method, 'openBeacon');
    expect(intent.args, containsPair('id', 'arranged'));
    expect(intent.args, containsPair('viewTab', kBeaconViewTabThreads));
  });

  for (final (canChat, label) in [(true, 'Open chat'), (false, 'View offer')]) {
    testWidgets(
      'a sent offer shows $label and keeps secondary actions in the menu',
      (
        tester,
      ) async {
        await _mount(tester, [
          _card(
            'offered',
            BeaconStatus.open,
            helping: true,
            roomAccess: canChat,
          ),
        ], filter: MyWorkFilter.helpOffered);
        final card = _renderedCard('offered');
        expect(card, findsOneWidget);
        final secondary = ['Archive', 'Forward', 'Withdraw help offer'];
        final before = {
          'waiting': descendantOf(
            card,
            find.textContaining('Waiting for Joris to respond'),
          ).evaluate().length,
          'primary': _control(card, label).evaluate().length,
          'visible actions': _controls(card).evaluate().length,
          for (final label in secondary)
            label: descendantOf(card, find.text(label)).evaluate().length,
        };
        await tester.tap(descendantOf(card, find.byType(BeaconOverflowMenu)));
        await tester.pumpAndSettle();
        expect(
          {
            ...before,
            for (final label in secondary)
              'menu $label': find
                  .widgetWithText(PopupMenuItem<String>, label)
                  .evaluate()
                  .length,
          },
          {
            'waiting': 1,
            'primary': 1,
            'visible actions': 1,
            for (final label in secondary) label: 0,
            for (final label in secondary) 'menu $label': 1,
          },
        );
      },
    );
  }

  for (final (helping, status, outcome) in [
    (false, BeaconStatus.closed, 'Closed'),
    (true, BeaconStatus.cancelled, 'Cancelled'),
  ]) {
    testWidgets(
      'a finished ${helping ? 'helping' : 'authored'} Request puts its outcome and Archive on one row',
      (
        tester,
      ) async {
        await _mount(tester, [
          _card('finished', status, helping: helping),
        ], size: requestsDesktop);
        final card = _renderedCard('finished');
        final archive = _control(card, 'Archive');
        final outcomeText = descendantOf(
          card,
          find.textContaining(RegExp('^$outcome', caseSensitive: false)),
        ).first;
        expect(_controls(card), findsOneWidget);
        expect(archive, findsOneWidget);
        expect(outcomeText, findsOneWidget);
        final outcomeY = tester.getCenter(outcomeText).dy;
        final archiveRect = tester.getRect(archive);
        expect(
          {
            'Archive has an icon': descendantOf(
              archive,
              find.byType(Icon),
            ).evaluate().isNotEmpty,
            'Archive and outcome share the row':
                outcomeY >= archiveRect.top && outcomeY <= archiveRect.bottom,
          },
          {
            'Archive has an icon': true,
            'Archive and outcome share the row': true,
          },
        );
      },
    );
  }

  testWidgets(
    'a draft uses the plain card surface and offers Edit draft and Send',
    (
      tester,
    ) async {
      await _mount(tester, [
        _card('draft', BeaconStatus.draft),
      ], filter: MyWorkFilter.drafts);
      final card = _renderedCard('draft');
      final surface = descendantOf(card, find.byType(TenturaTechCard)).first;
      final painted = descendantOf(surface, find.byType(Material)).first;
      final color = tester.widget<Material>(painted).color;
      expect(color, tester.element(surface).tt.card);
      expect(_control(card, 'Edit draft'), findsOneWidget);
      expect(_control(card, 'Send'), findsOneWidget);
      expect(_controls(card), findsNWidgets(2));
      expect(
        descendantOf(card, find.text('DRAFT · NOT POSTED')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'an archived Request shows its role and outcome with one Restore action',
    (tester) async {
      await _mount(
        tester,
        [
          _card('archived', BeaconStatus.closed, archived: true),
        ],
        filter: MyWorkFilter.archived,
        size: requestsDesktop,
      );
      final card = _renderedCard('archived');
      expect(_controls(card), findsOneWidget);
      expect(_control(card, 'Restore'), findsOneWidget);
      expect(
        descendantOf(
          card,
          find.textContaining(RegExp(r'\bClosed\b', caseSensitive: false)),
        ),
        findsWidgets,
      );
      expect(
        descendantOf(
          card,
          find.textContaining(
            RegExp(r'\bYour request\b', caseSensitive: false),
          ),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('a draft shows the edit age, not its creation age', (
    tester,
  ) async {
    await _mount(tester, [
      _card('old-draft', BeaconStatus.draft),
    ], filter: MyWorkFilter.drafts);
    final card = _renderedCard('old-draft');
    // Allows compact hour wording or the spoken form. The draft was created
    // days ago, but last edited just over two hours ago.
    expect(
      descendantOf(card, find.textContaining(RegExp(r'^Edited\s+2\s*h'))),
      findsOneWidget,
    );
  });

  for (final locale in [const Locale('en'), const Locale('ru')]) {
    testWidgets(
      'empty filters show centred copy and at most one action of each style in ${locale.languageCode}',
      (tester) async {
        final l10n = lookupL10n(locale);
        final desk = stubRequestsDesk(loadedRequests());
        await mountRequests(tester, desk, locale: locale);
        final tooManyActions = <MyWorkFilter, int>{};
        for (final (filter, title, body) in [
          (
            MyWorkFilter.active,
            l10n.myWorkEmptyActiveTitle,
            l10n.myWorkEmptyActiveBody,
          ),
          (MyWorkFilter.all, l10n.myWorkEmptyAll, l10n.myWorkEmptyAllBody),
          (
            MyWorkFilter.authored,
            l10n.myWorkEmptyAuthored,
            l10n.myWorkEmptyAuthoredBody,
          ),
          (
            MyWorkFilter.helpOffered,
            l10n.myWorkEmptyHelpOffered,
            l10n.myWorkEmptyHelpOfferedBody,
          ),
          (
            MyWorkFilter.drafts,
            l10n.myWorkEmptyDrafts,
            l10n.myWorkEmptyDraftsBody,
          ),
          (
            MyWorkFilter.archived,
            l10n.myWorkEmptyArchived,
            l10n.myWorkEmptyArchivedBody,
          ),
        ]) {
          desk.setFilter(filter);
          await tester.pumpAndSettle();
          final empty = find.byType(MyWorkEmptyBody);
          for (final line in [title, body]) {
            final text = descendantOf(empty, find.text(line));
            expect(text, findsOneWidget, reason: filter.name);
            expect(
              tester.widget<Text>(text).textAlign,
              TextAlign.center,
              reason: line,
            );
          }
          expect(
            descendantOf(
              empty,
              find.bySubtype<FilledButton>(),
            ).evaluate().length,
            lessThanOrEqualTo(1),
          );
          final textActions = _actions(
            empty,
            (widget) => widget is TextButton,
          ).evaluate().length;
          if (textActions > 1) tooManyActions[filter] = textActions;
        }
        expect(tooManyActions, isEmpty);
      },
    );
  }

  for (final (size, brightness, locale, scale, name) in [
    for (final (size, name) in [
      (requestsPhone, 'phone'),
      (requestsDesktop, 'desktop'),
    ])
      for (final brightness in Brightness.values)
        (size, brightness, const Locale('en'), 1.0, '$name ${brightness.name}'),
    for (final brightness in Brightness.values)
      (
        const Size(375, 667),
        brightness,
        const Locale('ru'),
        1.3,
        'small phone ${brightness.name} with large Russian text',
      ),
  ]) {
    testWidgets(
      'Requests fit on $name with one action per card except drafts',
      (
        tester,
      ) async {
        final cases = [
          (MyWorkFilter.active, _card('seeking', BeaconStatus.open)),
          (MyWorkFilter.active, _card('arranged', BeaconStatus.enoughHelp)),
          (
            MyWorkFilter.helpOffered,
            _card('offered', BeaconStatus.open, helping: true),
          ),
          (
            MyWorkFilter.helpOffered,
            _card(
              'offered-with-chat',
              BeaconStatus.open,
              helping: true,
              roomAccess: true,
            ),
          ),
          (MyWorkFilter.active, _card('finished', BeaconStatus.closed)),
          (
            MyWorkFilter.helpOffered,
            _card('finished-helping', BeaconStatus.cancelled, helping: true),
          ),
          (MyWorkFilter.drafts, _card('draft', BeaconStatus.draft)),
          (
            MyWorkFilter.archived,
            _card('archived', BeaconStatus.closed, archived: true),
          ),
          (
            MyWorkFilter.archived,
            _card(
              'archived-helping',
              BeaconStatus.open,
              helping: true,
              archived: true,
            ),
          ),
        ];
        final desk = stubRequestsDesk(loadedRequests());
        await mountRequests(
          tester,
          desk,
          size: size,
          brightness: brightness,
          locale: locale,
          textScale: scale,
        );
        final counts = <String, int>{};
        for (final (filter, vm) in cases) {
          desk.finishLoading(
            loadedRequests().copyWith(
              filter: filter,
              nonArchivedCards: vm.viewerArchived ? [] : [vm],
              archivedCards: vm.viewerArchived ? [vm] : [],
              archivedCountHint: vm.viewerArchived ? 1 : 0,
            ),
          );
          await tester.pumpAndSettle();
          final card = _renderedCard(vm.beaconId);
          expect(card, findsOneWidget);
          await tester.ensureVisible(card);
          await tester.pumpAndSettle();
          counts[vm.beaconId] = _controls(card).evaluate().length;
          expect(
            tester.takeException(),
            isNull,
            reason: '${vm.beaconId} at $name',
          );
        }
        desk.finishLoading(loadedRequests());
        await tester.pumpAndSettle();
        final l10n = lookupL10n(locale);
        expect(
          descendantOf(
            find.byType(MyWorkEmptyBody),
            find.text(l10n.myWorkEmptyActiveTitle),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull, reason: 'empty desk at $name');
        expect(counts, {
          for (final (_, card) in cases)
            card.beaconId: card.kind == MyWorkCardKind.authoredDraft ? 2 : 1,
        });
      },
    );
  }
}
