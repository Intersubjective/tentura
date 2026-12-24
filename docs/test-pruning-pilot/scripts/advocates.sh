#!/usr/bin/env bash
P=$PILOT
run(){ s=$(date +%s); $HOME/MY_SRC/manager-ctl/freehand_astra.sh $P/advocate-wt $P/out/adv/$1.prompt.md $P/out/adv/$1.out high > $P/out/adv/$1.status 2>&1; echo "$1 rc=$? $(cat $P/out/adv/$1.status | tail -1) $(( $(date +%s)-s ))s"; }
(run A; run C; run E) & (run B; run D) & wait; echo ADVDONE
