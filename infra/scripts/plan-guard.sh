#!/usr/bin/env bash
#
# THE PLAN GUARD. Reads `tofu show -json <plan>` and refuses a plan that would do
# something the infrastructure cannot take back. Run by infra.yml on every plan,
# BEFORE anything can be applied; its own tests are plan-guard.test.sh (CI).
#
#   plan-guard.sh <plan.json>
#
# Environment:
#   ALLOW_ADDRESSES       comma-separated resource addresses this run may delete,
#                         replace or change a guarded attribute on. The
#                         escape hatch for an intended change, named per run.
#
# It refuses, unless the address is in ALLOW_ADDRESSES:
#
#   1. ANY delete, which includes a replace (delete + create, either order).
#      prevent_destroy stops a plain delete too; the guard also names it.
#   2. AN IMPORT THAT CHANGES ANYTHING: the code does not describe what exists.
#   3. A change to a GUARDED attribute: one that replaces the object, or takes
#      an address offline.
#
# Prints one line per finding and a summary; appends the same to
# $GITHUB_STEP_SUMMARY when set; writes `has_changes=true|false` to
# $GITHUB_OUTPUT when set. Exit 1 on any refusal, 2 on bad input.
set -euo pipefail

PLAN=${1:?usage: plan-guard.sh <plan.json>}
[ -r "$PLAN" ] || { echo "plan-guard: cannot read $PLAN" >&2; exit 2; }
jq -e '.resource_changes | type == "array" or . == null' "$PLAN" >/dev/null 2>&1 || {
  echo "plan-guard: $PLAN is not the JSON of a plan (tofu show -json)" >&2
  exit 2
}

ALLOW=${ALLOW_ADDRESSES:-}

# Type -> the attributes whose change the guard refuses.
GUARDED='{
  "scaleway_container":           ["name", "namespace_id", "privacy", "enable_default_public_endpoint"],
  "scaleway_container_namespace": ["name"],
  "scaleway_container_domain":    ["container_id", "hostname"],
  "scaleway_registry_namespace":  ["name", "is_public"]
}'

# One finding per line: "<address>\t<reason>". Data sources and no-ops that are
# not imports never appear.
FINDINGS=$(jq -r \
  --argjson guarded "$GUARDED" \
  '
  def changed($c; $attr):
    ($c.before[$attr] // null) != ($c.after[$attr] // null)
    or (($c.after_unknown // {})[$attr] // false) == true;

  [ (.resource_changes // [])[]
    | select(.mode == "managed")
    | . as $rc
    | .change as $c
    | ($c.actions) as $a
    | (
        (if ($a | index("delete")) then
           (if ($a | index("create")) then "replace" else "delete" end)
         else empty end),
        (if ($c.importing != null and $a != ["no-op"]) then
           "import that changes it (" + ($a | join("+")) + ")"
         else empty end),
        (if ($a == ["update"]) then
           (($guarded[$rc.type] // [])[] | select(changed($c; .)) | "guarded attribute: " + .)
         else empty end)
      )
    | "\($rc.address)\t\(.)"
  ] | .[]' "$PLAN")

COUNTS=$(jq -r '
  [ (.resource_changes // [])[] | select(.mode == "managed") | .change ] as $c
  | {
      import:  ([$c[] | select(.importing != null)] | length),
      create:  ([$c[] | select(.actions == ["create"])] | length),
      update:  ([$c[] | select(.actions == ["update"])] | length),
      replace: ([$c[] | select((.actions | index("delete")) and (.actions | index("create")))] | length),
      delete:  ([$c[] | select(.actions == ["delete"])] | length),
      # A `removed` block with destroy = false: the state lets go, the object
      # stays. Not a finding - it deletes nothing - but counted, so the
      # summary of a plan that only forgets does not read as empty.
      forget:  ([$c[] | select(.actions == ["forget"])] | length)
    }
  | "\(.import) to import, \(.create) to add, \(.update) to change, \(.replace) to replace, \(.delete) to destroy"
    + (if .forget > 0 then ", \(.forget) to forget" else "" end)' "$PLAN")

HAS_CHANGES=$(jq -r '
  [ (.resource_changes // [])[] | select(.mode == "managed")
    | select(.change.actions != ["no-op"] or .change.importing != null) ] | length > 0' "$PLAN")

allowed() {
  local address=$1 entry
  IFS=',' read -ra entries <<<"$ALLOW"
  for entry in "${entries[@]}"; do
    # Trimmed in bash: `xargs` would also strip the quotes in `this["server"]`.
    entry="${entry#"${entry%%[![:space:]]*}"}"
    entry="${entry%"${entry##*[![:space:]]}"}"
    [ -n "$entry" ] && [ "$entry" = "$address" ] && return 0
  done
  return 1
}

REFUSED=()
ALLOWED=()
while IFS=$'\t' read -r address reason; do
  [ -z "$address" ] && continue
  if allowed "$address"; then
    ALLOWED+=("$address: $reason")
  else
    REFUSED+=("$address: $reason")
  fi
done <<<"$FINDINGS"

{
  echo "Plan: $COUNTS"
  for line in "${ALLOWED[@]+"${ALLOWED[@]}"}"; do echo "ALLOWED by ALLOW_ADDRESSES - $line"; done
  for line in "${REFUSED[@]+"${REFUSED[@]}"}"; do echo "REFUSED - $line"; done
} | tee /dev/stderr >/dev/null

if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "#### Plan guard"
    echo ""
    echo "$COUNTS"
    echo ""
    for line in "${ALLOWED[@]+"${ALLOWED[@]}"}"; do echo "- ⚠️ allowed: \`$line\`"; done
    for line in "${REFUSED[@]+"${REFUSED[@]}"}"; do echo "- ❌ refused: \`$line\`"; done
    [ ${#REFUSED[@]} -eq 0 ] && echo "No refusals."
    echo ""
  } >>"$GITHUB_STEP_SUMMARY"
fi

[ -n "${GITHUB_OUTPUT:-}" ] && echo "has_changes=$HAS_CHANGES" >>"$GITHUB_OUTPUT"

if [ ${#REFUSED[@]} -gt 0 ]; then
  echo "::error::The plan guard refused ${#REFUSED[@]} change(s). Nothing was applied. If a guarded change is intended, re-run with its address in `allow` (a delete or replace also needs prevent_destroy lifted in the code)." >&2
  exit 1
fi
echo "plan-guard: ok ($COUNTS)"
