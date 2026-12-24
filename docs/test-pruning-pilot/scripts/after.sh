#!/usr/bin/env bash
export TF=$PILOT/all_tests_after.txt R=reach_after.json DIRTY_OK=15
$PILOT/bin/mut.sh $PILOT/tool/mutant $PILOT/out/mut/baseline_after.log run $(cat $PILOT/files_args.txt) --ui all --kill-matrix --tests-from $TF --reach-file $PILOT/out/mut/$R --baseline-only -j 6
echo "reach rc=$? $(tail -1 $PILOT/out/mut/baseline_after.log)"
[ -s $PILOT/out/mut/$R ] || { echo AFTERDONE; exit 1; }
$PILOT/bin/drive.sh after0 after1 after2 after3 after4 after5 after6 after7
echo AFTERDONE
