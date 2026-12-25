#!/bin/bash
# Sets the image references the deployment repository pins:
#   update-pin.sh <checkout> <cuda reference> <cpu reference> [<pending>]
# A reference is ghcr.io/drmeosch/tts-gateway:<short commit>-<variant>@sha256:<digest>, both of the same commit of this
# repository; <pending> is the commit of a still open pull request that proposes a build. Edits only the image lines
# that pin a build of this repository and leaves them uncommitted; no change means there is nothing to propose. The
# logs of this repository are public and the deployment repository is not: never print a file name or a line of the
# checkout. Needs GITHUB_REPOSITORY and GH_TOKEN to compare commits.
set -euo pipefail

usage='usage: update-pin.sh <checkout> <cuda reference> <cpu reference> [<pending>]'
checkout=${1:?$usage}
cuda=${2:?$usage}
cpu=${3:?$usage}
pending=${4:-}
image='ghcr\.io/drmeosch/tts-gateway'
line() { echo "^ *image: $image:[0-9a-f]{7}-$1@sha256:[0-9a-f]{64}\$"; } # variant pattern
pattern=$(line '(cuda|cpu)')
fail() { echo "::error::$*" >&2; exit 1; }

[[ $cuda =~ ^$image:([0-9a-f]{7})-cuda@sha256:[0-9a-f]{64}$ ]] || fail "'$cuda' is not a pinned cuda reference"
build=${BASH_REMATCH[1]}
[[ $cpu =~ ^$image:$build-cpu@sha256:[0-9a-f]{64}$ ]] || fail "'$cpu' is not a pinned cpu reference of $build"

# A variant without an image line would stay on its old build without anyone noticing
for variant in cuda cpu; do
  git -C "$checkout" grep -qE "$(line "$variant")" -- '*.yml' '*.yaml' ||
    fail "no image line of the $variant variant to update"
done
found=$(git -C "$checkout" grep -lE "$pattern" -- '*.yml' '*.yaml')
mapfile -t files <<< "$found"
cd "$checkout"

# Running an old workflow run again must not move the deployment or the open pull request back
builds() { sed -nE "\\#$pattern#s#.*:([0-9a-f]{7})-.*#\\1#p" "$@" | sort -u; }
compare() { # prints the status of $build against each pinned build read from stdin
  local current status
  while read -r current; do
    status=$(gh api "repos/$GITHUB_REPOSITORY/compare/$current...$build" --jq .status)
    [[ $status =~ ^(ahead|identical|behind)$ ]] || fail "cannot order the builds $current and $build: $status"
    echo "$status"
  done
}
nothing_to_do() { echo "::notice::$1, nothing to propose for $build"; exit 0; }

deployed=$(builds -- "${files[@]}" | compare)
if grep -qx behind <<< "$deployed"; then nothing_to_do "a newer build is deployed"; fi
if ! grep -qvx identical <<< "$deployed"; then nothing_to_do "this build is deployed"; fi
if [[ -n $pending ]]; then
  lines=$(git grep -hE "$pattern" "$pending" -- '*.yml' '*.yaml') || fail "the open pull request pins no build"
  # The same build goes on: an earlier run may have failed before it switched auto-merge on
  proposed=$(builds <<< "$lines" | compare)
  if grep -qx behind <<< "$proposed"; then nothing_to_do "a newer build is proposed"; fi
fi

for reference in "$cuda" "$cpu"; do
  variant=${reference%@*}
  sed -i -E "\\#$(line "${variant##*-}")#s#ghcr\\.io/.*#$reference#" -- "${files[@]}"
done
