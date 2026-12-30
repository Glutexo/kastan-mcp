#!/usr/bin/env bash
set -euo pipefail

repo="repos/$GITHUB_REPOSITORY"
latest=$(gh api "$repo/releases/latest" --jq .tag_name)
tag=${RELEASE_TAG:-$latest}
if [[ "$tag" != "$latest" ]]; then
  echo "Skipping $tag because the latest stable release is $latest."
  exit 0
fi
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
sha=$(gh api "$repo/commits/$tag" --jq .sha)
[[ "$sha" =~ ^[0-9a-f]{40}$ ]]
if [[ "$GITHUB_EVENT_NAME" == release ]]; then
  [[ "$sha" == "$GITHUB_SHA" ]]
fi

# Publishing a release can start the tag build and this workflow together.
runs="$repo/actions/workflows/container-images.yml/runs"
while true; do
  result=$(gh api "$runs?branch=$tag&event=push&head_sha=$sha&per_page=1" \
    --jq '.workflow_runs[0].conclusion // "pending"')
  case "$result" in
    success) break ;;
    pending) echo "Waiting for the $tag image build at $sha."; sleep 30 ;;
    *) echo "::error::Container build for $tag ended with $result."; exit 1 ;;
  esac
done

registry=ghcr.io/glutexo/kastan-mcp
version=${tag#v}
digest=$(docker buildx imagetools inspect "$registry:$version" --raw |
  jq -er '.manifests[] | select(.platform.os == "linux" and .platform.architecture == "amd64") | .digest')
[[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]
image="$registry@$digest"
docker pull --platform linux/amd64 "$image"
labels=$(docker image inspect "$image" --format '{{json .Config.Labels}}')
jq -e --arg sha "$sha" --arg version "$version" '
  .["org.opencontainers.image.revision"] == $sha and
  .["org.opencontainers.image.version"] == $version' <<< "$labels"
echo "Verified $tag at $sha using $image"
printf 'tag=%s\nimage=%s\n' "$tag" "$image" >> "$GITHUB_OUTPUT"
