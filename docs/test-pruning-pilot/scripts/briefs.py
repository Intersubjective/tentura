import json,collections
P='$PILOT/'
M=json.load(open(P+'out/matrix.json')); I={i['id']:i for i in json.load(open(P+'out/inventory.json'))}
K={t:{k for k,m in M.items() if t in m['kills']} for t in I}
V,C,R,U,S,L,E,W,RC='beacon_lobby_view:','beacon_lobby_cubit:','beacon_lobby_entry_row_card:','beacon_lobby_entry_row_unread:','questions_screen_shared_chat:','questions_phone_text_legibility:','beacon_lobby_error_mapping:','beacon_lobby_swallowed_failures_logged:','questions_receipt_copy:'
pros={
C+'29':'Every other cubit test starts with the same load and depends on the same state; asserts plain field mapping.',
C+'40':'view:374, view:393 and view:858 drive the same denial through the real screen.',
C+'100':'A negative test: it passes whenever nothing happens; it catches only breaks of load itself.',
C+'132':'cubit:116 and the removal tests cover the author guard; the call-guard is caught there too.',
W+'47':'cubit:60 and cubit:78 drive the same background re-open; the extra here is only a log line.',
W+'73':'view:374 shows the generic message; the extra here is only a log line.',
E+'11':'The mapper is exercised end to end by tests of the remote failure mapping outside the folder.',
E+'20':'Catches no break in the feature at all; tests a generic link wrapper.',
R+'88':'Same badge as entry_row_card:115 and entry_row_unread:333; wire mapping is covered by entry_row_card:135 and issue_862_lobby_access_wire:11.',
R+'115':'The tone rule is checked again by entry_row_unread:325 and :333.',
U+'325':'Identical catch set to entry_row_unread:369; same tone rule as entry_row_card:115.',
U+'333':'Subset of entry_row_card:115 (author without unread sees a neutral total).',
U+'348':'The row never reads attention notices, so settling them cannot change anything; subset of :325.',
U+'369':'Same as :325 in another language.',
V+'268':'Badge and title are checked by entry_row_card:88 and entry_row_unread:325.',
V+'286':'Subset of several entry row tests; the first half of view:408 also checks the hidden row.',
L+'404':'Catches no break in the feature.',
V+'170':'Subset of view:296, which walks the same dialog and goes on to let the person back in.',
V+'209':'Identical catch set to view:334.',
V+'234':'Identical catch set to view:345.',
V+'334':'Identical catch set to view:209, which also checks takesOffers=false and no call.',
V+'345':'Identical catch set to view:234, which also checks that the menu opened.',
V+'374':'Identical catch set to view:858 (same message in Russian on a phone).',
V+'386':'Only checks that two widgets are absent: a blank screen passes. cubit:48 checks the error state.',
V+'393':'cubit:60 checks the reason; text switch is one condition.',
V+'858':'Identical catch set to view:374.',
'beacon_lobby_rail:120':'Presence of a rail; subset of rail:128 and the shared chat tests.',
V+'555':'Superset of view:842; the same nine cases are repeated for the card in view:576 through the same function.',
V+'576':'The same nine cases as view:555 through the same function.',
V+'638':'One case of the read-only text; view:555 covers closedToOffers and view:358 the text.',
V+'652':'Subset of view:358 (case cantHelp).',
V+'807':'Subset of view:576 with copy wording checks.',
V+'842':'Subset of view:555 with copy wording checks.',
'issue_862_composer_read_only_phone_ru:67':'Tests BasicChatBody, not this feature; test/ui/widget/issue_862_composer_read_only_unfocus_test.dart makes the same check.',
RC+'53':'Tests updates copy, not this feature; test/features/updates/issue_736_event_headline_coverage_test.dart checks the Questions headline.',
RC+'82':'Tests updates copy, not this feature.',
RC+'95':'test/domain/attention/destination_map_test.dart checks the same destination.',
RC+'143':'Tests My Work, not this feature: absence of a row.',
RC+'151':'Tests My Work, not this feature; its "opened" counter can never change.',
S+'267':'Identical catch set to the other shared chat tests; Enter handling belongs to the shared composer, which has its own tests.',
S+'285':'As :267.', S+'322':'As :267; emoji suggestions belong to the shared composer.',
S+'354':'Subset of :267; asserts an empty state and no exception.',
S+'382':'Subset of :354; asserts only that no exception is thrown.',
S+'404':'Looks for a widget class that was deleted; the rest is a subset of :439 and :475.',
S+'439':'Identical catch set to :404 and :475.',
S+'475':'Reply quoting belongs to the shared chat, which has its own tests.',
S+'522':'Subset of :475 (send with the button into the Questions thread).',
L+'438':'Subset of the removal tests; the divider is checked by questions_unread_divider:115.',
}
cand=[]
wit={k for k,m in M.items() if m['witness']}
for t in I:
    o=set().union(*(K[x] for x in K if x!=t))|wit
    if not K[t]-o: cand.append(t)
assert set(cand)==set(pros),(set(cand)^set(pros))
groups={'A':[C,W,E],'B':[R,U,L+'404',V+'268',V+'286'],'C':[V+x for x in('170','209','234','334','345','374','386','393','858')]+['beacon_lobby_rail:120'],'D':[V+x for x in('555','576','638','652','807','842')]+['issue_862_composer',RC],'E':[S,L+'438']}
seen=set()
for g,pref in groups.items():
    ids=[t for t in cand if any(t==p or (t.startswith(p) and not p[-1].isdigit()) for p in pref)]
    seen|=set(ids)
    s=open(P+'out/adv/brief.md').read()
    for t in ids:
        i=I[t]; s+=f"\n### {t}\nFile: packages/client/{i['file']} line {i['line']}\nName: {i['runtime'][0]}\nProsecution: {pros[t]}\n"
        c=collections.Counter(M[k]['file'].split('/')[-1] for k in K[t]); s+=f"Caught by simple mutations: {len(K[t])}, none of them only by this test ({', '.join(f'{a} x{n}' for a,n in c.items()) or 'nothing in the feature'}).\n"
    open(P+f'out/adv/{g}.prompt.md','w').write(s); print(g,len(ids))
assert seen==set(cand)
json.dump(pros,open(P+'out/prosecution.json','w'),indent=1,ensure_ascii=False)
