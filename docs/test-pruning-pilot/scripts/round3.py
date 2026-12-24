import json,re,sys
sys.path.insert(0,'$PILOT/bin')
P='$PILOT/'
from greedy import cat,I
G=json.load(open(P+'out/greedy.json'))
old={}
for g in 'ABCDE':
    s=open(P+f'out/adv/{g}.prompt.md').read(); head=s[:s.index('### ')]
    for sec in re.split(r'(?m)^(?=### )',s)[1:]: old[sec.split('\n')[0][4:].strip()]=sec.rstrip()
head=head.replace('that NO OTHER test listed in the feature\'s test folder would catch','that NO OTHER test in the whole client package (`packages/client/test/**`) would catch')
head=head.replace('- If you honestly','- This is the SECOND attempt. For each test the first break is given together with tests that also caught it. Search `packages/client/test` for tests of the same production code before you answer. Give up to TWO different breaks per test (field "breaks": [ [edits of break 1], [edits of break 2] ]).\n- If you honestly').replace('"break": null','"breaks": []')
i=head.index('Answer with ONE'); head=head[:i]+'''Answer with ONE JSON array and nothing after it, one object per test:
{"id": "<test id>", "verdict": "unique" | "none", "why": "<one or two sentences>", "breaks": [ [ {"file": "packages/client/lib/...", "old": "<exact text occurring exactly once in that file>", "new": "<replacement text>"} ], ... ] or []}
"old" must be copied verbatim from the file, including whitespace and newlines, and must occur exactly once.

Tests

'''
b1={b['id'][4:]:b for b in json.load(open(P+'out/adv/adv.breaks.json'))}
half=[[],[]]
for n,t in enumerate(sorted(G)):
    k=t.replace(':','_'); s=old[t]
    if k in b1:
        e=b1[k]['edits']; c=[x for x in cat.get('adv-'+k,()) if x!=t]
        s+='\nFirst attempt: '+b1[k]['why']+' ('+e[0]['file']+')\nAlso caught by: '+('; '.join(c[:4]) if c else 'nobody, not even this test')
    half[n*2//len(G)].append(s)
for g,h in zip('FG',half): open(P+f'out/adv/{g}.prompt.md','w').write(head+'\n\n'.join(h)+'\n'); print(g,len(h))
print(head[-1800:]); print(half[0][0]); print(half[0][3])
