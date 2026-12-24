import sys,json,hashlib,re
sys.path.insert(0,'$PILOT/bin')
P='$PILOT/'; C=P+'worktree/packages/client/'
from greedy import cat,I,M
from advsum import ids
import advsum
V=json.load(open(P+'out/verdicts.json')); L=lambda n:json.load(open(P+f'out/adv/{n}.json'))
adv2=L('adv2.breaks'); a2=L('adv2.result')
c=lambda n:'beacon_lobby_cubit:%d'%n; v=lambda n:'beacon_lobby_view:%d'%n; u=lambda n:'beacon_lobby_entry_row_unread:%d'%n; e=lambda n:'beacon_lobby_entry_row_card:%d'%n; s=lambda n:'questions_screen_shared_chat:%d'%n; r=lambda n:'questions_receipt_copy:%d'%n
W={
c(29):'only check that a successful load leaves the loading state (advocate break)',
c(40):'only check that the denial is there as soon as load() returns (advocate break); access check',
c(48):'only test that a second load clears the error',
c(60):'only test of "removed while open" from the live hint',
c(78):'only test of turning read-only while open',
c(100):'only test that a chat message does not re-open the lobby (advocate break)',
c(116):'only test of let-back-in and of the error on a failed removal',
c(132):'only test of the author guard inside ban() (advocate break); permission check',
e(88):'only test that the badge shows the total from the server, not the unread count (advocate break)',
e(115):'only test that the audience text is absent when there are messages (advocate break); takes over the "no N new text" check of entry_row_unread:333',
e(135):'only test of tapping the row and of the empty-room audience text',
u(325):'badge tone and total are covered by entry_row_card:115/88 and the unread divider test; its advocate break is also caught by the card sweeps. Goes with 379 lines of set-up',
u(333):'only unique part is "no N new text"; moved as one assertion into the table entry_row_card:115',
u(348):'checks that settling a notice does not change the badge, which the row never reads; both advocate breaks are also caught by 25 tests outside the folder',
u(369):'same path as :325 in Russian; the Russian title is also checked by the card sweep',
'beacon_lobby_error_mapping:11':'only test that other error codes are not taken for a denial (second round). Moved next to the other classifier tests',
'beacon_lobby_error_mapping:20':'only test that the denial survives the link wrapper (127 other tests around it stay green). Moved next to them',
'beacon_lobby_rail:120':'only test that Questions has the navigation rail on a wide window (second round; the advocate missed it)',
'beacon_lobby_rail:128':'only test that the compact window has no rail and Back works',
'beacon_lobby_swallowed_failures_logged:47':'only test that a failed background refresh keeps the screen (advocate break). Moved into the cubit test file',
'beacon_lobby_swallowed_failures_logged:73':'only test that a failed reason probe shows no error (advocate break). Moved into the cubit test file',
v(170):'subset of view:296, which walks the same dialog and also lets the person back in; long press and right click are covered by the shared chat tests (dozens of them catch those breaks)',
v(209):'same rule as view:334 (no Remove on a closed Request); its advocate break is also caught by the read-only chat test',
v(234):'kept as the one test that a recipient is not offered Remove (equal to view:345); access check',
v(268):'only test of a badge for exactly one message (advocate break)',
v(286):'only test of a refused reader without a standing (advocate break); access check',
v(296):'only test of the whole remove and let-back-in walk',
v(334):'only test of hiding Remove by the closed reason (advocate break)',
v(345):'exact copy of view:234 with fewer checks; the advocate found nothing in two attempts',
v(358):'four reasons; now also holds 638 and 652 as rows',
v(374):'the denial text is also checked by view:858 (Russian phone), view:393 and the error telemetry test',
v(386):'only widget test that a load error is not shown as a denial (advocate break). Weak: checks two absences only, a blank screen would pass',
v(393):'only test of the "removed by the author" text (advocate break)',
v(408):'only test that the row reloads on a new standing',
v(442):'only test of the retry after a failed read',
v(555):'nine header cases; joined with the Russian phone cases into one table',
v(576):'nine card cases; joined with the Russian phone cases into the same table',
v(613):'same case as a row of view:576; its only unique catch (isAuthor default) is kept by building the recipient row without that argument',
v(638):'row in the read-only table (closed beats Can\'t help)',
v(652):'row in the read-only table (Can\'t help with no messages)',
v(807):'five Russian phone cases; same table as view:576, with the fit and wording checks',
v(842):'five Russian phone cases; same table as view:555, with the fit and wording checks',
v(858):'kept on the second attempt: only test that the denial text is not cut off on a phone; access text',
'issue_862_composer_read_only_phone_ru:67':'catches no break at all, not even the original #862 bug when it is put back; issue_862_composer_read_only_unfocus_test catches that one',
'issue_862_lobby_access_wire:11':'only test of the access answer over the wire; #862 regression',
'questions_open_clears_updates:188':'only test that opening Questions clears its Updates',
'questions_phone_text_legibility:404':'catches nothing in the feature; the unread count on the card is checked by several My Work tests, issue_904_request_card_unread_test among them',
'questions_phone_text_legibility:438':'same divider as questions_unread_divider:115 and basic_chat_body_test',
r(53):'only test that the English push text does not leak into the row (advocate break). Moved to the Updates copy tests',
r(82):'only test that a normal message is not taken for Questions (advocate break). Moved to the Updates copy tests',
r(95):'almost a copy of destination_map_test:133, but the second attempt found two breaks only it catches (hash URL, My Work surface). Moved there',
r(143):'only test that My Work hides Questions messages in the block (advocate break). Moved to the My Work block tests',
r(151):'only test that the General row has no tap (advocate break). Moved; the "opened" counter, which could never change, is gone',
s(267):'only test of sending a single character (advocate break)',
s(285):'only test of Shift+Enter in the chat composer (advocate break)',
s(322):'kept on the second attempt: only test of emoji suggestions with attachments off',
s(354):'kept on the second attempt: only test of the empty state together with the Questions header',
s(382):'late answer after leaving: also caught by room_cubit_close_completes_test',
s(404):'checks that a class deleted in #726 is absent, and that messages are tiles; nine other tests catch the same',
s(439):'only test of who carries the Author mark (advocate break)',
s(475):'only test that a reply sent in Questions keeps its link to the question (second round; the advocate missed it)',
s(522):'sending into the thread is also checked by :267, :285, :322 and :475; the send button by many chat tests',
s(552):'only test of the disabled composer hint per reason on the full screen',
'questions_unread_divider:115':'only test of the divider following the read position',
}
assert set(W)==set(V)==set(I),set(V)^set(W)
libhash=lambda fs: hashlib.sha1(b''.join(open(C+f,'rb').read() for f in sorted(fs))).hexdigest()[:12]
rows=[]
for t in I:
    mine=[b for b,x in cat.items() if t in x]
    muts=[b for b in mine if b in M]; inj=[b for b in mine if b not in M]
    uniq=[b for b in mine if cat[b]=={t}]
    second=[b['id'] for b in adv2 if b['id'][5:-2]==t.replace(':','_') and any(True for _ in a2[b['id']].get('fails',{}))]
    files={'lib/features/beacon_lobby/'+M[b]['file'] for b in muts}
    for n in('adv.breaks','r2.breaks'):
        for b in L(n):
            if b['id'] in inj:
                files|={x['file'].replace('packages/client/','') for x in b['edits']}
    rows.append({'id':t,'file':I[t]['file'],'line':I[t]['line'],'runtimeTests':I[t]['runtime'],'verdict':V[t],'reason':W[t],
      'evidence':{'mutants':muts,'injected':inj,'unique':uniq,'secondAttempt':[{'id':b,'counts':next(x['counts'] for x in adv2 if x['id']==b),'rule':next(x['rule'] for x in adv2 if x['id']==b)} for b in second]},
      'bodyHash':I[t]['hash'],'coveredLibFiles':sorted(files),'coveredLibHash':libhash(files) if files else None,'baseSha':'047548e5fa0931141a5ade883f54bd310e63d292'})
if __name__=='__main__':
    open(P+'decisions.jsonl','w').write(''.join(json.dumps(x,ensure_ascii=False)+'\n' for x in rows))
    import collections; print(len(rows),collections.Counter(x['verdict'] for x in rows))
    for x in rows:
        if x['verdict'] in('keep','merge') and not x['evidence']['unique'] and not any(z['counts'] for z in x['evidence']['secondAttempt']): print('CHECK keep w/o unique',x['id'])
        if x['verdict']=='delete' and x['evidence']['unique']: print('CHECK delete with unique',x['id'],x['evidence']['unique'])
