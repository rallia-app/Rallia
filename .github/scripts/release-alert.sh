#!/usr/bin/env bash
# Tells the team which release step stopped and what did not go out.
# Usage: release-alert.sh <plan result> <tests result> <database result> <app result>
set -euo pipefail

stopped() { [ "$1" = failure ] || [ "$1" = cancelled ]; }

if stopped "$1"; then
  step="preparation" effect="Nothing was shipped: no database change, no app update."
elif stopped "$2"; then
  step="tests" effect="Nothing was shipped: no database change, no app update."
elif stopped "$3"; then
  step="database and server functions" effect="The app update was not sent. The database may be partly updated."
else
  step="app update" effect="The database step is done. Players keep the previous app version."
fi

run_url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
jq -n --arg step "$step" --arg effect "$effect" --arg sha "${GITHUB_SHA::7}" --arg run_url "$run_url" \
  --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{embeds: [{
    title: ("Production Release Stopped: " + $step),
    description: ($effect + "\nThe website is deployed by Vercel and may already be live.\nTo resume, open the run and choose \"Re-run failed jobs\"."),
    color: 15158332,
    fields: [
      {name: "Commit", value: ("`" + $sha + "`"), inline: true},
      {name: "Workflow", value: ("[View Logs](" + $run_url + ")"), inline: true}
    ],
    timestamp: $timestamp,
    footer: {text: "Rallia Production Release"}
  }]}' | curl -sf --retry 3 -H "Content-Type: application/json" -d @- "$DISCORD_WEBHOOK_URL"
