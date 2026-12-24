#!/usr/bin/env bash
# drive.sh <batch names...>: run batches one after another; stops at STOP file, 04:40, or low disk
P=$PILOT
for n in "$@"; do
  [[ -e $P/STOP ]] && { echo "STOP file" ; break; }
  h=$(TZ=Europe/Amsterdam date +%H%M); [[ $h > 0440 && $h < 1200 ]] && { echo "deadline"; break; }
  (( $(df --output=avail -BG /home | tail -1 | tr -dc 0-9) >= 20 )) || { echo "disk low"; break; }
  $P/bin/batch.sh $n; echo "$n rc=$? $(tail -1 $P/out/mut/$n.log) $(date +%H:%M)"
  d=$(/usr/bin/git -C $P/worktree status --short packages/client/lib packages/client/test | wc -l); [[ $d == ${DIRTY_OK:-0} ]] || { echo "tree dirty ($d)"; break; }
done
echo DONE
