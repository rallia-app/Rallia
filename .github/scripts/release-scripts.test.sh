#!/usr/bin/env bash
# Tests the release scripts with a throwaway repository and a fake gh. Publishes nothing.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fails=0
is() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected [$3], got [$2]"; fails=$((fails + 1)); fi; }

mkdir "$tmp/bin" "$tmp/origin"
# FAKE_RUNS and FAKE_ARTIFACTS hold the API answers; "down" makes the call fail.
cat > "$tmp/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$2" in *artifacts*) body=$FAKE_ARTIFACTS ;; *) body=$FAKE_RUNS ;; esac
[ "$body" = down ] && exit 1
jq -r "$4" <<< "$body" || echo "bad fake answer: $body" >> "$BAD"
GH
cat > "$tmp/bin/curl" <<'CURL'
#!/usr/bin/env bash
cat > "$CURL_OUT"
CURL
chmod +x "$tmp/bin/gh" "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" CURL_OUT="$tmp/sent" BAD="$tmp/bad" GITHUB_REPOSITORY=o/r GITHUB_RUN_ID=9 GITHUB_RUN_ATTEMPT=1 \
  GITHUB_REF=refs/heads/main GITHUB_STEP_SUMMARY=/dev/null GITHUB_SERVER_URL=https://github.test DISCORD_WEBHOOK_URL=x

git init -q -b main "$tmp/repo"; cd "$tmp/repo" || exit 1
git config user.name t; git config user.email t@t
save() { mkdir -p "$(dirname "$1")"; echo "$RANDOM$RANDOM" > "$1"; git add -A; git commit -qm "$1"; git rev-parse HEAD; }
save supabase/functions/f/index.ts > /dev/null; save package.json > /dev/null; save apps/mobile/a.ts > /dev/null
base=$(save packages/p/a.ts)

# runs <id> <conclusion> <sha> [<id> <conclusion> <sha>...]: the API answer, a higher id being more recent
runs() {
  local list='[]'
  while [ $# -gt 0 ]; do
    list=$(jq -c --argjson id "$1" --arg c "$2" --arg sha "$3" \
      '. + [{id: $id, run_started_at: "2026-01-0\($id)", conclusion: (if $c == "running" then null else $c end), head_sha: $sha}]' <<< "$list")
    shift 3
  done
  jq -c '{workflow_runs: .}' <<< "$list"
}
plan() { # event runs artifacts -> "tested database app"
  : > "$tmp/out"
  GITHUB_EVENT_NAME=$1 FAKE_RUNS=$2 FAKE_ARTIFACTS=$3 GITHUB_OUTPUT="$tmp/out" "$here/release-plan.sh" > /dev/null
  cut -d= -f2 "$tmp/out" | xargs
}
ok_base=$(runs 1 success "$base")
mine='{"artifacts":[{"expired":false,"workflow_run":{"repository_id":1,"head_repository_id":1}}]}'
fork='{"artifacts":[{"expired":false,"workflow_run":{"repository_id":1,"head_repository_id":2}}]}'
old='{"artifacts":[{"expired":true,"workflow_run":{"repository_id":1,"head_repository_id":1}}]}'
none='{"artifacts":[]}'

answer=$(plan push "$ok_base" "$mine")
is "nothing changed: nothing ships" "$answer" "true false false"
save apps/web/a.ts > /dev/null
answer=$(plan push "$ok_base" "$mine")
is "website only: no database, no app" "$answer" "true false false"
for state in failure cancelled running; do
  history=$(runs 2 "$state" "$base" 1 success "$base")
  answer=$(plan push "$history" "$mine")
  is "website only, but the previous release is $state: both ship" "$answer" "true true true"
done
history=$(runs 9 running "$base" 1 success "$base")
answer=$(plan push "$history" "$mine")
is "this run is not its own previous one" "$answer" "true false false"
answer=$(plan push '{"workflow_runs":[]}' "$mine")
is "first release ever: both ship" "$answer" "true true true"
answer=$(plan push down down)
is "GitHub API down: tests run, both ship" "$answer" "false true true"
history=$(runs 1 success 1111111111111111111111111111111111111111)
answer=$(plan push "$history" "$mine")
is "unknown previous commit: both ship" "$answer" "true true true"
answer=$(plan workflow_dispatch "$ok_base" "$mine")
is "started by hand: both ship" "$answer" "true true true"
ok_web=$(runs 1 success "$(git rev-parse HEAD)")
app=$(save apps/mobile/a.ts)
answer=$(plan push "$ok_web" "$mine")
is "app only: no database" "$answer" "true false true"
save supabase/migrations/1.sql > /dev/null
history=$(runs 1 success "$app")
answer=$(plan push "$history" "$mine")
is "database only: no app" "$answer" "true true false"
answer=$(plan push "$ok_web" "$none")
is "no test result: tests run" "$answer" "false true true"
answer=$(plan push "$ok_web" "$old")
is "expired test result: tests run" "$answer" "false true true"
answer=$(plan push "$ok_web" "$fork")
is "test result from a fork: tests run" "$answer" "false true true"

name=$("$here/tested-code.sh" name)
save supabase/migrations/2.sql > /dev/null
is "a migration keeps the test result" "$("$here/tested-code.sh" name)" "$name"
save packages/p/a.ts > /dev/null
is "changed code loses the test result" "$([ "$("$here/tested-code.sh" name)" = "$name" ] && echo same || echo other)" other

git init -q --bare "$tmp/origin"; git remote add origin "$tmp/origin"; git push -q origin main
may() { GITHUB_REF=$1 GITHUB_RUN_ATTEMPT=$2 GITHUB_SHA=$3 "$here/check-release-commit.sh" > /dev/null && echo yes || echo no; }
tip=$(git rev-parse HEAD)
is "main ships" "$(may refs/heads/main 1 "$tip")" yes
is "another branch does not" "$(may refs/heads/dev 1 "$tip")" no
is "a queued release ships even if main moved" "$(may refs/heads/main 1 "$app")" yes
is "re-run of the current release ships" "$(may refs/heads/main 2 "$tip")" yes
is "re-run of an old release does not" "$(may refs/heads/main 2 "$app")" no

title() { GITHUB_SHA=$tip "$here/release-alert.sh" "$@" && jq -r '.embeds[0].title' "$CURL_OUT"; }
is "alert: preparation" "$(title failure skipped skipped skipped)" "Production Release Stopped: preparation"
is "alert: tests" "$(title success failure skipped skipped)" "Production Release Stopped: tests"
is "alert: database" "$(title success skipped failure skipped)" "Production Release Stopped: database and server functions"
is "alert: app" "$(title success success success failure)" "Production Release Stopped: app update"
is "alert: app stopped by hand" "$(title success skipped skipped cancelled)" "Production Release Stopped: app update"

scan() { rm -f "$CURL_OUT"; SCAN=$1 FAKE_RUNS=$2 "$here/scan-alert.sh" > /dev/null; if [ -f "$CURL_OUT" ]; then jq -r '.embeds[0].title' "$CURL_OUT"; else echo silent; fi; }
is "scan: nothing found, no message" "$(scan success '[]')" silent
is "scan: findings are counted" "$(scan success '[{}, {}]')" "Security Scan: 2 open"
is "scan: a failed scan is told" "$(scan failure '[]')" "Security Scan Failed"
is "scan: an unreadable result is told" "$(scan success down)" "Security Scan Failed"

is "every fake answer was valid" "$(cat "$BAD" 2> /dev/null)" ""
[ "$fails" -eq 0 ] || { echo "$fails failed"; exit 1; }
