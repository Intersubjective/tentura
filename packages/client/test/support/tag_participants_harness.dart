import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_participant.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/beacon_view/ui/bloc/beacon_view_cubit.dart';
import 'package:tentura/features/beacon_view/ui/widget/beacon_view_app_bar_overflow.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura_root/domain/entity/beacon_access.dart';

import '../features/beacon_view/beacon_view_screen_harness.dart';

const tagParticipantsEn = 'Tag participants';
const tagParticipantsRu = 'Отметить участников';
// Match the promises independently, not one particular translation. The copy
// can be split into several Text widgets or say the facts in another order.
final _explanationFacts = {
  'en': <String, String>{
    'creates a personal tag':
        r'(?=.*\b(?:personal|private|your own)\b)(?=.*\btag\b)(?=.*\b(?:creat\w*|new|mak\w*)\b)',
    'applies it to every other Request participant':
        r'(?=.*\b(?:all|every|each|the other|everyone else)\b)(?=.*\brequest\b)(?=.*\b(?:participant\w*|member\w*|people|person)\b)(?=.*(?:\b(?:other|else)\b|\bexcept you\b|\bnot yourself\b|\bexcluding you\b))(?=.*\b(?:appl\w*|add\w*|assign\w*|give|put|tagg\w*)\b)',
    'only the viewer sees it':
        r'\bonly\s+(?:you\b|visible to you\b)|\bvisible\s+(?:to you only|only to you)\b|\bno one else (?:can|will) see\b',
    'nobody is notified':
        r'\b(?:nobody|no one|no-one)\b[^.!?]*(?:notif\w*|alert\w*)|\bno\s+(?:notifications?|alerts?)\b|\b(?:won.t|will not|aren.t)\s+(?:be notified|receive (?:a )?notification|send notifications?)',
  },
  'ru': <String, String>{
    'creates a personal tag':
        '(?=.*(?:личн|персональн|приватн|ваш собственн))(?=.*тег)(?=.*(?:созда|создан|нов[ыо]|появит))',
    'applies it to every other Request participant':
        '(?=.*(?:все[мх]?|кажд))(?=.*запрос)(?=.*(?:участник|люд|человек))(?=.*(?:остальн|други|кроме вас|без вас))(?=.*(?:добав|постав|примен|присво|получ|отмет))',
    'only the viewer sees it':
        r'(?:только|лишь)\s+(?:вы|вам|для вас)(?![а-яё])|кроме вас[^.!?]*не увид',
    'nobody is notified':
        '(?:никто|никому)[^.!?]*уведомл[её]н|уведомл[её]н[^.!?]*(?:не (?:буд|получ|отправ|прид)|никто|никому)|без уведомл[её]н',
  },
};

RegExp _copyPattern(String pattern) =>
    RegExp(pattern, caseSensitive: false, dotAll: true);

String _dialogText(WidgetTester tester) => tester
    .widgetList<Text>(inTagDialog(find.byType(Text)))
    .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
    .join(' ');

void expectTagParticipantsExplanation(WidgetTester tester, Locale locale) {
  final copy = _dialogText(tester);
  for (final fact in _explanationFacts[locale.languageCode]!.entries) {
    expect(copy, matches(_copyPattern(fact.value)), reason: fact.key);
  }
}

/// The opening explanation is the personal/private tag copy, not a field
/// caption or the dialog's title.
Finder tagParticipantsExplanationStart(Locale locale) => inTagDialog(
  find.textContaining(
    _copyPattern(
      locale.languageCode == 'ru'
          ? '(?:личн|персональн|приватн|ваш собственн)'
          : r'\b(?:personal|private|your own)\b',
    ),
  ),
);

void expectPlainTagEditor(WidgetTester tester) {
  expect(tagDialog, findsOneWidget);
  expect(tagNameField, findsOneWidget);
  expect(tagStack, findsNothing);
  final copy = _dialogText(tester);
  for (final facts in _explanationFacts.values) {
    for (final fact in facts.entries) {
      expect(copy, isNot(matches(_copyPattern(fact.value))), reason: fact.key);
    }
  }
}

const tagAnn = Profile(id: kBeaconViewHarnessAuthorId, displayName: 'Ann');
const tagBob = Profile(id: 'bob', displayName: 'Bob');
const tagCarol = Profile(id: 'carol', displayName: 'Carol');
const tagEve = Profile(id: 'eve', displayName: 'Eve');

BeaconViewState tagParticipantsState({
  Profile viewer = tagBob,
  BeaconAccessLevel access = BeaconAccessLevel.member,
  BeaconKind kind = BeaconKind.request,
  List<Profile> helpers = const [tagBob, tagCarol, tagEve],
  String id = kBeaconViewHarnessBeaconId,
}) {
  final base = beaconViewHarnessAuthorState(beaconId: id);
  return base.copyWith(
    beacon: base.beacon.copyWith(
      author: tagAnn,
      accessLevel: access,
      kind: kind,
    ),
    myProfile: viewer,
    admittedHelperRoster: helpers,
    roomParticipants: [
      base.roomParticipants.single.copyWith(userTitle: tagAnn.displayName),
      for (final p in helpers)
        BeaconParticipant(
          id: 'participant-${p.id}',
          beaconId: id,
          userId: p.id,
          userTitle: p.displayName,
          role: kind == BeaconKind.post
              ? BeaconParticipantRoleBits.addressee
              : BeaconParticipantRoleBits.helper,
          status: BeaconParticipantStatusBits.admitted,
          roomAccess: RoomAccessBits.admitted,
          createdAt: kBeaconViewHarnessNow,
          updatedAt: kBeaconViewHarnessNow,
        ),
    ],
  );
}

class _OverflowCubit extends Mock implements BeaconViewCubit {
  _OverflowCubit(this.state);

  @override
  final BeaconViewState state;
}

Finder get requestOverflow =>
    find.byKey(TestIds.key(TestIds.beaconOverflowMenu));
Finder get tagDialog => find.byType(AlertDialog);
Finder get tagStack => inTagDialog(find.byType(TenturaAvatarStack));
Finder get tagNameField => find.byKey(const ValueKey('tag-editor-name'));
Finder get tagGlyphField => find.byKey(const ValueKey('tag-editor-glyph'));
Finder get tagSave => find.byKey(const ValueKey('tag-editor-save'));
Finder inTagDialog(Finder matching) =>
    find.descendant(of: tagDialog, matching: matching);

Future<void> openRequestOverflow(WidgetTester tester) async {
  expect(requestOverflow, findsOneWidget);
  expect(requestOverflow.hitTestable(), findsOneWidget);
  await tester.tap(requestOverflow);
  await tester.pumpAndSettle();
}

Future<void> selectTagParticipants(WidgetTester tester, String label) async {
  final action = find.text(label);
  expect(action, findsOneWidget, reason: 'The Request menu offers $label');
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
  expect(tagDialog, findsOneWidget);
}

/// Mounts the production Request toolbar action and real dialog route without
/// unrelated screen content, so browser/phone tests can isolate dialog layout.
Future<void> pumpTagParticipantsOverflow(
  WidgetTester tester, {
  required BeaconViewState state,
  BeaconViewCubit? cubit,
  Locale locale = const Locale('en'),
  TextScaler scaler = TextScaler.noScaling,
  bool peopleTagsEnabled = kPeopleTagsEnabled,
}) async {
  final screen = ScreenCubit.local();
  addTearDown(screen.close);
  await tester.pumpWidget(
    MaterialApp(
      theme: TenturaTheme.light(),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      locale: locale,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: scaler),
        child: TenturaResponsiveScope(child: child!),
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Align(
            alignment: AlignmentDirectional.topEnd,
            child: beaconViewAppBarOverflow(
              context: context,
              state: state,
              cubit: cubit ?? _OverflowCubit(state),
              screenCubit: screen,
              l10n: lookupL10n(locale),
              onAuthorManageStatus: () async {},
              onActivityLog: () {},
              inRoomSurface: false,
              onItemsTabRefresh: () {},
              peopleTagsEnabled: peopleTagsEnabled,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}
