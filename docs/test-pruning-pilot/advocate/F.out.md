[
  {
    "id": "beacon_lobby_entry_row_unread:325",
    "verdict": "unique",
    "why": "A separate title for an author's unread Questions could accidentally retain untranslated Russian copy. The structural sweep uses an empty room, the other English unread tests check only the badge, and the Russian title remains correct.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart",
          "old": "          title: Text(\n            l10n.beaconLobbyTitle,",
          "new": "          title: Text(\n            isAuthor && access.unreadCount > 0\n                ? 'Вопросы'\n                : l10n.beaconLobbyTitle,"
        }
      ]
    ]
  },
  {
    "id": "beacon_lobby_entry_row_unread:348",
    "verdict": "unique",
    "why": "Outside the feature, a cache-miss recovery in settleReceipt could assume there is always an attached feed to refresh. This test settles uncached receipts without attaching a feed; the ordinary settle entry point rejects uncached receipts before reaching this code, and History's Read all uses markAllSeen instead.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/domain/attention/attention_case.dart",
          "old": "    await _settle(receiptId, 'resolved');",
          "new": "    if (receipt == null) {\n      await _requestHeadRefresh(_feedSessions.attachedDestinationIds.first);\n    }\n    await _settle(receiptId, 'resolved');"
        }
      ]
    ]
  },
  {
    "id": "beacon_lobby_entry_row_unread:369",
    "verdict": "unique",
    "why": "A populated entry tile could use a hardcoded English heading while the empty tile continues to use localization. This test checks the Russian heading with messages present, whereas the Russian structural sweep uses an empty room and the prominent cards have separate rendering.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart",
          "old": "          title: Text(\n            l10n.beaconLobbyTitle,",
          "new": "          title: Text(\n            count > 0 ? 'Questions' : l10n.beaconLobbyTitle,"
        }
      ]
    ]
  },
  {
    "id": "beacon_lobby_view:170",
    "verdict": "unique",
    "why": "Outside the feature, a gesture refactor could mistakenly suppress the entire long-press menu on the Request author's own marked messages instead of suppressing only removal. This test requires Copy text there; view:296 checks only that removal is absent, secondary tap is independent, and the shared Questions capability tests do not supply a Request author ID.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
          "old": "              onActions: actionsCb,",
          "new": "              onActions: actionsCb,\n              allowLongPress: !isMine || authorMark == null,"
        },
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
          "old": "  const _MessageBubbleInteraction({",
          "new": "  const _MessageBubbleInteraction({\n    required this.allowLongPress,"
        },
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
          "old": "  final bool isMine;\n  final double toolbarClearanceBelow;",
          "new": "  final bool isMine;\n  final bool allowLongPress;\n  final double toolbarClearanceBelow;"
        },
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
          "old": "                  ..onLongPress = onActions",
          "new": "                  ..onLongPress = widget.allowLongPress ? onActions : null"
        }
      ]
    ]
  },
  {
    "id": "beacon_lobby_view:209",
    "verdict": "unique",
    "why": "Outside the feature, the shared bubble could incorrectly require reply permission for long-press actions specifically in Questions, losing Copy text in read-only Questions. The General-room read-only test retains its menu, writable Questions retain theirs, and view:334 would still find no removal action.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
          "old": "              onActions: actionsCb,",
          "new": "              onActions: actionsCb,\n              allowLongPress: !capabilities.isQuestions || replyCb != null,"
        },
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
          "old": "  const _MessageBubbleInteraction({",
          "new": "  const _MessageBubbleInteraction({\n    required this.allowLongPress,"
        },
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
          "old": "  final bool isMine;\n  final double toolbarClearanceBelow;",
          "new": "  final bool isMine;\n  final bool allowLongPress;\n  final double toolbarClearanceBelow;"
        },
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
          "old": "                  ..onLongPress = onActions",
          "new": "                  ..onLongPress = widget.allowLongPress ? onActions : null"
        }
      ]
    ]
  },
  {
    "id": "beacon_lobby_view:345",
    "verdict": "none",
    "why": "The long-press variant of view:234 uses the same viewer, permissions, message, locale, viewport, gesture and frame sequence. It asserts the same absence of removal and additionally verifies that the menu opened and no ban occurred.",
    "breaks": []
  },
  {
    "id": "beacon_lobby_view:374",
    "verdict": "unique",
    "why": "A wide-column layout refactor could substitute the entry-card audience explanation for the generic denial text when the responsive theme supplies a content width. This test has that responsive scope at 700 px; the telemetry harness uses the base theme without the scope, the Russian phone has a null content width, and removed viewers take a separate branch.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
          "old": "                : l10n.beaconLobbyUnavailable,",
          "new": "                : context.tt.contentMaxWidth != null\n                ? l10n.requestQuestionsAudience\n                : l10n.beaconLobbyUnavailable,"
        }
      ]
    ]
  },
  {
    "id": "beacon_lobby_view:858",
    "verdict": "unique",
    "why": "A compact-screen copy simplification could replace the full denial explanation with the shorter entry-card explanation, losing the audience definition. Alternatively, a line limit scoped to the Questions denial surface would truncate its paragraph without changing the underlying string, which the phone test specifically checks.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
          "old": "                : l10n.beaconLobbyUnavailable,",
          "new": "                : context.windowClass == WindowClass.compact\n                ? l10n.requestQuestionsAudience\n                : l10n.beaconLobbyUnavailable,"
        }
      ],
      [
        {
          "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
          "old": "          return TenturaEmptyState(",
          "new": "          return DefaultTextStyle.merge(\n            maxLines: 1,\n            overflow: TextOverflow.ellipsis,\n            child: TenturaEmptyState("
        },
        {
          "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
          "old": "                : l10n.beaconLobbyUnavailable,\n          );",
          "new": "                : l10n.beaconLobbyUnavailable,\n            ),\n          );"
        }
      ]
    ]
  },
  {
    "id": "issue_862_composer_read_only_phone_ru:67",
    "verdict": "unique",
    "why": "Outside the feature, a composer change to shorten long read-only hints could silently discard the recovery instruction in the Russian reason. This test requires the complete rendered reason, while the other focus test uses a short hint and the English Questions reasons are below the proposed length limit.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/ui/widget/basic_chat_body.dart",
          "old": "                        hintText: hint,",
          "new": "                        hintText: readOnly && hint.length > 100\n                            ? '${hint.substring(0, 100)}…'\n                            : hint,"
        }
      ]
    ]
  }
]
