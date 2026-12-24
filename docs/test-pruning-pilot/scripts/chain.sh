#!/usr/bin/env bash
until grep -qs AFTERDONE $PILOT/out/drive-after.log; do sleep 3; done
[ -e $PILOT/STOP ] || LIMIT=8 DIRTY_OK=1 $PILOT/bin/inj.sh after
