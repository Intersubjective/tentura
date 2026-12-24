[
  {
    "id": "questions_phone_text_legibility:438",
    "verdict": "unique",
    "why": "The shared divider outside the feature could accidentally invert a compact-layout abbreviation threshold, replacing short labels with bare counts. The English label falls below the threshold, the Russian label does not, and the other divider tests use a wider window.",
    "break": {
      "file": "packages/client/lib/features/beacon_threads/ui/widget/room_unread_divider.dart",
      "old": "          chipText,\n          textAlign: TextAlign.center,",
      "new": "          compact && chipText.length < 16 ? '$unreadCount' : chipText,\n          textAlign: TextAlign.center,"
    }
  },
  {
    "id": "questions_screen_shared_chat:267",
    "verdict": "unique",
    "why": "An off-by-one minimum-length check in the shared composer outside the feature would reject single-character messages. Every other sending test in this folder uses a longer draft.",
    "break": {
      "file": "packages/client/lib/ui/widget/basic_chat_body.dart",
      "old": "    return _bodyLength > 0 ||",
      "new": "    return _bodyLength > 1 ||"
    }
  },
  {
    "id": "questions_screen_shared_chat:285",
    "verdict": "unique",
    "why": "The shared composer outside the feature could mistakenly require a noncollapsed selection before replacing it with a newline. Only this test exercises Shift+Enter at an ordinary insertion caret and verifies the resulting draft.",
    "break": {
      "file": "packages/client/lib/ui/widget/basic_chat_body.dart",
      "old": "          if (widget.readOnlyHint == null &&\n              !widget.isSending &&\n              !_submitting) {",
      "new": "          if (widget.readOnlyHint == null &&\n              !widget.isSending &&\n              !_submitting &&\n              !_text.selection.isCollapsed) {"
    }
  },
  {
    "id": "questions_screen_shared_chat:322",
    "verdict": "unique",
    "why": "The shared composer outside the feature could incorrectly gate emoji autocomplete on participant mentions, which Questions explicitly disables. Only this test requires emoji suggestions to remain available in that configuration.",
    "break": {
      "file": "packages/client/lib/ui/widget/basic_chat_body.dart",
      "old": "    if (emojiToken != null) {",
      "new": "    if (widget.enableParticipantMentions && emojiToken != null) {"
    }
  },
  {
    "id": "questions_screen_shared_chat:354",
    "verdict": "unique",
    "why": "The shared room body outside the feature could mistakenly treat every thread as a Post reply thread when selecting its empty placeholder. Only this test checks that an empty Questions screen actually renders the room empty state before and after becoming inactive.",
    "break": {
      "file": "packages/client/lib/features/beacon_threads/ui/widget/beacon_room_body.dart",
      "old": "            emptyPlaceholder: widget.postRoot == null",
      "new": "            emptyPlaceholder: widget.postRoot == null && !isThreadMode"
    }
  },
  {
    "id": "questions_screen_shared_chat:382",
    "verdict": "unique",
    "why": "A loading-state cleanup added to the shared RoomCubit outside the feature without a disposal guard would emit after close when the initial response arrives late. Only this test deliberately holds the initial message fetch open until after the screen is removed.",
    "break": {
      "file": "packages/client/lib/features/beacon_threads/ui/bloc/room_cubit.dart",
      "old": "      /* refresh queue handled by _runRefresh */",
      "new": "      if (state.isLoading) {\n        emit(state.copyWith(status: const StateIsSuccess()));\n      }"
    }
  },
  {
    "id": "questions_screen_shared_chat:404",
    "verdict": "unique",
    "why": "A last-outgoing-message visibility rule intended for delivery receipts could accidentally be applied to entire tiles in the shared chat outside the feature. This is the only test displaying the viewer's own message followed by someone else's message; the removal tests view the same exchange as the other participant.",
    "break": {
      "file": "packages/client/lib/ui/widget/basic_chat_body.dart",
      "old": "                                      messageTile,",
      "new": "                                      if (m.authorId != widget.myProfile.id || next == null)\n                                        messageTile,"
    }
  },
  {
    "id": "questions_screen_shared_chat:439",
    "verdict": "unique",
    "why": "Confusing the viewer's author status with the identity of the Request author would suppress author marks for recipients. Only this test checks which individual message tiles carry the mark.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/widget/beacon_lobby_chat.dart",
      "old": "                beaconAuthorId: info.authorId,",
      "new": "                beaconAuthorId: state.isAuthor ? info.authorId : '',"
    }
  },
  {
    "id": "questions_screen_shared_chat:475",
    "verdict": "unique",
    "why": "The shared message tile outside the feature could accidentally restrict reply quotes to incoming messages while reorganizing sender-specific bubble contents. Only this test verifies that the viewer's own posted reply contains the original question's quote.",
    "break": {
      "file": "packages/client/lib/features/beacon_threads/ui/widget/room_message_tile.dart",
      "old": "        if (message.isReply) ...[",
      "new": "        if (message.isReply && !isMine) ...["
    }
  },
  {
    "id": "questions_screen_shared_chat:522",
    "verdict": "unique",
    "why": "The shared composer's button callback outside the feature could mistakenly require an active reply target. This is the only test tapping Send for a standalone question; the other button test has a reply target, and hardware Enter invokes _submit directly.",
    "break": {
      "file": "packages/client/lib/ui/widget/basic_chat_body.dart",
      "old": "    final onSend = _composerCanSend ? () => unawaited(_submit()) : null;",
      "new": "    final onSend = _composerCanSend && widget.replyTarget != null\n        ? () => unawaited(_submit())\n        : null;"
    }
  }
]
