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
case $1 in
  backup)
    tmp=$(mktemp -- "$archive.XXXXXXXX")
    trap 'rm -f -- "$tmp"' EXIT
    pg_dump --no-password --format=custom --dbname="$db" --file="$tmp"
    mv -T -- "$tmp" "$archive"
    ;;
  restore)
    pg_restore --no-password --single-transaction --dbname="$db" -- "$archive"
    ;;
  *) exit 2 ;;
esac
