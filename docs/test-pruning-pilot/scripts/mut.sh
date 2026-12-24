#!/usr/bin/env bash
# mut.sh <binary> <log> <mutant args...>  (wrapped, queued, low priority)
P=$PILOT; cd $P/worktree/packages/client
bin=$1 log=$2; shift 2
s=$(date +%s)
$P/bin/q.sh ../../scripts/run_with_test_cleanup.sh --timeout ${TMO:-50m} --inactivity 30m -- $bin --flutter $P/bin/flutter_env.sh "$@" > $log 2>&1
rc=$?; echo "exit $rc wall $(( $(date +%s)-s ))s" >> $log; exit $rc
