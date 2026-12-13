#!/bin/bash
# Run the shipped CyberScore check against a stand-in site, and require the right verdict
# in the right words. harness.sh says how.
#
#   bash test/cyberscore-health/cases.sh .github/workflows/cyberscore-health.yml
set -uo pipefail

WF="${1:?usage: cases.sh <workflow>}"
WORDS=sentence.txt
. "$(dirname "$0")/harness.sh"

begin() {  # a new case in which the site answers every question as it does when all is well
  new_case "$1"
  answer home    200 '<!doctype html><title>CyberScore</title>'
  answer version 200 '{"commit":"0123456789abcdef0123456789abcdef01234567","ref":"main"}'
  answer health  200 '{"status":"ok","checkedAt":"2026-01-01T00:00:00.000Z"}'
  answer industries 200 '{"industries":[{},{},{},{},{},{},{},{},{}],"distribution":{"total":1}}'
}
one() { expect unhealthy "CyberScore failed 1 of its 4 checks: $1."; }

echo "All is well"
begin "all four answers are right"; check; expect ok
begin "one lost answer, then a good one"; answer health.1 "000 hangup"; check; expect ok

echo "The home page"
begin "answers with an error"; answer home 500; check; one "the home page answered with code 500 instead of 200"
begin "sends visitors elsewhere"; answer home 307; check; one "the home page answered with code 307 instead of 200"

echo "The version"
begin "is missing"; answer version 404; check; one "the version file answered with code 404 instead of 200"
begin "is not a commit"; answer version 200 '{"commit":"unknown"}'; check; one "the site did not say which version it is running"
begin "is a web page"; answer version 200 '<!doctype html>'; check; one "the site did not say which version it is running"
begin "breaks off halfway"; answer version "200 cut" '{"commit":"0123456789abcdef0123456789abcdef01234567"}     {"padding":"0123456789abcdef0123456789abcdef0123456789"}'
check; one "the version file did not answer"

echo "The health check"
begin "says the database is down"; answer health 503 '{"status":"down"}'; check; one "the site says it cannot reach its database"
begin "says anything but ok"; answer health 200 '{"status":"degraded"}'; check; one "the health check did not say ok"
begin "answers with an error"; answer health 429 '{"error":"x"}'; check; one "the health check answered with code 429 instead of 200"
begin "does not answer"; answer health "000 hangup"; check; one "the health check did not answer"

echo "The industry averages"
begin "say nothing about the domain"; answer industries 200 '{"hasData":false,"industries":[{},{},{},{},{},{},{},{},{}],"distribution":{"total":207}}'
check; expect ok
begin "list no industries"; answer industries 200 '{"industries":[],"distribution":{"total":207}}'
check; one "the industry averages did not list 9 industries"
begin "list 8 industries"; answer industries 200 '{"industries":[{},{},{},{},{},{},{},{}],"distribution":{"total":207}}'
check; one "the industry averages did not list 9 industries"
begin "have a word of 9 letters in place of the list"; answer industries 200 '{"industries":"123456789","distribution":{"total":207}}'
check; one "the industry averages did not list 9 industries"
begin "count 0 websites"; answer industries 200 '{"industries":[{},{},{},{},{},{},{},{},{}],"distribution":{"total":0}}'
check; one "the industry averages did not say how many websites they count"
begin "leave the count out"; answer industries 200 '{"industries":[{},{},{},{},{},{},{},{},{}],"distribution":null}'
check; one "the industry averages did not say how many websites they count"
begin "have text in place of the count"; answer industries 200 '{"industries":[{},{},{},{},{},{},{},{},{}],"distribution":{"total":"207"}}'
check; one "the industry averages did not say how many websites they count"
begin "answer with an error"; answer industries 500 '{"error":"x"}'; check; one "the industry averages answered with code 500 instead of 200"

echo "More than one"
begin "two fail"; answer home 500; answer health 503 '{"status":"down"}'; check
expect unhealthy "CyberScore failed 2 of its 4 checks: the home page answered with code 500 instead of 200; the site says it cannot reach its database."
begin "nothing answers"; check http://127.0.0.1:1; expect unhealthy "The CyberScore website did not answer."

opens="issue create -R csnp/status --title $ISSUE_TITLE --assignee $ASSIGNEE --body-file issue.md"

echo "A failure is reported"
begin "down"; check http://127.0.0.1:1
did "opens one issue, with its assignee" report "$opens"
says "the issue starts with what failed" posted-create.md "The CyberScore website did not answer."
cp "$CASE/posted-create.md" "$ROOT/example.md" 2>/dev/null

begin "down, our issue is open"; check http://127.0.0.1:1; issue 7 "$ISSUE_TITLE" true
did "an open issue gets a comment, not a second issue" report "issue comment -R csnp/status 7 --body-file comment.md"
begin "down, a stranger's issue has the same title"; check http://127.0.0.1:1; issue 7 "$ISSUE_TITLE" false
did "a stranger's issue does not stand in for ours" report "$opens"
begin "down, another site's issue is open"; check http://127.0.0.1:1; issue 7 "portal.csnp.org is not healthy" true
did "another site's issue is left alone" report "$opens"
begin "the check itself broke off"
did "a check that broke off is reported too" report "$opens"
says "and says that nothing is known" posted-create.md "The check of CyberScore stopped before it finished, so whether the site works is not known."

echo "A recovery is reported"
begin "well again"; issue 7 "$ISSUE_TITLE" true
did "our issue is closed with a comment" close "issue close -R csnp/status 7 --comment (text)"
says "the comment says that it works again" posted-close.md "CyberScore is working again. All four checks passed."
begin "well, nothing open"; did "nothing open, nothing done" close ""
begin "well, a stranger's issue is open"; issue 7 "$ISSUE_TITLE" false; did "a stranger's issue is not closed" close ""

echo "How the steps hang together"
hang_together
grep -nE 'secrets\.|uses:' "$WF" && held=no || held=yes
say "$held" "no stored key, no checkout, nobody else's code"

echo "A slow home page"
begin "is slow once, then quick"; answer home.1 "200 2.2"; check; expect ok
begin "is slow every time"; answer home "200 2.2"; check; one "the home page took 2 seconds or more"

finish
