#!/usr/bin/env bash
# Offline rehearsal only. Match DisposablePgTarget and never open templates.
set -euo pipefail
umask 077
[[ $# == 3 ]] || { echo 'usage: disposable_backup.sh backup|restore DATABASE ARCHIVE' >&2; exit 2; }
db=$2
archive=$3
if [[ ! $db =~ ^tentura_test_[a-z0-9_]+$ || ${#db} -gt 63 || $db == tentura_test_tpl_* || $db != "${POSTGRES_DBNAME:-}" ]]; then
  echo 'Refusing non-disposable target' >&2
  exit 2
fi
export PGHOST="${POSTGRES_HOST:?}" PGPORT="${POSTGRES_PORT:?}"
export PGUSER="${POSTGRES_USERNAME:?}" PGPASSWORD="${POSTGRES_PASSWORD:?}"
# Use the disposable server's matching tools when compose.dev.yaml owns
# this endpoint. A host pg_dump cannot read a newer server major version.
pg=()
if [[ $PGHOST:$PGPORT == 127.0.0.1:5433 &&
      $(docker port postgres-test 5432/tcp 2>/dev/null) == "$PGHOST:$PGPORT" ]]; then
  pg=(docker exec -i -e PGHOST -e PGPORT=5432 -e PGUSER -e PGPASSWORD postgres-test)
fi
case $1 in
  backup)
    tmp=$(mktemp -- "$archive.XXXXXXXX")
    trap 'rm -f -- "$tmp"' EXIT
    "${pg[@]}" pg_dump --no-password --format=custom --dbname="$db" >"$tmp"
    mv -T -- "$tmp" "$archive"
    ;;
  restore)
    "${pg[@]}" pg_restore --no-password --single-transaction --dbname="$db" <"$archive"
    ;;
  *) exit 2 ;;
esac
