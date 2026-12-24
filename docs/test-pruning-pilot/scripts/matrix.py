"""matrix.py <out.json> <inventory.json> <report dirs...>: mutant -> every failing test (declaration level)"""
import json,glob,sys,collections
P='$PILOT/'
out,invf,*dirs=sys.argv[1:]
inv=json.load(open(invf)); rt={(i['file'],n):i['id'] for i in inv for n in i['runtime']}
judged=set(i['file'] for i in inv)
M={}; prob=[]
for d in dirs:
    for f in sorted(glob.glob(f'{P}out/mut/{d}.d/*.json')):
        j=json.load(open(f))
        if j['warnings']: prob.append((d,j['warnings']))
        for m in j['mutants']:
            if not m.get('matrix'): 
                if m['status'] not in('noCoverage',): prob.append((d,m['key'],m['status'],m.get('reason')))
                continue
            kills=collections.OrderedDict(); wit=collections.OrderedDict(); tmo=[]
            for tf,r in m['matrix'].items():
                if r.get('loadError'): prob.append((d,m['key'],tf,'loadError',r['loadError'][:150]))
                if r.get('hung'): tmo.append((tf,r['hung']))
                for x in r['failures']:
                    if 'TimeoutException' in x['message'] or 'Test timed out' in x['message']: tmo.append((tf,x['test'])); continue
                    if tf in judged:
                        k=rt.get((tf,x['test']))
                        if k is None: prob.append((d,m['key'],tf,'unmapped',x['test'][:100])); k=tf+'::'+x['test']
                        kills.setdefault(k,x['message'][:160])
                    else: wit.setdefault(tf.split('/')[-1]+'::'+x['test'],x['message'][:160])
            M[m['key']]={'key':m['key'],'file':m['file'].split('beacon_lobby/',1)[-1],'line':m['line'],'op':m['operator'],'desc':m['description'],'inUi':m['inUi'],'kills':kills,'witness':wit,'timeouts':tmo,'tests':list(m['matrix'])}
json.dump(M,open(out,'w'),indent=1,ensure_ascii=False)
c=collections.Counter('judged' if m['kills'] else 'witness-only' if m['witness'] else 'timeout-only' if m['timeouts'] else 'survived' for m in M.values())
print(len(M),dict(c),'timeouts in',sum(bool(m['timeouts']) for m in M.values()))
for p in prob[:40]: print('PROBLEM',p)
