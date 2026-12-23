import json,sys,collections
P='$PILOT/'
M=json.load(open(P+'out/matrix.json')); inv=json.load(open(P+'out/inventory.json')); I={i['id']:i for i in inv}
K={i['id']:set() for i in inv}
for m in M.values():
    for t in m['kills']: K[t].add(m['key'])
wit={k for k,m in M.items() if m['witness']}
print('killed by judged',sum(bool(m['kills']) for m in M.values()),'witness only',sum(bool(m['witness']) and not m['kills'] for m in M.values()),'none',sum(not m['kills'] and not m['witness'] for m in M.values()))
print('id  total  unique-among-judged  unique-incl-witness')
for t in K:
    others=set().union(*(K[o] for o in K if o!=t))
    u=K[t]-others; uw=u-wit
    print(f"{t:48} total={len(K[t]):3} uniq={len(u):2} uniq+w={len(uw):2} ms={I[t]['ms']:5} lines={I[t]['lines']:3} exp={I[t]['expects']}", '; '.join(f"{M[x]['file'].split('/')[-1]}:{M[x]['line']} {M[x]['desc'][:40]}" for x in list(uw)[:3]))
# identical / subset relations
print('\nsubset of a single other test:')
for a in K:
    s=[b for b in K if b!=a and K[a]<=K[b]]
    if K[a] and s: print(' ',a,'<=',s[:4],'EQUAL' if any(K[a]==K[b] for b in s) else '')
