#!/usr/bin/env bash
# batch.sh <name> : matrix run over the mutant keys in out/mut/<name>.txt
P=$PILOT; n=$1; R=${R:-reach.json}
exec $P/bin/mut.sh $P/tool/mutant $P/out/mut/$n.log run $(cat $P/files_args.txt) --ui all --kill-matrix --tests-from ${TF:-$P/all_tests.txt} --reach-file $P/out/mut/$R --only-from $P/out/mut/$n.txt -j 6 --max-direct 100 --report-dir $P/out/mut/$n.d
