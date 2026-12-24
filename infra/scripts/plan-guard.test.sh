#!/usr/bin/env bash
#
# The plan guard's tests, run by CI's `infra` job. Each case is a minimal plan
# JSON in the shape `tofu show -json` writes (resource_changes[].change with
# actions, before, after, after_unknown and importing - checked against
# OpenTofu's internal/command/jsonplan/plan.go) and the verdict it must get.
#
#   bash infra/scripts/plan-guard.test.sh
set -uo pipefail

GUARD="$(cd "$(dirname "$0")" && pwd)/plan-guard.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
unset GITHUB_STEP_SUMMARY GITHUB_OUTPUT
FAILURES=0

rc() { # address type actions-json before-json after-json [importing-json] [after_unknown-json]
  jq -n --arg address "$1" --arg type "$2" \
    --argjson actions "$3" --argjson before "$4" --argjson after "$5" \
    --argjson importing "${6:-null}" --argjson unknown "${7:-{\}}" '
    { address: $address, mode: "managed", type: $type, name: "this",
      change: ({ actions: $actions, before: $before, after: $after, after_unknown: $unknown }
               + (if $importing == null then {} else { importing: $importing } end)) }'
}

plan() { # rc-json...
  printf '%s\n' "$@" | jq -s '{ format_version: "1.2", resource_changes: . }'
}

expect() { # name want(pass|fail) plan-json [ENV=VALUE...]
  local name=$1 want=$2 json=$3
  shift 3
  printf '%s' "$json" >"$WORK/plan.json"
  if env "$@" bash "$GUARD" "$WORK/plan.json" >"$WORK/out" 2>&1; then got=pass; else got=fail; fi
  if [ "$got" = "$want" ]; then
    echo "ok   - $name"
  else
    echo "FAIL - $name (wanted $want, got $got)"
    sed 's/^/       /' "$WORK/out"
    FAILURES=$((FAILURES + 1))
  fi
}

CONTAINER='{"name":"site","namespace_id":"nl-ams/ns","max_scale":2}'
IMPORTING='{"id":"nl-ams/11111111-1111-1111-1111-111111111111"}'

expect "an empty plan passes" pass "$(plan)"

expect "a clean import (no-op) passes" pass \
  "$(plan "$(rc 'scaleway_container.this["api"]' scaleway_container '["no-op"]' "$CONTAINER" "$CONTAINER" "$IMPORTING")")"

expect "an import that would change the object is refused" fail \
  "$(plan "$(rc 'scaleway_container.this["api"]' scaleway_container '["update"]' "$CONTAINER" \
    "$(jq -c '.max_scale = 3' <<<"$CONTAINER")" "$IMPORTING")")"

expect "a delete is refused" fail \
  "$(plan "$(rc 'scaleway_domain_record.this["apex"]' scaleway_domain_record '["delete"]' '{"name":""}' 'null')")"

expect "a replace (delete+create) is refused" fail \
  "$(plan "$(rc 'scaleway_container.this["api"]' scaleway_container '["delete","create"]' "$CONTAINER" \
    "$(jq -c '.name = "renamed"' <<<"$CONTAINER")")")"

expect "a create-before-destroy replace is refused" fail \
  "$(plan "$(rc 'scaleway_container.this["api"]' scaleway_container '["create","delete"]' "$CONTAINER" "$CONTAINER")")"

expect "a delete named in ALLOW_ADDRESSES passes" pass \
  "$(plan "$(rc 'scaleway_domain_record.this["old"]' scaleway_domain_record '["delete"]' '{"name":"old"}' 'null')")" \
  'ALLOW_ADDRESSES=scaleway_container.this["x"], scaleway_domain_record.this["old"]'

expect "an ordinary update (max_scale) passes" pass \
  "$(plan "$(rc 'scaleway_container.this["api"]' scaleway_container '["update"]' "$CONTAINER" \
    "$(jq -c '.max_scale = 3' <<<"$CONTAINER")")")"

expect "a guarded attribute that becomes unknown is refused" fail \
  "$(plan "$(rc 'scaleway_container.this["api"]' scaleway_container '["update"]' "$CONTAINER" \
    "$(jq -c 'del(.namespace_id)' <<<"$CONTAINER")" null '{"namespace_id":true}')")"

expect "turning a container's default public endpoint off is refused" fail \
  "$(plan "$(rc 'scaleway_container.this["worker"]' scaleway_container '["update"]' \
    "$(jq -c '.enable_default_public_endpoint = true' <<<"$CONTAINER")" \
    "$(jq -c '.enable_default_public_endpoint = false' <<<"$CONTAINER")")")"

expect "turning it off passes when the run names the address" pass \
  "$(plan "$(rc 'scaleway_container.this["worker"]' scaleway_container '["update"]' \
    "$(jq -c '.enable_default_public_endpoint = true' <<<"$CONTAINER")" \
    "$(jq -c '.enable_default_public_endpoint = false' <<<"$CONTAINER")")")" \
  'ALLOW_ADDRESSES=scaleway_container.this["worker"]'

expect "changing a container's privacy is refused" fail \
  "$(plan "$(rc 'scaleway_container.this["api"]' scaleway_container '["update"]' \
    "$(jq -c '.privacy = "public"' <<<"$CONTAINER")" \
    "$(jq -c '.privacy = "private"' <<<"$CONTAINER")")")"

expect "an unguarded update (https_connections_only) passes" pass \
  "$(plan "$(rc 'scaleway_container.this["mcp"]' scaleway_container '["update"]' \
    "$(jq -c '.https_connections_only = false' <<<"$CONTAINER")" \
    "$(jq -c '.https_connections_only = true' <<<"$CONTAINER")")")"

expect "forgetting an instance (a removed block, destroy = false) passes and is counted" pass \
  "$(plan "$(rc 'scaleway_container_domain.retired' scaleway_container_domain '["forget"]' '{"hostname":"old.example.eu"}' 'null')")"
grep -q "1 to forget" "$WORK/out" || { echo "FAIL - the forget is not in the summary"; FAILURES=$((FAILURES + 1)); }

expect "a first apply creates everything" pass \
  "$(plan "$(rc 'scaleway_container.this["api"]' scaleway_container '["create"]' 'null' "$CONTAINER")")"

expect "data sources are not resources" pass \
  "$(printf '%s' '{"resource_changes":[{"address":"data.scaleway_vpc.default","mode":"data","type":"scaleway_vpc","change":{"actions":["read"]}}]}')"

printf '{"format_version":"1.2"}' >"$WORK/empty.json"
if bash "$GUARD" "$WORK/empty.json" >/dev/null 2>&1; then echo "ok   - a plan with no resource_changes passes"; else echo "FAIL - a plan with no resource_changes"; FAILURES=$((FAILURES + 1)); fi

printf 'not json' >"$WORK/bad.json"
bash "$GUARD" "$WORK/bad.json" >/dev/null 2>&1
if [ $? -eq 2 ]; then echo "ok   - input that is not a plan exits 2"; else echo "FAIL - input that is not a plan should exit 2"; FAILURES=$((FAILURES + 1)); fi

: >"$WORK/gh_output"
printf '%s' "$(plan "$(rc 'scaleway_container.this["api"]' scaleway_container '["no-op"]' "$CONTAINER" "$CONTAINER")")" >"$WORK/noop.json"
GITHUB_OUTPUT="$WORK/gh_output" bash "$GUARD" "$WORK/noop.json" >/dev/null 2>&1
if grep -qx 'has_changes=false' "$WORK/gh_output"; then echo "ok   - a no-op plan reports has_changes=false"; else echo "FAIL - has_changes for a no-op plan"; FAILURES=$((FAILURES + 1)); fi

: >"$WORK/gh_output"
printf '%s' "$(plan "$(rc 'scaleway_container.this["api"]' scaleway_container '["no-op"]' "$CONTAINER" "$CONTAINER" "$IMPORTING")")" >"$WORK/import.json"
GITHUB_OUTPUT="$WORK/gh_output" bash "$GUARD" "$WORK/import.json" >/dev/null 2>&1
if grep -qx 'has_changes=true' "$WORK/gh_output"; then echo "ok   - a clean import still reports has_changes=true (it writes state)"; else echo "FAIL - has_changes for an import"; FAILURES=$((FAILURES + 1)); fi

echo
if [ "$FAILURES" -gt 0 ]; then
  echo "$FAILURES failure(s)"
  exit 1
fi
echo "all passed"
