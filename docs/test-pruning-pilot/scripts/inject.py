"""inject.py <breaks.json> <out.json> [--files a b ...]
breaks: [{id, edits:[{file, old, new}], tests?:[files]}]; each break is applied to lib/, tests run through run_tests.sh client-files, sources restored and verified."""
import json,sys,subprocess,os,time,re
P='$PILOT/'; C=P+'worktree/packages/client/'
br=json.load(open(sys.argv[1])); outp=sys.argv[2]; LIMIT=int(os.environ.get('LIMIT','6')); done_now=0
res=json.load(open(outp)) if os.path.exists(outp) else {}
default=[t for t in open(P+'all_tests.txt').read().split() if os.path.exists(C+t)]
slow={'test/support/attention_case_factory_contract_test.dart','test/features/beacon_threads/room_read_echo_refresh_test.dart','test/features/post_view/post_info_sheet_add_fact_test.dart','test/data/service/questions_response_completion_test.dart','test/ui/widget/room_composer_grapheme_counter_test.dart','test/features/beacon_threads/room_cubit_hint_burst_test.dart','test/features/beacon_threads/room_cubit_questions_mode_test.dart','test/app/di/beacon_lobby_port_di_test.dart'}
for b in br:
    if b['id'] in res: continue
    if done_now>=LIMIT: print('MORE',flush=True); sys.exit(3)
    done_now+=1
    if os.path.exists(P+'STOP'): print('STOP');break
    hm=time.strftime('%H%M')
    if '0445'<hm<'1200': print('deadline');break
    orig={}
    err=None
    for e in b['edits']:
        f=C+e['file'].replace('packages/client/','')
        s=open(f).read(); orig.setdefault(f,s)
        if s.count(e['old'])!=1: err=f"old text occurs {s.count(e['old'])}x in {e['file']}";break
        open(f,'w').write(s.replace(e['old'],e['new']))
    js=P+f"out/adv/{b['id']}.json"
    if not err:
        tests=[t for t in (b.get('tests') or [t for t in default if t not in slow])]
        t0=time.time()
        r=subprocess.run([P+'worktree/scripts/run_tests.sh','client-files','--file-reporter','json:'+js,*tests],cwd=P+'worktree',capture_output=True,text=True)
        wall=time.time()-t0
    for f,s in orig.items(): open(f,'w').write(s)
    d=subprocess.run(['/usr/bin/git','diff','--stat','--','packages/client/lib'],cwd=P+'worktree',capture_output=True,text=True).stdout
    assert not d or os.environ.get('DIRTY_OK'),d
    if err: res[b['id']]={'error':err}; 
    else:
        suites={};T={};fails={};load=[];n=0
        for l in open(js):
            try:e=json.loads(l)
            except: continue
            if e['type']=='suite': suites[e['suite']['id']]=e['suite']['path'].split('packages/client/')[-1]
            elif e['type']=='testStart': T[e['test']['id']]=(suites.get(e['test']['suiteID']),e['test']['name'])
            elif e['type']=='error':
                f,nm=T[e['testID']]
                if nm.startswith('loading '): load.append((nm.split('/client/')[-1],e['error'][:600]))
                else: fails.setdefault(f+'::'+nm,e['error'][:300])
            elif e['type']=='testDone' and not e['hidden']: n+=1
        res[b['id']]={'fails':fails,'loadErrors':load,'ran':n,'wall':round(wall)}
    json.dump(res,open(outp,'w'),indent=1,ensure_ascii=False)
    x=res[b['id']]; print(b['id'],x.get('error') or f"fails={len(x['fails'])} load={len(x['loadErrors'])} ran={x['ran']} wall={x['wall']}s",flush=True)
print('INJECT DONE')
