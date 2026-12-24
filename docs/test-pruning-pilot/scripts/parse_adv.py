import json,re
P='$PILOT/'; C=P+'worktree/packages/client/'
out=[];none=[];tok={}
slow='attention_case_factory|room_read_echo|post_info_sheet|questions_response_completion|grapheme_counter|hint_burst|questions_mode|lobby_port_di'
base=[t for t in open(P+'all_tests.txt').read().split() if not re.search(slow,t)]
extra=['test/ui/widget/issue_862_composer_read_only_unfocus_test.dart','test/features/beacon_threads/beacon_room_discussion_read_only_test.dart','test/features/updates/issue_736_event_headline_coverage_test.dart','test/domain/attention/destination_map_test.dart','test/features/my_work/my_work_active_event_block_test.dart','test/features/my_work/issue_904_request_card_unread_test.dart']
for g in 'ABCDE':
    s=open(P+f'out/adv/{g}.out').read()
    a=json.loads(s[s.index('['):s.rindex(']')+1])
    for l in open(P+f'out/adv/{g}.out.jsonl'):
        try:d=json.loads(l)
        except:continue
        if d.get('type')=='result': tok[g]=d.get('usage')
    for x in a:
        b=x.get('break')
        print('\n##',x['id'],x['verdict'],'|',x['why'])
        if not b: none.append(x['id']);continue
        es=b if isinstance(b,list) else [b]
        for e in es:
            f=e['file'].replace('packages/client/',''); n=open(C+f).read().count(e['old']); print(f,'occurs',n); print('  - ',e['old'][:500].replace('\n','\n    ')); print('  + ',e['new'][:700].replace('\n','\n    '))
        out.append({'id':'adv-'+x['id'].replace(':','_'),'edits':es,'why':x['why'],'tests':base+extra})
json.dump(out,open(P+'out/adv/adv.breaks.json','w'),indent=1,ensure_ascii=False)
print('\nNONE',none,'\nbreaks',len(out)); print(json.dumps(tok))
