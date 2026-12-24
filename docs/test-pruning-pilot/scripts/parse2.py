import json
P='$PILOT/'; C=P+'worktree/packages/client/'
w={b['id']:b for b in json.load(open(P+'out/adv/wide.breaks.json'))}
base=json.load(open(P+'out/adv/adv.breaks.json'))[0]['tests']
out=[]
for g in 'FG':
    s=open(P+f'out/adv/{g}.out').read(); a=json.loads(s[s.index('['):s.rindex(']')+1])
    for x in a:
        print('\n##',x['id'],x['verdict'],'|',x['why'])
        for n,es in enumerate(x['breaks']):
            for e in es:
                f=e['file'].replace('packages/client/',''); print(' *',f,'occurs',open(C+f).read().count(e['old'])); print('  - ',e['old'][:450].replace('\n','\n    ')); print('  + ',e['new'][:650].replace('\n','\n    '))
            out.append({'id':f"adv2-{x['id'].replace(':','_')}-{n+1}",'edits':es,'why':x['why'],'tests':base})
json.dump(out,open(P+'out/adv/adv2.breaks.json','w'),indent=1,ensure_ascii=False); print(len(out))
