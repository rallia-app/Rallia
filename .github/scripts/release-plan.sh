#!/usr/bin/env bash
# Decides what a push to main has to ship. Writes tested, database and app to $GITHUB_OUTPUT.
# Compares with the commit of the previous release, and only if that release succeeded, so whatever a
# failed or cancelled one left behind goes out with the next push. Any doubt means "changed".
set -euo pipefail

app_paths=(apps/mobile packages package.json package-lock.json .github/workflows/ota-update-production.yml)
database_paths=(supabase .github/workflows/production-sync.yml)
# Edge functions import nothing outside supabase/ today. If one ever does, sync on every push.
if git grep -qE "\.\./\.\./\.\./" HEAD -- supabase/functions ':!supabase/functions/tests'; then database_paths=(.); fi

last=
if [ "$GITHUB_EVENT_NAME" = push ]; then
  # run_started_at, not the run number: re-running an old run also changes what is live.
  last=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/production-release.yml/runs?per_page=30" \
    --jq '[.workflow_runs[] | select(.id != ('"$GITHUB_RUN_ID"'))] | max_by(.run_started_at) | select(.conclusion == "success") | .head_sha') || last=
fi

changed() {
  if [ -n "$last" ] && git merge-base --is-ancestor "$last" HEAD 2>/dev/null && git diff --quiet "$last" HEAD -- "$@"; then
    echo false
  else
    echo true
  fi
}

tested=$("$(dirname "${BASH_SOURCE[0]}")/tested-code.sh" check)
database=$(changed "${database_paths[@]}")
app=$(changed "${app_paths[@]}")

{
  echo "tested=$tested"
  echo "database=$database"
  echo "app=$app"
} >> "$GITHUB_OUTPUT"
echo "Previous successful release: ${last:-none}. Already tested: $tested. Database changed: $database. App changed: $app." | tee -a "$GITHUB_STEP_SUMMARY"
