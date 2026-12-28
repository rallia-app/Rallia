#!/usr/bin/env bash
# Tells the team when the security scan failed or left findings open. Counts only, never the findings.
set -euo pipefail

count=$(gh api "repos/$GITHUB_REPOSITORY/code-scanning/alerts?state=open&per_page=100" --jq length) || SCAN=failure
if [ "$SCAN" != success ]; then
  title="Security Scan Failed" text="The code was not scanned, or the results could not be saved or read."
elif [ "$count" -gt 0 ]; then
  title="Security Scan: $count open" text="Read them in the repository's Security tab."
else
  exit 0
fi

jq -n --arg title "$title" --arg text "$text" \
  --arg url "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/security/code-scanning" \
  --arg run_url "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID" \
  '{embeds: [{title: $title, description: $text, color: 15158332, fields: [
    {name: "Findings", value: ("[Security tab](" + $url + ")"), inline: true},
    {name: "Workflow", value: ("[View Logs](" + $run_url + ")"), inline: true}
  ], footer: {text: "Rallia Security Scan"}}]}' |
  curl -sf --retry 3 -H "Content-Type: application/json" -d @- "$DISCORD_WEBHOOK_URL"
