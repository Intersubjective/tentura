import json,re,hashlib,subprocess
P='$PILOT/'; C=P+'worktree/packages/client/'
import sys
bj=sys.argv[1] if len(sys.argv)>1 else 'run1'
out=sys.argv[2] if len(sys.argv)>2 else 'inventory'
suites={};names={}
dur={}; st={}; idx={}
for l in open(P+f'out/baseline/{bj}.json'):
    e=json.loads(l)
    if e['type']=='suite': suites[e['suite']['id']]=e['suite']['path'].split('packages/client/')[-1]
    elif e['type']=='testStart':
        t=e['test']
        if t['name'].startswith('loading '): continue
        idx[t['id']]=t; st[t['id']]=e['time']
    elif e['type']=='testDone' and e['testID'] in idx and not e['hidden']:
        t=idx[e['testID']]; f=suites[t['suiteID']]; names[(f,t['name'])]=(t.get('root_line') or t.get('line')); dur[(f,t['name'])]=e['time']-st[e['testID']]
decl={}
judged=open(P+'judged.txt').read().split()
pat=re.compile(r'^\s*(test|testWidgets)\($|^\s*(test|testWidgets)\(')
inv=[]
for f in judged:
    try: src=open(C+f).read().split('\n')
    except FileNotFoundError: continue
    lines=[i+1 for i,l in enumerate(src) if pat.match(l)]
    for i,ln in enumerate(lines):
        # body: until matching paren
        depth=0;end=None
        text='\n'.join(src[ln-1:]);instr=None;k=0
        while k<len(text):
            c=text[k]
            if instr:
                if c=='\\': k+=2;continue
                if text.startswith(instr,k): k+=len(instr);instr=None;continue
            else:
                if text.startswith('//',k): k=text.index('\n',k);continue
                if c in '\'"': instr=c;k+=1;continue
                if c=='(':depth+=1
                if c==')':
                    depth-=1
                    if depth==0: end=k;break
            k+=1
        body=text[:end+1]; n=body.count('\n')+1
        rn=[nm for (ff,nm),l in names.items() if ff==f and l is not None and ln<=l<=ln+n-1]
        inv.append({'id':f"{f.split('/')[-1][:-10]}:{ln}",'file':f,'line':ln,'lines':n,'runtime':rn,'ms':sum(dur[(f,x)] for x in rn),'expects':len(re.findall(r'\bexpect\w*\(',body)),'hash':hashlib.sha1(body.encode()).hexdigest()[:12]})
json.dump(inv,open(P+f'out/{out}.json','w'),indent=1,ensure_ascii=False)
print(len(inv),sum(len(i['runtime']) for i in inv))
for i in inv: print(i['id'],i['lines'],i['ms'],i['expects'],len(i['runtime']),(i['runtime'] or ['?'])[0][:110])
