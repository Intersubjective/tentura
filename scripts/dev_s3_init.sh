#!/usr/bin/env bash
# Create the dev S3 bucket and keep only the static placeholders public.
# Idempotent. Needs curl >= 7.75 (--aws-sigv4).
#   scripts/dev_s3_init.sh            # defaults: localhost:9000, minioadmin, bucket tentura
# Override with S3_ENDPOINT, S3_ACCESS_KEY, S3_SECRET_KEY, S3_BUCKET.
set -euo pipefail

endpoint="${S3_ENDPOINT:-localhost:9000}"
access="${S3_ACCESS_KEY:-minioadmin}"
secret="${S3_SECRET_KEY:-minioadmin}"
bucket="${S3_BUCKET:-tentura}"
base="http://${endpoint}"
sign=(--user "${access}:${secret}" --aws-sigv4 "aws:amz:us-east-1:s3")

code=$(curl -s -o /dev/null -w '%{http_code}' -X PUT "${sign[@]}" "${base}/${bucket}")
case "$code" in
  200|409) echo "bucket ${bucket}: ready (${code})" ;;
  *) echo "bucket ${bucket}: unexpected HTTP ${code}" >&2; exit 1 ;;
esac

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
for file in avatar.jpg beacon.jpg; do
  curl -fsS "${sign[@]}" -H 'Content-Type: image/jpeg' \
    --upload-file "$root/packages/client/images/placeholder/$file" \
    "$base/$bucket/images/placeholder/$file"
done
policy=$(printf '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"AWS":["*"]},"Action":["s3:GetObject"],"Resource":["arn:aws:s3:::%s/images/placeholder/avatar.jpg","arn:aws:s3:::%s/images/placeholder/beacon.jpg"]}]}' "$bucket" "$bucket")
code=$(curl -s -o /dev/null -w '%{http_code}' -X PUT "${sign[@]}" --data "$policy" "${base}/${bucket}?policy")
[[ "$code" == 204 || "$code" == 200 ]] || { echo "policy: unexpected HTTP ${code}" >&2; exit 1; }
echo "policy: anonymous read limited to ${bucket}'s two image placeholders"
