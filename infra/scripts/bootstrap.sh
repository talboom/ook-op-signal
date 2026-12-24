#!/usr/bin/env bash
#
# RUN ONCE, BY YOU. Everything after it happens in GitHub Actions.
#
#   scw init                         # log in to Scaleway as the organization's owner
#   gh auth login                    # log in to GitHub as an admin of the repository
#   infra/scripts/bootstrap.sh
#
# It makes what the infrastructure code cannot make for itself: the Scaleway
# project, the bucket its state lives in, two limited identities and their keys,
# and the two GitHub environments that hold them. It is safe to run again: what
# exists is left alone. <name> is `name` in infra/env/production.tfvars.
#
#   <name>-infra    changes infrastructure, in this project only  -> environment `infra`
#   <name>-deploy   pushes images and updates the container       -> environment `production`
set -euo pipefail

REGION=nl-ams
INFRA="$(cd "$(dirname "$0")/.." && pwd)"
NAME=$(sed -nE 's/^name *= *"(.*)"/\1/p' "$INFRA/env/production.tfvars")
STATE_BUCKET=$(sed -nE 's/^bucket *= *"(.*)"/\1/p' "$INFRA/env/production.s3.tfbackend")
REPO=${1:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}

say() { echo "- $*"; }
die() { echo "bootstrap: $*" >&2; exit 1; }
for tool in scw gh jq openssl; do command -v "$tool" >/dev/null || die "$tool is not installed."; done
ORG=$(scw config get default-organization-id 2>/dev/null) || die "Log in to Scaleway first: scw init"
gh api "repos/$REPO" --jq .permissions.admin | grep -x true >/dev/null || die "You need to be an admin of $REPO."

echo "Setting up $NAME on Scaleway for $REPO."

# --- the project ---
PROJECT=$(scw account project list name="$NAME" organization-id="$ORG" -o json | jq -r --arg n "$NAME" '[.[] | select(.name == $n)][0].id // empty')
if [ -n "$PROJECT" ]; then say "project $NAME exists"; else
  PROJECT=$(scw account project create name="$NAME" organization-id="$ORG" description="The website $NAME" -o json | jq -r .id)
  say "project $NAME created"
fi

# --- the state bucket: versioned, which is the state's undo ---
if scw object bucket get "$STATE_BUCKET" region="$REGION" project-id="$PROJECT" >/dev/null 2>&1; then say "bucket $STATE_BUCKET exists"; else
  scw object bucket create "$STATE_BUCKET" region="$REGION" project-id="$PROJECT" acl=private enable-versioning=true >/dev/null \
    || die "Could not create the bucket $STATE_BUCKET. If the name is taken, change it in infra/env/production.s3.tfbackend."
  say "bucket $STATE_BUCKET created"
fi

# --- two identities ---
KNOWN_SETS=$(scw iam permission-set list organization-id="$ORG" -o json | jq -c '[.[].name]')

identity() { # name description permission-set... ; prints the application id
  local name=$1 description=$2 app missing i=0 rules=()
  shift 2
  missing=$(printf '%s\n' "$@" ProjectReadOnly | jq -Rrn --argjson known "$KNOWN_SETS" '[inputs] - $known | join(", ")')
  [ -z "$missing" ] || die "Scaleway has no permission set called $missing (renamed?). Nothing was made for $name."
  app=$(scw iam application list name="$name" organization-id="$ORG" -o json | jq -r --arg n "$name" '[.[] | select(.name == $n)][0].id // empty')
  [ -n "$app" ] || app=$(scw iam application create name="$name" organization-id="$ORG" description="$description" -o json | jq -r .id)
  if [ "$(scw iam policy list policy-name="$name" organization-id="$ORG" -o json | jq --arg n "$name" '[.[] | select(.name == $n)] | length')" = 0 ]; then
    for set in "$@"; do rules+=("rules.0.permission-set-names.$i=$set"); i=$((i + 1)); done
    rules+=("rules.0.project-ids.0=$PROJECT")
    # Reading a project's own name is an organization feature; it opens no resource.
    [ "$name" = "$NAME-infra" ] && rules+=("rules.1.permission-set-names.0=ProjectReadOnly" "rules.1.organization-id=$ORG")
    scw iam policy create name="$name" organization-id="$ORG" application-id="$app" description="$description" "${rules[@]}" >/dev/null
  fi
  echo "$app"
}
new_key() { # application description ; prints {access_key, secret_key}
  scw iam api-key create application-id="$1" description="$2" default-project-id="$PROJECT" -o json | jq -c '{access_key, secret_key}'
}

APP_INFRA=$(identity "$NAME-infra" "OpenTofu, from the Infrastructure workflow" \
  ContainerRegistryFullAccess ContainersFullAccess ObjectStorageFullAccess)
APP_DEPLOY=$(identity "$NAME-deploy" "The Deploy workflow" ContainerRegistryFullAccess ContainersFullAccess)
say "identities $NAME-infra and $NAME-deploy are there"

# --- GitHub: two environments, each only for main ---
for environment in infra production; do
  gh api -X PUT "repos/$REPO/environments/$environment" --input - >/dev/null <<<'{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}' \
    || die "Could not make the GitHub environment '$environment'. "
  gh api "repos/$REPO/environments/$environment/deployment-branch-policies" --jq '.branch_policies[].name' | grep -x main >/dev/null \
    || gh api -X POST "repos/$REPO/environments/$environment/deployment-branch-policies" -f name=main >/dev/null
done
has() { gh secret list --repo "$REPO" --env "$1" --json name --jq '.[].name' | grep -x "$2" >/dev/null; }
put() { printf '%s' "$3" | gh secret set "$2" --repo "$REPO" --env "$1" >/dev/null; } # environment name value

for environment in infra production; do
  put "$environment" SCW_DEFAULT_PROJECT_ID "$PROJECT"
  put "$environment" SCW_DEFAULT_ORGANIZATION_ID "$ORG"
  if ! has "$environment" SCW_SECRET_KEY; then
    if [ "$environment" = infra ]; then key=$(new_key "$APP_INFRA" "GitHub environment infra"); else key=$(new_key "$APP_DEPLOY" "GitHub environment production"); fi
    put "$environment" SCW_ACCESS_KEY "$(jq -r .access_key <<<"$key")"
    put "$environment" SCW_SECRET_KEY "$(jq -r .secret_key <<<"$key")"
  fi
done

say "GitHub environments infra and production are filled"

# Last, so that what must be written down is what is on the screen.
if ! has infra TOFU_STATE_PASSPHRASE; then
  passphrase=$(openssl rand -hex 32)
  put infra TOFU_STATE_PASSPHRASE "$passphrase"
  echo
  echo "SAVE THIS in your password manager. It encrypts the infrastructure state;"
  echo "GitHub will not show it again, and without it the state cannot be read:"
  echo
  echo "    $passphrase"
fi

cat <<NEXT

Next, on GitHub > Actions, from main:
  1. Infrastructure > Run workflow > apply
  2. Deploy > Run workflow
  3. publish the DNS records that the first run's summary shows
  4. Infrastructure > Run workflow > apply, once more
docs/DEPLOYMENT.md has the details.
NEXT
