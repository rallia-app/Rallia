#!/usr/bin/env bash
# Names the exact code lint, type-check and tests ran on, so a release can tell whether it was tested.
#   tested-code.sh name   prints the artifact name for the checked-out code
#   tested-code.sh check  prints true if a run in this repository passed on that code, else false
set -euo pipefail

name="tested-code-$(git ls-tree HEAD apps packages package.json package-lock.json turbo.json | git hash-object --stdin)"

case "${1:-}" in
  name) echo "$name" ;;
  check)
    # The artifact is only uploaded after the tests passed. Any API error means "not tested".
    found=$(gh api "repos/$GITHUB_REPOSITORY/actions/artifacts?name=$name&per_page=100" \
      --jq '[.artifacts[] | select(.expired | not) | select(.workflow_run.head_repository_id == .workflow_run.repository_id)] | length') || found=0
    if [ "${found:-0}" -gt 0 ]; then echo true; else echo false; fi
    ;;
  *) echo "usage: tested-code.sh name|check" >&2; exit 2 ;;
esac
