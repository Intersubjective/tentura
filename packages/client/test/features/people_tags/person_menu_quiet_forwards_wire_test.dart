// The person menu offers «Quiet forwards», or «Show as usual» while a quiet of
// that person is active. The production DI graph, repositories and Ferry chain
// run; only HTTP and the realtime source are faked, and the menu is opened from
// the real person rows.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mockito/mockito.dart';
import 'package:tentura_root/domain/enums.dart';

import 'package:tentura/data/service/invalidation_service.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_people_tab_body.dart';
import 'package:tentura/features/beacon_view/ui/widget/help_offer_tile.dart';
import 'package:tentura/features/capability/ui/widget/network_person_card.dart';
import 'package:tentura/features/forward/domain/entity/forward_edge.dart';
import 'package:tentura/features/people_tags/ui/widget/person_menu.dart';
import 'package:tentura/features/post_view/ui/widget/post_participants_list.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/ui/bloc/presence_cubit.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/activity_quiet_forwards_client.dart';
import '../../support/activity_quiet_forwards_contract.dart';
import '../../support/quiet_forwards_client.dart';
import '../../support/quiet_forwards_contract.dart';
import '../../support/statement_app_harness.dart';
import '../../support/typography_expectations.dart';

const _sofia = 'Usofia0000001';
const _farFuture = '2099-01-09T10:00:00.000Z';
const _refused = 1002;

typedef _Labels = ({String quiet, String usual});

const _labels = <String, _Labels>{
  'en': (quiet: 'Quiet forwards', usual: 'Show as usual'),
  'ru': (quiet: 'Приглушить пересылки', usual: 'Показывать как обычно'),
};

final _manual = QuietPeer.quietRow(alex.id, null, QuietWire.manual, null);

/// Every way the server may report an active quiet of Alex.
final _activeQuiets = <String, Map<String, Object?>>{
  'a manual quiet': _manual,
  for (final (source, ends) in [
    (QuietWire.accepted, _farFuture),
    (QuietWire.automatic, _farFuture),
  ])
    for (final (kindName, kind) in [
      ('Requests', QuietWire.request),
      ('Chats', QuietWire.post),
    ])
      'an $source quiet of $kindName only': QuietPeer.quietRow(
        alex.id,
        kind,
        source,
        ends,
      ),
};

/// The server: its quiet rows change when it accepts a mutation.
class _Server {
  _Server(StatementApp app, List<Map<String, Object?>> quiets) {
    peer = QuietPeer(app)..quiets = quiets;
    final answer = app.peer.intercept!;
    app.peer.intercept = (http.Request request) async {
      final before = peer.asked.length;
      // Every request carries the whole document, queries and mutations
      // alike, so only the operation name tells which one is asked.
      final refuse =
          refuseChanges &&
          QuietWire.mutations.any(
            (call) =>
                request.body.contains('"operationName":"${call.document}"'),
          );
      peer.refusal = refuse ? _refused : null;
      final response = await answer(request);
      peer.refusal = null;
      if (!refuse && peer.asked.length > before) _apply(peer.asked.last);
      return response;
    };
  }

  late final QuietPeer peer;

  bool refuseChanges = false;

  /// The mutations received, as (operation, arguments).
  List<(String, Map<String, Object?>)> get changes => [
    for (final asked in peer.asked)
      if (asked.operation != QuietWire.read.operation)
        (asked.operation, asked.arguments),
  ];

  void _apply(QuietAsked asked) {
    final sender = asked.arguments[QuietWire.senderId];
    final others = [
      for (final row in peer.quiets)
        if (row[QuietWire.senderId] != sender) row,
    ];
    if (asked.operation == QuietWire.quietManually.operation) {
      peer.quiets = [
        ...others,
        QuietPeer.quietRow(sender! as String, null, QuietWire.manual, null),
      ];
    } else if (asked.operation == QuietWire.showAsUsual.operation) {
      peer.quiets = others;
    }
  }
}

/// A signed-in test whose server already holds [quiets] at sign-in.
void _menuTest(
  String description,
  Future<void> Function(WidgetTester tester, StatementApp app, _Server server)
  body, {
  List<Map<String, Object?>> quiets = const [],
}) {
  late _Server server;
  statementTest(
    description,
    (tester, app) => body(tester, app, server),
    arrange: (app) => server = _Server(app, quiets),
  );
}

class _Viewer implements ProfileCubit {
  @override
  ProfileState get state => const ProfileState(profile: accountA);

  @override
  Stream<ProfileState> get stream => Stream.value(state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Presence implements PresenceCubit {
  @override
  Map<String, UserPresenceStatus> get state => const {};

  @override
  Stream<Map<String, UserPresenceStatus>> get stream => Stream.value(state);

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester,
  StatementApp app,
  Widget body, {
  Locale locale = const Locale('en'),
  double textScale = 1,
  BeaconViewCubit? beaconView,
}) async {
  final screen = ScreenCubit.local();
  addTearDown(screen.close);
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      locale: locale,
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: TenturaResponsiveScope(
          child: MultiBlocProvider(
            providers: [
              BlocProvider<ProfileCubit>.value(value: _Viewer()),
              BlocProvider<PresenceCubit>.value(value: _Presence()),
              BlocProvider<ScreenCubit>.value(value: screen),
              if (beaconView != null)
                BlocProvider<BeaconViewCubit>.value(value: beaconView),
            ],
            child: child!,
          ),
        ),
      ),
      home: Scaffold(body: SingleChildScrollView(child: body)),
    ),
  );
  await app.settle();
}

Future<void> _pumpPeopleRow(
  WidgetTester tester,
  StatementApp app, {
  Locale locale = const Locale('en'),
  double textScale = 1,
}) => _pump(
  tester,
  app,
  const NetworkPersonCard(profile: alex, peopleTagsEnabled: true),
  locale: locale,
  textScale: textScale,
);

Future<void> _openMenu(
  WidgetTester tester,
  StatementApp app, [
  Finder? button,
]) async {
  final target = button ?? find.byType(PersonMenuButton);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await app.settle();
}

Future<void> _closeMenu(
  WidgetTester tester,
  StatementApp app, {
  Locale locale = const Locale('en'),
}) async {
  final entry = find.text(lookupL10n(locale).peopleTagsAddToTag);
  Navigator.of(tester.element(entry)).pop();
  await app.settle();
}

/// The open menu shows exactly one of the two entries.
void _expectEntry({required bool quieted, String language = 'en'}) {
  final labels = _labels[language]!;
  expect(
    find.text(quieted ? labels.usual : labels.quiet),
    findsOneWidget,
    reason: 'the entry the menu should offer',
  );
  expect(find.text(quieted ? labels.quiet : labels.usual), findsNothing);
}

Future<void> _choose(
  WidgetTester tester,
  StatementApp app,
  String label,
) async {
  expect(find.text(label), findsOneWidget);
  await tester.tap(find.text(label));
  await app.settle();
}

void main() {
  group('A person with no active quiet is offered «Quiet forwards»', () {
    for (final (name, quiets) in [
      ('nobody is quieted', const <Map<String, Object?>>[]),
      (
        'only somebody else is quieted',
        [QuietPeer.quietRow(_sofia, null, QuietWire.manual, null)],
      ),
    ]) {
      for (final language in _labels.keys) {
        _menuTest('when $name ($language)', (tester, app, server) async {
          final locale = Locale(language);
          await _pumpPeopleRow(tester, app, locale: locale);
          await _openMenu(tester, app);

          _expectEntry(quieted: false, language: language);
        }, quiets: quiets);
      }
    }

    _menuTest('when an old quiet item still names them as a sender', (
      tester,
      app,
      server,
    ) async {
      app.peer.surroundings[QuietPageWire.operation] = wireQuietPage([
        wireQuietItem('B-old', senders: {alex.id: alex.displayName}),
      ])[QuietPageWire.operation];
      await _pumpPeopleRow(tester, app);
      await _openMenu(tester, app);

      _expectEntry(quieted: false);
    });
  });

  group('A person with an active quiet is offered «Show as usual»', () {
    for (final MapEntry(key: name, value: row) in _activeQuiets.entries) {
      for (final language in _labels.keys) {
        _menuTest('for $name ($language)', (tester, app, server) async {
          final locale = Locale(language);
          await _pumpPeopleRow(tester, app, locale: locale);
          await _openMenu(tester, app);

          _expectEntry(quieted: true, language: language);
        }, quiets: [row]);
      }
    }
  });

  group('Choosing an entry changes the quiet and the menu', () {
    _menuTest('«Quiet forwards» quiets that person once, and the menu then '
        'offers «Show as usual»', (tester, app, server) async {
      await _pumpPeopleRow(tester, app);
      await _openMenu(tester, app);
      await _choose(tester, app, _labels['en']!.quiet);

      expect(server.changes, hasLength(1));
      expect(server.changes.single.$1, QuietWire.quietManually.operation);
      expect(server.changes.single.$2, {
        QuietWire.quietManually.argument: alex.id,
      });
      await _openMenu(tester, app);
      _expectEntry(quieted: true);
    });

    for (final MapEntry(key: name, value: row) in _activeQuiets.entries) {
      _menuTest('«Show as usual» ends $name once, and the menu then offers '
          '«Quiet forwards»', (tester, app, server) async {
        await _pumpPeopleRow(tester, app);
        await _openMenu(tester, app);
        await _choose(tester, app, _labels['en']!.usual);

        expect(server.changes, hasLength(1));
        expect(server.changes.single.$1, QuietWire.showAsUsual.operation);
        expect(server.changes.single.$2, {
          QuietWire.showAsUsual.argument: alex.id,
        });
        await _openMenu(tester, app);
        _expectEntry(quieted: false);
      }, quiets: [row]);
    }

    for (final quieted in [false, true]) {
      final labels = _labels['en']!;
      final chosen = quieted ? labels.usual : labels.quiet;
      _menuTest(
        'a refused «$chosen» shows an error and keeps the entry',
        (tester, app, server) async {
          server.refuseChanges = true;
          await _pumpPeopleRow(tester, app);
          await _openMenu(tester, app);
          final error = find.text(
            lookupL10n(const Locale('en')).errorGenericAction,
          );
          expect(error, findsNothing);
          await _choose(tester, app, chosen);

          expect(server.changes, hasLength(1));
          expect(error, findsOneWidget);
          await _openMenu(tester, app);
          _expectEntry(quieted: quieted);
        },
        quiets: [if (quieted) _manual],
      );
    }
  });

  group('A quiet changed elsewhere shows at the next opening', () {
    for (final (name, before, after) in [
      (
        'an automatic quiet has begun',
        const <Map<String, Object?>>[],
        [
          QuietPeer.quietRow(
            alex.id,
            QuietWire.request,
            QuietWire.automatic,
            _farFuture,
          ),
        ],
      ),
      ('a quiet has ended', [_manual], const <Map<String, Object?>>[]),
    ]) {
      _menuTest('after $name', (tester, app, server) async {
        final socket = StreamController<Map<String, dynamic>>.broadcast();
        final service = InvalidationService.forTesting(socket.stream);
        final relay = service.entityChanges.listen(app.realtime.emitChange);
        await _pumpPeopleRow(tester, app);
        await _openMenu(tester, app);
        _expectEntry(quieted: before.isNotEmpty);
        await _closeMenu(tester, app);

        server.peer.quiets = after;
        socket.add(
          QuietHintWire.frame(
            entity: QuietHintWire.state,
            id: alex.id,
            actor: null,
          ),
        );
        await app.settle();

        await _openMenu(tester, app);
        _expectEntry(quieted: after.isNotEmpty);

        await app.run(() async {
          await relay.cancel();
          await service.dispose();
          await socket.close();
          return null;
        });
      }, quiets: before);
    }
  });

  group('Every way into the person menu reflects the quiet', () {
    _menuTest('a touch long press on a People row', (
      tester,
      app,
      server,
    ) async {
      await _pumpPeopleRow(tester, app);
      await tester.longPress(find.text(alex.displayName));
      await app.settle();

      _expectEntry(quieted: true);
    }, quiets: [_manual]);
  });

  group('The viewer is never offered either entry', () {
    // A row for the viewer, so that an unguarded menu would offer to end it.
    final ownRow = QuietPeer.quietRow(
      accountA.id,
      null,
      QuietWire.manual,
      null,
    );

    void expectNeither() {
      expect(find.text(_labels['en']!.quiet), findsNothing);
      expect(find.text(_labels['en']!.usual), findsNothing);
    }

    _menuTest("the viewer's People row has no menu, another row has "
        '«Quiet forwards»', (tester, app, server) async {
      await _pump(
        tester,
        app,
        const Column(
          children: [
            NetworkPersonCard(profile: accountA, peopleTagsEnabled: true),
            NetworkPersonCard(profile: alex, peopleTagsEnabled: true),
          ],
        ),
      );
      // Only the other person's row carries an overflow button.
      expect(find.byType(PersonMenuButton), findsOneWidget);
      await tester.longPress(find.byType(NetworkPersonCard).first);
      await app.settle();
      expectNeither();

      await _openMenu(tester, app);
      _expectEntry(quieted: false);
    }, quiets: [ownRow]);

    _menuTest("the viewer's offer card menu has neither, another person's "
        'card has «Quiet forwards»', (tester, app, server) async {
      final at = DateTime.utc(2026, 12);
      TimelineHelpOffer offerBy(Profile user) => TimelineHelpOffer(
        user: user,
        message: 'I can help',
        createdAt: at,
        updatedAt: at,
      );
      final state = BeaconViewState(
        beacon: Beacon(
          id: 'B1',
          title: 'T',
          author: maria,
          createdAt: at,
          updatedAt: at,
        ),
        myProfile: accountA,
        helpOffers: [offerBy(accountA), offerBy(alex)],
      );
      final cubit = _BeaconView(state);
      await _pump(
        tester,
        app,
        BeaconPeopleTabBody(
          state: state,
          beaconViewCubit: cubit,
          l10n: lookupL10n(const Locale('en')),
          peopleTagsEnabled: true,
        ),
        beaconView: cubit,
      );
      Finder overflowOf(Profile person) => find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is HelpOfferTile && w.helpOffer.user.id == person.id,
        ),
        matching: find.byType(PersonMenuButton),
      );

      // The viewer's own menu still opens, for its other entries.
      final own = overflowOf(accountA);
      expect(own, findsOneWidget);
      await _openMenu(tester, app, own);
      final forwardPath = find.text(
        lookupL10n(const Locale('en')).helpOffererForwardPathTooltip,
      );
      expect(forwardPath, findsOneWidget);
      expectNeither();
      Navigator.of(tester.element(forwardPath)).pop();
      await app.settle();

      await _openMenu(tester, app, overflowOf(alex));
      _expectEntry(quieted: false);
    }, quiets: [ownRow]);

    _menuTest("the viewer's Post participant row has no menu, another "
        'row has «Quiet forwards»', (tester, app, server) async {
      final at = DateTime.utc(2026, 12);
      BeaconParticipant participant(Profile person) => BeaconParticipant(
        id: 'P-${person.id}',
        beaconId: 'B1',
        userId: person.id,
        userTitle: person.displayName,
        role: BeaconParticipantRoleBits.addressee,
        status: 0,
        roomAccess: RoomAccessBits.admitted,
        createdAt: at,
        updatedAt: at,
        lastSeenRoomAt: at,
      );
      await _pump(
        tester,
        app,
        PostParticipantsList(
          viewerId: accountA.id,
          participants: [participant(accountA), participant(alex)],
          forwardEdges: const <ForwardEdge>[],
          onForwardsGraph: () {},
          peopleTagsEnabled: true,
        ),
      );
      // The viewer's row carries no overflow button; the peer's carries one.
      expect(find.byType(PersonMenuButton), findsOneWidget);
      await tester.longPress(find.text('You'));
      await app.settle();
      expectNeither();

      await _openMenu(tester, app);
      _expectEntry(quieted: false);
    }, quiets: [ownRow]);
  });

  group('The entries fit a small Russian phone with large text', () {
    for (final quieted in [false, true]) {
      final labels = _labels['ru']!;
      final label = quieted ? labels.usual : labels.quiet;
      _menuTest(
        '«$label» is shown in full at 375x667 and text scale 1.3',
        (tester, app, server) async {
          await tester.runAsync(loadBundledBodyFont);
          tester.view.physicalSize = smallPhone;
          const locale = Locale('ru');
          await _pumpPeopleRow(tester, app, locale: locale, textScale: 1.3);
          await _openMenu(tester, app);

          _expectEntry(quieted: quieted, language: 'ru');
          final text = find.text(label);
          await tester.ensureVisible(text);
          await tester.pump();
          expect(
            tester.renderObject<RenderParagraph>(text).didExceedMaxLines,
            isFalse,
          );
          final rect = tester.getRect(text);
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(smallPhone.width));
          expect(rect.bottom, lessThanOrEqualTo(smallPhone.height));
          expect(tester.takeException(), isNull);
        },
        quiets: [if (quieted) _manual],
      );
    }
  });
}

class _BeaconView extends Mock implements BeaconViewCubit {
  _BeaconView(this._state);

  final BeaconViewState _state;

  @override
  BeaconViewState get state => _state;

  @override
  Stream<BeaconViewState> get stream => Stream.value(_state);
}
