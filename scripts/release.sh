#!/usr/bin/env bash
# Tags a release, numbered by the calendar like SeferDesign/brand: vYEAR.MONTH.N (SwiftPM reads the tag). Without --push the tag
# stays on this machine.
#
#   scripts/release.sh [--push]
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
[[ $# -eq 0 || ( $# -eq 1 && "$1" == "--push" ) ]] || { echo "Usage: $0 [--push]" >&2; exit 64; }
[[ "$(git branch --show-current)" == "main" ]] || { echo "Not on main." >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "There are uncommitted changes." >&2; exit 1; }
git fetch --quiet --tags origin
if git rev-parse --verify --quiet origin/main >/dev/null && [[ "$(git rev-list --count HEAD..origin/main)" != "0" ]]; then
  echo "Behind origin/main: pull first." >&2
  exit 1
fi
swift test
# `swift test` builds for the Mac only.
xcodebuild -quiet -scheme SDCUpdate -destination 'generic/platform=iOS' build

month="$(date +%Y).$((10#$(date +%m)))"
last="$(git tag --list "v$month.*" | sed "s/^v$month\.//" | sort -n | tail -n 1)"
tag="v$month.$(( ${last:-0} + 1 ))"
git tag -a "$tag" -m "Release $tag"
if [[ "${1:-}" == "--push" ]]; then
  git push origin main "$tag"
else
  echo "Tagged $tag. Publish it with: git push origin main $tag"
fi
