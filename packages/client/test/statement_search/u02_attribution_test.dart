// Attributed statements on both profile screens and in their detail, from the
// server's answer through the production client to what is drawn and spoken.

// The action slots are looked up at run time, so that this suite compiles (and
// fails on the missing behaviour) before they exist. The contract: both
// `ProfileViewScreen` and `ProfileScreen` take the optional widgets
// `statementsAction` (in their statement section) and `statementDetailAction`
// (in the statement detail they open).

import 'dart:convert';
import 'dart:io';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/auth/ui/bloc/auth_cubit.dart';
import 'package:tentura/features/profile/ui/bloc/profile_cubit.dart';
import 'package:tentura/features/profile/ui/screen/profile_screen.dart';
import 'package:tentura/features/profile_view/ui/screen/profile_view_screen.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/navigation/app_navigator.dart';
import 'package:tentura/ui/util/ui_utils.dart';

import '../support/a11y_spoken.dart';
import '../support/fake_app_navigator.dart';
import '../support/mock_stack_router_scope.dart';
import '../support/statement_app_harness.dart';
import '../support/statement_copy.dart';

const _en = Locale('en');
const _ru = Locale('ru');

const _marias = 'Alex helped me set up PostgreSQL.';
const _alexs = 'I repair bicycles and old radios.';
const _mine = 'I can lend a trailer and drive it.';
const _aboutMe = 'Vera explains tax forms patiently.';
const _requestId = 'Brequest00001';
const _requestTitle = 'Move the database';
const _notFound = 1002;

const _sectionSlot = Key('statements-action');
const _detailSlot = Key('statement-detail-action');

final _named = profileRow('1', author: maria, text: _marias);
final _self = profileRow('2', author: alex, text: _alexs);
final _linked = profileRow(
  '1',
  author: maria,
  text: _marias,
  requestId: _requestId,
  requestTitle: _requestTitle,
);
final _ownSelf = profileRow(
  '3',
  author: accountA,
  subject: accountA,
  text: _mine,
);
final _ownOther = profileRow(
  '4',
  author: maria,
  subject: accountA,
  text: _aboutMe,
);

/// The server's answers: [rows] as the list, and each of them by revision.
void _serve(StatementApp app, List<Map<String, Object?>> rows) =>
    servePublished(
      app.peer,
      () => rows,
      notFound: const PeerRejection(_notFound),
    );

FakeAppNavigator _fakeNavigator() {
  final navigator = FakeAppNavigator();
  GetIt.I.pushNewScope(
    init: (scope) => scope.registerSingleton<AppNavigator>(navigator),
  );
  return navigator;
}

/// Where the app was asked to go: the method and every argument of each call.
List<String> _destinations(FakeAppNavigator navigator) => [
  for (final intent in navigator.intents) '${intent.method} ${intent.args}',
];

Future<void> _mount(
  WidgetTester tester,
  StatementApp app,
  Widget screen, {
  required Profile shown,
  Locale locale = _en,
  bool dark = false,
}) async {
  await app.closeProfile();
  await tester.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      locale: locale,
      theme: dark ? TenturaTheme.dark() : TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      builder: (context, child) => MultiBlocProvider(
        providers: [
          BlocProvider<AuthCubit>.value(value: GetIt.I<AuthCubit>()),
          BlocProvider<SettingsCubit>.value(value: GetIt.I<SettingsCubit>()),
          BlocProvider<ProfileCubit>.value(value: GetIt.I<ProfileCubit>()),
        ],
        child: TenturaResponsiveScope(child: child!),
      ),
      home: wrapWithMockStackRouter(
        Builder(
          builder: (context) => switch (screen) {
            final AutoRouteWrapper wrapper => wrapper.wrappedRoute(context),
            // The own profile takes the app-wide screen cubit from the home.
            _ => localScreenCubitScope(child: screen),
          },
        ),
      ),
    ),
  );
  await app.until(
    'the profile of ${shown.displayName} is on screen',
    () => find
        .textContaining(shown.displayName, findRichText: true)
        .evaluate()
        .isNotEmpty,
  );
  await app.settle();
}

Widget _peerScreen([Map<Symbol, Object?> slots = const {}]) =>
    Function.apply(ProfileViewScreen.new, const [], {#id: alex.id, ...slots})
        as Widget;

Widget _ownScreen([Map<Symbol, Object?> slots = const {}]) =>
    Function.apply(ProfileScreen.new, const [], slots) as Widget;

/// Alex's profile with [rows] as the server's statements.
Future<void> _openPeer(
  WidgetTester tester,
  StatementApp app,
  List<Map<String, Object?>> rows, {
  Locale locale = _en,
  bool dark = false,
  Map<Symbol, Object?> slots = const {},
}) async {
  _serve(app, rows);
  await _mount(
    tester,
    app,
    _peerScreen(slots),
    shown: alex,
    locale: locale,
    dark: dark,
  );
}

/// The signed-in account's own profile.
Future<void> _openOwn(
  WidgetTester tester,
  StatementApp app,
  List<Map<String, Object?>> rows, {
  Locale locale = _en,
  bool dark = false,
  Map<Symbol, Object?> slots = const {},
}) async {
  _serve(app, rows);
  await _mount(
    tester,
    app,
    _ownScreen(slots),
    shown: accountA,
    locale: locale,
    dark: dark,
  );
}

/// The part of [matching] that is on the topmost route.
Finder _onTop(Finder matching) {
  final wanted = matching.evaluate().toSet();
  return find.byElementPredicate(
    (element) =>
        wanted.contains(element) &&
        (ModalRoute.of(element)?.isCurrent ?? false),
    description: '$matching on the topmost route',
  );
}

List<String> _topTexts(WidgetTester tester) => [
  for (final element in _onTop(find.byType(RichText)).evaluate())
    if ((element.widget as RichText).text.toPlainText(
          includePlaceholders: false,
        )
        case final text when RegExp(r'\p{L}', unicode: true).hasMatch(text))
      text,
];

String _read(WidgetTester tester) =>
    [...textsOnScreen(tester), ...spokenNodes()].join('\n');

NavigatorState _navigator(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);

/// Activates the words of a statement and waits for its detail to be on top.
Future<void> _openDetail(
  WidgetTester tester,
  StatementApp app,
  String words,
) async {
  final page = ModalRoute.of(tester.element(findWords(words)))!;
  // The account reads a statement about itself from its own lists.
  int reads() =>
      app.peer.callsTo('statementProfileDetail').length +
      app.peer.callsTo('statementReviewList').length;
  final before = reads();
  await tester.ensureVisible(findWords(words));
  await tester.pump();
  await tester.tap(findWords(words));
  await app.until(
    'the detail of "$words" opens',
    () => !page.isCurrent && reads() > before,
  );
  await app.settle();
}

Future<void> _closeAll(WidgetTester tester, StatementApp app) async {
  _navigator(tester).popUntil((route) => route.isFirst);
  await app.settle();
}

Future<void> _tap(
  WidgetTester tester,
  StatementApp app,
  Finder target,
) async {
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await app.settle();
}

/// What [language] calls the messages whose English text matches [english].
Set<String> _catalog(Locale language, RegExp english) {
  Map<String, dynamic> read(String code) =>
      jsonDecode(File('l10n/app_$code.arb').readAsStringSync())
          as Map<String, dynamic>;
  final source = read('en');
  final target = read(language.languageCode);
  return {
    for (final MapEntry(:key, :value) in source.entries)
      if (!key.startsWith('@') && value is String && english.hasMatch(value))
        if (target[key] case final String message) message,
  };
}

/// The Report action of the statement detail, as a label or an icon button.
Finder _report([Locale locale = _en]) {
  final labels = _catalog(locale, RegExp(r'^Report( this)?( statement)?$'));
  return _onTop(
    find.byWidgetPredicate(
      (widget) => switch (widget) {
        final RichText text => labels.contains(
          copyOf(text.text.toPlainText()),
        ),
        IconButton(:final tooltip) => labels.contains(tooltip),
        _ => false,
      },
      description: 'Report',
    ),
  );
}

final _viewProfile = find.textContaining(
  RegExp("View .+['’]s profile"),
  findRichText: true,
);

final _viewMaria = find.textContaining(
  RegExp("View Maria Novak['’]s profile"),
  findRichText: true,
);

/// Everything the page draws besides the app bar, with where it is drawn.
List<String> _layout(WidgetTester tester) {
  final parts = <String>[];
  for (final element
      in find
          .descendant(
            of: find.byType(CustomScrollView),
            matching: find.byWidgetPredicate((_) => true),
          )
          .evaluate()) {
    if (element.renderObject case final RenderBox box when !box.size.isEmpty) {
      final part = switch (element.widget) {
        final RichText text => copyOf(text.text.toPlainText()),
        Divider() || VerticalDivider() => '<divider>',
        ProgressIndicator() => '<progress>',
        TenturaTechCard() || TenturaTechCardStatic() || Card() => '<card>',
        _ => '',
      };
      if (part.isEmpty || part.startsWith('On Tentura since')) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      parts.add('$part @${rect.top.round()} h${rect.height.round()}');
    }
  }
  return parts;
}

void _relationshipChanged(StatementApp app) => app.realtime.emitChange(
  const RealtimeEntityChange(
    kind: RealtimeEntityKind.relationship,
    aggregateId: 'Urelation0001',
    operation: RealtimeOperation.update,
    source: RealtimeChangeSource.serverInvalidation,
  ),
);

Future<void> _refreshList(StatementApp app) async {
  final before = app.peer.callsTo('statementProfileList').length;
  _relationshipChanged(app);
  await app.until(
    'the statements are read again',
    () => app.peer.callsTo('statementProfileList').length > before,
  );
  await app.settle();
}

/// The server still reports the retired capability evidence about Alex.
void _serveCapabilityEvidence(StatementApp app) {
  app.peer.surroundings['subjectiveTags'] = [
    for (final (slug, tier) in [
      ('transport', 'ownOutcome'),
      ('pets', 'networkOutcome'),
      ('legal_navigation', 'ownRouting'),
      ('tools', 'networkSeed'),
    ])
      {
        '__typename': 'v2_TagProjection',
        'subjectUserId': alex.id,
        'tagSlug': slug,
        'tier': tier,
      },
  ];
  app.peer.surroundings['personCapabilityCues'] = {
    '__typename': 'v2_v2_PersonCapabilityCuesPayload',
    'privateLabels': <String>[],
    'forwardReasonsByMe': <Object>[],
    'commitRoles': <Object>[],
    'closeAckByMe': <Object>[],
    'closeAckAboutMe': <Object>[],
    'viewerVisible': [
      {
        '__typename': 'v2_ViewerVisibleCapability',
        'slug': 'storage',
        'hasManualLabel': true,
      },
    ],
  };
}

/// The viewer keeps one private tag, [name], on Alex.
void _servePrivateTag(StatementApp app, String name) {
  app.peer.surroundings['personTags'] = [
    {
      '__typename': 'PersonTag',
      'id': 'Ta',
      'name': name,
      'glyph': '🏡',
      'color': 1,
      'ord': 1,
      'count': 1,
      'countOffField': 0,
    },
  ];
  app.peer.surroundings['personTagMemberships'] = [
    {
      '__typename': 'PersonTagMembership',
      'tagId': 'Ta',
      'personIds': [alex.id],
      'inherited': <Object>[],
    },
  ];
  app.peer.surroundings['personTagsOf'] = {
    '__typename': 'v2_PersonTagsOf',
    'own': ['Ta'],
    'auto': <Object>[],
  };
}

/// Neither drawn nor spoken: a drill-down can be opened only by a control that
/// names its tag or tier.
void _expectNoCapabilityEvidence(WidgetTester tester) {
  final semantics = tester.ensureSemantics();
  final everything = _read(tester);
  for (final gone in [
    'Seen helping with',
    'Can help with',
    // The tier labels and the note of the evidence sheet, as the retired
    // catalog worded them.
    'You confirmed',
    'Network confirmed',
    'You forwarded',
    'Network suggested',
    'This is your personal view, built from your own experience',
    'Transport',
    'Pets',
    'Legal navigation',
    'Tools',
    'Storage',
  ]) {
    expect(findWords(gone), findsNothing, reason: gone);
    expect(everything, isNot(contains(gone)), reason: gone);
  }
  expect(find.byType(FilterChip), findsNothing);
  expect(find.text('Edit'), findsNothing);
  semantics.dispose();
}

void main() {
  group('Capability evidence on a profile', () {
    statementTest(
      'is not shown for a friend, whether or not statements exist',
      (tester, app) async {
        _serveCapabilityEvidence(app);
        await _openPeer(tester, app, []);
        _expectNoCapabilityEvidence(tester);
        expect(findWords('How Alex Stone can help'), findsNothing);

        await _openPeer(tester, app, [_named]);
        _expectNoCapabilityEvidence(tester);
        expect(findWords('How Alex Stone can help'), findsOneWidget);
      },
    );

    statementTest(
      'goes without taking private tags, trust, Requests or Network along',
      (tester, app) async {
        _serveCapabilityEvidence(app);
        _servePrivateTag(app, 'Neighbours');
        await _openPeer(tester, app, [_named]);

        expect(
          find.textContaining(
            RegExp('network', caseSensitive: false),
            findRichText: true,
          ),
          findsWidgets,
          reason: 'The Network menu',
        );
        for (final kept in [
          'Neighbours',
          'Your private tags',
          'Add tag',
          'You trust them',
          'Send a request',
          'Invite tree',
          'Requests from this person',
        ]) {
          expect(findWords(kept), findsOneWidget, reason: kept);
        }
        _expectNoCapabilityEvidence(tester);
      },
    );
  });

  statementTest(
    'the own profile keeps identity editing, availability and menus beside '
    'its statements',
    (tester, app) async {
      final navigator = _fakeNavigator();
      await _openOwn(tester, app, [_ownSelf]);

      expect(findWords(_mine), findsOneWidget);
      expect(findWords(accountA.displayName), findsWidgets);
      final l10n = lookupL10n(_en);
      for (final kept in [
        l10n.profileBioEmptyPrompt,
        'Invite tree',
        l10n.showBeacons,
        l10n.myFactsTitle,
        l10n.labelSettings,
      ]) {
        expect(findWords(kept), findsOneWidget, reason: kept);
      }
      expect(find.text(l10n.availabilityChangeAction), findsOneWidget);
      await _tap(tester, app, find.text(l10n.profileOverflowEdit));
      expect(_destinations(navigator).join(), contains(kPathProfileEdit));
    },
  );

  group('Attribution on another person’s profile', () {
    for (final (order, rows) in [
      ('written by others first', [_named, _self]),
      ('written by the subject first', [_self, _named]),
    ]) {
      statementTest(
        'keeps the server’s order, $order, and only a named author leads to a '
        'profile',
        (tester, app) async {
          final navigator = _fakeNavigator();
          await _openPeer(tester, app, rows);

          double top(Finder finder) => tester.getTopLeft(finder).dy;
          final selfLabel = findCopy(StatementCopy(_en).selfDescription, [
            alex.displayName,
          ]);
          final author = findWords(maria.displayName);
          expect(findWords(_marias), findsOneWidget);
          expect(findWords(_alexs), findsOneWidget);
          expect(author, findsOneWidget);
          expect(selfLabel, findsOneWidget);
          final blocks = [
            (rows.indexOf(_named), [top(findWords(_marias)), top(author)]),
            (rows.indexOf(_self), [top(findWords(_alexs)), top(selfLabel)]),
          ]..sort((a, b) => a.$1.compareTo(b.$1));
          expect(
            blocks.first.$2.reduce((a, b) => a > b ? a : b),
            lessThan(blocks.last.$2.reduce((a, b) => a < b ? a : b)),
            reason: 'Words and author of one row never straddle another row',
          );

          await tester.ensureVisible(selfLabel);
          await tester.tap(selfLabel, warnIfMissed: false);
          await app.settle();
          expect(
            _destinations(navigator).where((to) => to.contains('rofile')),
            isEmpty,
            reason: 'A self-description has no author to go to',
          );
          await _closeAll(tester, app);

          await _tap(tester, app, author);
          final destination = _destinations(navigator).single;
          expect(destination.toLowerCase(), contains('profile'));
          expect(destination, contains(maria.id));
          expect(destination, isNot(contains(alex.id)));
        },
      );
    }
  });

  group('The statement detail', () {
    statementTest(
      'reads the chosen revision and shows its words, author and Request, each '
      'leading where it names',
      (tester, app) async {
        final navigator = _fakeNavigator();
        await _openPeer(tester, app, [_self, _linked]);

        await _openDetail(tester, app, _marias);
        expect(app.peer.callsTo('statementProfileDetail').single.args, {
          'revisionId': 'R-1',
        });
        expect(_onTop(findWords(_marias)), findsOneWidget);
        expect(_onTop(findWords(maria.displayName)), findsWidgets);
        expect(_onTop(findWords(_requestTitle)), findsOneWidget);
        expect(_onTop(findWords(_alexs)), findsNothing);
        expect(_read(tester), isNot(contains(_requestId)));

        await _tap(tester, app, _onTop(_viewMaria));
        expect(_destinations(navigator).single, contains(maria.id));
        expect(_destinations(navigator).single, isNot(contains(alex.id)));

        navigator.intents.clear();
        await _closeAll(tester, app);
        await _openDetail(tester, app, _marias);
        await _tap(tester, app, _onTop(findWords(_requestTitle)));
        expect(_destinations(navigator).single, contains(_requestId));
      },
    );

    statementTest(
      'of a self-description is labelled so and offers no author profile',
      (tester, app) async {
        await _openPeer(tester, app, [_named, _self]);
        await _openDetail(tester, app, _alexs);

        expect(app.peer.callsTo('statementProfileDetail').single.args, {
          'revisionId': 'R-2',
        });
        expect(_onTop(findWords(_alexs)), findsOneWidget);
        expect(
          _onTop(
            findCopy(StatementCopy(_en).selfDescription, [alex.displayName]),
          ),
          findsOneWidget,
        );
        expect(_onTop(_viewProfile), findsNothing);
        expect(_onTop(findWords(maria.displayName)), findsNothing);
      },
    );

    statementTest(
      'gives no hint of a Request the server left out in part or whole',
      (tester, app) async {
        final semantics = tester.ensureSemantics();
        await _openPeer(tester, app, [_named]);
        await _openDetail(tester, app, _marias);
        final unlinked = _topTexts(tester);
        final spoken = spokenNodes();
        expect(unlinked.join('\n'), contains(_marias));
        expect(unlinked.join('\n'), contains(maria.displayName));
        await _closeAll(tester, app);

        for (final (half, answer) in [
          ('id only', {..._named, 'requestId': _requestId}),
          ('title only', {..._named, 'requestTitle': _requestTitle}),
          ('neither', _named),
        ]) {
          await _openPeer(tester, app, [_linked]);
          app.peer.answers['statementProfileDetail'] = (_) => answer;
          await _openDetail(tester, app, _marias);

          expect(_topTexts(tester), unlinked, reason: half);
          expect(spokenNodes(), spoken, reason: half);
          // The detail only: the list behind a sheet keeps its own link.
          final everything = [
            ..._topTexts(tester),
            ...spokenNodes(),
          ].join('\n');
          for (final hidden in [
            _requestId,
            _requestTitle,
            'related request',
          ]) {
            expect(
              everything.toLowerCase(),
              isNot(contains(hidden.toLowerCase())),
              reason: half,
            );
          }
          for (final chrome in [
            find.byType(Divider),
            find.byWidgetPredicate(
              (w) =>
                  w is Icon &&
                  [
                    Icons.link,
                    Icons.link_outlined,
                    Icons.link_rounded,
                  ].contains(w.icon),
            ),
          ]) {
            expect(_onTop(chrome), findsNothing, reason: half);
          }
          await _closeAll(tester, app);
        }
        semantics.dispose();
      },
    );
  });

  group('Reporting a statement', () {
    statementTest(
      'sends the opened revision once, nothing about the profile, and confirms',
      (tester, app) async {
        final navigator = _fakeNavigator();
        final writes = <String>[];
        var watching = false;
        app.peer.intercept = (request) {
          if (watching && request.body.isNotEmpty) {
            final body = jsonDecode(request.body);
            if (body is Map && '${body['query']}'.startsWith('mutation')) {
              writes.add('${body['operationName']}');
            }
          }
          return null;
        };
        await _openPeer(tester, app, [_named, _self]);
        final page = textsOnScreen(tester);
        await _openDetail(tester, app, _alexs);
        final detail = textsOnScreen(tester);

        watching = true;
        await _tap(tester, app, _report());

        expect(app.peer.callsTo('statementReport').single.args, {
          'revisionId': 'R-2',
        });
        expect(writes, ['StatementReport'], reason: 'Nothing else is written');
        expect(_destinations(navigator).join(), isNot(contains('complaint')));
        final added = textsBeyond(textsOnScreen(tester), [...detail, ...page]);
        expect(added, isNotEmpty, reason: 'The report is confirmed');
        for (final text in added) {
          expect(
            StatementCopy(_en).knows(text, [alex.displayName, _alexs]),
            isTrue,
            reason: 'Not in the catalog: $text',
          );
        }
      },
    );

    statementTest(
      'that fails says so, keeps the statement and is resent only on request',
      (tester, app) async {
        await _openPeer(tester, app, [_named, _self]);
        final page = textsOnScreen(tester);
        await _openDetail(tester, app, _marias);
        var before = textsOnScreen(tester);
        await _tap(tester, app, _report());
        final confirmation = textsBeyond(textsOnScreen(tester), [
          ...before,
          ...page,
        ]);
        expect(confirmation, isNotEmpty);

        await _openPeer(tester, app, [_named, _self]);
        app.peer.calls.clear();
        app.peer.answers['statementReport'] = connectionLost;
        await _openDetail(tester, app, _marias);
        before = textsOnScreen(tester);
        await _tap(tester, app, _report());
        await app.settle(rounds: 20);

        final after = textsOnScreen(tester);
        final error = textsBeyond(after, [...before, ...page]);
        expect(error, isNotEmpty, reason: 'The failure is explained');
        for (final text in error) {
          expect(
            StatementCopy(_en).knows(text, [alex.displayName, _marias]),
            isTrue,
            reason: 'Not in the catalog: $text',
          );
        }
        for (final text in confirmation) {
          expect(after, isNot(contains(text)), reason: 'Not confirmed');
        }
        expect(findWords(_marias), findsWidgets);
        expect(app.peer.callsTo('statementReport'), hasLength(1));

        tester
            .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
            .removeCurrentSnackBar();
        await app.settle();
        // Neither leaving the detail nor coming back resends it.
        await _closeAll(tester, app);
        await _openDetail(tester, app, _marias);
        await app.settle(rounds: 20);
        expect(app.peer.callsTo('statementReport'), hasLength(1));
        await _tap(tester, app, _report());
        expect(
          [
            for (final call in app.peer.callsTo('statementReport')) call.args,
          ],
          [
            {'revisionId': 'R-1'},
            {'revisionId': 'R-1'},
          ],
        );
      },
    );

    statementTest('is not offered on the viewer’s own words', (
      tester,
      app,
    ) async {
      final mine = profileRow('5', author: accountA, text: _mine);
      await _openPeer(tester, app, [mine]);
      expect(findWords(_mine), findsOneWidget);
      expect(find.text('My statement'), findsOneWidget);
      expect(_report(), findsNothing);
    });

    statementTest(
      'is also absent if the published words load before the author card',
      (
        tester,
        app,
      ) async {
        final mine = profileRow('5', author: accountA, text: _mine);
        _serve(app, [mine]);
        app.peer.answers['statementOwnList'] = (_) => [];
        await _mount(tester, app, _peerScreen(), shown: alex);
        expect(find.text('Your statement'), findsOneWidget);
        await _openDetail(tester, app, _mine);
        expect(_onTop(find.text('Your statement')), findsOneWidget);

        expect(_onTop(findWords(_mine)), findsOneWidget);
        expect(_report(), findsNothing);
      },
    );
  });

  group('A statement the viewer loses access to', () {
    for (final (which, lost, kept) in [
      ('first', _linked, _self),
      ('last', _self, _linked),
    ]) {
      statementTest(
        'leaves no row or separator behind when it is the $which of two',
        (tester, app) async {
          final rows = which == 'first' ? [lost, kept] : [kept, lost];
          await _openPeer(tester, app, [kept]);
          final alone = _layout(tester);
          await _openPeer(tester, app, rows);
          expect(findWords(_marias), findsOneWidget);
          expect(findWords(_alexs), findsOneWidget);

          _serve(app, [kept]);
          await _refreshList(app);

          expect(_layout(tester), alone);
        },
      );
    }

    statementTest(
      'leaves no heading, card or gap when none remain',
      (tester, app) async {
        await _openPeer(tester, app, []);
        final none = _layout(tester);
        await _openPeer(tester, app, [_linked, _self]);

        _serve(app, []);
        await _refreshList(app);

        expect(_layout(tester), none);
        expect(findWords('How Alex Stone can help'), findsNothing);
      },
    );

    void expectGone(WidgetTester tester) {
      final everything = _read(tester);
      for (final gone in [_marias, maria.displayName, _requestTitle]) {
        expect(everything, isNot(contains(gone)));
      }
      expect(_report(), findsNothing);
    }

    statementTest(
      'is not shown by a detail the server refuses, nor by the profile after',
      (tester, app) async {
        final semantics = tester.ensureSemantics();
        await _openPeer(tester, app, [_linked, _self]);
        app.peer.answers['statementProfileDetail'] = (_) {
          _serve(app, [_self]);
          throw const PeerRejection(_notFound);
        };
        await tester.tap(findWords(_marias));
        await app.until(
          'the detail is asked for',
          () => app.peer.callsTo('statementProfileDetail').isNotEmpty,
        );
        await app.settle();
        expectGone(tester);

        await _closeAll(tester, app);
        expectGone(tester);
        expect(findWords(_alexs), findsOneWidget);
        semantics.dispose();
      },
    );

    statementTest(
      'disappears from an open detail and from the profile behind it',
      (tester, app) async {
        final semantics = tester.ensureSemantics();
        await _openPeer(tester, app, [_linked, _self]);
        await _openDetail(tester, app, _marias);
        expect(_report(), findsOneWidget);

        _serve(app, [_self]);
        await _refreshList(app);
        expectGone(tester);

        await _closeAll(tester, app);
        expectGone(tester);
        expect(findWords(_alexs), findsOneWidget);
        semantics.dispose();
      },
    );
  });

  group('Statements on the own profile', () {
    /// A section header may set its title in capitals.
    Finder heading(String title) => find.textContaining(
      RegExp(title, caseSensitive: false),
      findRichText: true,
    );

    /// The section heading nearest above [words].
    String headingAbove(WidgetTester tester, String words) {
      final top = tester.getTopLeft(findWords(words)).dy;
      final above =
          <(double, String)>[
              for (final title in ['How I can help', 'What others say'])
                for (final element in heading(title).evaluate())
                  (
                    (element.renderObject! as RenderBox)
                        .localToGlobal(Offset.zero)
                        .dy,
                    title,
                  ),
            ].where((entry) => entry.$1 < top).toList()
            ..sort((a, b) => a.$1.compareTo(b.$1));
      return above.isEmpty ? 'no heading' : above.last.$2;
    }

    statementTest(
      'are split into what I say about myself and what others say, and only '
      'the latter can be reported',
      (tester, app) async {
        await _openOwn(tester, app, [_ownOther, _ownSelf]);

        for (final read in ['statementOwnList', 'statementReviewList']) {
          expect(app.peer.callsTo(read), isNotEmpty, reason: read);
        }
        expect(headingAbove(tester, _mine), 'How I can help');
        expect(headingAbove(tester, _aboutMe), 'What others say');
        expect(findWords('About me'), findsOneWidget);
        expect(findWords('Self-description'), findsNothing);
        expect(findWords(maria.displayName), findsOneWidget);

        await _openDetail(tester, app, _aboutMe);
        expect(_onTop(findWords(maria.displayName)), findsWidgets);
        expect(_report(), findsOneWidget);
        await _closeAll(tester, app);

        await _openDetail(tester, app, _mine);
        expect(_onTop(findWords('About me')), findsOneWidget);
        expect(_report(), findsNothing);
      },
    );

    statementTest('show a section only when it has statements', (
      tester,
      app,
    ) async {
      await _openOwn(tester, app, [_ownSelf]);
      expect(heading('How I can help'), findsOneWidget);
      expect(heading('What others say'), findsNothing);

      await _openOwn(tester, app, [_ownOther]);
      expect(heading('What others say'), findsOneWidget);
      expect(heading('How I can help'), findsNothing);
      expect(findWords('About me'), findsNothing);

      await _openOwn(tester, app, []);
      expect(heading('What others say'), findsNothing);
      expect(heading('How I can help'), findsNothing);
    });

    statementTest('of the previous account do not survive a switch', (
      tester,
      app,
    ) async {
      const theirs = 'Boris bakes bread for the street.';
      final rows = [
        _ownSelf,
        _ownOther,
        profileRow('6', author: accountB, subject: accountB, text: theirs),
      ];
      await _openOwn(tester, app, rows);
      expect(findWords(_mine), findsOneWidget);
      expect(findWords(_aboutMe), findsOneWidget);

      await app.switchTo(accountB);
      for (final gone in [_mine, _aboutMe, maria.displayName]) {
        expect(findWords(gone), findsNothing, reason: gone);
      }

      await _mount(tester, app, _ownScreen(), shown: accountB);
      expect(findWords(theirs), findsOneWidget);
      expect(findWords(_mine), findsNothing);
      expect(findWords(_aboutMe), findsNothing);
    });
  });

  group('Statement action slots', () {
    var sectionTaps = 0;
    var detailTaps = 0;
    final slots = <Symbol, Object?>{
      #statementsAction: TextButton(
        key: _sectionSlot,
        onPressed: () => sectionTaps++,
        child: const Text('Section extra'),
      ),
      #statementDetailAction: TextButton(
        key: _detailSlot,
        onPressed: () => detailTaps++,
        child: const Text('Detail extra'),
      ),
    };
    setUp(() {
      sectionTaps = 0;
      detailTaps = 0;
    });

    for (final (surface, open, row, words) in [
      ('another person’s profile', _openPeer, _named, _marias),
      ('the own profile', _openOwn, _ownOther, _aboutMe),
    ]) {
      statementTest('on $surface render once and receive taps', (
        tester,
        app,
      ) async {
        await open(tester, app, [], slots: slots);
        expect(find.byKey(_sectionSlot), findsOneWidget);
        expect(find.byKey(_detailSlot), findsNothing);
        await _tap(tester, app, find.byKey(_sectionSlot));
        expect(sectionTaps, 1);

        await open(tester, app, [row], slots: slots);
        expect(find.byKey(_sectionSlot), findsOneWidget);
        expect(find.byKey(_detailSlot), findsNothing);
        await _tap(tester, app, find.byKey(_sectionSlot));
        expect(sectionTaps, 2);

        await _openDetail(tester, app, words);
        expect(_onTop(find.byKey(_detailSlot)), findsOneWidget);
        expect(_onTop(find.byKey(_sectionSlot)), findsNothing);
        await _tap(tester, app, find.byKey(_detailSlot));
        expect(detailTaps, 1);
      });
    }

    statementTest(
      'left empty add no management controls to another person’s profile',
      (tester, app) async {
        final management = find.textContaining(
          RegExp(
            'manage statements|withdraw|remove',
            caseSensitive: false,
          ),
          findRichText: true,
        );
        await _openPeer(tester, app, [_named, _self]);
        expect(findWords(_marias), findsOneWidget);
        expect(management, findsNothing);
        expect(find.text('Edit'), findsNothing);

        await _openDetail(tester, app, _marias);
        expect(_onTop(management), findsNothing);
        expect(_onTop(find.text('Edit')), findsNothing);
        await _closeAll(tester, app);
      },
    );
  });

  group('On a 375x667 phone', () {
    const name = 'Maximiliana Konstantinopolskaya-Featherstonehaugh';
    const quote =
        'Alex spent three evenings with me on the database.\n'
        'We moved every table, checked the backups and wrote down how to '
        'do it again.\nI would ask for this help any time.';
    const title =
        'Move the community library catalogue to a new server before the '
        'winter opening hours begin';
    const author = Profile(id: 'Umaria0000001', displayName: name);

    Map<String, Object?> long(Profile subject) => profileRow(
      '7',
      author: author,
      subject: subject,
      text: quote,
      requestId: _requestId,
      requestTitle: title,
    );

    /// Scrolls [target] into view and checks that it is drawn whole.
    Future<void> expectWhole(WidgetTester tester, Finder target) async {
      if (target.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          target,
          100,
          scrollable: find.byType(Scrollable).first,
        );
      }
      expect(target, findsWidgets);
      await tester.ensureVisible(target.first);
      await tester.pump();
      expect(tester.takeException(), isNull);
      final box = tester.getRect(target.first);
      expect(box.left, greaterThanOrEqualTo(0));
      expect(box.right, lessThanOrEqualTo(smallPhone.width));
      expect(box.top, lessThan(smallPhone.height));
      expect(box.bottom, greaterThan(0));
      if (tester.renderObject(target.first) case final RenderParagraph text) {
        expect(text.didExceedMaxLines, isFalse);
      }
    }

    void expectHitHeight(WidgetTester tester, Finder target) => expect(
      tester.getSemantics(target.first).rect.height,
      greaterThanOrEqualTo(kMinInteractiveDimension),
      reason: '$target',
    );

    void expectThemeColour(
      WidgetTester tester,
      Finder target, {
      bool link = false,
    }) {
      final context = tester.element(target.first);
      final scheme = Theme.of(context).colorScheme;
      // `Text` builds a `RichText`; selectable text is an `EditableText`.
      Color? colourOf(InlineSpan span, Color? inherited) {
        final own = span.style?.color ?? inherited;
        if (span is! TextSpan || (span.text?.isNotEmpty ?? false)) return own;
        for (final child in span.children ?? const <InlineSpan>[]) {
          return colourOf(child, own);
        }
        return own;
      }

      final colour = switch (context.widget) {
        final RichText text => colourOf(text.text, null),
        final EditableText text => text.style.color,
        final other => fail('Not text: $other'),
      };
      expect(
        colour,
        isIn([
          context.tt.text,
          context.tt.textMuted,
          scheme.onSurface,
          scheme.onSurfaceVariant,
          if (link) scheme.primary,
        ]),
        reason: '$target',
      );
    }

    void expectCatalogCopy(List<String> texts, Locale locale) {
      final copy = StatementCopy(locale);
      for (final text in texts) {
        expect(
          copy.knows(text, [quote, name, title, alex.displayName, _mine]),
          isTrue,
          reason: 'Not in the ${locale.languageCode} catalog: $text',
        );
      }
    }

    /// Opens the detail of the long statement and checks all of it.
    Future<void> expectDetailFits(
      WidgetTester tester,
      StatementApp app,
      Locale locale, {
      bool offersProfile = false,
    }) async {
      await _openDetail(tester, app, quote);
      for (final part in [quote, name, title]) {
        await expectWhole(tester, _onTop(findWords(part)));
      }
      expectThemeColour(tester, _onTop(findWords(quote)));
      expectHitHeight(tester, _onTop(findWords(title)));
      await expectWhole(tester, _report(locale));
      expectHitHeight(tester, _report(locale));
      // The author action is specified on another person's profile only.
      if (offersProfile && locale == _en) {
        final view = _onTop(
          find.textContaining(
            RegExp('View .+profile'),
            findRichText: true,
          ),
        );
        await expectWhole(tester, view);
        expectHitHeight(tester, view);
      }
      expectCatalogCopy(_topTexts(tester), locale);
      final before = textsOnScreen(tester);
      await _tap(tester, app, _report(locale));
      final confirmation = textsBeyond(textsOnScreen(tester), before);
      expect(confirmation, isNotEmpty);
      expectCatalogCopy(confirmation, locale);
    }

    for (final locale in [_en, _ru]) {
      for (final dark in [false, true]) {
        final variant =
            '${locale.languageCode}, ${dark ? 'dark' : 'light'} theme';

        statementTest(
          'another person’s statements and their detail fit, in $variant',
          (tester, app) async {
            final semantics = tester.ensureSemantics();
            app.peer.people[author.id] = author;
            await _openPeer(tester, app, [], locale: locale, dark: dark);
            final empty = textsOnScreen(tester);
            await _openPeer(
              tester,
              app,
              [long(alex)],
              locale: locale,
              dark: dark,
            );
            expectCatalogCopy(
              textsBeyond(textsOnScreen(tester), empty),
              locale,
            );
            tester.view.physicalSize = smallPhone;
            await app.settle();

            for (final part in [quote, name, title]) {
              await expectWhole(tester, findWords(part));
              expectHitHeight(tester, findWords(part));
            }
            expectThemeColour(tester, findWords(quote));
            expectThemeColour(tester, findWords(name), link: true);

            await expectDetailFits(
              tester,
              app,
              locale,
              offersProfile: true,
            );
            expect(tester.takeException(), isNull);
            semantics.dispose();
          },
        );

        statementTest(
          'the own statement section and its detail fit, in $variant',
          (
            tester,
            app,
          ) async {
            final semantics = tester.ensureSemantics();
            app.peer.people[author.id] = author;
            await _openOwn(tester, app, [], locale: locale, dark: dark);
            final empty = textsOnScreen(tester);
            await _openOwn(
              tester,
              app,
              [_ownSelf, long(accountA)],
              locale: locale,
              dark: dark,
            );
            expectCatalogCopy(
              textsBeyond(textsOnScreen(tester), empty),
              locale,
            );
            tester.view.physicalSize = smallPhone;
            await app.settle();

            for (final part in [_mine, quote, name, title]) {
              await expectWhole(tester, findWords(part));
            }
            for (final words in [_mine, quote]) {
              await tester.ensureVisible(findWords(words));
              await tester.pump();
              expectHitHeight(tester, findWords(words));
            }
            expectThemeColour(tester, findWords(quote));
            expectThemeColour(tester, findWords(name), link: true);
            await expectDetailFits(tester, app, locale);
            expect(tester.takeException(), isNull);
            semantics.dispose();
          },
        );
      }
    }
  });
}
