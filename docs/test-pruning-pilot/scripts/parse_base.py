import json,sys,collections
P='$PILOT/'
runs={}
for n in sys.argv[1:]:
    suites={};tests={};start={};res={}
    for l in open(P+f'out/baseline/{n}.json'):
        e=json.loads(l)
        if e['type']=='suite': suites[e['suite']['id']]=e['suite']['path'].split('packages/client/')[-1]
        elif e['type']=='testStart': tests[e['test']['id']]=(suites.get(e['test']['suiteID']),e['test']['name']);start[e['test']['id']]=e['time']
        elif e['type']=='testDone':
            f,name=tests[e['testID']]
            res[(f,name)]=(e['result'],e['time']-start[e['testID']],e['hidden'],e['skipped'])
    runs[n]=res
agg=collections.defaultdict(dict)
for n,r in runs.items():
    for (f,name),(rs,d,h,sk) in r.items():
        if name.startswith('loading '): agg[name.split('packages/client/')[-1]].setdefault('load_'+n,d);continue
        a=agg[f]; a['t_'+n]=a.get('t_'+n,0)+d
        if not h: a['c_'+n]=a.get('c_'+n,0)+1
        if rs!='success' or sk: print('NOT OK',n,f,name,rs,sk)
for f,a in sorted(agg.items()): print(f, {k:(v if k[0]=='c' else round(v/1000,1)) for k,v in a.items()})
