#!/bin/bash
# Break the portal probe on purpose, one way at a time, and require cases.sh to notice.
# ../cyberscore-health/broken.sh says how.
#
#   bash test/portal-health/mutations.sh .github/workflows/portal-health.yml
set -uo pipefail

WF="${1:?usage: mutations.sh <workflow>}"
CASES="$(dirname "$0")/cases.sh"
. "$(dirname "$0")/../cyberscore-health/broken.sh"

broken "a request with no answer ends the script" 'if "$predicate" && [ "$holds" = yes ]; then' '"$predicate"; if [ "$holds" = yes ]; then'
broken "an answer that breaks off halfway counts" "if ! seen=\$(curl -sS -o body -w '%{http_code} %{time_total}' --max-time 10 \"\$@\"); then" \
  "seen=\$(curl -sS -o body -w '%{http_code} %{time_total}' --max-time 10 \"\$@\") || true; if [ -z \"\$seen\" ]; then"
broken "a redirect is followed" 'curl -sS' 'curl -sSL'
broken "any page or REST code counts" '[ "$code" = "200" ]' 'true'
broken "any check-in code counts" '[ "$code" = "401" ]' 'true'
broken "no time limit on the page" '[ "$ms" -lt 2000 ]' 'true'
broken "no time limit on the check-in" '[ "$ms" -lt 1500 ]' 'true'
broken "any text counts as a commit" '=~ ^[0-9a-f]{7,40}$' '=~ .'
broken "a missing key is passed over" 'if [ -z "${SUPABASE_ANON_KEY:-}" ]; then' 'if [ -z "${SUPABASE_ANON_KEY:-}" ]; then holds=yes; return 0'
broken "the key is not sent" ' -H "apikey: $SUPABASE_ANON_KEY"' ''
broken "a predicate is never asked" 'left="page build checkin rest"' 'left="page build checkin"'
broken "a predicate that cannot be asked counts" '          rest() {' '          rest_of_it() {'
broken "one bad answer is enough" 'ROUNDS: 3' 'ROUNDS: 1'
broken "the verdict is always ok" 'verdict=unhealthy' 'verdict=ok'
broken "a probe that broke off goes unreported" '!cancelled() && ' ''
broken "the report does not say that it broke off" '[ -n "$VERDICT" ] ||' 'true ||'
broken "a stranger's issue stands in for ours" ' and .author.is_bot' ''
broken "any open issue stands in for ours" '.title == env.ISSUE_TITLE and ' ''
broken "nobody is assigned" ' --assignee "$ASSIGNEE"' ''
broken "a failed probe is a green tick" 'exit 1' 'exit 0'

summary
