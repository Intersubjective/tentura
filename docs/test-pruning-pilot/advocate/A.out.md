[
  {
    "id": "beacon_lobby_cubit:29",
    "verdict": "unique",
    "why": "Dropping the success status update leaves the cubit loading even though the lobby information arrived. Only this test checks the lobby cubit's isSuccess flag; the chat renders from info instead.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/bloc/beacon_lobby_cubit.dart",
      "old": "        status: StateStatus.isSuccess,\n        info: info,",
      "new": "        info: info,"
    }
  },
  {
    "id": "beacon_lobby_cubit:40",
    "verdict": "unique",
    "why": "Deferring the denial update to the next event-loop turn makes load() complete before the unavailable state is published. Only this test checks denial immediately after awaiting load(); the screen tests pump additional frames and the failed-probe test explicitly settles twice.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/bloc/beacon_lobby_cubit.dart",
      "old": "    } on BeaconLobbyUnavailableException {\n      _showUnavailable();\n    } catch (e) {",
      "new": "    } on BeaconLobbyUnavailableException {\n      Timer.run(_showUnavailable);\n    } catch (e) {"
    }
  },
  {
    "id": "beacon_lobby_cubit:100",
    "verdict": "unique",
    "why": "Accidentally including room messages among standing-change events causes an unnecessary lobby reopen on every message. This is the only test that sends a room-message hint through the lobby subscription and checks the open count.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/domain/use_case/beacon_lobby_case.dart",
      "old": "            RealtimeEntityKind.helpOffer,",
      "new": "            RealtimeEntityKind.helpOffer,\n            RealtimeEntityKind.roomMessage,"
    }
  },
  {
    "id": "beacon_lobby_cubit:132",
    "verdict": "unique",
    "why": "Confusing posting permission with moderation permission lets a writable non-author invoke ban. The author tests still pass, and the recipient screen tests never invoke ban because the UI independently hides the action.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/bloc/beacon_lobby_cubit.dart",
      "old": "    if (!state.isAuthor) return;",
      "new": "    if (!state.canPost) return;"
    }
  },
  {
    "id": "beacon_lobby_error_mapping:11",
    "verdict": "unique",
    "why": "An incorrect server error-code constant prevents genuine 1347 denials from becoming typed exceptions. The other tests in this folder either supply the typed exception directly or exercise successful wire responses.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/domain/exception/beacon_lobby_exception.dart",
      "old": "  static const codeNumber = 1347;",
      "new": "  static const codeNumber = 1348;"
    }
  },
  {
    "id": "beacon_lobby_error_mapping:20",
    "verdict": "unique",
    "why": "Removing the lobby exception pass-through from the shared remote failure classifier outside the feature flattens the unwrapped denial into a generic remote error. No other test in this folder sends a wrapped lobby denial through that classifier.",
    "break": {
      "file": "packages/client/lib/data/service/remote_api_client/auth_loss_classifier.dart",
      "old": "  if (error is BeaconLobbyUnavailableException) {\n    return error;\n  }\n",
      "new": ""
    }
  },
  {
    "id": "beacon_lobby_swallowed_failures_logged:47",
    "verdict": "unique",
    "why": "Reusing foreground error handling for a failed background refresh replaces the existing chat with a retry panel. Only this test triggers a network failure during a standing refresh and verifies that the entire previous state survives.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/bloc/beacon_lobby_cubit.dart",
      "old": "          _logger.warning('Lobby refresh failed', e, st);",
      "new": "          _logger.warning('Lobby refresh failed', e, st);\n          if (!isClosed) emit(state.copyWith(loadError: e));"
    }
  },
  {
    "id": "beacon_lobby_swallowed_failures_logged:73",
    "verdict": "unique",
    "why": "Surfacing a failed optional reason probe as a user-facing error produces a spurious error notification alongside the unavailable message. Only this test makes the reason probe itself fail and checks that no effect was emitted.",
    "break": {
      "file": "packages/client/lib/features/beacon_lobby/ui/bloc/beacon_lobby_cubit.dart",
      "old": "      _logger.fine('Lobby unavailable-reason probe failed', e, st);",
      "new": "      _logger.fine('Lobby unavailable-reason probe failed', e, st);\n      if (!isClosed) _effects.emit(ShowError(e));"
    }
  }
]
