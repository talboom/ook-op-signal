#!/usr/bin/env bash
#
# Run the image and ask it what infra/env/smoke.txt lists: host, path, the
# status it must give and, for a redirect, where to.
#
#   smoke.sh <image> <commit>
set -euo pipefail
IMAGE=${1:?smoke.sh <image> <commit>} COMMIT=${2:?commit}
CASES="$(cd "$(dirname "$0")/.." && pwd)/env/smoke.txt"

id=$(docker run -d -p 127.0.0.1::8080 "$IMAGE")
trap 'docker logs "$id" 2>&1 | grep -E "\[(emerg|error)\]" || true; docker rm -f "$id" >/dev/null' EXIT
base="http://$(docker port "$id" 8080/tcp | head -1)"
get() { curl --noproxy '*' -s --max-time 5 "$@"; }

version=""
for _ in $(seq 1 20); do
  version=$(get "$base/health" | jq -r .version 2>/dev/null) && [ -n "$version" ] && break
  sleep 0.5
done
[ "$version" = "$COMMIT" ] || { echo "FAIL - /health says '$version', not $COMMIT"; exit 1; }
echo "ok   - /health says $COMMIT"

failures=0
while read -r host path status location; do
  case "$host" in "" | \#*) continue ;; esac
  got=$(get -o /dev/null -w '%{http_code} %{redirect_url}' -H "Host: $host" "$base$path")
  if [ "$got" = "$status $location" ]; then echo "ok   - $host$path: $got"; else
    echo "FAIL - $host$path: wanted '$status $location', got '$got'"; failures=$((failures + 1)); fi
done <"$CASES"
[ "$failures" = 0 ]
