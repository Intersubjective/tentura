#!/usr/bin/env bash
# inj.sh <name>: out/adv/<name>.breaks.json -> <name>.result.json, at most 6 breaks per queue slot
P=$PILOT; cd $P/worktree; n=$1
while :; do
  $P/bin/q.sh LIMIT=${LIMIT:-6} DIRTY_OK=${DIRTY_OK:-} ./scripts/run_with_test_cleanup.sh --timeout 40m --inactivity 15m -- python3 $P/bin/inject.py $P/out/adv/$n.breaks.json $P/out/adv/$n.result.json >> $P/out/adv/$n.log 2>&1
  rc=$?; [[ $rc == 3 ]] || break
done
echo "ALLDONE rc=$rc" >> $P/out/adv/$n.log
