#!/usr/bin/env bash
# Check the reservation upgrade even in shallow checkouts and source archives.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - "${1:-packages/server/lib/data/database/migration}" <<'PY'
import hashlib
from pathlib import Path
import re
import sys

root = Path(sys.argv[1])
files = sorted(root.glob('m[0-9][0-9][0-9][0-9].dart'))
# Published migration sources through statement storage at 66ece6527.
history = b'\0'.join(p.name.encode() + b'\n' + p.read_bytes()
                     for p in files if p.name <= 'm0408.dart')
if hashlib.sha256(history).hexdigest() != '5fe183af03fdabfb0d5d2e462d8d0c006e1a81eb9e217184d042a44161ff5962':
    sys.exit('Published migration history changed through 0408')

registry = (root / '_migrations.dart').read_text()
registered = re.findall(r'^\s*(m\d{4}),$', registry, re.M)
if registered != [p.stem for p in files]:
    sys.exit('Migration registry does not match the ordered migration files')
reservations = [p for p in files if 'CREATE TABLE public.statement_reservation (' in p.read_text()]
if len(reservations) != 1 or reservations[0].name <= 'm0408.dart':
    sys.exit('Expected one new migration creating private statement reservations')
PY
