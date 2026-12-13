#!/bin/bash
# Break the check on purpose, one way at a time, and require cases.sh to notice. broken.sh
# says how.
#
#   bash test/cyberscore-health/mutations.sh .github/workflows/cyberscore-health.yml
set -uo pipefail

WF="${1:?usage: mutations.sh <workflow>}"
CASES="$(dirname "$0")/cases.sh"
. "$(dirname "$0")/broken.sh"

broken "a request with no answer ends the script" 'if "$question"; then' '"$question"; if [ $? -eq 0 ]; then'
broken "an answer that breaks off halfway counts" '"$SITE$1") || return 1' '"$SITE$1")'
broken "a redirect is followed" 'curl -sS' 'curl -sSL'
broken "any code counts" '[ "$code" = 200 ]' 'true'
broken "no time limit" '[ "$ms" -lt $((MAX_SECONDS * 1000)) ]' 'true'
broken "a time limit nothing reaches" 'MAX_SECONDS: 2' 'MAX_SECONDS: 200'
broken "any text counts as a commit" '=~ ^[0-9a-f]{40}$' '=~ .'
broken "any health answer counts" "'.status == \"ok\"'" "'.status'"
broken "any number of industries counts" '(.industries | length) == $n' 'true'
broken "any kind of list counts" '(.industries | type) == "array"' 'true'
broken "no websites at all counts" '.distribution.total >= 1' '.distribution.total >= 0'
broken "a count that is text counts" '(.distribution.total | type) == "number"' 'true'
broken "the domain has to be known" "jq -e '(.distribution" "jq -e '.hasData != false and (.distribution"
broken "a question is never asked" 'left="home version health industries"' 'left="home version health"'
broken "one bad answer is enough" 'ROUNDS: 3' 'ROUNDS: 1'
broken "the verdict is always ok" 'verdict=unhealthy' 'verdict=ok'
broken "a check that broke off goes unreported" '!cancelled() && ' ''
broken "a stranger's issue stands in for ours" ' and .author.is_bot' ''
broken "any open issue stands in for ours" '.title == env.ISSUE_TITLE and ' ''
broken "nobody is assigned" ' --assignee "$ASSIGNEE"' ''
broken "a failed check is a green tick" 'exit 1' 'exit 0'

summary
