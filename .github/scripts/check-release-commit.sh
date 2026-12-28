#!/usr/bin/env bash
# Production only ships main, and re-running an old release must not put old code back over a newer one.
set -euo pipefail

if [ "$GITHUB_REF" != refs/heads/main ]; then
  echo "::error::Production ships from main only, not from ${GITHUB_REF#refs/heads/}."
  exit 1
fi

if [ "$GITHUB_RUN_ATTEMPT" -gt 1 ]; then
  tip=$(git ls-remote origin refs/heads/main | cut -f1)
  if [ "$tip" != "$GITHUB_SHA" ]; then
    echo "::error::main has moved since this run (now ${tip:0:7}). Start \"Production Release\" by hand from main instead of re-running this one."
    exit 1
  fi
fi
