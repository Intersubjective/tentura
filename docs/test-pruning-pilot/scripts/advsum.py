import json,subprocess
P='$PILOT/'; C=P+'worktree/packages/client/'
inv=json.load(open(P+'out/inventory.json')); rt={(i['file'],n):i['id'] for i in inv for n in i['runtime']}
B={b['id']:b for b in json.load(open(P+'out/adv/adv.breaks.json'))}; R=json.load(open(P+'out/adv/adv.result.json'))
def ids(r):
    s=set()
    for x in r['fails']:
        f,n=x.split('::',1); s.add(rt.get((f,n)) or f.split('/')[-1]+'::'+n[:60])
    return s
norm={i['id'].replace(':','_'):i['id'] for i in inv}
if __name__=='__main__':
    st2=[]
    for k,b in B.items():
        r=R.get(k); t=norm[k[4:]]
        if not r: print('PENDING',t);continue
        if 'error' in r: print('ERR',t,r['error']);continue
        s=ids(r); out=any('/beacon_lobby/' not in e['file'] for e in b['edits'])
        v='UNIQUE' if s=={t} else 'NOT-CAUGHT-BY-CLIENT' if t not in s else 'SHARED'
        print(v,'OUT' if out else '', t, sorted(s-{t})[:4], r['loadErrors'][:1])
        if v=='UNIQUE' and out: st2.append(t)
    g=lambda pat,*d: subprocess.run(f"grep -rlE '{pat}' {' '.join(d)} --include=*_test.dart",shell=True,cwd=C,capture_output=True,text=True).stdout.split()
    bt='test/features/beacon_threads'
    pools={
     'composer':lambda:g('roomMessageInput|BasicChatBody|LogicalKeyboardKey|emoji','test/ui/widget',bt),
     'tile':lambda:g('RoomMessageTile|longPress|room_body_harness',bt),
     'cubit':lambda:g('RoomCubit\\(|room_cubit_fakes',bt),
     'classifier':lambda:g('mapRemoteFailure|auth_loss_classifier','test'),
     'attention':lambda:g('settleReceipt|\\.settle\\(','test')+g('buildAttentionCase|AttentionCase\\(','test/domain','test/features/updates','test/features/inbox'),
     'mywork':lambda:g('MyWorkLatestMessageLine|MyWorkObligationBlock|myWorkUnread|MyWorkCard','test/features/my_work'),
     'rail':lambda:g('HomeRail|NavigationRail','test'),
     'empty':lambda:g('TenturaEmptyState|tentura_empty_state|beaconRoomEmptyState','test'),
     'updates':lambda:g('requestScopedEventCopy|isQuestions|updates_receipt_display_copy','test'),
     'dest':lambda:g('attentionDestination|destination_map','test'),
     'divider':lambda:g('RoomUnreadDivider|unread_divider|UnreadDivider','test'),
    }
    pick={'basic_chat_body':'composer','room_message_tile':'tile','beacon_room_body':'tile','room_cubit.dart':'cubit','auth_loss':'classifier','attention_case':'attention','my_work':'mywork','home_rail':'rail','empty_state':'empty','updates_receipt':'updates','destination_map':'dest','unread_divider':'divider'}
    s2=[]
    for t in st2:
        b=B['adv-'+t.replace(':','_')]; f=b['edits'][0]['file']
        p=next(v for k,v in pick.items() if k in f)
        import re
        fs=sorted(set(pools[p]()))
        fs=[x for x in fs if '/beacon_lobby/' not in x and '_bundle' not in x and not re.search(r'pg|_web_test|browser',x)]
        s2.append({'id':'wide-'+t.replace(':','_'),'edits':b['edits'],'tests':fs+[t2['file'] for t2 in inv if t2['id']==t][:1]}); print(t,p,len(fs))
    json.dump(s2,open(P+'out/adv/wide.breaks.json','w'),indent=1)
