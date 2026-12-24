#!/usr/bin/env bash
# comparable timing: the same scope (14 judged files + 4 merge targets) before the changes, then the result again
until grep -qs ALLDONE $PILOT/out/adv/after.log; do sleep 3; done
cd $PILOT/worktree
/usr/bin/git diff --binary > $PILOT/pilot.patch
cp -r packages/client/test/features/beacon_lobby $PILOT/out/tests_after
/usr/bin/git stash push -q -- packages/client/test && tr ' ' '\n' < $PILOT/judged_before4.txt > $PILOT/jb.txt
FILES=$PILOT/jb.txt $PILOT/bin/baseline.sh jbefore1
FILES=$PILOT/jb.txt $PILOT/bin/baseline.sh jbefore2
/usr/bin/git stash pop -q; echo "pop rc=$?"
FILES=$PILOT/judged_after.txt $PILOT/bin/baseline.sh jafter3
echo BEFOREDONE
