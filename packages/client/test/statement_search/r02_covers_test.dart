// Writing a Request or a Post without picking categories: the editors ask only
// for the text, and the cover placeholder is an icon and a color of the
// author's own, saved apart from each other and from any photo.
//
// Every test drives the real screens, cubits, repositories and GraphQL mappers;
// only HTTP and the photo picker are faked. What the author sees after leaving
// is always read back through the server's answer.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura_root/domain/entity/beacon_status.dart';

import 'package:tentura/app/router/root_router.dart';
import 'package:tentura/features/forward/ui/widget/forward_recipient_picker.dart';
import 'package:tentura/ui/l10n/l10n.dart';
import 'package:tentura/ui/test_ids.dart';
import 'package:tentura/ui/widget/pending_attachments.dart';

import '../features/beacon_create/copy_existing_action_test_support.dart';
import '../support/cover_choices.dart';
import '../support/post_lifetime_row.dart';
import '../support/request_cover_harness.dart';
import '../support/typography_expectations.dart' show loadBundledBodyFont;

const _source = 'Bsource00001';
const _parent = 'Bparent00001';
const _post = 'Bpost0000001';
const _draft = 'Bdraft000001';
const _photo = 'Iphoto000001';
const _title = 'Fix the garden gate';
const _body = 'The lower hinge is broken.';

const _heart = {'heroIconId': 'heart', 'heroColorId': 'green'};

final _en = lookupL10n(const Locale('en'));

Map<String, dynamic> _cover(Map<String, dynamic> sent) => {
  for (final key in ['heroIconId', 'heroColorId'])
    if (sent.containsKey(key)) key: sent[key],
};

/// Nothing on screen asks for categories, in either language.
void _expectNoCategories(WidgetTester tester) {
  expect(find.byKey(const Key('BeaconCreate.RequirementsRow')), findsNothing);
  expect(find.byKey(const Key('BeaconCover.ManageCapabilities')), findsNothing);
  expect(
    find.byWidgetPredicate(
      (widget) => switch (widget.key) {
        ValueKey<String>(:final value) =>
          value.startsWith('capability.') ||
              value.startsWith('BeaconCover.Symbol.'),
        _ => false,
      },
      description: 'a category chip or primary symbol option',
    ),
    findsNothing,
  );
  for (final label in [
    'Requirements',
    'Software',
    'Transport',
    'Требования',
    'Софт',
    'Транспорт',
  ]) {
    expect(find.text(label), findsNothing);
  }
  for (final word in ['capabilit', 'возможност']) {
    expect(
      find.textContaining(RegExp(word, caseSensitive: false)),
      findsNothing,
      reason: 'The editor should not mention "$word"',
    );
  }
}

Future<void> _type(WidgetTester tester, Finder field, String text) async {
  await revealEditorControl(tester, field);
  await tester.enterText(field, text);
  await tester.pump();
}

Future<void> _choose(
  WidgetTester tester,
  List<String> names, [
  String language = 'en',
]) async {
  await openCoverChoices(tester, language);
  for (final name in names) {
    await chooseCover(tester, name);
  }
  await finishCover(tester, language);
}

/// The open editor shows both as chosen and draws them on the preview.
Future<void> _expectCover(
  WidgetTester tester,
  String icon,
  String color,
) async {
  await openCoverChoices(tester);
  expect(chosenCover(tester), {icon, color});
  final look = coverLook(tester);
  expect(look.glyph, optionGlyph(tester, icon));
  expect(look.fill, isTinted(color));
  await finishCover(tester);
}

Future<void> _expectNoCoverChosen(WidgetTester tester) async {
  await openCoverChoices(tester);
  expect(chosenCover(tester), isEmpty);
  expect(coverLook(tester), isNeutralCover(tester));
  await finishCover(tester);
}

Future<void> _tapNext(WidgetTester tester) async {
  final next = find.byKey(TestIds.key(TestIds.requestRecipientsTab));
  await tester.ensureVisible(next);
  await tester.tap(next);
  await settleEditor(tester);
}

/// The preview once its photo has been read.
Future<void> _expectPhoto(WidgetTester tester) async {
  await lookAtCover(tester);
  await waitForPhoto(tester);
}

/// The preview draws [glyph] on [color], not a photo.
Future<void> _expectDrawn(
  WidgetTester tester,
  String glyph,
  String color,
) async {
  await lookAtCover(tester);
  await waitForEditorState(
    tester,
    () => coverLook(tester).glyph == glyph,
    description: 'The preview should fall back to the chosen icon',
  );
  expect(coverLook(tester).fill, isTinted(color));
}

/// Reads the glyphs the sheet draws for its icons, then closes everything.
Future<Map<String, String>> _glyphs(WidgetTester tester) async {
  await openCoverChoices(tester);
  final glyphs = {
    for (final name in coverIconNames['en']!) name: optionGlyph(tester, name),
  };
  await finishCover(tester);
  return glyphs;
}

Future<void> _removeOnlyPhoto(WidgetTester tester) async {
  await lookAtCover(tester);
  await revealEditorControl(tester, coverPhotoRemoval());
  await tester.tap(coverPhotoRemoval());
  await settleEditor(tester);
}

void main() {
  group('no editor asks for categories', () {
    for (final (name, route) in [
      ('a new Request', BeaconCreateRoute()),
      ('a published Request', BeaconCreateRoute(editId: _source)),
      ('a copied Request', BeaconCreateRoute(forkSourceId: _source)),
      ('a child Request', BeaconCreateRoute(parentBeaconId: _parent)),
      ('a Request made from a Post', BeaconCreateRoute(parentBeaconId: _post)),
    ]) {
      testWidgets(
        '$name keeps its text, time, cover and place, though old records '
        'carry categories',
        (tester) async {
          final server = CoverServer([
            coverRow(id: _source, legacy: true),
            coverRow(id: _parent, legacy: true),
            coverRow(id: _post, post: true, legacy: true),
          ]);
          await withCoverEditor(tester, server, (router) async {
            await openEditor(tester, router, route);

            expect(requestTitleField, findsOneWidget);
            expect(requestDescriptionField, findsOneWidget);
            for (final row in ['Timing', 'Cover', 'Location']) {
              expect(
                find.byKey(Key('BeaconCreate.${row}Row')),
                findsOneWidget,
                reason: 'The form should keep its $row row',
              );
            }
            _expectNoCategories(tester);

            await openCoverChoices(tester);
            _expectNoCategories(tester);
            expect(
              chosenCover(tester),
              isEmpty,
              reason: 'An old category is never turned into an icon or a color',
            );
          });
        },
      );
    }
  });

  group('categories are never required', () {
    for (final language in ['en', 'ru']) {
      testWidgets(
        'a title and a description are enough for Recipients, and each one '
        'missing is named ($language)',
        (tester) async {
          final locale = Locale(language);
          final l10n = lookupL10n(locale);
          await withCoverEditor(tester, CoverServer(), (router) async {
            await openEditor(tester, router, BeaconCreateRoute());

            await _tapNext(tester);
            expect(find.text(l10n.beaconCreateNextNeedsTitle), findsOneWidget);
            expect(find.text(l10n.titleTooShort), findsOneWidget);

            expect(find.byType(ForwardRecipientPicker), findsNothing);
            await _type(tester, requestTitleField, _title);
            await _tapNext(tester);
            expect(
              find.text(l10n.beaconCreateNextNeedsDescription),
              findsOneWidget,
            );
            expect(find.text(l10n.beaconDescriptionRequired), findsOneWidget);
            expect(find.byType(ForwardRecipientPicker), findsNothing);

            await _type(tester, requestDescriptionField, _body);
            expect(find.text(l10n.beaconCreateNextNeedsTitle), findsNothing);
            expect(
              find.text(l10n.beaconCreateNextNeedsDescription),
              findsNothing,
            );
            _expectNoCategories(tester);
            await _tapNext(tester);
            await waitForEditorState(
              tester,
              () => find.byType(ForwardRecipientPicker).evaluate().isNotEmpty,
              description: 'Next should open Recipients',
            );
          }, locale: locale);
        },
      );
    }

    testWidgets('a published Request with no categories saves its new title', (
      tester,
    ) async {
      final server = CoverServer([coverRow(id: _source)]);
      await withCoverEditor(tester, server, (router) async {
        await openEditor(tester, router, BeaconCreateRoute(editId: _source));
        _expectNoCategories(tester);
        await _type(tester, requestTitleField, _title);
        await tester.tap(find.byKey(const Key('BeaconEdit.SaveChangesButton')));
        final sent = await waitForSave(tester, server, 'BeaconUpdate');
        expect(sent['title'], _title);
        expect(server.rows[_source]!['title'], _title);
      });
    });

    for (final (language, message) in [
      ('en', 'Add a capability first'),
      ('ru', 'Сначала добавьте возможность'),
    ]) {
      testWidgets(
        'an old symbol cover without a category asks for none ($language)',
        (tester) async {
          final server = CoverServer([
            coverRow(id: _draft, status: BeaconStatus.draft, symbolCover: true),
          ]);
          await withCoverEditor(tester, server, (router) async {
            await openEditor(
              tester,
              router,
              BeaconCreateRoute(draftId: _draft),
            );
            expect(find.textContaining(message), findsNothing);
            await openCoverChoices(tester, language);
            expect(find.textContaining(message), findsNothing);
          }, locale: Locale(language));
        },
      );
    }
  });

  group('the cover icon and color', () {
    for (final language in ['en', 'ru']) {
      testWidgets(
        'are five named buttons each, big enough to touch, that say which one '
        'is chosen ($language)',
        (tester) async {
          final icons = coverIconNames[language]!;
          final colors = coverColorNames[language]!;
          await withCoverEditor(tester, CoverServer(), (router) async {
            await openEditor(tester, router, BeaconCreateRoute());
            await openCoverChoices(tester, language);

            expect(choiceNames(tester), {...icons, ...colors});
            expect(
              {for (final name in icons) optionGlyph(tester, name)},
              hasLength(5),
              reason: 'Every icon should look different',
            );
            for (final name in [...icons, ...colors]) {
              final option = spokenButton({name});
              await tester.ensureVisible(option);
              await settleEditor(tester);
              final area = coverTapArea(tester, name);
              expect(area.width, greaterThanOrEqualTo(48), reason: name);
              expect(area.height, greaterThanOrEqualTo(48), reason: name);
              expect(
                find.text(name).evaluate().isNotEmpty ||
                    find.byTooltip(name).evaluate().isNotEmpty,
                isTrue,
                reason: 'Sighted people, too, are told "$name" in words',
              );
            }

            // Each choice replaces the one of its own kind only.
            expect(chosenCover(tester, language), isEmpty);
            for (final icon in icons) {
              await chooseCover(tester, icon);
              expect(chosenCover(tester, language), {icon});
            }
            for (final color in colors) {
              await chooseCover(tester, color);
              expect(chosenCover(tester, language), {icons.last, color});
            }
          }, locale: Locale(language));
        },
      );
    }

    testWidgets(
      'show on the preview at once, one without the other, and Done or a '
      'dismissal keeps them',
      (tester) async {
        await withCoverEditor(tester, CoverServer(), (router) async {
          await openEditor(tester, router, BeaconCreateRoute());
          await openCoverChoices(tester);
          final neutral = coverLook(tester);
          expect(neutral, isNeutralCover(tester));

          await chooseCover(tester, 'Heart');
          final heart = optionGlyph(tester, 'Heart');
          expect(coverLook(tester), (
            glyph: heart,
            fill: neutral.fill,
            photo: false,
          ));

          for (final color in ['Green', 'Purple', 'Blue', 'Orange', 'Yellow']) {
            await chooseCover(tester, color);
            final look = coverLook(tester);
            expect(look.glyph, heart, reason: '$color keeps the heart');
            expect(look.fill, isTinted(color));
          }
          await finishCover(tester);
          await _expectCover(tester, 'Heart', 'Yellow');

          // Dismissed rather than finished.
          await openCoverChoices(tester);
          await chooseCover(tester, 'Music');
          await closeCoverPanels(tester);
          await _expectCover(tester, 'Music', 'Yellow');
        });
      },
    );

    testWidgets('a color alone keeps the default icon', (tester) async {
      await withCoverEditor(tester, CoverServer(), (router) async {
        await openEditor(tester, router, BeaconCreateRoute());
        await openCoverChoices(tester);
        final neutral = coverLook(tester);
        await chooseCover(tester, 'Green');
        expect(coverLook(tester).glyph, neutral.glyph);
        expect(coverLook(tester).fill, isTinted('Green'));
        expect(chosenCover(tester), {'Green'});
      });
    });

    testWidgets('alone never start a draft of an empty Request or Post', (
      tester,
    ) async {
      final server = CoverServer();
      await withCoverEditor(tester, server, (router) async {
        for (final route in <PageRouteInfo>[
          BeaconCreateRoute(),
          PostCreateRoute(),
        ]) {
          await openEditor(tester, router, route);
          await _choose(tester, ['Heart', 'Green']);
          await waitQuietly(tester);
          expect(server.mutations, isEmpty);
        }
      });
    });
  });

  group('Reset', () {
    for (final (name, post) in [('Request', false), ('Post', true)]) {
      testWidgets(
        'returns a $name to the default cover and tells the server so',
        (tester) async {
          final server = CoverServer([
            coverRow(
              id: _draft,
              title: _title,
              description: _body,
              status: BeaconStatus.draft,
              post: post,
              icon: 'heart',
              color: 'green',
            ),
          ]);
          final PageRouteInfo route = post
              ? PostCreateRoute(draftId: _draft)
              : BeaconCreateRoute(draftId: _draft);
          await withCoverEditor(tester, server, (router) async {
            await openEditor(tester, router, route);
            await openCoverChoices(tester);
            expect(chosenCover(tester), {'Heart', 'Green'});

            final reset = coverReset();
            expect(reset, findsOneWidget, reason: 'The sheet offers Reset');
            await tester.ensureVisible(reset);
            await tester.tap(reset);
            await settleEditor(tester);
            await openCoverChoices(tester);
            expect(chosenCover(tester), isEmpty);
            expect(coverLook(tester), isNeutralCover(tester));
            await closeCoverPanels(tester);

            final operation = post ? 'PostUpdateDraft' : 'BeaconUpdateDraft';
            final sent = await waitForSave(tester, server, operation);
            expect(
              _cover(sent),
              {'heroIconId': null, 'heroColorId': null},
              reason: 'An omitted key would leave the old choice in place',
            );
            if (!post) expect(sent['title'], _title);
            expect(sent[post ? 'body' : 'description'], _body);

            await openEditor(tester, router, route);
            expect(
              fieldText(
                tester,
                post ? postBodyField : requestDescriptionField,
              ),
              _body,
            );
            await _expectNoCoverChosen(tester);
          });
        },
      );
    }

    testWidgets(
      'keeps the attached photo on a Post when clearing its cover choices',
      (tester) async {
        final server = CoverServer([
          {
            ...coverRow(
              id: _post,
              post: true,
              status: BeaconStatus.draft,
              description: _body,
              icon: 'heart',
              color: 'green',
            ),
            'post_draft_attachments': [postPhoto('Asaved000001')],
          },
        ]);
        await withCoverEditor(tester, server, (router) async {
          final route = PostCreateRoute(draftId: _post);
          await openEditor(tester, router, route);
          await openCoverChoices(tester);
          expect(chosenCover(tester), {'Heart', 'Green'});
          await tester.ensureVisible(coverReset());
          await tester.tap(coverReset());
          await settleEditor(tester);
          await closeCoverPanels(tester);
          final sent = await waitForSave(tester, server, 'PostUpdateDraft');
          expect(_cover(sent), {'heroIconId': null, 'heroColorId': null});
          expect(sent['body'], _body);
          expect(server.calls('PostDraftAttachmentRemove'), isEmpty);
          await openEditor(tester, router, route);
          expect(find.byType(PendingAttachmentPreview), findsOneWidget);
          await _expectPhoto(tester);
          await openCoverChoices(tester);
          expect(chosenCover(tester), isEmpty);
        });
      },
    );

    testWidgets('leaves the photos of a Request alone', (tester) async {
      final server = CoverServer([
        coverRow(
          id: _draft,
          status: BeaconStatus.draft,
          icon: 'heart',
          color: 'green',
          photo: _photo,
        ),
      ]);
      await withCoverEditor(tester, server, (router) async {
        await openEditor(tester, router, BeaconCreateRoute(draftId: _draft));
        await openCoverChoices(tester);
        await tester.ensureVisible(coverReset());
        await tester.tap(coverReset());
        await settleEditor(tester);
        await closeCoverPanels(tester);
        await waitForSave(tester, server, 'BeaconUpdateDraft');
        await openEditor(tester, router, BeaconCreateRoute(draftId: _draft));
        await _expectPhoto(tester);
        expect(server.rows[_draft]!['cover_image_id'], _photo);
      });
    });
  });

  group('a Request keeps its icon and color', () {
    testWidgets('from its first save to the reopened draft', (tester) async {
      final server = CoverServer();
      await withCoverEditor(tester, server, (router) async {
        await openEditor(tester, router, BeaconCreateRoute());
        await _choose(tester, ['Heart', 'Green']);
        await _type(tester, requestTitleField, _title);
        await _type(tester, requestDescriptionField, _body);
        final sent = await waitForSave(tester, server, 'BeaconCreate');
        expect(_cover(sent), _heart);

        await openEditor(
          tester,
          router,
          BeaconCreateRoute(draftId: server.rows.keys.single),
        );
        expect(fieldText(tester, requestTitleField), _title);
        await _expectCover(tester, 'Heart', 'Green');
      });
    });

    testWidgets(
      'when only the icon, then only the color of a draft changes',
      (tester) async {
        final server = CoverServer([
          coverRow(id: _draft, title: _title, status: BeaconStatus.draft),
        ]);
        await withCoverEditor(tester, server, (router) async {
          await openEditor(tester, router, BeaconCreateRoute(draftId: _draft));
          await _choose(tester, ['Heart']);
          final icon = await waitForSave(tester, server, 'BeaconUpdateDraft');
          expect(icon['heroIconId'], 'heart');
          expect(icon['heroColorId'], isNull);

          await _choose(tester, ['Green']);
          final both = await waitForSave(
            tester,
            server,
            'BeaconUpdateDraft',
            where: (sent) => sent['heroColorId'] != null,
          );
          expect(_cover(both), _heart);
          expect(both['title'], _title);

          await openEditor(tester, router, BeaconCreateRoute(draftId: _draft));
          await _expectCover(tester, 'Heart', 'Green');
        });
      },
    );

    testWidgets('when it is already published', (tester) async {
      final server = CoverServer([coverRow(id: _source)]);
      await withCoverEditor(tester, server, (router) async {
        await openEditor(tester, router, BeaconCreateRoute(editId: _source));
        await _choose(tester, ['Heart', 'Green']);
        await tester.tap(find.byKey(const Key('BeaconEdit.SaveChangesButton')));
        final sent = await waitForSave(tester, server, 'BeaconUpdate');
        expect(_cover(sent), _heart);

        await openEditor(tester, router, BeaconCreateRoute(editId: _source));
        await _expectCover(tester, 'Heart', 'Green');
      });
    });
  });

  group('a Request made from something else', () {
    testWidgets('a copy opens with the source cover and saves it', (
      tester,
    ) async {
      final server = CoverServer([
        coverRow(id: _source, icon: 'sun', color: 'yellow', legacy: true),
      ]);
      await withCoverEditor(tester, server, (router) async {
        await openEditor(
          tester,
          router,
          BeaconCreateRoute(forkSourceId: _source),
        );
        await _expectCover(tester, 'Sun', 'Yellow');
        await _type(tester, requestTitleField, _title);
        final sent = await waitForSave(tester, server, 'BeaconUpdateDraft');
        expect(_cover(sent), {'heroIconId': 'sun', 'heroColorId': 'yellow'});

        final copy = sent['id'] as String;
        expect(copy, isNot(_source));
        await openEditor(tester, router, BeaconCreateRoute(draftId: copy));
        await _expectCover(tester, 'Sun', 'Yellow');
      });
    });

    testWidgets('a child sends its own cover and shows it in its draft', (
      tester,
    ) async {
      final server = CoverServer([
        coverRow(id: _parent, icon: 'music', color: 'orange'),
      ]);
      await withCoverEditor(tester, server, (router) async {
        await openEditor(
          tester,
          router,
          BeaconCreateRoute(parentBeaconId: _parent),
        );
        await _choose(tester, ['Gear', 'Blue']);
        await _type(tester, requestTitleField, _title);
        final sent = await waitForSave(tester, server, 'BeaconChildCreate');
        expect(_cover(sent), {'heroIconId': 'gear', 'heroColorId': 'blue'});

        final child = server.rows.keys.last;
        await openEditor(tester, router, BeaconCreateRoute(draftId: child));
        await _expectCover(tester, 'Gear', 'Blue');
      });
    });

    testWidgets('a child whose first save got no answer keeps the newer icon', (
      tester,
    ) async {
      final server = CoverServer([coverRow(id: _parent)])
        ..loseNextChildReply = true;
      await withCoverEditor(tester, server, (router) async {
        await openEditor(
          tester,
          router,
          BeaconCreateRoute(parentBeaconId: _parent),
        );
        await _choose(tester, ['Gear', 'Blue']);
        await _type(tester, requestTitleField, _title);
        // The first save happens under the open sheet, so the very next one
        // already carries the newer icon.
        await openCoverChoices(tester);
        final first = await waitForSave(tester, server, 'BeaconChildCreate');
        expect(first['heroIconId'], 'gear');
        expect(server.loseNextChildReply, isFalse);
        await chooseCover(tester, 'Sun');
        await finishCover(tester);
        final child = server.rows.keys.last;
        await waitForEditorState(
          tester,
          () => server.rows[child]!['hero_icon_id'] == 'sun',
          description: 'The retry should send the sun: ${server.saves}',
        );
        await waitQuietly(tester);
        expect(server.rows.keys, [_parent, child], reason: 'One child only');
        expect(_cover(server.saves.last), {
          'heroIconId': 'sun',
          'heroColorId': 'blue',
        });
      });
    });

    testWidgets(
      'one from a Post starts without a cover, offers no photo, and sends '
      'the chosen icon and color',
      (tester) async {
        final server = CoverServer([
          coverRow(id: _post, post: true, icon: 'music', color: 'orange'),
        ]);
        await withCoverEditor(tester, server, (router) async {
          await openEditor(
            tester,
            router,
            BeaconCreateRoute(parentBeaconId: _post),
          );
          await _type(tester, requestTitleField, _title);
          await _type(tester, requestDescriptionField, _body);
          await openCoverChoices(tester);
          expect(chosenCover(tester), isEmpty);
          expect(
            find.byKey(const Key('BeaconCover.SourcePhoto')),
            findsNothing,
          );
          expect(find.text(_en.attachImage), findsNothing);
          await chooseCover(tester, 'Heart');
          await chooseCover(tester, 'Green');
          await finishCover(tester);

          await tester.tap(find.byKey(const Key('PostBud.NextButton')));
          await settleEditor(tester);
          final submit = find.byKey(const Key('PostBud.SubmitButton'));
          await waitForEditorState(
            tester,
            () =>
                submit.evaluate().isNotEmpty &&
                tester.widget<FilledButton>(submit).onPressed != null,
            description: 'The invite step should be ready',
          );
          await tester.tap(submit);
          final sent = await waitForSave(tester, server, 'PostBudFromPost');
          expect(sent['title'], _title);
          expect(_cover(sent), _heart);
        });
      },
    );
  });

  group('a Post', () {
    testWidgets(
      'keeps its icon and color in the draft and in a copy, and its text, '
      'photo, lifetime and forwarding stay as they were',
      (tester) async {
        final row = coverRow(
          id: _post,
          post: true,
          description: _body,
          status: BeaconStatus.draft,
        );
        final server = CoverServer([
          {
            ...row,
            'post_lifetime_hours': 24,
            'forward_policy': 0,
            'post_draft_attachments': [postPhoto('Asaved000001')],
          },
        ]);
        await withCoverEditor(tester, server, (router) async {
          Future<void> expectContent(String text) async {
            expect(fieldText(tester, postBodyField), text);
            expect(find.byType(PendingAttachmentPreview), findsOneWidget);
            expect(shownPostLifetime(tester), 24);
            final forwarding = find.byType(SwitchListTile);
            expect(tester.widget<SwitchListTile>(forwarding).value, isFalse);
          }

          await openEditor(tester, router, PostCreateRoute(draftId: _post));
          await _choose(tester, ['Music', 'Orange']);
          final sent = await waitForSave(tester, server, 'PostUpdateDraft');
          expect(sent['id'], _post);
          expect(sent['body'], _body);
          expect(sent['forwardPolicy'], 0);
          expect(sent['lifetimeHours'], 24);
          expect(sent['heroIconId'], 'music');
          expect(sent['heroColorId'], 'orange');
          expect(server.calls('PostDraftAttachmentRemove'), isEmpty);

          await openEditor(tester, router, PostCreateRoute(draftId: _post));
          await expectContent(_body);
          await openCoverChoices(tester);
          expect(chosenCover(tester), {'Music', 'Orange'});
          await finishCover(tester);

          await openEditor(
            tester,
            router,
            PostCreateRoute(forkSourceId: _post),
          );
          await openCoverChoices(tester);
          expect(chosenCover(tester), {'Music', 'Orange'});
          await finishCover(tester);
          await _type(tester, postBodyField, 'Another text.');
          final copied = await waitForSave(
            tester,
            server,
            'PostUpdateDraft',
            where: (sent) => sent['id'] != _post,
          );
          expect(copied['heroIconId'], 'music');
          expect(copied['heroColorId'], 'orange');
          await openEditor(
            tester,
            router,
            PostCreateRoute(draftId: copied['id'] as String),
          );
          await expectContent('Another text.');
          await openCoverChoices(tester);
          expect(chosenCover(tester), {'Music', 'Orange'});
        });
      },
    );

    testWidgets(
      'keeps the photo over a changed icon until the photo is removed',
      (
        tester,
      ) async {
        final server = CoverServer([
          coverRow(
            id: _post,
            post: true,
            status: BeaconStatus.draft,
            icon: 'heart',
            color: 'green',
          ),
        ]);
        await withCoverEditor(tester, server, (router) async {
          await openEditor(tester, router, PostCreateRoute(draftId: _post));
          final glyphs = await _glyphs(tester);
          await _expectDrawn(tester, glyphs['Heart']!, 'Green');

          final attach = find.text(_en.beaconRoomAttachPickImages);
          await revealEditorControl(tester, attach);
          await tester.tap(attach);
          await waitForSave(tester, server, 'PostDraftAttachmentAdd');
          await _expectPhoto(tester);
          await closeCoverPanels(tester);
          await _choose(tester, ['Sun']);
          await _expectPhoto(tester);
          final update = await waitForSave(
            tester,
            server,
            'PostUpdateDraft',
            where: (sent) => sent['heroIconId'] == 'sun',
          );
          expect(update['heroColorId'], 'green');
          expect(server.calls('PostDraftAttachmentRemove'), isEmpty);

          await openEditor(tester, router, PostCreateRoute(draftId: _post));
          await _expectPhoto(tester);
          await closeCoverPanels(tester);
          await openCoverChoices(tester);
          expect(chosenCover(tester), {'Sun', 'Green'});
          await finishCover(tester);
          final attachment = find.byType(PendingAttachmentPreview);
          await revealEditorControl(tester, attachment);
          final remove = find.descendant(
            of: attachment,
            matching: find.byTooltip(
              MaterialLocalizations.of(
                tester.element(attachment),
              ).deleteButtonTooltip,
            ),
          );
          await tester.tap(remove);
          await waitForSave(tester, server, 'PostDraftAttachmentRemove');
          await _expectDrawn(tester, glyphs['Sun']!, 'Green');
          expect(server.rows[_post]!['hero_icon_id'], 'sun');
          expect(server.rows[_post]!['hero_color_id'], 'green');
        });
      },
    );
  });

  group('a cover photo', () {
    testWidgets(
      'covers the icon and color without replacing them, until it is removed',
      (tester) async {
        final server = CoverServer([
          coverRow(
            id: _draft,
            status: BeaconStatus.draft,
            icon: 'heart',
            color: 'green',
          ),
        ]);
        final route = BeaconCreateRoute(draftId: _draft);
        await withCoverEditor(tester, server, (router) async {
          await openEditor(tester, router, route);
          final glyphs = await _glyphs(tester);

          Future<void> addPhoto() async {
            await lookAtCover(tester);
            await tester.tap(find.byKey(const Key('BeaconCover.SourcePhoto')));
            await settleEditor(tester);
            await _expectPhoto(tester);
          }

          // Removed before it is saved.
          await addPhoto();
          await _removeOnlyPhoto(tester);
          await _expectDrawn(tester, glyphs['Heart']!, 'Green');

          // Saved, and still covering a newer icon after reopening.
          await addPhoto();
          await closeCoverPanels(tester);
          await waitForEditorState(
            tester,
            () => server.rows[_draft]!['cover_image_id'] != null,
            description: 'The photo should be saved',
          );
          await waitQuietly(tester);
          expect(_cover(server.saves.last), _heart);
          await openEditor(tester, router, route);
          await _expectPhoto(tester);
          await closeCoverPanels(tester);
          await _choose(tester, ['Sun']);
          await _expectPhoto(tester);
          await closeCoverPanels(tester);
          await waitForSave(
            tester,
            server,
            'BeaconUpdateDraft',
            where: (sent) => sent['heroIconId'] == 'sun',
          );
          expect(server.rows[_draft]!['cover_image_id'], isNotNull);

          // Removed after saving, here and in the reopened draft.
          await _removeOnlyPhoto(tester);
          await _expectDrawn(tester, glyphs['Sun']!, 'Green');
          await closeCoverPanels(tester);
          await waitForEditorState(
            tester,
            () => server.rows[_draft]!['cover_image_id'] == null,
            description: 'The removal should be saved',
          );
          await waitQuietly(tester);
          await openEditor(tester, router, route);
          await _expectCover(tester, 'Sun', 'Green');
        }, picks: [coverPhoto()]);
      },
    );

    testWidgets('that cannot be loaded shows the icon and color', (
      tester,
    ) async {
      final server = CoverServer([
        coverRow(
          id: _draft,
          status: BeaconStatus.draft,
          icon: 'heart',
          color: 'green',
          photo: _photo,
        ),
      ])..photosLoad = false;
      await withCoverEditor(tester, server, (router) async {
        await openEditor(tester, router, BeaconCreateRoute(draftId: _draft));
        final heart = (await _glyphs(tester))['Heart']!;
        await _expectDrawn(tester, heart, 'Green');
      });
    });

    testWidgets('wins on an old record that preferred its symbol', (
      tester,
    ) async {
      final server = CoverServer([
        coverRow(
          id: _draft,
          status: BeaconStatus.draft,
          legacy: true,
          symbolCover: true,
          photo: _photo,
        ),
      ]);
      await withCoverEditor(tester, server, (router) async {
        await openEditor(tester, router, BeaconCreateRoute(draftId: _draft));
        await _expectPhoto(tester);
      });
    });
  });

  group('a draft saved with categories', () {
    for (final photo in [null, _photo]) {
      testWidgets(
        'opens with ${photo == null ? 'the default cover' : 'its photo'}, '
        'saves nothing by itself, and drops only the categories on an edit',
        (tester) async {
          final server = CoverServer([
            {
              ...coverRow(
                id: _draft,
                status: BeaconStatus.draft,
                symbolCover: true,
                photo: photo,
              ),
              'needs': 'software',
              'primary_need_slug': 'software',
              'start_at': '2100-05-01T09:00:00Z',
              'end_at': '2100-05-02T18:00:00Z',
              'lat': 55.5,
              'long': 37.25,
              'address_label': 'Old mill',
            },
          ]);
          await withCoverEditor(tester, server, (router) async {
            await openEditor(
              tester,
              router,
              BeaconCreateRoute(draftId: _draft),
            );
            if (photo == null) {
              expect(
                await lookAtCover(tester),
                isNeutralCover(tester),
              );
            } else {
              await _expectPhoto(tester);
            }
            await closeCoverPanels(tester);
            await openCoverChoices(tester);
            expect(chosenCover(tester), isEmpty);
            await finishCover(tester);
            await waitQuietly(tester);
            expect(server.mutations, isEmpty);

            await _type(tester, requestTitleField, _title);
            final sent = await waitForSave(
              tester,
              server,
              'BeaconUpdateDraft',
            );
            expect(sent.keys, isNot(contains('needs')));
            expect(sent.keys, isNot(contains('primaryNeedSlug')));
            expect(sent['title'], _title);
            expect(sent['description'], 'Two boards came loose.');
            expect(sent['coordinates'], {'lat': 55.5, 'long': 37.25});
            expect(sent['addressLabel'], 'Old mill');
            for (final (key, value) in [
              ('startAt', DateTime.utc(2100, 5, 1, 9)),
              ('endAt', DateTime.utc(2100, 5, 2, 18)),
            ]) {
              expect(DateTime.parse(sent[key] as String), value);
            }
            expect(server.rows[_draft]!['cover_image_id'], photo);
          });
        },
      );
    }
  });

  group('on a phone', () {
    // Text is only cut or not in the real font.
    setUpAll(loadBundledBodyFont);

    for (final language in ['en', 'ru']) {
      for (final (name, route) in <(String, PageRouteInfo Function())>[
        ('Request', BeaconCreateRoute.new),
        ('Post', PostCreateRoute.new),
      ]) {
        testWidgets(
          'the $name form and every cover choice fit and can be tapped '
          '($language)',
          (tester) async {
            await withCoverEditor(
              tester,
              CoverServer(),
              (router) async {
                await openEditor(tester, router, route());
                expect(
                  MediaQuery.sizeOf(tester.element(find.byType(Scaffold).last)),
                  const Size(375, 667),
                );
                expect(tester.takeException(), isNull);
                _expectNoCategories(tester);
                await openCoverChoices(tester, language);
                expect(tester.takeException(), isNull);
                _expectNoCategories(tester);
                expect(
                  find.textContaining(
                    RegExp(
                      language == 'en' ? 'icon' : 'значок|значк|иконк',
                      caseSensitive: false,
                    ),
                  ),
                  findsWidgets,
                );
                expect(
                  find.textContaining(
                    RegExp(
                      language == 'en' ? 'colou?r' : 'цвет',
                      caseSensitive: false,
                    ),
                  ),
                  findsWidgets,
                );

                for (final name in [
                  ...coverIconNames[language]!,
                  ...coverColorNames[language]!,
                ]) {
                  await chooseCover(tester, name);
                  expect(isAnnouncedChosen(tester, name), isTrue);
                  final label = find.descendant(
                    of: spokenButton({name}),
                    matching: find.byType(RichText),
                  );
                  for (final text in tester.renderObjectList<RenderParagraph>(
                    label,
                  )) {
                    expect(
                      text.didExceedMaxLines,
                      isFalse,
                      reason: '$name should not be cut',
                    );
                  }
                }

                final reset = coverReset(language);
                expect(reset, findsOneWidget);
                await tester.ensureVisible(reset);
                await settleEditor(tester);
                await tester.tap(reset);
                await settleEditor(tester);
                await openCoverChoices(tester, language);
                expect(chosenCover(tester, language), isEmpty);
                await finishCover(tester, language);
                expect(tester.takeException(), isNull);
              },
              locale: Locale(language),
              phone: true,
            );
          },
        );
      }
    }
  });
}
