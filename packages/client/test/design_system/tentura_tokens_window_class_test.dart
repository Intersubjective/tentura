// Prospective token getters need dynamic dispatch on the baseline.
// ignore_for_file: avoid_dynamic_calls

@TestOn('vm')
library;

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tentura/design_system/tentura_radii.dart';
import 'package:tentura/design_system/tentura_spacing.dart';
import 'package:tentura/design_system/tentura_tokens.dart';
import 'package:tentura/design_system/tentura_window_class.dart';

import 'support/token_values.dart';

void main() {
  group('Chat and search layout tokens', () {
    test('compact keeps chat and search metrics', () {
      final tokens = TenturaTokens.light.applyWindowClass(WindowClass.compact);
      expect(tokens.chatWideWidth, 840);
      expect(tokens.chatColumnMaxWidth, 720);
      expect(tokens.bubbleMinWidth, 160);
      expect(tokens.avatarGutter, 40);
      expect(tokens.bubbleFarGutter, 16);
      expect(tokens.mediaMaxWidth, 520);
      expect(tokens.albumGridGap, 4);
      expect(tokens.listRowPadding, TenturaSpacing.listRowPadding);
      expect(tokens.searchBarHeight, TenturaSpacing.searchBar);
      expect(tokens.searchBarRadius, TenturaRadii.searchBar);
      expect(tokens.unreadDotSize, TenturaSpacing.unreadDot);
    });

    test('larger windows size chat media by available width', () {
      final regular = TenturaTokens.light.applyWindowClass(WindowClass.regular);
      final expanded = TenturaTokens.light.applyWindowClass(
        WindowClass.expanded,
      );
      expect(regular.mediaMaxWidth, 520);
      expect(expanded.mediaMaxWidth, 640);
    });
  });

  test('the Request split takes its 57 percent share from a token', () {
    final dynamic expanded = TenturaTokens.light.applyWindowClass(
      WindowClass.expanded,
    );
    final screen = File(
      'lib/features/beacon_view/ui/screen/beacon_view_screen.dart',
    ).readAsStringSync();
    expect(
      '0.57'.allMatches(screen).map((match) => match.start),
      isEmpty,
      reason: 'The Request screen must not hard-code the share',
    );
    expect(
      (
        share: readToken(() => expanded.discussionPaneTargetShare),
        screenUsesShareToken: RegExp(
          r'\bdiscussionPaneTargetShare\b',
        ).hasMatch(screen),
      ),
      (share: 0.57, screenUsesShareToken: true),
      reason: 'TenturaTokens.discussionPaneTargetShare must supply the share',
    );
  });

  group('Responsive layout tokens', () {
    const layouts = [
      (WindowClass.compact, 16.0, 56, 104, null),
      (WindowClass.regular, 24.0, 64, 120, 720),
      (WindowClass.expanded, 32.0, 64, 120, 720),
    ];
    for (final (window, gutter, appBar, heroAvatar, contentWidth) in layouts) {
      group(window.name, () {
        final tokens = TenturaTokens.light.applyWindowClass(window);
        // Only prospective getters use dynamic dispatch so the running tests
        // can report the missing tokens alongside incorrect existing values.
        final dynamic proposedTokens = tokens;

        test(
          'sizes the page gutter, app bar, hero avatar and content column',
          () {
            expect(
              {
                'screenHPadding': tokens.screenHPadding,
                'appBarHeight': tokens.appBarHeight,
                'avatarBigSize': readToken(() => proposedTokens.avatarBigSize),
                'contentMaxWidth': tokens.contentMaxWidth,
              },
              {
                'screenHPadding': gutter,
                'appBarHeight': appBar,
                'avatarBigSize': heroAvatar,
                'contentMaxWidth': contentWidth,
              },
            );
          },
        );

        test('keeps content spacing fixed apart from the page gutter', () {
          expect(
            {
              'cardPadding': tokens.cardPadding,
              'cardGap': tokens.cardGap,
              'sectionGap': tokens.sectionGap,
              'rowGap': tokens.rowGap,
              'iconTextGap': tokens.iconTextGap,
              'avatarTextGap': tokens.avatarTextGap,
            },
            {
              'cardPadding': const EdgeInsets.all(16),
              'cardGap': 12,
              'sectionGap': 24,
              'rowGap': 12,
              'iconTextGap': 8,
              'avatarTextGap': 12,
            },
          );
        });

        test('sets minimum visual sizes for controls and navigation', () {
          expect(
            {
              'buttonHeight': tokens.buttonHeight,
              'buttonHPadding': readToken(() => proposedTokens.buttonHPadding),
              'buttonHPaddingCompact': readToken(
                () => proposedTokens.buttonHPaddingCompact,
              ),
              'filterChipHeight': readToken(
                () => proposedTokens.filterChipHeight,
              ),
              'tagHeight': readToken(() => proposedTokens.tagHeight),
              'statusPillHeight': readToken(
                () => proposedTokens.statusPillHeight,
              ),
              'counterPillHeight': readToken(
                () => proposedTokens.counterPillHeight,
              ),
              'counterPillMinWidth': readToken(
                () => proposedTokens.counterPillMinWidth,
              ),
              'tabHeight': readToken(() => proposedTokens.tabHeight),
              'bottomNavHeight': tokens.bottomNavHeight,
              'railWidth': readToken(() => proposedTokens.railWidth),
            },
            {
              'buttonHeight': 40,
              'buttonHPadding': 24,
              'buttonHPaddingCompact': 16,
              'filterChipHeight': 32,
              'tagHeight': 24,
              'statusPillHeight': 24,
              'counterPillHeight': 20,
              'counterPillMinWidth': 20,
              'tabHeight': 48,
              'bottomNavHeight': 80,
              'railWidth': 88,
            },
          );
        });

        test('sizes avatars, thumbnails, icons, list rows and panes', () {
          expect(
            {
              'avatarSize': tokens.avatarSize,
              'activityActorAvatarSize': readToken(
                () => proposedTokens.activityActorAvatarSize,
              ),
              'metadataAvatarSize': tokens.metadataAvatarSize,
              'thumbnailSize': readToken(() => proposedTokens.thumbnailSize),
              'categoryTileSize': readToken(
                () => proposedTokens.categoryTileSize,
              ),
              'iconSize': tokens.iconSize,
              'controlIconSize': readToken(
                () => proposedTokens.controlIconSize,
              ),
              'inlineMetaIconSize': readToken(
                () => proposedTokens.inlineMetaIconSize,
              ),
              'listRowHeight': readToken(() => proposedTokens.listRowHeight),
              'settingRowHeight': readToken(
                () => proposedTokens.settingRowHeight,
              ),
              'discussionPaneWidth': readToken(
                () => proposedTokens.discussionPaneWidth,
              ),
              // The spacing constant is the canonical token. A theme
              // getter, if provided, must expose that same width.
              'listPaneWidth': readToken(
                () => proposedTokens.listPaneWidth,
                ifMissing: TenturaSpacing.listPaneWidth,
              ),
            },
            {
              'avatarSize': 40,
              'activityActorAvatarSize': 32,
              'metadataAvatarSize': 24,
              'thumbnailSize': 64,
              'categoryTileSize': 44,
              'iconSize': 24,
              'controlIconSize': 20,
              'inlineMetaIconSize': 18,
              'listRowHeight': 72,
              'settingRowHeight': 56,
              'discussionPaneWidth': 400,
              'listPaneWidth': 360,
            },
          );
        });
      });
    }
  });
}
