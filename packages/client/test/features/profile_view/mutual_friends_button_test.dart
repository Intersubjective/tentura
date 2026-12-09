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
  @override
  Future<List<Profile>> fetchMutualFriends(String userId) async =>
      throw Exception(_rawError);
}

/// #495 review: a failed mutual-friends load shows a friendly error bar, not
/// the raw exception text.
void main() {
  setUp(() {
    GetIt.I.registerSingleton<Logger>(Logger('mutual-friends-test'));
  });

  tearDown(() async {
    await GetIt.I.reset();
  });

  testWidgets(
    'loading mutual friends shows five faces and counts the rest in one pile',
    (tester) async {
      await usePhoneSurface(tester);
      const locale = Locale('ru');
      final sent = <WireSent>[];
      await tester.runAsync(
        () => withRemoteWire(
          {
            'MutualFriendsFetch': {
              '__typename': 'query_root',
              'mutualFriends': [
                for (var i = 0; i < 7; i++)
                  {
                    '__typename': 'user',
                    'id': 'friend-$i',
                    'displayName': 'Друг $i',
                    'trusts_viewer': true,
                    'is_mutual_friend': true,
                    'scores': <Object>[],
                    'image': null,
                    'user_presence': null,
                    'user_availability': null,
                  },
              ],
            },
          },
          sent,
          (remote) async {
            GetIt.I.registerSingleton<MutualFriendsRepository>(
              MutualFriendsRepository(remote),
            );
            await tester.pumpWidget(
              MaterialApp(
                locale: locale,
                theme: TenturaTheme.light(),
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                home: const Scaffold(body: MutualFriendsButton(userId: 'u1')),
              ),
            );
            await tester.tap(find.text(lookupL10n(locale).showMutualFriends));
            final overflow = find.text('+2');
            for (var i = 0; i < 40 && overflow.evaluate().isEmpty; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 25));
              await tester.pump(const Duration(milliseconds: 25));
            }
            expect(sent.single.operationName, 'MutualFriendsFetch');
            expect(sent.single.variables, {'id': 'u1'});
          },
        ),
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

  for (final language in const ['en', 'ru']) {
    testWidgets('a failed load shows the friendly error, not the raw '
        'exception ($language)', (tester) async {
      GetIt.I.registerSingleton<MutualFriendsRepository>(
        _FailingMutualFriendsRepository(),
      );
      late L10n l10n;
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          theme: TenturaTheme.light(),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                l10n = L10n.of(context)!;
                return const MutualFriendsButton(userId: 'u1');
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text(l10n.showMutualFriends));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.textContaining(l10n.errorGenericAction, findRichText: true),
        findsOneWidget,
      );
      expect(
        find.textContaining(_rawError, findRichText: true),
        findsNothing,
      );
    });
  }
}
