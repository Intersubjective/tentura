import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/design_system/tentura_design_system.dart';
import 'package:tentura/domain/entity/beacon_kind.dart';
import 'package:tentura/domain/entity/beacon_room_consts.dart';
import 'package:tentura/features/inbox/domain/entity/post_summary.dart';
import 'package:tentura/features/post_view/ui/widget/post_action.dart';
import 'package:tentura/features/post_view/ui/widget/post_info_sheet.dart';
import 'package:tentura/ui/util/date_format.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import '../../support/phone_surface.dart';
import '../beacon_threads/support/room_body_harness.dart';
import '../beacon_threads/support/room_file_open_support.dart';
import 'support/post_details_harness.dart';
import 'support/post_screen_harness.dart';

Finder _text(String text) => inPostDetails(find.text(text));

Finder _close() => inPostDetails(
  find.byWidgetPredicate(
    (w) =>
        w is Tooltip && w.message == 'Close' || w is Text && w.data == 'Close',
  ),
);

const _reach = 'How the post reached people';
const _fieldHint = 'Show this post on the Field';
const _quickLabels = ['Forward', 'Mute', 'Pin', 'On field'];
const _quickIcons = [
  Icons.north_east,
  Icons.notifications_off_outlined,
  Icons.push_pin_outlined,
  Icons.bubble_chart_outlined,
];

void main() {
  group('Post Details:', () {
    for (final brightness in Brightness.values) {
      testWidgets(
        'phone shows a title and Close instead of repeating the body (${brightness.name})',
        (tester) async {
          await pumpPostScreen(
            tester,
            beacon: fixturePost(),
            viewer: postFixtureAuthor,
            locale: const Locale('en'),
            surface: const Size(390, 844),
            brightness: brightness,
          );
          await tester.tap(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byIcon(Icons.more_vert),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Post details'));
          await tester.pumpAndSettle();

          expect(find.byType(PostInfoSheet), findsOneWidget);
          expect(_text(postFixtureBody), findsNothing);
          expect(_text('Post details').hitTestable(), findsOneWidget);
          expect(_close().hitTestable(), findsOneWidget);
        },
      );

      testWidgets(
        'desktop dialog has a padded title row and Close dismisses without an action (${brightness.name})',
        (tester) async {
          final (:result) = await showFixturePostDetails(
            tester,
            surface: Size(brightness == Brightness.light ? 1000 : 1440, 900),
            brightness: brightness,
          );
          final dialog = find.byType(Dialog);
          expect(dialog, findsOneWidget);
          final title = find.descendant(
            of: dialog,
            matching: find.text('Post details'),
          );
          expect(title.hitTestable(), findsOneWidget);
          final titleRow = find
              .ancestor(of: title, matching: find.byType(Row))
              .first;
          // Dialog itself lays out across the route. Its child marks the top
          // of the content, independent of any card added inside that child.
          final content = find.byWidget(tester.widget<Dialog>(dialog).child!);
          expect(content, findsOneWidget);
          expect(
            tester.getTopLeft(titleRow).dy - tester.getTopLeft(content).dy,
            greaterThanOrEqualTo(24),
          );
          expect(_close().hitTestable(), findsOneWidget);
          await tester.tap(_close());
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
          await expectPostDetailResult(tester, result, null);
        },
      );
    }

    testWidgets(
      'author and exact publish timestamp precede About without a root link or media',
      (tester) async {
        const filename = 'Saturday checklist.pdf';
        await showFixturePostDetails(
          tester,
          messages: [
            fixturePostRootMessage().copyWith(
              attachments: [fileAttachment(fileName: filename)],
            ),
          ],
        );
        expect(
          _text(filename),
          findsNothing,
          reason: 'the root attachment belongs to the Post, not its Details',
        );
        final timestamp =
            '${dateFormatDay(postFixtureCreatedAt, locale: 'en')} '
            '${timeFormatHm(postFixtureCreatedAt, locale: 'en')}';
        // Identify the context row by its publish timestamp, not the duplicate
        // author name in People. Its avatar is allowed; root media is not.
        final time = _text(timestamp);
        expect(time, findsOneWidget);
        final row = find.ancestor(of: time, matching: find.byType(Row)).first;
        expect(
          find.descendant(
            of: row,
            matching: find.text(postFixtureAuthor.shownName),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: row, matching: find.byType(TenturaPhotoCollage)),
          findsNothing,
        );
        expect(
          find.descendant(of: row, matching: find.byType(Image)),
          findsNothing,
        );
        expect(
          find.ancestor(
            of: time,
            matching: find.byWidgetPredicate(
              (w) => w is InkWell && w.onTap != null,
            ),
          ),
          findsNothing,
        );
        expect(
          _text(postFixtureBody),
          findsNothing,
          reason: 'the old tappable root excerpt must not be repeated',
        );
        expect(
          tester.getBottomLeft(row).dy,
          lessThanOrEqualTo(tester.getTopLeft(_text('About this post')).dy),
        );
      },
    );

    testWidgets(
      'About, quick actions, Facts, People, reach, and danger are ordered top to bottom',
      (tester) async {
        await showFixturePostDetails(tester, surface: const Size(1000, 900));
        final positions = <double>[];
        for (final label in [
          'About this post',
          'On field',
          'Facts',
          'People',
          _reach,
          'Delete post',
        ]) {
          final finder = inPostDetails(
            find.textContaining(
              RegExp('^${RegExp.escape(label)}\$', caseSensitive: false),
            ),
          );
          expect(
            finder,
            findsOneWidget,
            reason: 'the $label section is present',
          );
          positions.add(tester.getTopLeft(finder).dy);
        }
        for (var i = 1; i < positions.length; i++) {
          expect(positions[i], greaterThan(positions[i - 1]));
        }
      },
    );

    testWidgets(
      'large text arranges calm inset quick actions in a two-by-two grid',
      (tester) async {
        await showFixturePostDetails(tester, textScale: 1.5);
        final labels = _quickLabels.map(_text).toList();
        final field = tester.element(labels.last);
        expect(MediaQuery.textScalerOf(field).scale(10), 15);
        final centers = [for (final label in labels) tester.getCenter(label)];
        expect(centers[0].dx, closeTo(centers[2].dx, 1));
        expect(centers[1].dx, closeTo(centers[3].dx, 1));
        expect((centers[0].dx - centers[1].dx).abs(), greaterThan(20));
        expect(centers[2].dy, greaterThan(centers[0].dy));
        expect(centers[3].dy, greaterThan(centers[1].dy));
        for (var i = 0; i < _quickIcons.length; i++) {
          final icon = inPostDetails(find.byIcon(_quickIcons[i]));
          // Forwarding's About fact uses the same glyph; the tile icon is
          // the one just above its own label, in the same column.
          final tileIcon = icon.evaluate().where((e) {
            final box = e.renderObject! as RenderBox;
            final center = box.localToGlobal(box.size.center(Offset.zero));
            return (center.dx - centers[i].dx).abs() < 2 &&
                center.dy < centers[i].dy &&
                centers[i].dy - center.dy < 80;
          }).single;
          final glyph = find.byElementPredicate((e) => e == tileIcon);
          expect(
            find.ancestor(of: glyph, matching: find.byType(IconButton)),
            findsNothing,
          );
          // Inspect the painted square associated with this icon, not the
          // color of any shared grid, card, or sheet surface above the tile.
          final surfaces = find
              .ancestor(
                of: glyph,
                matching: find.byWidgetPredicate(
                  (w) => w is DecoratedBox || w is Material || w is Ink,
                ),
              )
              .evaluate()
              .where((e) {
                final box = e.renderObject;
                return box is RenderBox &&
                    (box.size.width - 56).abs() <= 1 &&
                    (box.size.height - 56).abs() <= 1;
              })
              .toList();
          expect(
            surfaces,
            isNotEmpty,
            reason: '${_quickLabels[i]} has a 56×56 tile',
          );
          final colors = surfaces.map(
            (e) => switch (e.widget) {
              DecoratedBox(decoration: BoxDecoration(:final color)) => color,
              Material(:final color) => color,
              Ink(decoration: BoxDecoration(:final color)) => color,
              _ => null,
            },
          );
          expect(
            colors,
            contains(field.tt.inset),
            reason: 'the ${_quickLabels[i]} tile itself uses inset',
          );
        }
      },
    );

    testWidgets(
      'open forwarding explains the permission and offers no Allow forwarding',
      (tester) async {
        await showFixturePostDetails(tester);
        expect(_text('Allow forwarding'), findsNothing);
        expect(_text('Participants can forward this post.'), findsOneWidget);
      },
    );

    for (final author in [true, false]) {
      testWidgets(
        'invite-only forwarding identifies the author and gates the action (${author ? 'author' : 'reader'})',
        (tester) async {
          final (:result) = await showFixturePostDetails(
            tester,
            beacon: fixturePost(forwardPolicy: BeaconForwardPolicyValue.closed),
            viewer: author ? postFixtureAuthor : postFixtureReader,
          );
          final allow = find.widgetWithText(TextButton, 'Allow forwarding');
          if (author) {
            final copy = _text(
              'Only the author can invite people.',
            ).evaluate().length;
            await tapPostDetail(tester, allow);
            await expectPostDetailResult(
              tester,
              result,
              PostAction.allowForwarding,
            );
            expect(copy, 1);
          } else {
            expect(_text('Allow forwarding'), findsNothing);
            expect(_text('Only the author can invite people.'), findsOneWidget);
          }
        },
      );
    }

    for (final canInvite in [true, false]) {
      testWidgets(
        'People counts only admitted members and gates Invite (${canInvite ? 'permitted' : 'not permitted'})',
        (tester) async {
          await showFixturePostDetails(
            tester,
            beacon: fixturePost(viewerCanForward: canInvite),
            participants: [
              roomBodyAdmittedParticipant(
                beaconId: postFixtureId,
                profile: postFixtureAuthor,
                role: BeaconParticipantRoleBits.author,
              ),
              roomBodyAdmittedParticipant(
                beaconId: postFixtureId,
                profile: postFixtureReader,
                role: BeaconParticipantRoleBits.addressee,
              ),
              roomBodyAdmittedParticipant(
                beaconId: postFixtureId,
                profile: postFixtureOther,
              ).copyWith(roomAccess: RoomAccessBits.left),
            ],
          );
          final header = inPostDetails(
            find.byWidgetPredicate(
              (w) => w is TenturaSectionHeader && w.label == 'People',
            ),
          );
          expect(header, findsOneWidget);
          final badge = find.descendant(
            of: header,
            matching: find.widgetWithText(TenturaCountBadge, '2'),
          );
          expect(badge, findsOneWidget);
          final neutral = tester.element(badge).tt.neutralCounter;
          expect(
            find.descendant(
              of: badge,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is DecoratedBox &&
                    w.decoration is BoxDecoration &&
                    (w.decoration as BoxDecoration).color == neutral,
              ),
            ),
            findsOneWidget,
          );
          expect(
            inPostDetails(find.textContaining('Participants ·')),
            findsNothing,
          );
          expect(_text(postFixtureReader.shownName), findsOneWidget);
          expect(_text(postFixtureOther.shownName), findsNothing);
          expect(
            find.descendant(
              of: header,
              matching: find.widgetWithText(TextButton, 'Invite'),
            ),
            canInvite ? findsOneWidget : findsNothing,
          );
          if (!canInvite) expect(_text('Invite'), findsNothing);
        },
      );
    }

    testWidgets('invite uses the authoritatively permitted People action', (
      tester,
    ) async {
      final (:result) = await showFixturePostDetails(tester);
      final invite = find.widgetWithText(TextButton, 'Invite');
      final icon = find
          .descendant(
            of: inPostDetails(invite),
            matching: find.byIcon(Icons.person_add),
          )
          .evaluate()
          .length;
      await tapPostDetail(tester, invite);
      await expectPostDetailResult(tester, result, PostAction.invite);
      expect(icon, 1);
    });

    for (final scale in [1.0, 1.3]) {
      testWidgets(
        'RU 375×667 at ${scale}× wraps the forwarding fact and lays out the full sheet',
        (tester) async {
          await showFixturePostDetails(
            tester,
            surface: kPhoneSurface,
            locale: const Locale('ru'),
            textScale: scale,
          );
          final forwarding = inPostDetails(
            find.byWidgetPredicate(
              (w) =>
                  w is Text &&
                  (w.data?.contains(RegExp(r'пересыл', caseSensitive: false)) ??
                      false) &&
                  (w.data?.length ?? 0) > 20,
            ),
          );
          expect(forwarding, findsOneWidget);
          expect(
            MediaQuery.textScalerOf(tester.element(forwarding)).scale(10),
            closeTo(10 * scale, 0.001),
          );
          final paragraph = tester.renderObject<RenderParagraph>(forwarding);
          final text = paragraph.text.toPlainText();
          final lastCharacter = paragraph.getBoxesForSelection(
            TextSelection(
              baseOffset: text.length - 1,
              extentOffset: text.length,
            ),
          );
          final renderedLines = paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: text.length),
              )
              .map((box) => box.top)
              .toSet();
          expect(
            lastCharacter,
            isNotEmpty,
            reason: 'the end of the forwarding fact is not clipped',
          );
          expect(renderedLines.length, greaterThan(1));
          final end = _text('Удалить пост');
          await tester.ensureVisible(end);
          await tester.pumpAndSettle();
          expect(end.hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(
            _text('О посте'),
            findsOneWidget,
            reason: 'the titled Details sheet is the surface being checked',
          );
        },
      );
    }

    testWidgets(
      'quick tiles return each action and On field explains its destination',
      (tester) async {
        const actions = {
          'Forward': PostAction.forward,
          'Mute': PostAction.mute,
          'Unmute': PostAction.unmute,
          'Pin': PostAction.pin,
          'Unpin': PostAction.unpin,
          'On field': PostAction.showOnField,
        };
        final semantics = tester.ensureSemantics();
        try {
          var fieldDestinationIsDescribed = false;
          for (final MapEntry(key: label, value: action) in actions.entries) {
            final (:result) = await showFixturePostDetails(
              tester,
              summary: PostSummary(
                id: postFixtureId,
                authorId: postFixtureAuthor.id,
                authorName: postFixtureAuthor.shownName,
                rootExcerpt: postFixtureBody,
                lastActivityAt: postFixtureCreatedAt,
                mutedForever: label == 'Unmute',
                pinnedAt: label == 'Unpin' ? postFixtureCreatedAt : null,
              ),
            );
            if (action == PostAction.showOnField) {
              final fieldLabel = _text(label);
              final fieldIcon = inPostDetails(
                find.byIcon(Icons.bubble_chart_outlined),
              );
              await tester.ensureVisible(fieldLabel);
              await tester.pumpAndSettle();
              final parts = [fieldLabel, fieldIcon];
              final centers = parts.map(tester.getCenter).toList();
              final tooltip = inPostDetails(find.byTooltip(_fieldHint));
              fieldDestinationIsDescribed = tooltip.evaluate().any((element) {
                final bounds = tester.getRect(
                  find.byElementPredicate((e) => e == element),
                );
                return centers.any(bounds.contains);
              });
              // The description may be attached to the icon, merged with the
              // visible label, or supplied by the enclosing semantic button.
              for (final part in parts) {
                for (
                  SemanticsNode? node = tester.getSemantics(part);
                  node != null;
                  node = node.parent
                ) {
                  final data = node.getSemanticsData();
                  if (data.label.contains(_fieldHint) ||
                      data.hint.contains(_fieldHint) ||
                      data.tooltip == _fieldHint) {
                    fieldDestinationIsDescribed = true;
                    break;
                  }
                }
              }
            }
            await tapPostDetail(tester, find.text(label));
            await expectPostDetailResult(tester, result, action);
          }
          expect(
            fieldDestinationIsDescribed,
            isTrue,
            reason: 'On field has a destination tooltip or accessible label',
          );
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'reach and danger rows are separated and resolve their own actions',
      (tester) async {
        final (:result) = await showFixturePostDetails(tester);
        final reach = find.ancestor(
          of: find.text(_reach),
          matching: find.byWidgetPredicate(
            (w) => w is ListTile || w is TenturaListRow,
          ),
        );
        expect(
          find.descendant(
            of: inPostDetails(reach),
            matching: find.byIcon(Icons.account_tree_outlined),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: inPostDetails(reach),
            matching: find.byIcon(Icons.chevron_right),
          ),
          findsOneWidget,
        );
        final reachBottom = tester.getBottomLeft(inPostDetails(reach)).dy;
        final delete = _text('Delete post');
        final deleteRow = find.ancestor(
          of: delete,
          matching: find.byWidgetPredicate(
            (w) => w is ListTile || w is TenturaListRow,
          ),
        );
        final deleteTop = tester.getTopLeft(deleteRow).dy;
        final sectionGap = tester.element(delete).tt.sectionGap;
        expect(
          inPostDetails(find.byType(Divider)).evaluate().any((element) {
            final box = element.renderObject! as RenderBox;
            final y = box.localToGlobal(box.size.center(Offset.zero)).dy;
            return y >= reachBottom && y <= deleteTop;
          }),
          isTrue,
        );
        final deleteColor = tester.widget<Text>(delete).style?.color;
        final danger = tester.element(delete).tt.danger;
        await tapPostDetail(tester, reach);
        await expectPostDetailResult(tester, result, PostAction.forwardsGraph);

        for (final (label, action) in [
          ('Delete post', PostAction.delete),
          ('Leave post', PostAction.leave),
          ('Report', PostAction.complain),
        ]) {
          final (:result) = await showFixturePostDetails(
            tester,
            viewer: action == PostAction.delete
                ? postFixtureAuthor
                : postFixtureReader,
            viewerRole: BeaconParticipantRoleBits.addressee,
          );
          // Use the report icon to test the action independently of its copy.
          await tapPostDetail(
            tester,
            action == PostAction.complain
                ? find.byIcon(Icons.flag_outlined)
                : find.text(label),
          );
          await expectPostDetailResult(tester, result, action);
        }
        expect(deleteColor, danger);
        expect(
          deleteTop - reachBottom,
          greaterThanOrEqualTo(sectionGap),
          reason:
              'the danger zone needs a section gap in addition to the divider',
        );
      },
    );

    testWidgets('closed invite-only posts do not offer to change forwarding', (
      tester,
    ) async {
      await showFixturePostDetails(
        tester,
        beacon: fixturePost(
          forwardPolicy: BeaconForwardPolicyValue.closed,
        ).copyWith(status: BeaconStatus.closed),
      );
      expect(_text('Allow forwarding'), findsNothing);
      expect(_text('Only the author can invite people.'), findsOneWidget);
    });
  });
}
