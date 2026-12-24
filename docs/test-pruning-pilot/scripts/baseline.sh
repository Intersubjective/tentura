#!/usr/bin/env bash
P=$PILOT; cd $P/worktree
n=$1; shift
s=$(date +%s)
$P/bin/q.sh ./scripts/run_tests.sh client-files --file-reporter json:$P/out/baseline/$n.json $(cat ${FILES:-$P/judged.txt $P/witness.txt}) > $P/out/baseline/$n.log 2>&1
echo "exit $? wall $(( $(date +%s)-s ))s" | tee -a $P/out/baseline/$n.log
