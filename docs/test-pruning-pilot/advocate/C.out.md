[
  {
    "id": "beacon_lobby_rail:120",
    "verdict": "unique",
    "why": "The shared Home footer could lose its fallback label when the extended rail has no account name available. Only this test opens Questions above the extended-rail breakpoint and explicitly checks that Profile is visible.",
    "break": {
      "file": "packages/client/lib/features/home/ui/widget/home_rail_account_footer.dart",
      "old": "final label = extended && name.isNotEmpty ? name : l10n.profile;",
      "new": "final label = extended ? name : l10n.profile;"
    }
  },
  {
    "id": "beacon_lobby_view:170",
    "verdict": "unique",
    "why": "The shared message tile could mistakenly suppress long-press actions on the viewer's own messages. This test positively checks that Copy text appears on the author's own message; view:296 only checks that removal is absent there, and secondary tap uses a separate handler.",
    "break": {
      "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
      "old": "..onLongPress = onActions",
      "new": "..onLongPress = widget.isMine ? null : onActions"
    }
  },
  {
    "id": "beacon_lobby_view:209",
    "verdict": "unique",
    "why": "The shared message tile could incorrectly require reply permission to open its long-press menu, disabling even Copy text in read-only rooms. View:334 would still observe no removal action, while secondary tap bypasses the long-press callback.",
    "break": {
      "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
      "old": "..onLongPress = onActions",
      "new": "..onLongPress = onReply == null ? null : onActions"
    }
  },
  {
    "id": "beacon_lobby_view:234",
    "verdict": "unique",
    "why": "A simplification of the shared touch action sheet could drop Copy text for incoming messages when replying is available, while retaining it for mouse users, own messages and read-only rooms. Only this test positively checks Copy text on an incoming message in a writable room opened by long press; the shared reply test checks Reply instead.",
    "break": {
      "file": "packages/client/lib/features/beacon_threads/ui/widget/beacon_room_body.dart",
      "old": "if (hasBodyText)",
      "new": "if (hasBodyText &&\n                  (WidgetsBinding.instance.mouseTracker.mouseIsConnected ||\n                      isOwnMessage ||\n                      !canWrite))"
    }
  },
  {
    "id": "beacon_lobby_view:334",
    "verdict": "unique",
    "why": "A developer could gate removal on whether the Request takes offers rather than the explicit closed reason. This test uniquely supplies a closed reason while leaving takesOffers true; both gesture cases at view:209 explicitly set takesOffers false.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
      "old": "state.readOnlyReason != BeaconLobbyLimitReason.closed",
      "new": "info.takesOffers"
    }
  },
  {
    "id": "beacon_lobby_view:345",
    "verdict": "none",
    "why": "The long-press case at view:234 uses the same viewer, message, permissions, dimensions and gesture, and includes the same negative removal assertion alongside stronger positive menu and no-call assertions. I could not identify a production regression that distinguishes them.",
    "break": null
  },
  {
    "id": "beacon_lobby_view:374",
    "verdict": "unique",
    "why": "A responsive copy refactor could mistakenly reuse the Request card's audience explanation instead of the unavailable-screen explanation on noncompact layouts. This test checks the exact generic denial message at 700 px, whereas view:858 exercises compact layout and view:393 takes the separate removed-person branch.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
      "old": ": l10n.beaconLobbyUnavailable,",
      "new": ": context.windowClass == WindowClass.compact\n                ? l10n.beaconLobbyUnavailable\n                : l10n.requestQuestionsAudience,"
    }
  },
  {
    "id": "beacon_lobby_view:386",
    "verdict": "unique",
    "why": "The widget could collapse load failures and access denials into the same unavailable screen even though the cubit still distinguishes them correctly. This is the only widget test that opens Questions with a failed initial load and rejects the unavailable panel.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
      "old": "if (loadError != null) {\n          return ScreenLoadErrorPanel(\n            details: describeScreenLoadError(error: loadError, l10n: l10n),\n            onRetry: () => unawaited(cubit.load()),\n          );\n        }\n        if (state.unavailable) {",
      "new": "if (state.unavailable || loadError != null) {"
    }
  },
  {
    "id": "beacon_lobby_view:393",
    "verdict": "unique",
    "why": "The UI could consult the read-only reason instead of the unavailable reason when choosing the removal explanation. The cubit tests would still see the correct unavailableReason, but only this widget test requires the specific removal message.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
      "old": "state.unavailableReason == BeaconLobbyLimitReason.removed",
      "new": "state.readOnlyReason == BeaconLobbyLimitReason.removed"
    }
  },
  {
    "id": "beacon_lobby_view:858",
    "verdict": "unique",
    "why": "The shared design-system empty state could introduce a single-line ellipsis that truncates its explanation on phones. View:374 would still find the complete underlying Text string, but this test additionally checks the rendered paragraph's didExceedMaxLines flag.",
    "break": {
      "file": "packages/client/lib/design_system/components/tentura_empty_state.dart",
      "old": "key: bodyKey,",
      "new": "key: bodyKey,\n              maxLines: 1,\n              overflow: TextOverflow.ellipsis,"
    }
  }
]
