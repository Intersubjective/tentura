[
  {
    "id": "beacon_lobby_entry_row_card:88",
    "verdict": "unique",
    "why": "Swapping the wire total for the unread count removes the badge when all three messages are read. The other wire tests either supply zero messages or never assert the mapped total, and the remaining badge tests bypass the repository.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/data/repository/beacon_lobby_repository.dart",
      "old": "messageCount: a.messageCount,",
      "new": "messageCount: a.unreadCount,"
    }
  },
  {
    "id": "beacon_lobby_entry_row_card:115",
    "verdict": "unique",
    "why": "A developer could mistakenly show the audience explanation whenever an author has unanswered Questions, rather than only when the room is empty. This is the only author-with-unread test that also asserts the audience explanation is absent.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart",
      "old": "subtitle: count == 0",
      "new": "subtitle: count == 0 || (isAuthor && access.unreadCount > 0)"
    }
  },
  {
    "id": "beacon_lobby_entry_row_unread:325",
    "verdict": "unique",
    "why": "An author-specific title introduced with untranslated Russian copy would break the English author row while preserving the Russian title and all recipient titles. The other English author badge tests do not assert the title.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart",
      "old": "title: Text(\n            l10n.beaconLobbyTitle,",
      "new": "title: Text(\n            isAuthor ? 'Вопросы' : l10n.beaconLobbyTitle,"
    }
  },
  {
    "id": "beacon_lobby_entry_row_unread:333",
    "verdict": "unique",
    "why": "Restoring a textual unread subtitle with an inverted visibility condition would display '0 new' for a nonempty, fully read room. Only this test explicitly rejects that extra unread wording; the other neutral badge checks would still pass.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart",
      "old": "              : null,\n          trailing: Row(",
      "new": "              : access.unreadCount == 0\n              ? Text(l10n.beaconLobbyEntryUnread(access.unreadCount))\n              : null,\n          trailing: Row("
    }
  },
  {
    "id": "beacon_lobby_entry_row_unread:348",
    "verdict": "unique",
    "why": "Outside the feature, assuming every receipt being settled is already cached would crash settlement from a surface without an attached attention feed. This is the only test in the folder that awaits settleReceipt directly with an uncached receipt.",
    "break": {
      "file": "packages/client/lib/domain/attention/attention_case.dart",
      "old": "if (receipt != null && !receipt.isUserSettleable) return;",
      "new": "if (!receipt!.isUserSettleable) return;"
    }
  },
  {
    "id": "beacon_lobby_entry_row_unread:369",
    "verdict": "unique",
    "why": "Resolving the compact row title using the default English locale instead of the active locale would leave Russian users with an English heading. The other Russian compact-row test checks the audience explanation and navigation, not the heading, while the prominent cards use a separate title.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart",
      "old": "title: Text(\n            l10n.beaconLobbyTitle,",
      "new": "title: Text(\n            lookupL10n(const Locale('en')).beaconLobbyTitle,"
    }
  },
  {
    "id": "beacon_lobby_view:268",
    "verdict": "unique",
    "why": "An off-by-one badge visibility threshold would suppress the count for a room containing exactly one message. Every other compact-row test that expects a badge supplies at least three messages.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart",
      "old": "final badge = count == 0",
      "new": "final badge = count <= 1"
    }
  },
  {
    "id": "beacon_lobby_view:286",
    "verdict": "unique",
    "why": "A developer could mistakenly enforce the server denial only when the parent supplies a standing, treating missing standing as permission. This test exercises denied access without standing, whereas the other denied-row test supplies a non-null standing throughout.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart",
      "old": "if (access == null || !access.canRead) {",
      "new": "if (access == null || (!access.canRead && standing != null)) {"
    }
  },
  {
    "id": "questions_phone_text_legibility:404",
    "verdict": "unique",
    "why": "Outside the feature, applying an ASCII-only capitalization helper to the My Work unread label would change the localized English wording from '1 new' to '1 New' while leaving Cyrillic text untouched. No other test in this folder asserts the English unread label rendered by MyWorkLatestMessageLine.",
    "break": {
      "file": "packages/client/lib/features/my_work/ui/widget/my_work_latest_message_line.dart",
      "old": "                  l10n.myWorkUnreadCount(unread),",
      "new": "                  l10n.myWorkUnreadCount(unread).replaceFirstMapped(\n                    RegExp(r'\\b[a-z]'),\n                    (match) => match[0]!.toUpperCase(),\n                  ),"
    }
  }
]
