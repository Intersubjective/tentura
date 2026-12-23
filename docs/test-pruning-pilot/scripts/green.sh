#!/usr/bin/env bash
P=$PILOT
FILES=$P/all_tests_after.txt $P/bin/baseline.sh after1
FILES=$P/all_tests_after.txt $P/bin/baseline.sh after2
FILES=$P/judged_after.txt $P/bin/baseline.sh jafter1
FILES=$P/judged_after.txt $P/bin/baseline.sh jafter2
echo GREENDONE
