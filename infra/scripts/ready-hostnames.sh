#!/usr/bin/env bash
#
# Which hostnames may be added to the container? Prints a JSON list, for
# TF_VAR_ready_hostnames. Scaleway refuses a domain whose DNS does not point at
# the container yet, and the container exists only after the first apply. So: ask
# DNS. A hostname that was added stays, whatever DNS answers on a given day.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

addresses() { dig +short A "$1" | grep -E '^[0-9.]+$' | sort -u || true; }

# Before the first apply there is no state, which tofu calls an error. Any other
# error is one: read as "nothing was added", it would plan to remove a domain.
errors=$(mktemp)
trap 'rm -f "$errors"' EXIT
state=$("$HERE/tofu.sh" state list 2>"$errors") || grep -F 'No state file was found' "$errors" >/dev/null || { cat "$errors" >&2; exit 1; }
endpoint=""
if grep -x 'scaleway_container.this' <<<"$state" >/dev/null; then endpoint=$("$HERE/tofu.sh" output -raw endpoint); fi
target=""
[ -z "$endpoint" ] || target=$(addresses "$endpoint")

ready=()
while IFS= read -r host; do
  if grep -xF "scaleway_container_domain.this[\"$host\"]" <<<"$state" >/dev/null; then
    ready+=("$host")
  elif [ -n "$endpoint" ]; then
    # A subdomain has a CNAME. A bare domain has an ALIAS, which answers with
    # the container's own addresses: every one of them must be Scaleway's.
    found=$(addresses "$host")
    if [ "$(dig +short CNAME "$host")" = "$endpoint." ]; then
      ready+=("$host")
    elif [ -n "$found" ] && [ -n "$target" ] && [ -z "$(comm -23 <(echo "$found") <(echo "$target"))" ]; then
      ready+=("$host")
    fi
  fi
done < <(sed -nE 's/^hostnames *= *\[(.*)\]/\1/p' "$HERE/../env/production.tfvars" | grep -oE '[a-z0-9.-]+')

printf '%s\n' "${ready[@]+"${ready[@]}"}" | jq -Rnc '[inputs | select(. != "")]'
