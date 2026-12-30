#!/usr/bin/env bash
#
# release.sh, ready-hostnames.sh and bootstrap.sh against a fake Scaleway: `scw`,
# `curl`, `dig`, `tofu` and `gh` are replaced on PATH and keep their state in files.
#
#   bash infra/scripts/scripts.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
NAME=$(sed -nE 's/^name *= *"(.*)"/\1/p' "$HERE/../env/production.tfvars")
HOSTS=$(sed -nE 's/^hostnames *= *\[(.*)\]/\1/p' "$HERE/../env/production.tfvars" | grep -oE '[a-z0-9.-]+')
APEX=$(head -1 <<<"$HOSTS")
export NAME APEX FAKE; FAKE=$(mktemp -d)
trap 'rm -rf "$FAKE"' EXIT
mkdir -p "$FAKE/bin" "$FAKE/made"
FAILURES=0
check() { # name command...
  local name=$1; shift
  if "$@" >/dev/null 2>&1; then echo "ok   - $name"; else echo "FAIL - $name"; sed 's/^/       /' "$FAKE/out" 2>/dev/null | tail -15; FAILURES=$((FAILURES + 1)); fi
}
not() { ! "$@"; }
says() { grep -qF -- "$1" "$FAKE/out"; }

cat >"$FAKE/bin/curl" <<'STUB'
#!/usr/bin/env bash
jq -n --arg v "$(cat "$FAKE/running")" '{version: $v}'
STUB
cat >"$FAKE/bin/dig" <<'STUB'
#!/usr/bin/env bash
cat "$FAKE/dns-$2-$3" 2>/dev/null || true # dig +short TYPE HOST
STUB
cat >"$FAKE/bin/tofu" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "state list") [ -e "$FAKE/state" ] || { cat "$FAKE/state-error" >&2; exit 1; }; cat "$FAKE/state" ;;
  "output -raw endpoint") printf 'site.scw.cloud' ;;
  *) echo "unexpected tofu $*" >&2; exit 1 ;;
esac
STUB
cat >"$FAKE/bin/scw" <<'STUB'
#!/usr/bin/env bash
name=$(printf '%s\n' "$@" | sed -nE 's/^(policy-)?name=//p'); kind="$1-$2"
case "$*" in
  "container container list"*) jq -n --arg i "$(cat "$FAKE/image")" '[{id: "c1", name: env.NAME, image: $i, public_endpoint: "https://site.example"}]' ;;
  "container container get"*) echo '{"status":"ready"}' ;;
  "container container update"*)
    if [ -e "$FAKE/busy" ]; then rm "$FAKE/busy"; echo "Resource is in a transient state 'updating'" >&2; exit 1; fi
    for arg in "$@"; do [[ "$arg" == image=* ]] && image=${arg#image=}; done
    echo "$image" >"$FAKE/image"
    # A build that cannot start never takes over: the old one keeps answering.
    [ "${image##*deploy-}" = "$(cat "$FAKE/broken" 2>/dev/null)" ] || echo "${image##*deploy-}" >"$FAKE/running" ;;
  "config get"*) echo org1 ;;
  "iam permission-set list"*) grep -ohE '[A-Z][A-Za-z]+(FullAccess|ReadOnly)' "$BOOTSTRAP" | grep -v "${RENAMED:-none}" | jq -Rn '[inputs | {name: .}]' ;;
  *" list "*) [ -e "$FAKE/made/$kind-$name" ] && echo "[{\"id\":\"$name-id\",\"name\":\"$name\"}]" || echo '[]' ;;
  "object bucket get "*) [ -e "$FAKE/made/bucket" ] ;;
  "object bucket create "*) echo x >>"$FAKE/made/bucket" ;;
  "iam api-key create "*) echo x >>"$FAKE/made/keys"; echo '{"access_key":"SCWK","secret_key":"very-secret-key"}' ;;
  *" create "*) printf '%s\n' "$@" >>"$FAKE/made/$kind-$name"; echo "{\"id\":\"$name-id\"}" ;;
  *) echo "unexpected scw $*" >&2; exit 1 ;;
esac
STUB
cat >"$FAKE/bin/gh" <<'STUB'
#!/usr/bin/env bash
env=$(printf '%s\n' "$@" | grep -A1 -x -- --env | tail -1)
case "$*" in
  "secret list"*) ls "$FAKE/made" | sed -nE "s/^gh-$env-//p" ;;
  "secret set"*) cat >"$FAKE/made/gh-$env-$3" ;;
  *permissions.admin*) echo true ;;
  *branch_policies*) [ ! -e "$FAKE/made/policy" ] || echo main ;;
  "api -X POST"*) echo x >>"$FAKE/made/policy" ;;
  "api -X PUT"*) cat >/dev/null ;;
  *) echo "unexpected gh $*" >&2; exit 1 ;;
esac
STUB
chmod +x "$FAKE/bin/"*
export PATH="$FAKE/bin:$PATH"
unset GITHUB_STEP_SUMMARY GITHUB_OUTPUT
export SCW_DEFAULT_PROJECT_ID=p1 SCW_DEFAULT_REGION=nl-ams TF_VAR_state_passphrase=test
export RELEASE_SLEEP=0 RELEASE_SETTLE=2 RELEASE_HEALTHY=2

echo "# release"
echo "docker.io/traefik/whoami:v1.12.0" >"$FAKE/image"; echo "" >"$FAKE/running"
release() { bash "$HERE/release.sh" "$NAME" "rg/site:deploy-$1" "$1" >"$FAKE/out" 2>&1; }
touch "$FAKE/busy"
check "a busy container is retried, and the release succeeds" release aaa1111
echo bbb2222 >"$FAKE/broken"
check "a build that never answers fails the release" not release bbb2222
check "and the previous image is back" grep -qx "rg/site:deploy-aaa1111" "$FAKE/image"
check "and it says so" says "The previous release is back and healthy"

echo "# ready hostnames"
ready() { bash "$HERE/ready-hostnames.sh" >"$FAKE/out" 2>&1 && [ "$(cat "$FAKE/out")" = "$1" ]; }
echo "Error: access denied" >"$FAKE/state-error"
check "a state that cannot be read is a failure, not an empty one" not bash "$HERE/ready-hostnames.sh"
echo "No state file was found!" >"$FAKE/state-error"
echo 1.1.1.1 >"$FAKE/dns-A-$APEX"
check "nothing is ready before there is a container" ready '[]'
echo 'scaleway_container.this' >"$FAKE/state"
printf '5.5.5.5\n6.6.6.6\n' >"$FAKE/dns-A-site.scw.cloud"
check "nor while DNS points at the old hosting" ready '[]'
printf '5.5.5.5\n1.1.1.1\n' >"$FAKE/dns-A-$APEX"
check "nor while an old address is still among the new ones" ready '[]'
echo 5.5.5.5 >"$FAKE/dns-A-$APEX"
check "a bare domain is ready when it has the container's addresses" ready "[\"$APEX\"]"
echo "site.scw.cloud." >"$FAKE/dns-CNAME-www.$APEX"
check "a subdomain when its CNAME is the container" ready "[\"$APEX\",\"www.$APEX\"]"
echo "scaleway_container_domain.this[\"$APEX\"]" >>"$FAKE/state"
rm "$FAKE"/dns-*
check "a hostname that was added stays, whatever DNS answers" ready "[\"$APEX\"]"

echo "# bootstrap"
export BOOTSTRAP="$HERE/bootstrap.sh"
bootstrap() { bash "$BOOTSTRAP" me/site >"$FAKE/out" 2>&1; }
check "a permission set that Scaleway renamed stops it" bash -c "! RENAMED=ContainersFullAccess bash '$BOOTSTRAP' me/site"
check "the first run succeeds" bootstrap
check "it fills both environments" bash -c "[ -s '$FAKE/made/gh-infra-SCW_SECRET_KEY' ] && [ -s '$FAKE/made/gh-production-SCW_SECRET_KEY' ]"
check "it shows the passphrase, once" says "$(cat "$FAKE/made/gh-infra-TOFU_STATE_PASSPHRASE")"
check "and no other key" not says very-secret-key
check "the policies are limited to the project" grep -qx "rules.0.project-ids.0=$NAME-id" "$FAKE/made/iam-policy-$NAME-deploy"
(cd "$FAKE/made" && cat ./* | sha256sum) >"$FAKE/sum"
check "a second run succeeds" bootstrap
check "and makes and replaces nothing" bash -c "cd '$FAKE/made' && [ \"\$(cat ./* | sha256sum)\" = \"\$(cat '$FAKE/sum')\" ]"

echo
[ "$FAILURES" = 0 ] && echo "all passed" || { echo "$FAILURES failure(s)"; exit 1; }
