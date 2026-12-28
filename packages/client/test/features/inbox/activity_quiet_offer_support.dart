// The question whether to show somebody's forwards more quietly, by what the
// viewer reads and presses in Activity.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/domain/entity/realtime/realtime_entity_change.dart';
import 'package:tentura/features/contacts/domain/use_case/contacts_case.dart';
import 'package:tentura/features/home/ui/widget/friends_navbar_item.dart';
import 'package:tentura/features/home/ui/widget/inbox_navbar_item.dart';

import '../../support/statement_app_harness.dart';
import 'activity_forward_removal_support.dart';

const russian = Locale('ru');

ForwardedItem waitingRequest() =>
    ForwardedItem('Brequest00001', 'Fix the garden fence');

/// Makes [people] known to the server, so that their names can be read.
void introduce(StatementApp app, List<Forwarder> people) {
  for (final person in people) {
    app.peer.people[person.id] = Profile(
      id: person.id,
      displayName: person.name,
    );
  }
}

/// Runs [body] with the app open on [path] while the server lists an offer
/// about each of [offersFrom], in that order.
void quietOfferTest(
  String description, {
  required Future<void> Function(Viewer viewer) body,
  List<Forwarder> offersFrom = const [alexForwards],

  /// The people whose names the server gives out.
  List<Forwarder> known = const [alexForwards, sofiaForwards],

  /// The viewer's own names for people, by their id.
  Map<String, String> contactNames = const {},
  void Function(ForwardsServer server)? arrange,
  List<ForwardedItem> Function()? items,
  String path = activityPath,
  Locale locale = const Locale('en'),
  Size size = tallPhone,
  double textScale = 1,
}) => forwardsTest(
  description,
  path: path,
  locale: locale,
  size: size,
  textScale: textScale,
  items: items ?? () => [waitingRequest()],
  arrange: (app, server) async {
    introduce(app, known);
    offersFrom.forEach(server.addOffer);
    arrange?.call(server);
    if (contactNames.isEmpty) return;
    app.peer.surroundings['myContacts'] = [
      for (final MapEntry(key: id, value: name) in contactNames.entries)
        {
          'subjectId': id,
          'contactName': name,
          'updatedAt': '2026-01-01T12:00:00Z',
        },
    ];
    await app.valueOf(() async {
      await GetIt.I<ContactsCase>().refresh();
      return null;
    });
  },
  body: body,
);

extension QuietOfferOnScreen on Viewer {
  bool get _inRussian => locale.languageCode == 'ru';

  /// What a viewer reads, word for word.
  String questionAbout(String name) => _inRussian
      ? 'Вы не отвечаете на пересылки от $name. Показывать их тише?'
      : "You don't respond to forwards from $name. Show them more quietly?";

  Finder get quieter => find.text(_inRussian ? 'Тише' : 'Quieter');
  Finder get no => find.text(_inRussian ? 'Нет' : 'No');
  Finder get settingsLink => find.text(
    _inRussian
        ? 'Делать это автоматически — в настройках'
        : 'Do this automatically — in Settings',
  );

  /// Any such question, whoever it is about.
  Finder get anyQuestion => find.textContaining(
    _inRussian ? 'Вы не отвечаете на пересылки' : 'respond to forwards from',
  );

  /// The control that closes the question: of those called so, the one that
  /// stands with it. Rows of Activity can be dismissed as well.
  Finder get closeOffer {
    final named = find.byWidgetPredicate((widget) {
      final name = switch (widget) {
        Tooltip(:final message) => message,
        Semantics(:final properties) => properties.label,
        _ => null,
      };
      return name != null &&
          RegExp(
            '^(close|dismiss|закрыть|скрыть)',
            caseSensitive: false,
          ).hasMatch(name);
    }, description: 'the close control of the question');
    Element? around;
    anyQuestion.evaluate().firstOrNull?.visitAncestorElements((ancestor) {
      final holds = find
          .descendant(
            of: find.byElementPredicate((element) => element == ancestor),
            matching: named,
          )
          .evaluate()
          .isNotEmpty;
      if (holds) around = ancestor;
      return !holds;
    });
    return find
        .descendant(
          of: find.byElementPredicate((element) => element == around),
          matching: named,
        )
        .first;
  }

  bool get asks => anyQuestion.evaluate().isNotEmpty;

  /// One whole question about [name] is up and can be answered.
  void expectOffer(String name, {String? reason}) {
    expect(anyQuestion, findsOneWidget, reason: reason);
    for (final part in [
      find.text(questionAbout(name)),
      quieter,
      no,
      settingsLink,
    ]) {
      expect(part.hitTestable(), findsOneWidget, reason: reason);
    }
  }

  void expectNoOffer({String? reason}) {
    for (final part in [anyQuestion, quieter, no, settingsLink]) {
      expect(part, findsNothing, reason: reason);
    }
  }

  /// Lets [time] pass on the clock and on the wire, and calls [look] often
  /// enough to see whatever comes up meanwhile.
  Future<void> watch(Duration time, void Function() look) async {
    const step = Duration(milliseconds: 100);
    for (var passed = Duration.zero; passed < time; passed += step) {
      await app.settle(rounds: 1);
      await tester.pump(step ~/ 2);
      look();
    }
  }

  /// The server tells the viewer's sessions that something about [person] has
  /// changed.
  Future<void> hintAbout(Forwarder person) async {
    server.hint(RealtimeEntityKind.contact, person.id);
    await app.settle(rounds: 20);
  }

  Future<void> toAnotherTab() => press(find.byType(FriendsNavbarItem));
  Future<void> toActivity() => press(find.byType(InboxNavbarItem));

  /// Everything that makes the app read the offers again.
  Future<void> expectNoOfferEverAgain({
    Forwarder about = alexForwards,
  }) async {
    expectNoOffer(reason: 'right after the press');
    await reload();
    expectNoOffer(reason: 'after a refresh');
    await hintAbout(about);
    expectNoOffer(reason: 'after a live hint');
    await toAnotherTab();
    await toActivity();
    expectNoOffer(reason: 'after leaving Activity and returning');
    await watch(const Duration(seconds: 12), expectNoOffer);
  }
}
