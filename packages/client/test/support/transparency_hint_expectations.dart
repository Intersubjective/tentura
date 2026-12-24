import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/components/tentura_modal_bottom_sheet_route.dart';

import 'phone_surface.dart';

const forwardVisibilityCopy =
    'People who can see you and this Request will see by name that you forwarded it.';
const confirmationVisibilityCopy =
    'People who can see you and this Request will see by name that you confirmed their help.';
const anonymousConfirmationVisibilityCopy =
    'Your name will not be shown with this confirmation.';
const anonymousConfirmationVisibilityCopyRu =
    'Твоё имя не будет видно в подтверждении помощи.';
const visibilityLinkEn = 'Who can see this';
const visibilityLinkRu = 'Кто это видит';
const showMyNameCopy = 'Show my name';
const anonymousCopy = 'Anonymous';
const confirmationAttributionOptions = [showMyNameCopy, anonymousCopy];

// The adaptive sheet uses MediaQuery's view size, not the binding's
// logical layout override from setSurfaceSize.
void useDisclosurePhoneSurface(WidgetTester tester) {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = kPhoneSurface;
  addTearDown(tester.view.reset);
}

Finder get visibilityLink => find.text(visibilityLinkEn);

bool hasVisibilityDisclosure(String copy) =>
    find.text(copy).evaluate().length == 1 &&
    visibilityLink.evaluate().length == 1;

Map<String, dynamic> _messages(String locale) =>
    jsonDecode(File('l10n/app_$locale.arb').readAsStringSync())
        as Map<String, dynamic>;

String russianConfirmationAttributionCopy(String english) =>
    russianVisibilityCopy(
      english,
      // Do not mistake unrelated copy (e.g. anonymous room polls) for a
      // localized confirmation option.
      keyAllowed: (key) =>
          key.startsWith('closure') || key.startsWith('helpTag'),
    );

String russianVisibilityCopy(
  String english, {
  bool Function(String)? keyAllowed,
}) {
  final keys = _messages('en').entries
      .where(
        (entry) =>
            !entry.key.startsWith('@') &&
            entry.value == english &&
            (keyAllowed?.call(entry.key) ?? true),
      )
      .map((entry) => entry.key);
  expect(keys, isNotEmpty, reason: 'English ARB: $english');
  final russian = _messages('ru');
  final translations = keys.map((key) => russian[key]).toSet();
  expect(translations, hasLength(1), reason: 'Russian ARB: $keys');
  final copy = translations.single;
  expect(copy, isA<String>());
  expect((copy as String).trim(), isNotEmpty);
  expect(copy, isNot(english));
  return copy;
}

String expectRussianVisibilityDisclosure(String english) {
  expect(find.text(visibilityLinkRu), findsOneWidget);
  expect(russianVisibilityCopy(visibilityLinkEn), visibilityLinkRu);
  final copy = russianVisibilityCopy(english);
  expect(copy.toLowerCase(), contains('запрос'));
  expect(find.text(copy), findsOneWidget);
  expect(find.text(english), findsNothing);
  expect(visibilityLink, findsNothing);
  return copy;
}

void expectPersistentVisibilityDisclosure(WidgetTester tester, String copy) {
  final hint = find.text(copy);
  expect(hint, findsOneWidget);
  expect(visibilityLink, findsOneWidget);
  final linkElement = tester.element(visibilityLink);
  final ancestors = <Element>{linkElement};
  linkElement.visitAncestorElements((element) {
    ancestors.add(element);
    return true;
  });
  // The smallest region containing both the hint and its link. The page's
  // own Back/Close button and controls in other rows do not belong to it.
  late Element region;
  tester.element(hint).visitAncestorElements((element) {
    if (!ancestors.contains(element)) return true;
    region = element;
    return false;
  });
  expect(
    find.descendant(
      of: find.byWidget(region.widget),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is IconButton ||
            widget is CloseButton ||
            (widget is Tooltip &&
                RegExp(
                  'close|dismiss|show again',
                  caseSensitive: false,
                ).hasMatch(widget.message ?? '')),
      ),
    ),
    findsNothing,
  );
  expect(
    find.descendant(
      of: find.byWidget(region.widget),
      matching: find.textContaining(
        RegExp("close|dismiss|don['’]t show again", caseSensitive: false),
      ),
    ),
    findsNothing,
  );
}

Future<void> expectVisibilityDisclosureFits(
  WidgetTester tester, {
  required String english,
  required String language,
}) async {
  expect(tester.takeException(), isNull);
  final copy = language == 'ru'
      ? expectRussianVisibilityDisclosure(english)
      : english;
  final label = find.text(
    language == 'ru' ? visibilityLinkRu : visibilityLinkEn,
  );
  expect(label, findsOneWidget);
  await tester.ensureVisible(label);
  await tester.pumpAndSettle();
  for (final finder in [find.text(copy), label]) {
    expect(finder, findsOneWidget);
    expect(
      tester.renderObject<RenderParagraph>(finder).didExceedMaxLines,
      isFalse,
    );
  }
  // Measure the interactive box with getSize, not the Text glyph box or
  // the potentially merged semantics node.
  final button = find.ancestor(
    of: label,
    matching: find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
  );
  final link = button.evaluate().isNotEmpty
      ? button.first
      : find
            .ancestor(
              of: label,
              matching: find.byWidgetPredicate(
                (widget) => switch (widget) {
                  InkResponse(:final onTap) ||
                  GestureDetector(:final onTap) => onTap != null,
                  _ => false,
                },
              ),
            )
            .first;
  expect(link.hitTestable(), findsOneWidget);
  expect(tester.getSize(link).height, greaterThanOrEqualTo(48));
  final action = tester.getSemantics(label);
  expect(action.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
  expect(tester.takeException(), isNull);
}

class VisibilityRouteObserver extends NavigatorObserver {
  final pushes = <Route<dynamic>>[];
  final pops = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      pushes.add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      pops.add(route);
}

Future<List<String>> openVisibilitySheet(
  WidgetTester tester,
  VisibilityRouteObserver observer, {
  String language = 'en',
}) async {
  final link = find.text(
    language == 'ru' ? visibilityLinkRu : visibilityLinkEn,
  );
  expect(link, findsOneWidget);
  final page = ModalRoute.of(tester.element(link));
  expect(page, isNotNull);
  final previousPushes = observer.pushes.length;
  final previousPops = observer.pops.length;
  await tester.ensureVisible(link);
  await tester.pumpAndSettle();
  await tester.tap(link);
  await tester.pumpAndSettle();
  expect(observer.pushes, hasLength(previousPushes + 1));
  final modal = observer.pushes.last;
  expect(modal, isA<TenturaModalBottomSheetRoute<dynamic>>());
  expect(observer.pops, hasLength(previousPops));
  expect(page!.isActive, isTrue);

  final copy = [
    for (final element in find.byType(Text).evaluate())
      if (identical(ModalRoute.of(element), modal))
        (element.widget as Text).data ??
            (element.widget as Text).textSpan!.toPlainText(),
  ];
  if (language == 'en') {
    final explanation = copy.join(' ').toLowerCase();
    expect(
      explanation,
      matches(
        RegExp(
          r'(?=[^.]*\b(?:see|view) you(?:r profile)?\b)(?=[^.]*your name)[^.]+',
        ),
      ),
      reason: 'People who may see the actor can see their name',
    );
    expect(
      explanation,
      matches(
        RegExp(r'(?=[^.]*\bonly\b)(?=[^.]*\bread\b)(?=[^.]*\brequest\b)[^.]+'),
      ),
      reason: 'Request details are shown only to viewers who can read it',
    );
    expect(explanation, contains('someone in your network'));
    expect(explanation, contains('a request you cannot see'));
  }

  modal.navigator!.pop();
  await tester.pumpAndSettle();
  expect(observer.pops, hasLength(previousPops + 1));
  expect(observer.pops.last, same(modal));
  expect(observer.pushes, hasLength(previousPushes + 1));
  expect(link, findsOneWidget);
  expect(ModalRoute.of(tester.element(link)), same(page));
  return copy;
}

void expectRussianVisibilitySheet(List<String> english, List<String> russian) {
  final localized = english
      // A stock Material close label can be supplied outside app_*.arb.
      .where((text) => text.trim().isNotEmpty && text != 'Close')
      .map(russianVisibilityCopy);
  expect(russian, containsAll(localized));
  expect(russian.join(' ').toLowerCase(), contains('запрос'));
  expect(
    russian.join(' ').toLowerCase(),
    isNot(english.join(' ').toLowerCase()),
  );
}
