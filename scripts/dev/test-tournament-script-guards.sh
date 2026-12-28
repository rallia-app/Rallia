#!/usr/bin/env bash
# Checks that every script in scripts/tournaments/ that writes refuses to run anywhere but on staging or a
# local database. Needs a throwaway local database: it changes the vault address, then puts it back.
#   scripts/dev/test-tournament-script-guards.sh [db url]
set -uo pipefail

DB_URL="${1:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}"
case "$DB_URL" in *@127.0.0.1:* | *@localhost:*) ;; *) echo "local databases only" >&2; exit 2 ;; esac
cd "$(dirname "${BASH_SOURCE[0]}")/../tournaments" || exit 2

fails=0
check() { if [ "$2" = "$3" ]; then echo "ok    $1"; else echo "FAIL  $1: expected $3, got $2"; fails=$((fails + 1)); fi; }
q() { psql "$DB_URL" -X -q -tA -v ON_ERROR_STOP=1 -c "$1"; }

set_address() {
  q "DELETE FROM vault.secrets WHERE name = 'supabase_functions_url'"
  if [ -n "$1" ]; then q "SELECT vault.create_secret('$1', 'supabase_functions_url')" > /dev/null; fi
}
before=$(q "SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'supabase_functions_url'") || exit 2
trap 'set_address "$before"' EXIT

fingerprint() {
  q "SELECT md5(string_agg(t::text, '|' ORDER BY t::text)) FROM (
       SELECT md5(string_agg(x::text, '|' ORDER BY x::text)) AS t FROM tournaments x
       UNION ALL SELECT md5(string_agg(x::text, '|' ORDER BY x::text)) FROM tournament_registrations x
       UNION ALL SELECT md5(string_agg(x::text, '|' ORDER BY x::text)) FROM tournament_round_deadlines x
       UNION ALL SELECT md5(string_agg(x::text, '|' ORDER BY x::text)) FROM lt_registration_payment x
       UNION ALL SELECT md5(string_agg(x::text, '|' ORDER BY x::text)) FROM leagues_tournaments_audit x
       UNION ALL SELECT 'c' || count(*) FROM conversation
       UNION ALL SELECT 'n' || count(*) FROM notification
       UNION ALL SELECT 'l' || count(*) FROM leagues) f"
}

writers=()
for f in *.sql; do
  code=$(sed 's/--.*//' "$f")
  if grep -qiE '\b(insert +into|update +[a-z_.]+|delete +from|truncate)\b' <<< "$code"; then writers+=("$f"); fi
done
[ "${#writers[@]}" -gt 0 ] || exit 2

guard=$(sed -n '/IF NOT EXISTS (/,/END IF;/p' reset-serie3-staging-to-draft.sql)
accepts() { set_address "$1"; q "DO \$g\$ BEGIN $guard END \$g\$" 2> /dev/null && echo runs || echo refuses; }
check "staging" "$(accepts https://ahbaeewecdeguxtxtvhr.supabase.co)" runs
check "local" "$(accepts http://host.docker.internal:54321)" runs
check "production" "$(accepts https://ncewkeoohdkpbcovbppd.supabase.co)" refuses
check "a database with no address" "$(accepts '')" refuses
check "an address that only starts like staging" "$(accepts https://ahbaeewecdeguxtxtvhr.supabase.co.example.com)" refuses

for address in https://ncewkeoohdkpbcovbppd.supabase.co ''; do
  set_address "$address"
  for f in "${writers[@]}"; do
    state=$(fingerprint)
    # Worst case on purpose: psql without ON_ERROR_STOP carries on after an error.
    out=$(psql "$DB_URL" -X -q -f "$f" 2>&1)
    check "$f refuses (${address:-no address})" "$(grep -c 'REFUSED' <<< "$out" | sed 's/^[1-9].*/yes/')" yes
    # The dashboard and "supabase db query" send the whole file at once.
    if ! grep -q '^[\]' "$f"; then
      out=$(psql "$DB_URL" -X -q -c "$(cat "$f")" 2>&1)
      check "$f refuses, sent whole (${address:-no address})" "$(grep -c 'REFUSED' <<< "$out" | sed 's/^[1-9].*/yes/')" yes
    fi
    check "$f changed nothing" "$([ "$(fingerprint)" = "$state" ] && echo same || echo changed)" same
  done
done

[ "$fails" -eq 0 ] || { echo "$fails failed"; exit 1; }
