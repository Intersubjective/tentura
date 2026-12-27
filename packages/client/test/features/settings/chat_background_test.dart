@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:tentura/consts.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/features/beacon_threads/ui/widget/room_message_tile.dart';
import 'package:tentura/features/settings/domain/port/settings_repository_port.dart';
import 'package:tentura/features/settings/ui/bloc/settings_cubit.dart';
import 'package:tentura/features/settings/ui/screen/chat_background_screen.dart';
import 'package:tentura/features/settings/ui/screen/settings_screen.dart';
import 'package:tentura/features/settings/ui/widget/chat_background_tile.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/privacy/push_choice_storage_native.dart';
import '../credentials/connected_assistants_test_support.dart';

void main() {
  const locale = Locale('ru');
  final l10n = lookupL10n(locale);

  Finder option(String label) => find.byWidgetPredicate(
    (widget) => widget is TenturaSwatchButton && widget.label == label,
  );
  bool selected(WidgetTester tester, String label) =>
      tester.widget<TenturaSwatchButton>(option(label)).selected;
  Finder row() => find.descendant(
    of: find.byType(SettingsScreen),
    matching: find.widgetWithText(TenturaMenuTile, l10n.chatBackgroundTitle),
  );

  /// The database answers outside the fake clock of the test.
  Future<void> choose(WidgetTester tester, String label) async {
    await tester.ensureVisible(option(label));
    await tester.pump();
    final changed = GetIt.I<SettingsCubit>().stream.first;
    await tester.runAsync(() async {
      await tester.tap(option(label));
      await changed.timeout(const Duration(seconds: 5));
    });
    await settleAccessScreen(tester);
  }

  test('both choices survive recreating the repository', () async {
    final open = newPushChoiceStorage();
    final first = open();
    expect(await first.getChatTintName(), isNull);
    expect(await first.getChatPatternName(), isNull);

    await first.setChatTint(TenturaChatTint.sage.name);
    await first.setChatPattern(TenturaChatPattern.waves.name);
    await first.setChatPattern(TenturaChatPattern.dots.name);

    final reopened = open();
    expect(await reopened.getChatTintName(), 'sage');
    expect(await reopened.getChatPatternName(), 'dots');
  });

  accessWidgetTest('a phone picks a colour and a pattern, and both are kept', (
    tester,
    app,
  ) async {
    await app.start(path: kPathSettings, locale: locale);
    await settleAccessScreen(tester);
    expect(
      find.descendant(
        of: row(),
        matching: find.text(
          '${l10n.chatBackgroundTintNeutral} · '
          '${l10n.chatBackgroundPatternDoodles}',
        ),
      ),
      findsOneWidget,
    );

    await tapAccessControl(tester, row());
    expect(find.byType(ChatBackgroundScreen), findsOneWidget);
    expect(find.byType(SettingsScreen), findsNothing);
    expect(app.router.currentPath, kPathChatBackground);
    expect(selected(tester, l10n.chatBackgroundTintNeutral), isTrue);
    expect(selected(tester, l10n.chatBackgroundPatternDoodles), isTrue);
    final heights = tester.getSize(find.byType(Wrap).last).height;

    await choose(tester, l10n.chatBackgroundTintSand);
    await choose(tester, l10n.chatBackgroundPatternWaves);

    const chosen = (
      tint: TenturaChatTint.sand,
      pattern: TenturaChatPattern.waves,
    );
    expect(selected(tester, l10n.chatBackgroundTintSand), isTrue);
    expect(selected(tester, l10n.chatBackgroundTintNeutral), isFalse);
    expect(selected(tester, l10n.chatBackgroundPatternWaves), isTrue);
    // The mark sits in a corner, off the middle of the picture.
    final mark = find.descendant(
      of: option(l10n.chatBackgroundPatternWaves),
      matching: find.byIcon(Icons.check),
    );
    expect(
      tester
          .getRect(mark)
          .contains(tester.getCenter(option(l10n.chatBackgroundPatternWaves))),
      isFalse,
    );
    // The preview shows the choice behind real bubbles, and nothing moved.
    expect(
      find.ancestor(
        of: find.byType(RoomMessageTile).first,
        matching: find.byWidgetPredicate(
          (widget) => widget is TenturaChatBackground && widget.style == chosen,
        ),
      ),
      findsOneWidget,
    );
    expect(tester.getSize(find.byType(Wrap).last).height, heights);
    final repository = GetIt.I<SettingsRepositoryPort>();
    await tester.runAsync(() async {
      expect(await repository.getChatTintName(), 'sand');
      expect(await repository.getChatPatternName(), 'waves');
    });

    expect(await app.router.maybePop(), isTrue);
    await settleAccessScreen(tester);
    expect(
      find.descendant(
        of: row(),
        matching: find.text(
          '${l10n.chatBackgroundTintSand} · '
          '${l10n.chatBackgroundPatternWaves}',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('every chat below follows the choice from Settings', (
    tester,
  ) async {
    final cubit = _Settings();
    GetIt.I.pushNewScope(
      init: (GetIt scope) => scope.registerSingleton<SettingsCubit>(cubit),
    );
    addTearDown(GetIt.I.popScope);
    addTearDown(cubit.close);
    late TenturaChatBackgroundStyle shown;
    await tester.pumpWidget(
      ChosenChatBackground(
        child: Builder(
          builder: (context) {
            shown = TenturaChatBackgroundScope.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(shown, kTenturaChatBackgroundDefault);

    const chosen = (
      tint: TenturaChatTint.rose,
      pattern: TenturaChatPattern.dots,
    );
    cubit.choose(chosen);
    await tester.pump();
    await tester.pump();
    expect(shown, chosen);
  });
}

class _Settings extends Cubit<SettingsState> implements SettingsCubit {
  _Settings() : super(const SettingsState());

  void choose(TenturaChatBackgroundStyle style) =>
      emit(state.copyWith(chatBackground: style));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
