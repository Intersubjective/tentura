[
  {
    "id": "beacon_lobby_view:555",
    "verdict": "unique",
    "why": "An extra audience reminder for authors of open Requests could accidentally use the recipient's instructions. This test explicitly rejects that second subtitle, whereas the Russian header test checks that the correct subtitle is present and fits, not that competing instructions are absent.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
      "old": "        if (state.isAuthor && state.banned.isNotEmpty)",
      "new": "        if (state.isAuthor && !state.closedToOffers)\n          Text(\n            l10n.beaconLobbyEntrySubtitle,\n            style: TenturaText.bodySmall(tt.textMuted),\n          ),\n        if (state.isAuthor && state.banned.isNotEmpty)"
    }
  },
  {
    "id": "beacon_lobby_view:576",
    "verdict": "unique",
    "why": "The prominent card could retain the recipient's instructions alongside the new author-specific copy when offers are open. Only this test rejects the competing line on that card; the screen uses a different widget and the Russian card test does not check for competing lines.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart",
      "old": "                    _CountLine(access: access),",
      "new": "                    if (isAuthor && access.takesOffers)\n                      Text(\n                        l10n.beaconLobbyEntrySubtitle,\n                        style: TenturaText.bodySmall(tt.textMuted),\n                      ),\n                    _CountLine(access: access),"
    }
  },
  {
    "id": "beacon_lobby_view:638",
    "verdict": "unique",
    "why": "Passing the reader's raw restriction directly to the composer loses the precedence of a closed Request over Can't help. The header still resolves closure correctly, and the other composer tests do not combine these conflicting facts.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
      "old": "                  state.closedToOffers\n                      ? BeaconLobbyLimitReason.closed\n                      : state.readOnlyReason,",
      "new": "                  state.readOnlyReason,"
    }
  },
  {
    "id": "beacon_lobby_view:652",
    "verdict": "unique",
    "why": "The shared room widget outside this feature could mistakenly assume that an empty, read-only Questions conversation means the Request is closed. Unlike view:358, this test checks the personal Can't help explanation with no messages, while view:638 genuinely expects closure.",
    "break": {
      "file": "packages/client/lib/features/beacon_threads/ui/widget/beacon_room_body.dart",
      "old": "                : widget.readOnlyHint ??",
      "new": "                : messages.isEmpty && widget.capabilities.isQuestions\n                ? l10n.beaconLobbyReadOnlyClosed\n                : widget.readOnlyHint ??"
    }
  },
  {
    "id": "beacon_lobby_view:807",
    "verdict": "unique",
    "why": "A two-line cap on the prominent card's pre-offer instructions would truncate the Russian text on a phone. The English test finds the underlying string even when truncated, while this test inspects RenderParagraph.didExceedMaxLines.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_entry_row.dart",
      "old": "                      _subtitle(l10n, access, isAuthor: isAuthor),",
      "new": "                      _subtitle(l10n, access, isAuthor: isAuthor),\n                      maxLines: isAuthor || access.isHelper || !access.takesOffers\n                          ? null\n                          : 2,"
    }
  },
  {
    "id": "beacon_lobby_view:842",
    "verdict": "unique",
    "why": "A change to conserve chat space could cap the pre-offer recipient's header at two lines. This test checks actual Russian paragraph layout, unlike the English string assertions and the separate card layout test.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
      "old": "            style: TenturaText.bodySmall(tt.textMuted),",
      "new": "            style: TenturaText.bodySmall(tt.textMuted),\n            maxLines: state.isAuthor || state.isHelper || state.closedToOffers\n                ? null\n                : 2,"
    }
  },
  {
    "id": "issue_862_composer_read_only_phone_ru:67",
    "verdict": "unique",
    "why": "The shared composer outside this feature could substitute a shorter generic read-only hint on compact screens, losing the specific localized reason. This test checks the displayed Russian hint after locking, whereas the other read-only hint assertions use wider screens.",
    "break": {
      "file": "packages/client/lib/ui/widget/basic_chat_body.dart",
      "old": "                        hintText: hint,",
      "new": "                        hintText: readOnly && context.windowClass == WindowClass.compact\n                            ? l10n.beaconRoomMessageReadOnlyHint\n                            : hint,"
    }
  },
  {
    "id": "questions_receipt_copy:53",
    "verdict": "unique",
    "why": "The Updates formatter outside this feature could reuse the server push body as a Questions excerpt, leaking English notification copy into localized event rows. This test explicitly requires an empty scoped excerpt in both languages.",
    "break": {
      "file": "packages/client/lib/features/updates/updates_receipt_display_copy.dart",
      "old": "      event: l10n.updatesQuestionsMessage,\n      excerpt: '',",
      "new": "      event: l10n.updatesQuestionsMessage,\n      excerpt: body.trim(),"
    }
  },
  {
    "id": "questions_receipt_copy:82",
    "verdict": "unique",
    "why": "A nullable-string comparison in the Updates receipt classifier outside this feature could mistake a missing coordination item ID for a nonempty one. This test directly checks the negative classification; the My Work row filter uses a separate classifier.",
    "break": {
      "file": "packages/client/lib/features/updates/updates_receipt_display_copy.dart",
      "old": "        (receipt.coordinationItemId?.trim().isNotEmpty ?? false));",
      "new": "        receipt.coordinationItemId?.trim() != '');"
    }
  },
  {
    "id": "questions_receipt_copy:95",
    "verdict": "unique",
    "why": "The attention destination mapper outside this feature could construct the Questions path with the message ID instead of the Request ID. Other tests in this folder open the route directly or clear receipts without asserting the mapped destination.",
    "break": {
      "file": "packages/client/lib/domain/attention/destination_map.dart",
      "old": "      Uri(path: '$kPathBeaconLobby/$beaconId'),",
      "new": "      Uri(path: '$kPathBeaconLobby/$target'),"
    }
  },
  {
    "id": "questions_receipt_copy:143",
    "verdict": "unique",
    "why": "My Work outside this feature could remove the obligation block's local Questions filter under the assumption that upstream callers already filter receipts. The phone legibility tests use the upstream derivation that does filter them, whereas this test supplies an unfiltered receipt directly to the block.",
    "break": {
      "file": "packages/client/lib/features/my_work/ui/widget/my_work_obligation_block.dart",
      "old": "    final optionalRows = requestCardVisibleAttentionEvents(\n      optionalEvents,\n    ).toList();",
      "new": "    final optionalRows = optionalEvents;"
    }
  },
  {
    "id": "questions_receipt_copy:151",
    "verdict": "unique",
    "why": "My Work outside this feature could inadvertently make every optional row tappable by wrapping a nullable timeline callback in a non-null closure. The independent opened counter is ineffective, but the explicit card.onTap null assertion catches this regression.",
    "break": {
      "file": "packages/client/lib/features/my_work/ui/widget/my_work_obligation_block.dart",
      "old": "            onOpenTimeline: onOpenTimeline,",
      "new": "            onOpenTimeline: onOpenTimeline,\n            onEventTap: (_) => onOpenTimeline?.call(),"
    }
  }
]
