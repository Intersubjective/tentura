import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/attention/entity/attention_feed.dart';
import 'package:tentura/domain/attention/entity/attention_receipt.dart';
import 'package:tentura/domain/entity/profile.dart';
import 'package:tentura/features/updates/ui/widget/updates_feed_tile.dart';
import 'package:tentura/ui/bloc/screen_cubit.dart';
import 'package:tentura/ui/l10n/l10n.dart';

import '../../support/a11y_spoken.dart';
import '../../support/phone_surface.dart';
import '../../ui/effect/fake_ui_effect_port.dart';

const _actor = Profile(id: 'Uanna', displayName: 'Анна');
const _markSeenRu = 'Отметить прочитанным';
const _markUnseenRu = 'Снять отметку о прочтении';

AttentionReceipt _receipt({required bool seen}) => AttentionReceipt(
  id: seen ? 'read-update' : 'unread-update',
  category: 'requestProgress',
  kind: 'helpOfferSubmitted',
  priority: 'normal',
  title: 'Предложена помощь',
  body: 'Уборка сада',
  actionUrl: '/#/view?id=B1',
  createdAt: DateTime.utc(2026, 12, 5),
  seenAt: seen ? DateTime.utc(2026, 12, 6) : null,
  collapsedCount: 1,
  presentationKey: 'help_offer_submitted',
  presentationPayloadJson: '{}',
  surface: AttentionSurface.activity,
  actorUserId: _actor.id,
  beaconId: 'B1',
  itemKind: AttentionItemKind.requestActivity,
);

void main() {
  for (final seen in [false, true]) {
    final state = seen ? 'read' : 'unread';
    final label = seen ? _markUnseenRu : _markSeenRu;
    final icon = seen
        ? Icons.mark_email_unread_outlined
        : Icons.mark_email_read_outlined;

    testWidgets(
      '$state update shows and announces its mark action on a Russian phone at 1.3× text scale',
      (tester) async {
        // The window too: the row has another layout from 600 px up.
        tester.view
          ..physicalSize = kPhoneSurface
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final screen = ScreenCubit.local(FakeUiEffectPort());
        addTearDown(screen.close);
        final actions = <String>[];
        await tester.pumpWidget(
          BlocProvider<ScreenCubit>.value(
            value: screen,
            child: MaterialApp(
              locale: const Locale('ru'),
              theme: TenturaTheme.light(),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: TenturaResponsiveScope(child: child!),
              ),
              home: Scaffold(
                body: UpdatesFeedTile(
                  receipt: _receipt(seen: seen),
                  actor: _actor,
                  onTap: () => actions.add('open'),
                  onMarkSeen: () => actions.add('mark seen'),
                  onMarkUnseen: () => actions.add('mark unread'),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final tile = find.byType(UpdatesFeedTile);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(0, 666));
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(tile));
        await tester.pump();
        expect(tester.takeException(), isNull);

        // The read row's More button also carries the mark-unread tooltip.
        final action = find.descendant(
          of: tile,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is IconButton &&
                widget.tooltip == label &&
                !(widget.icon is Icon &&
                    (widget.icon as Icon).icon == Icons.more_horiz),
            description: 'mark action with tooltip "$label"',
          ),
        );
        expect(action, findsOneWidget);
        final announced = tester.getSemantics(action);
        expect(spokenTextOf(announced), label);
        expect(
          announced.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
        final markIcon = find.descendant(
          of: action,
          matching: find.byType(Icon),
        );

        await tester.tap(action);
        await tester.pump();
        expect(actions, [seen ? 'mark unread' : 'mark seen']);
        expect(tester.takeException(), isNull);
        expect(
          tester.widget<Icon>(markIcon).icon,
          icon,
          reason: 'The mark action uses a mark-email icon',
        );
        expect(
          find.descendant(
            of: tile,
            matching: find.byIcon(Icons.visibility_outlined),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: tile,
            matching: find.byIcon(Icons.visibility_off_outlined),
          ),
          findsNothing,
        );
      },
    );
  }
}
