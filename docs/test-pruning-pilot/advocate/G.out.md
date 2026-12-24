[
  {
    "id": "questions_phone_text_legibility:404",
    "verdict": "unique",
    "why": "Outside the feature, a compact badge optimization could allocate an icon-sized slot to short unread labels, truncating the English label while leaving the longer Russian label unconstrained. Other My Work tests check the presence or wording of the English count, not whether its rendered paragraph is truncated.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/my_work/ui/widget/my_work_latest_message_line.dart",
          "old": "                Text(\n                  l10n.myWorkUnreadCount(unread),\n                  style: theme.textTheme.labelSmall!.copyWith(\n                    color: scheme.primary,\n                    fontWeight: FontWeight.w600,\n                  ),\n                ),",
          "new": "                SizedBox(\n                  width: context.windowClass == WindowClass.compact &&\n                          l10n.myWorkUnreadCount(unread).length <= 6\n                      ? tt.iconSize\n                      : null,\n                  child: Text(\n                    l10n.myWorkUnreadCount(unread),\n                    maxLines: 1,\n                    overflow: TextOverflow.ellipsis,\n                    style: theme.textTheme.labelSmall!.copyWith(\n                      color: scheme.primary,\n                      fontWeight: FontWeight.w600,\n                    ),\n                  ),\n                ),"
        }
      ]
    ]
  },
  {
    "id": "questions_phone_text_legibility:438",
    "verdict": "unique",
    "why": "Outside the feature, a compact divider optimization could constrain short labels to a fixed-width, single-line chip. The English text would still be discoverable by the shared chat tests, but this test checks the actual paragraph for truncation; the Russian divider tests exercise the longer-label layout.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_unread_divider.dart",
          "old": "    final compact = context.windowClass == WindowClass.compact;",
          "new": "    final compact = context.windowClass == WindowClass.compact;\n    final shortChip = compact && chipText.length <= 12;"
        },
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_unread_divider.dart",
          "old": "        child: Text(\n          chipText,\n          textAlign: TextAlign.center,\n          softWrap: true,\n          style: TenturaText.tabLabel(scheme.primary),\n        ),",
          "new": "        child: SizedBox(\n          width: shortChip ? context.tt.buttonHeight : null,\n          child: Text(\n            chipText,\n            textAlign: TextAlign.center,\n            softWrap: true,\n            maxLines: shortChip ? 1 : null,\n            style: TenturaText.tabLabel(scheme.primary),\n          ),\n        ),"
        }
      ]
    ]
  },
  {
    "id": "questions_receipt_copy:95",
    "verdict": "unique",
    "why": "Outside the feature, this receipt is a My Work receipt with a hash-based server action URL, whereas the destination-map test uses an Activity receipt with a different fallback URL. Preferring an apparently valid Questions action URL without extracting its fragment, or restricting typed Questions routing to Activity, would distinguish them.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/domain/attention/destination_map.dart",
          "old": "Uri(path: '$kPathBeaconLobby/$beaconId')",
          "new": "receipt.actionUrl.contains(kPathBeaconLobby)\n          ? Uri.parse(receipt.actionUrl)\n          : Uri(path: '$kPathBeaconLobby/$beaconId')"
        }
      ],
      [
        {
          "file": "packages/client/lib/domain/attention/destination_map.dart",
          "old": "(receipt.coordinationItemId?.trim().isNotEmpty ?? false) =>",
          "new": "receipt.surface == AttentionSurface.activity &&\n            (receipt.coordinationItemId?.trim().isNotEmpty ?? false) =>"
        }
      ]
    ]
  },
  {
    "id": "questions_screen_shared_chat:322",
    "verdict": "unique",
    "why": "Outside the feature, emoji autocomplete could mistakenly be classified as an attachment tool. The shared emoji tests disable participant mentions but retain attachment tools, whereas the Questions composer disables both and this test explicitly requires keyboard emoji completion.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/ui/widget/basic_chat_body.dart",
          "old": "if (emojiToken != null) {",
          "new": "if (widget.enableAttachments && emojiToken != null) {"
        }
      ]
    ]
  },
  {
    "id": "questions_screen_shared_chat:354",
    "verdict": "unique",
    "why": "Outside the feature, the shared room could suppress its empty placeholder whenever the host supplies a header, mistakenly treating that header as sufficient empty-room content. The separate Questions empty-copy tests construct BeaconRoomBody without the actual Questions header, whereas this test checks the empty state with that header mounted.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/beacon_room_body.dart",
          "old": "emptyPlaceholder: widget.postRoot == null",
          "new": "emptyPlaceholder: widget.header != null\n                ? const SizedBox.shrink()\n                : widget.postRoot == null"
        }
      ]
    ]
  },
  {
    "id": "questions_screen_shared_chat:382",
    "verdict": "unique",
    "why": "Outside the feature, a Questions-specific loading cleanup could emit after disposal when the initial snapshot finishes late. The ordinary RoomCubit close tests do not supply the Questions access loader, and the other Questions screen tests complete their initial snapshot before leaving.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/beacon_threads/ui/bloc/room_cubit.dart",
          "old": "/* refresh queue handled by _runRefresh */",
          "new": "if (_loadQuestionsAccess != null && state.isLoading) {\n        emit(state.copyWith(status: const StateIsSuccess()));\n      }"
        }
      ]
    ]
  },
  {
    "id": "questions_screen_shared_chat:404",
    "verdict": "unique",
    "why": "Outside the feature, an attempted Questions answer-grouping optimization could hide the viewer's question whenever the Request author's message follows it, incorrectly assuming the answer already quotes the question. The removal tests view the exchange as the Request author, and the author-mark test uses a different asker from the viewer.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
          "old": "final isMine = message.authorId == myProfile.id;",
          "new": "final isMine = message.authorId == myProfile.id;\n    if (capabilities.isQuestions &&\n        isMine &&\n        nextMessage?.authorId == requestAuthorId) {\n      return const SizedBox.shrink();\n    }"
        }
      ]
    ]
  },
  {
    "id": "questions_screen_shared_chat:522",
    "verdict": "unique",
    "why": "Outside the feature, the queued Send button could mistakenly treat a room without attachment tools as reply-only. The ordinary standalone button tests either use the callback-based composer or enable attachment tools; the other Questions button test has a reply target, and hardware Enter calls _submit independently.",
    "breaks": [
      [
        {
          "file": "packages/client/lib/ui/widget/basic_chat_body.dart",
          "old": "final onSend = _composerCanSend ? () => unawaited(_submit()) : null;",
          "new": "final onSend = _composerCanSend &&\n            (widget.sends == null ||\n                widget.enableAttachments ||\n                widget.replyTarget != null)\n        ? () => unawaited(_submit())\n        : null;"
        }
      ],
      [
        {
          "file": "packages/client/lib/ui/widget/basic_chat_body.dart",
          "old": "tooltip: l10n.tooltipSendMessage,",
          "new": "tooltip: !widget.enableAttachments && widget.replyTarget == null\n                        ? l10n.beaconRoomActionReply\n                        : l10n.tooltipSendMessage,"
        }
      ]
    ]
  }
]
