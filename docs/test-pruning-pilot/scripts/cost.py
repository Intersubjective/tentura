import json,glob,re,os
P='$PILOT/'
for n in('jbefore1','jbefore2','jafter1','jafter2','jafter3'):
    f=P+f'out/baseline/{n}.json'
    if not os.path.exists(f): continue
    ev=[json.loads(l) for l in open(f)]
    d=[e for e in ev if e['type']=='done'][-1]
    st={};nm={};t=0;c=0
    for e in ev:
        if e['type']=='testStart': st[e['test']['id']]=e['time'];nm[e['test']['id']]=e['test']['name']
        if e['type']=='testDone' and not nm[e['testID']].startswith('loading '): t+=e['time']-st[e['testID']]; c+=not e['hidden']
    print(n,'ok',d['success'],'runner s',d['time']/1000,'bodies s',round(t/1000,1),'tests',c)
tot=0;wt=0
for f in glob.glob(P+'out/mut/*.log')+glob.glob(P+'out/baseline/*.log'):
    s=open(f,errors='ignore').read(); m=re.findall(r'wall (\d+)s',s); w=re.findall(r'waited (\d+)s',s)
    if m: tot+=int(m[-1]); wt+=int(w[-1]) if w else 0
inj=0;n=0
for f in glob.glob(P+'out/adv/*.result.json'):
    for v in json.load(open(f)).values():
        if 'wall' in v: inj+=v['wall'];n+=1
print('mutation+baseline min',round(tot/60),'of it queue wait at least',round(wt/60),'| injections',n,'min',round(inj/60))
u=[0,0,0]
for g in 'ABCDEFG':
    for l in open(P+f'out/adv/{g}.out.jsonl'):
        try:d=json.loads(l)
        except: continue
        if d.get('type')=='result': x=d['usage']; u[0]+=x['input_tokens'];u[1]+=x['cached_tokens'];u[2]+=x['output_tokens']
print('tokens in/cached/out',u)
