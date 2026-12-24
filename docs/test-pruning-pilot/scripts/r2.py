import json,re
P='$PILOT/';C=P+'worktree/packages/client/'
base=json.load(open(P+'out/adv/adv.breaks.json'))[0]['tests']
w={b['id']:b['tests'] for b in json.load(open(P+'out/adv/wide.breaks.json'))}
tile=w['wide-beacon_lobby_view_234']; my=w['wide-questions_phone_text_legibility_404']; rail=w['wide-beacon_lobby_rail_120']
L='lib/features/beacon_lobby/'; T='lib/features/beacon_threads/ui/'
B=[]
def b(i,f,o,n,extra=()):
    c=open(C+f).read().count(o); assert c==1,(i,c)
    B.append({'id':'r2-'+i,'edits':[{'file':f,'old':o,'new':n}],'tests':sorted(set(base)|set(extra))})
b('recipient-sees-remove',L+'ui/widget/beacon_lobby_chat.dart',"state.isAuthor &&\n                        state.readOnlyReason","state.readOnlyReason")
b('remove-shown-in-readonly-any',L+'ui/widget/beacon_lobby_chat.dart',"state.readOnlyReason != BeaconLobbyLimitReason.closed\n","state.readOnlyReason != BeaconLobbyLimitReason.removed\n")
b('secondary-click-dead',T+'widget/room_message_tile.dart',"if (_secondaryPointer != event.pointer) return;","if (_secondaryPointer != null) return;",tile)
b('copy-missing-in-questions',T+'widget/beacon_room_body.dart',"if (hasBodyText)","if (hasBodyText && !widget.capabilities.isQuestions)",tile)
b('no-rail-on-questions',L+'ui/screen/beacon_lobby_screen.dart',"""=> HomeRailFrame(
    // The rail item of the Request this was opened from (its default tab).
    selectedTab: HomeTab.work,
    child: Scaffold(""","""=> SizedBox(
    child: Scaffold(""",rail)
b('removed-text-for-everyone',L+'ui/widget/beacon_lobby_chat.dart',"state.unavailableReason == BeaconLobbyLimitReason.removed","state.unavailableReason != BeaconLobbyLimitReason.closed")
b('every-code-is-denial',L+'data/model/beacon_lobby_error_mapper.dart',"if (code == BeaconLobbyUnavailableException.codeNumber)","if (code != null)")
b('entry-title-tile-wrong',L+'ui/widget/beacon_lobby_entry_row.dart',"""          title: Text(
            l10n.beaconLobbyTitle,
            style: TenturaText.titleSmall(tt.text),""","""          title: Text(
            l10n.beaconLobbyBannedHeading,
            style: TenturaText.titleSmall(tt.text),""")
b('reply-link-lost-on-send','lib/features/beacon_threads/domain/use_case/beacon_threads_case.dart',"replyToMessageId: send.message.replyToMessageId,","replyToMessageId: send.message.threadItemId == null ? send.message.replyToMessageId : null,",tile)
b('card-hides-questions-unread','lib/features/my_work/domain/use_case/my_work_case.dart',"roomUnreadCount: h.roomUnreadCount > 0 ? h.roomUnreadCount : 0,","roomUnreadCount: h.roomUnreadCount > 0 && h.unreadRoom != 'questions' ? h.roomUnreadCount : 0,",my)
b('card-line-hides-questions-unread','lib/features/my_work/ui/widget/my_work_latest_message_line.dart',"if (unread > 0) ...[","if (unread > 0 && vm.unreadRoom != 'questions') ...[",my)
b('emoji-enter-sends-in-questions',T+'widget/beacon_room_body.dart',"if (hasBodyText)","if (hasBodyText)") if False else None
b('denied-keeps-composer',L+'ui/widget/beacon_lobby_chat.dart',"if (state.unavailable) {","if (state.unavailable && state.unavailableReason != null) {")
json.dump(B,open(P+'out/adv/r2.breaks.json','w'),indent=1); print(len(B))
