import json,sys
sys.path.insert(0,'$PILOT/bin')
P='$PILOT/'
from advsum import inv,rt,ids,norm
M=json.load(open(P+'out/matrix.json')); I={i['id']:i for i in inv}
cat={}  # break -> set of catchers
for k,m in M.items():
    s=set(m['kills'])|{'W:'+w for w in m['witness']}
    if s: cat[k]=s
adv=json.load(open(P+'out/adv/adv.result.json')); wide=json.load(open(P+'out/adv/wide.result.json'))
for k,r in adv.items():
    s={x if x in I else 'W:'+x for x in ids(r)}
    w=wide.get(k.replace('adv-','wide-'))
    if w: s|={x if x in I else 'W:'+x for x in ids(w) if 'pair_name_order' not in x}
    if s: cat[k]=s
import os
if os.path.exists(P+'out/adv/r2.result.json'):
    for k,r in json.load(open(P+'out/adv/r2.result.json')).items():
        s={x if x in I else 'W:'+x for x in ids(r) if 'pair_name_order' not in x}
        if s: cat[k]=s
if __name__=='__main__':
    left=set(I); order=[]
    uniq=lambda t:[b for b,s in cat.items() if t in s and not (s-{t})&(left|{x for x in s if x.startswith('W:')})]
    cand=[t for t in I if not uniq(t)]
    # least evidence first: smallest catch set, then the longest body
    cand.sort(key=lambda t:(sum(t in s for s in cat.values()),-I[t]['lines']))
    for t in cand:
        u=uniq(t)
        if u: print('STAYS',t,u[:4]);continue
        left.discard(t); order.append(t)
        by={}
        for b,s in cat.items():
            if t in s:
                for o in (s-{t}): by[o]=by.get(o,0)+1
        n=sum(t in s for s in cat.values())
        print('GO',t,'catches',n,'| shared with',[(o[:70],c) for o,c in sorted(by.items(),key=lambda x:-x[1])[:3]])
    print(len(order),'go;',len(left),'stay; lines',sum(I[t]['lines'] for t in order),'ms',sum(I[t]['ms'] for t in order))
    json.dump(order,open(P+'out/greedy.json','w'))
