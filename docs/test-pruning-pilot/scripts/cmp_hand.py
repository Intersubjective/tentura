import json,sys
P='$PILOT/'
M=json.load(open(P+'out/matrix-gate.json')); inv=json.load(open(P+'out/inventory.json')); rt={(i['file'],n):i['id'] for i in inv for n in i['runtime']}
R=json.load(open(P+'out/adv/hand.result.json'))
for k,r in R.items():
    m=M[k[5:]]
    if 'error' in r: print(k,r);continue
    h=set()
    for x in r['fails']:
        f,n=x.split('::',1); h.add(rt.get((f,n)) or f.split('/')[-1]+'::'+n)
    t=set(m['kills'])|set(m['witness'])
    print(k,m['desc'][:50],'tool',len(t),'hand',len(h),'AGREE' if t==h else f'DIFF tool-only={t-h} hand-only={h-t}',r['loadErrors'][:1],'ran',r['ran'])
