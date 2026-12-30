#!/usr/bin/env bash
# Exercise the release gates and routing decisions without credentials or network access.
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" GITHUB_REPOSITORY=example/mcp GITHUB_OUTPUT="$tmp/output"
export GITHUB_RUN_ID=42 GITHUB_RUN_ATTEMPT=1 GITHUB_EVENT_NAME=release
export RELEASE_TAG=v1.2.3 GITHUB_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
export IMAGE=registry@sha256:abc LOG="$tmp/traffic"

cat > "$tmp/gh" <<'MOCK'
#!/usr/bin/env bash
case "$2" in
  */releases/latest) echo "${LATEST:-$RELEASE_TAG}" ;;
  */commits/*) echo "$GITHUB_SHA" ;;
  */runs\?*) echo failure ;;
  *) exit 1 ;;
esac
MOCK
cat > "$tmp/gcloud" <<'MOCK'
#!/usr/bin/env bash
case "$2 $3" in
  "services describe")
    active=old
    if grep -q -- '--to-revisions=kastan-mcp-gh-42-1=100' "$LOG"; then active=kastan-mcp-gh-42-1; fi
    echo '{"spec":{"template":{"spec":{"containers":[{"env":[
      {"name":"KASTAN_MCP_OAUTH_RESOURCE","value":"https://live/mcp"},
      {"name":"KASTAN_MCP_OAUTH_ISSUER","value":"https://issuer"}
    ]}]}}},"status":{"traffic":[{"revisionName":"'"$active"'","percent":100},
      {"tag":"gh-42-1","revisionName":"kastan-mcp-gh-42-1","url":"https://candidate"}]}}' ;;
  "services update") [[ "$*" == *--no-traffic* ]] ;;
  "services update-traffic") echo "$*" >> "$LOG" ;;
  "revisions describe") echo "$IMAGE" ;;
  *) exit 1 ;;
esac
MOCK
cat > "$tmp/curl" <<'MOCK'
#!/usr/bin/env bash
case "${!#}" in
  "$FAIL_URL") echo unexpected ;;
  */health) echo ok ;;
  */oauth-protected-resource) echo '{"resource":"https://live/mcp","authorization_servers":["https://issuer"]}' ;;
  */mcp) echo 401 ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$tmp/gh" "$tmp/gcloud" "$tmp/curl"

if bash .github/scripts/release-image.sh > "$tmp/build"; then exit 1; fi
grep -q "ended with failure" "$tmp/build"
LATEST=v1.2.4 bash .github/scripts/release-image.sh
[[ ! -s "$GITHUB_OUTPUT" ]]

deploy=.github/scripts/deploy-cloud-run.sh
: > "$LOG"
if FAIL_URL=https://candidate/mcp bash "$deploy"; then exit 1; fi
grep -q -- '--remove-tags=gh-42-1' "$LOG"
if grep -q -- '--to-revisions' "$LOG"; then exit 1; fi
LATEST=v1.2.4 bash "$deploy"
if grep -q -- '--to-revisions' "$LOG"; then exit 1; fi
if FAIL_URL=https://live/health bash "$deploy" > "$tmp/rollback"; then exit 1; fi
grep -q -- '--to-revisions=old=100' "$LOG"
: > "$LOG"
bash "$deploy"
grep -q -- '--to-revisions=kastan-mcp-gh-42-1=100' "$LOG"
