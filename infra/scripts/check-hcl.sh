#!/usr/bin/env bash
#
# THE RAILS, PINNED. A few lines of HCL keep infra/ safe, and an
# innocent-looking edit could drop one. This reads every .tf as text and fails
# CI when one is missing (infra/CLAUDE.md, "The rails"):
#   1. Every resource has `prevent_destroy = true`.
#   2. The container ignores what the deploy writes, and has no `health_check`.
#   3. No resource that would write a credential into the state.
#   4. The backend is the partial `backend "s3" {}`; state and plans are encrypted.
set -uo pipefail

SITE="$(cd "$(dirname "$0")/../site" && pwd)"
FAILURES=0
fail() { echo "FAIL - $*"; FAILURES=$((FAILURES + 1)); }
ok() { echo "ok   - $*"; }

# Each resource as one record: "<type>.<name>\t<body on one line>", in the shape `tofu fmt` writes.
RESOURCES=$(awk '
  /^resource "/ { split($0, q, "\""); header = q[2] "." q[4]; body = ""; inside = 1; next }
  inside && /^}$/ { gsub(/\t/, " ", body); printf "%s\t%s\n", header, body; inside = 0; next }
  inside { sub(/^ *#.*/, ""); body = body " " $0 }
' "$SITE"/*.tf)
[ -n "$RESOURCES" ] || { echo "no resources under $SITE"; exit 1; }

while IFS=$'\t' read -r name body; do
  case "$name" in
    scaleway_secret_version.* | scaleway_iam_api_key.*) fail "$name would write a credential into the state" ;;
  esac
  if grep -qE 'prevent_destroy *= *true' <<<"$body"; then ok "$name has prevent_destroy"; else fail "$name has no prevent_destroy = true"; fi
  if [[ "$name" == scaleway_container.* ]]; then
    for attr in image registry_image registry_sha256 port environment_variables secret_environment_variables; do
      grep -qE "ignore_changes *= *\[[^]]*\b$attr\b" <<<"$body" || fail "$name does not ignore $attr (the deploy writes it)"
    done
    if grep -qE '\bhealth_check *\{' <<<"$body"; then fail "$name uses health_check: the provider panics on create; use liveness_probe"; fi
    ok "$name checked for the deploy's attributes"
  fi
done <<<"$RESOURCES"

if grep -qE '^  backend "s3" \{\}$' "$SITE/versions.tf"; then ok "partial s3 backend"; else fail 'the backend must be the partial backend "s3" {}'; fi
if [ "$(grep -cE 'enforced *= *true' "$SITE/versions.tf")" -ge 2 ]; then ok "state and plan encryption enforced"; else fail "state AND plan encryption must both be enforced = true"; fi

echo
if [ "$FAILURES" -gt 0 ]; then echo "$FAILURES failure(s)"; exit 1; fi
echo "all passed"
