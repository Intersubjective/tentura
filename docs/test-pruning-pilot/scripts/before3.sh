#!/usr/bin/env bash
while pgrep -f "baseline.sh jbefore1" >/dev/null; do sleep 2; done
FILES=$PILOT/jb.txt $PILOT/bin/baseline.sh jbefore2
/usr/bin/git -C $PILOT/worktree apply $PILOT/pilot.patch; echo "apply rc=$?"
FILES=$PILOT/judged_after.txt $PILOT/bin/baseline.sh jafter3
echo BEFOREDONE
