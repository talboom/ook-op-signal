#!/usr/bin/env bash
#
# Put one image on the container, and know that it runs.
#
#   release.sh <name> <image> <commit>
#
# A release ends with the new image serving, or with the previous one put back.
# `container update` returns when Scaleway has ACCEPTED an image, and a new
# revision that cannot start leaves the old one answering: so the only proof is
# the running container reporting the commit it was built from.
set -euo pipefail

NAME=${1:?release.sh <name> <image> <commit>} IMAGE=${2:?image} COMMIT=${3:?commit}
REGION=${SCW_DEFAULT_REGION:-nl-ams}
SLEEP=${RELEASE_SLEEP:-5}
SETTLE=${RELEASE_SETTLE:-60}   # polls: 5 minutes
HEALTHY=${RELEASE_HEALTHY:-60} # polls: 5 minutes
die() { echo "::error::$*" >&2; exit 1; }

container=$(scw container container list name="$NAME" project-id="$SCW_DEFAULT_PROJECT_ID" region="$REGION" -o json | jq -c --arg n "$NAME" '[.[] | select(.name == $n)][0] // empty')
[ -n "$container" ] || die "No container called $NAME. Run Infrastructure > apply first."
id=$(jq -r .id <<<"$container")
previous=$(jq -r '.image // empty' <<<"$container")
host=$(jq -r '.public_endpoint // empty | sub("^https?://"; "") | sub("/+$"; "")' <<<"$container")
[ -n "$host" ] || die "$NAME has no public endpoint to ask for its version."

# The write is the gate, not the status: `ready` can be followed by a refusal
# "in a transient state". Only that refusal is retried.
update() { # image
  local output
  for _ in $(seq 1 30); do
    if output=$(scw container container update "$id" region="$REGION" image="$1" port=8080 2>&1); then return 0; fi
    if [[ "$output" != *"transient state"* ]]; then
      echo "::error::Scaleway refused the update of $NAME: $(head -c 500 <<<"$output")" >&2
      return 1
    fi
    sleep "$SLEEP"
  done
  echo "::error::$NAME stayed busy; the update never went through." >&2
  return 1
}

settled() {
  local status last="" got
  for _ in $(seq 1 "$SETTLE"); do
    got=$(scw container container get "$id" region="$REGION" -o json) || { sleep "$SLEEP"; continue; }
    status=$(jq -r .status <<<"$got")
    [ "$status" = "$last" ] || echo "  $NAME: $status"
    last=$status
    case "$status" in
      ready | created) return 0 ;;
      error) echo "::error::$NAME: $(jq -r '.error_message // "error"' <<<"$got")"; return 1 ;;
    esac
    sleep "$SLEEP"
  done
  echo "::error::$NAME did not settle. Its new revision probably stops at boot: see its logs in Cockpit."
  return 1
}

answers() { # commit
  local version
  for _ in $(seq 1 "$HEALTHY"); do
    version=$(curl -fsS --max-time 10 -H 'Cache-Control: no-cache' "https://$host/health" 2>/dev/null | jq -r '.version // empty' 2>/dev/null) || version=""
    if [ "$version" = "$1" ]; then echo "  $NAME answers with $version"; return 0; fi
    sleep "$SLEEP"
  done
  echo "::error::$NAME never answered with $1 at https://$host/health."
  return 1
}

echo "Releasing $NAME: ${previous:-nothing} -> $IMAGE"
settled || echo "  (going on: this release may be what repairs it)"
update "$IMAGE" || exit 1
if settled && answers "$COMMIT"; then
  echo "$NAME is serving $COMMIT at https://$host"
  [ -z "${GITHUB_STEP_SUMMARY:-}" ] || echo "Serving at https://$host" >>"$GITHUB_STEP_SUMMARY"
  exit 0
fi

# Only a deploy-<sha> tag names one build for good. The placeholder of a first
# deploy is not a release to go back to.
if [[ "$previous" =~ :deploy-[0-9a-f]+$ ]] && [ "$previous" != "$IMAGE" ]; then
  echo "Putting $previous back"
  if update "$previous" && settled && answers "${previous##*:deploy-}"; then
    die "$NAME did not come up on $COMMIT. The previous release is back and healthy."
  fi
  die "$NAME did not come up on $COMMIT, and the previous release did not come back. Look at it now."
fi
die "$NAME did not come up on $COMMIT, and there is no earlier release to put back."
