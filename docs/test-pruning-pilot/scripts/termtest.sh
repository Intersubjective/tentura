#!/usr/bin/env bash
P=$PILOT; L=$P/out/mut/g0.log
until grep -q 'matrix: [0-9]* (' $L; do sleep 3; done; sleep 20
PID=$(ps -eo pid,comm,args | grep "out/mut/g0.[d]" | awk '$2=="dart:mutant"{print $1}'); echo "dirty mid-run $(/usr/bin/git -C $P/worktree status --short | wc -l); TERM $PID"; kill -TERM $PID
while ps -eo args | grep -q "out/mut/g0.[d]"; do sleep 2; done
echo "after TERM:"; /usr/bin/git -C $P/worktree status --short; cp $L $P/out/mut/g0-term.log
exec $P/bin/drive.sh g0 g1 g2 g3
