#!/usr/bin/env bash
set -euo pipefail

service=kastan-mcp
region=europe-west3
candidate="gh-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
revision="$service-$candidate"

run_service() {
  gcloud run services "$1" "$service" --region="$region" --quiet "${@:2}"
}

check_endpoint() {
  local url=$1 status
  local -a http=(curl --silent --show-error --max-time 20 --retry 3)
  [[ "$("${http[@]}" --fail "$url/health")" == ok ]] || return 1
  "${http[@]}" --fail "$url/.well-known/oauth-protected-resource" |
    jq -e --arg resource "$resource" --arg issuer "$issuer" \
      '.resource == $resource and .authorization_servers == [$issuer]' || return 1
  status=$("${http[@]}" --output /dev/null --write-out '%{http_code}' \
    --header 'Content-Type: application/json' --header 'Accept: application/json, text/event-stream' \
    --data '{}' "$url/mcp") || return 1
  [[ "$status" == 401 ]]
}

# Preserve the existing OAuth audience, including when probing a revision-specific URL.
current=$(run_service describe --format=json)
env_filter='.spec.template.spec.containers[0].env[]'
resource=$(jq -er "$env_filter | select(.name == \"KASTAN_MCP_OAUTH_RESOURCE\").value" <<< "$current")
issuer=$(jq -er "$env_filter | select(.name == \"KASTAN_MCP_OAUTH_ISSUER\").value" <<< "$current")
previous=$(jq -er '.status.traffic[] | select(.percent == 100).revisionName' <<< "$current")
echo "Staging $RELEASE_TAG as $revision. Current revision: $previous."

cleanup() {
  run_service update-traffic --remove-tags="$candidate" || echo "::warning::Could not remove $candidate"
}
run_service update --image="$IMAGE" --no-traffic --tag="$candidate" --revision-suffix="$candidate"
trap cleanup EXIT
staged=$(run_service describe --format=json)
url=$(jq -er --arg tag "$candidate" --arg rev "$revision" \
  '.status.traffic[] | select(.tag == $tag and .revisionName == $rev).url' <<< "$staged")
digest=$(gcloud run revisions describe "$revision" --region="$region" --format='value(status.imageDigest)')
[[ "${digest##*@}" == "${IMAGE##*@}" ]]
check_endpoint "$url"

# An older build must not overwrite a newer published release.
latest=$(gh api "repos/$GITHUB_REPOSITORY/releases/latest" --jq .tag_name)
if [[ "$latest" != "$RELEASE_TAG" ]]; then
  echo "Skipping $RELEASE_TAG because the latest stable release is $latest."
  exit 0
fi
run_service update-traffic --to-revisions="$revision=100" --remove-tags="$candidate"
trap - EXIT
run_service describe --format=json | jq -e --arg rev "$revision" \
  'any(.status.traffic[]; .revisionName == $rev and .percent == 100)'
if ! check_endpoint "${resource%/mcp}"; then
  echo "::error::Public endpoint check failed. Restoring $previous."
  run_service update-traffic --to-revisions="$previous=100"
  exit 1
fi
echo "Deployed $RELEASE_TAG to $revision."
