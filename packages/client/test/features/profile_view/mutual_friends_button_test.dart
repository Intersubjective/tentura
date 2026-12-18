import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:logging/logging.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/profile_view/data/repository/mutual_friends_repository.dart';
import 'package:tentura/features/profile_view/ui/widget/mutual_friends_button.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/phone_surface.dart';
import '../../support/remote_wire_harness.dart';

const _rawError = 'GraphQL error: permission check failed on mutual_friends';

final class _FailingMutualFriendsRepository implements MutualFriendsRepository {
  final requestedIds = <String>[];

  @override
  Future<List<Profile>> fetchMutualFriends(String userId) async {
    requestedIds.add(userId);
    throw Exception(_rawError);
  }
}

void main() {
  setUp(() {
    GetIt.I.registerSingleton<Logger>(Logger('mutual-friends-test'));
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  // Preserve the existing profile avatar-stack regression independently of
  // the populated, empty, and retry states tested below.
  testWidgets(
    'mutual trust shows five faces and counts the rest in one pile',
    (tester) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      await _pumpMutualFriendsFromWire(
        tester,
        [for (var i = 0; i < 7; i++) 'Друг $i'],
        locale: locale,
        loaded: find.text('+2'),
      );
      final button = find.byType(MutualFriendsButton);
      final faces = find.descendant(
        of: button,
        matching: find.byType(TenturaAvatar),
      );
      expect(
        tester.widgetList<TenturaAvatar>(faces).map((face) => face.profile.id),
        [for (var i = 0; i < 5; i++) 'friend-$i'],
      );
      expect(find.text('+2'), findsOneWidget);
      expect(
        find.descendant(of: button, matching: find.byType(TenturaAvatarStack)),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'the mutual trust card loads on first build without a tap and shows the count and names',
    (
      tester,
    ) async {
      await usePhoneSurface(tester);
      const names = ['Tom', 'Lena', 'Sofia'];
      final namesLine = find.byWidgetPredicate((widget) {
        if (widget is! Text) return false;
        final copy = widget.data ?? widget.textSpan?.toPlainText() ?? '';
        return names.every(copy.contains);
      });
      await _pumpMutualFriendsFromWire(tester, names, loaded: namesLine);
      expect(namesLine, findsOneWidget);
      expect(tester.widget<Text>(namesLine).maxLines, 1);
      expect(
        find.descendant(
          of: find.byType(TenturaCountBadge),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('zero mutual trust shows an empty message with no chevron', (
    tester,
  ) async {
    final message = find.text('No mutual trust yet');
    await _pumpMutualFriendsFromWire(tester, [], loaded: message);
    expect(message, findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
  });

  for (final (language, retryLabel) in const [
    ('en', 'Retry'),
    ('ru', 'Повторить'),
  ]) {
    testWidgets(
      'a failed mutual trust load is recoverable without exposing the raw exception ($language)',
      (
        tester,
      ) async {
        final repository = _FailingMutualFriendsRepository();
        GetIt.I.registerSingleton<MutualFriendsRepository>(repository);
        await _pumpButton(tester, Locale(language));
        final retry = find.descendant(
          of: find.byType(MutualFriendsButton),
          matching: find.text(retryLabel),
        );
        await _expectRetryAfterFetch(tester, repository, retry, attempts: 1);
        if (language == 'en') {
          expect(
            find.descendant(
              of: find.byType(MutualFriendsButton),
              matching: find.textContaining(
                RegExp('couldn.t load', caseSensitive: false),
              ),
            ),
            findsOneWidget,
          );
        }
        expect(
          find.textContaining(_rawError, findRichText: true),
          findsNothing,
        );
        await tester.tap(retry);
        await _expectRetryAfterFetch(tester, repository, retry, attempts: 2);
        expect(
          find.textContaining(_rawError, findRichText: true),
          findsNothing,
        );
      },
    );
  }
}

Future<void> _expectRetryAfterFetch(
  WidgetTester tester,
  _FailingMutualFriendsRepository repository,
  Finder retry, {
  required int attempts,
}) async {
  // A deferred first-frame fetch (or an error displayed on a later frame)
  // is still eager, provided the card gets there without a load tap.
  for (var frame = 0; frame < 40; frame++) {
    await tester.pump(const Duration(milliseconds: 25));
    if (repository.requestedIds.length >= attempts &&
        retry.evaluate().isNotEmpty) {
      break;
    }
  }
  expect(repository.requestedIds, List.filled(attempts, 'u1'));
  expect(retry, findsOneWidget);
}

Future<void> _pumpMutualFriendsFromWire(
  WidgetTester tester,
  List<String> names, {
  required Finder loaded,
  Locale locale = const Locale('en'),
}) async {
  final sent = <WireSent>[];
  await tester.runAsync(
    () => withRemoteWire(
      {'MutualFriendsFetch': _mutualFriendsWire(names)},
      sent,
      (remote) async {
        GetIt.I.registerSingleton<MutualFriendsRepository>(
          MutualFriendsRepository(remote),
        );
        await _pumpButton(tester, locale);
        // Let the real Ferry request complete, without tapping the card.
        for (var i = 0; i < 40 && loaded.evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump(const Duration(milliseconds: 25));
        }
        expect(
          sent
              .where((request) => request.operationName == 'MutualFriendsFetch')
              .map((request) => request.variables),
          [
            {'id': 'u1'},
          ],
        );
      },
    ),
  );
  expect(tester.takeException(), isNull);
}

Future<void> _pumpButton(WidgetTester tester, Locale locale) =>
    tester.pumpWidget(
      MaterialApp(
        locale: locale,
        theme: TenturaTheme.light(),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const TenturaResponsiveScope(
          child: Scaffold(body: MutualFriendsButton(userId: 'u1')),
        ),
      ),
    );

Map<String, dynamic> _mutualFriendsWire(List<String> names) => {
  '__typename': 'query_root',
  'mutualFriends': [
    for (final (index, name) in names.indexed)
      {
        '__typename': 'user',
        'id': 'friend-$index',
        'displayName': name,
        'trusts_viewer': true,
        'is_mutual_friend': true,
        'scores': <Object>[],
        'image': null,
        'user_presence': null,
        'user_availability': null,
      },
  ],
};
