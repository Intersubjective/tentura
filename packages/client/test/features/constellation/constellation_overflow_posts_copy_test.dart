import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tentura/ui/l10n/l10n.dart';

void main() {
  group('#248 Field overflow chip copy', () {
    test('EN names posts when the hidden cluster is posts-only', () {
      final l10n = lookupL10n(const Locale('en'));
      expect(l10n.constellationMorePostsByAuthor(2, 'Ann'), contains('chat'));
      expect(l10n.constellationMorePosts(2), '+2 more chats');
      expect(l10n.constellationFewerPosts, contains('chat'));
    });

    test('EN constellationMorePosts plural', () {
      final l10n = lookupL10n(const Locale('en'));
      const expected = <int, String>{
        1: '+1 more chat',
        2: '+2 more chats',
        3: '+3 more chats',
        4: '+4 more chats',
        5: '+5 more chats',
        11: '+11 more chats',
        21: '+21 more chats',
      };
      for (final entry in expected.entries) {
        expect(l10n.constellationMorePosts(entry.key), entry.value);
      }
    });

    test('RU names posts when the hidden cluster is posts-only', () {
      final l10n = lookupL10n(const Locale('ru'));
      expect(l10n.constellationMorePostsByAuthor(2, 'Ann'), contains('чат'));
    });

    test('RU constellationMorePosts plural', () {
      final l10n = lookupL10n(const Locale('ru'));
      const expected = <int, String>{
        1: 'ещё 1 чат',
        2: 'ещё 2 чата',
        3: 'ещё 3 чата',
        4: 'ещё 4 чата',
        5: 'ещё 5 чатов',
        11: 'ещё 11 чатов',
        21: 'ещё 21 чат',
      };
      for (final entry in expected.entries) {
        expect(l10n.constellationMorePosts(entry.key), entry.value);
      }
    });
  });
}
