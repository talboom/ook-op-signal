#!/usr/bin/env bash
#
# Run OpenTofu on infra/site, the same way in CI and by hand.
#
#   tofu.sh init
#   tofu.sh plan [args...]            # adds the tfvars
#   tofu.sh <any other command> [args...]
#
# Every tofu call goes through here: the S3 backend reads its credentials as
# AWS_*, which are derived from the SCW_* key in this process only.
#
# Needs SCW_ACCESS_KEY, SCW_SECRET_KEY, SCW_DEFAULT_PROJECT_ID,
# SCW_DEFAULT_ORGANIZATION_ID and TF_VAR_state_passphrase.
set -euo pipefail

COMMAND=${1:?usage: tofu.sh <command> [args...]}
shift
INFRA="$(cd "$(dirname "$0")/.." && pwd)"
: "${TF_VAR_state_passphrase:?the state and plans are encrypted (infra/CLAUDE.md)}"
export AWS_ACCESS_KEY_ID=${AWS_ACCESS_KEY_ID:-${SCW_ACCESS_KEY:-}}
export AWS_SECRET_ACCESS_KEY=${AWS_SECRET_ACCESS_KEY:-${SCW_SECRET_KEY:-}}
export TF_IN_AUTOMATION=1

cd "$INFRA/site"
case "$COMMAND" in
  init)
    # readonly: a provider that does not match the committed lock file is a refusal, not an update.
    exec tofu init -input=false -reconfigure -lockfile=readonly \
      -backend-config="$INFRA/env/production.s3.tfbackend" "$@"
    ;;
  plan | refresh | import)
    exec tofu "$COMMAND" -input=false -var-file="$INFRA/env/production.tfvars" "$@"
    ;;
  *)
    exec tofu "$COMMAND" "$@"
    ;;
esac
