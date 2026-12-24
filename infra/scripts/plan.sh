#!/usr/bin/env bash
#
# Plan, and let the guard judge it: site.tfplan is what may then be applied, and
# nothing else. Run `tofu.sh init` first. The guard writes has_changes to
# $GITHUB_OUTPUT.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SUMMARY=${GITHUB_STEP_SUMMARY:-/dev/null}
json=$(mktemp)
trap 'rm -f "$json"' EXIT

"$HERE/tofu.sh" plan -out=site.tfplan
"$HERE/tofu.sh" show -json site.tfplan >"$json"
{
  echo "<details><summary>The plan</summary>"
  printf '\n```\n'
  "$HERE/tofu.sh" show -no-color site.tfplan | tail -c 60000
  printf '```\n</details>\n\n'
} >>"$SUMMARY"
"$HERE/plan-guard.sh" "$json"
