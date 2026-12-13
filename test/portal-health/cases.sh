#!/bin/bash
# Run the shipped portal probe against a stand-in, and require the right verdict in the
# right words. ../cyberscore-health/harness.sh says how, and holds what both probes share.
#
#   bash test/portal-health/cases.sh .github/workflows/portal-health.yml
set -uo pipefail

WF="${1:?usage: cases.sh <workflow>}"
WORDS=detail.txt
. "$(dirname "$0")/../cyberscore-health/harness.sh"
export SUPABASE_ANON_KEY=public-key

begin() {  # a new case in which every predicate is answered as it is when all is well
  new_case "$1"
  answer home    200 '<!doctype html><title>Portal</title>'
  answer version 200 '{"commit":"0123456789abcdef0123456789abcdef01234567"}'
  answer checkin 401 '{"error":"x"}'
  answer events  200 '[{"id":"x"}]'
}
# The words, as the probe has always put them. SITE is the stand-in, which is the API too.
PAGE="GET SITE/"
BUILD="SITE/version.json is missing or carries no commit (the SPA fallback answered, or the build did not stamp)."
CHECKIN="POST SITE/functions/v1/check-in {}"
EVENTS="GET SITE/rest/v1/events?select=id&limit=1 with the anon key"
KEY="The SUPABASE_ANON_KEY repository secret is not set, so the REST probe could not run. Set it (the browser bundle's public anon key) and re-run; an unrun probe is not a pass."

echo "All is well"
begin "all four predicates hold"; check; expect ok
begin "one lost answer, then a good one"; answer checkin.1 "000 hangup"; check; expect ok

echo "1. The page"
begin "answers with an error"; answer home 500; check; expect unhealthy "$PAGE answered HTTP 500 (expected 200)."
begin "sends visitors elsewhere"; answer home 307; check; expect unhealthy "$PAGE answered HTTP 307 (expected 200)."
begin "does not answer"; answer home "000 hangup"; check; expect unhealthy "$PAGE did not answer."

echo "2. The build"
begin "is missing"; answer version 404; check; expect unhealthy "$BUILD"
begin "is not a commit"; answer version 200 '{"commit":"unknown"}'; check; expect unhealthy "$BUILD"
begin "breaks off halfway"; answer version "200 cut" '{"commit":"0123456789abcdef0123456789abcdef01234567"}     {"padding":"0123456789abcdef0123456789abcdef0123456789"}'
check; expect unhealthy "GET SITE/version.json did not answer."

echo "3. The check-in"
begin "lets an empty request in"; answer checkin 200; check; expect unhealthy "$CHECKIN answered HTTP 200 (expected 401 from the authorised function)."
begin "does not answer"; answer checkin "000 hangup"; check; expect unhealthy "$CHECKIN did not answer."

echo "4. The REST API"
begin "refuses the key"; answer events 401; check; expect unhealthy "$EVENTS answered HTTP 401 (expected 200)."
begin "does not answer"; answer events "000 hangup"; check; expect unhealthy "$EVENTS did not answer."
begin "cannot be asked, because there is no key"; SUPABASE_ANON_KEY="" check; expect unhealthy "$KEY"

echo "More than one"
begin "two fail"; answer home 500; answer events 401; check
expect unhealthy "$PAGE answered HTTP 500 (expected 200).
$EVENTS answered HTTP 401 (expected 200)."
begin "nothing answers"; check http://127.0.0.1:1
expect unhealthy "$PAGE did not answer.
GET SITE/version.json did not answer.
$CHECKIN did not answer.
$EVENTS did not answer."

opens="issue create -R csnp/status --title $ISSUE_TITLE --assignee $ASSIGNEE --body-file body.md"
CUTSHORT="The probe stopped before it finished, so a predicate that is not named here was not asked."

echo "A failure is reported"
begin "down"; check http://127.0.0.1:1
did "opens one issue, with its assignee" report "$opens"
says "the issue starts with what failed" posted-create.md "$PAGE did not answer."
cp "$CASE/posted-create.md" "$ROOT/example.md" 2>/dev/null

begin "down, our issue is open"; check http://127.0.0.1:1; issue 7 "$ISSUE_TITLE" true
did "an open issue gets a comment, not a second issue" report "issue comment -R csnp/status 7 --body-file body.md"
begin "down, a stranger's issue has the same title"; check http://127.0.0.1:1; issue 7 "$ISSUE_TITLE" false
did "a stranger's issue does not stand in for ours" report "$opens"
begin "down, another site's issue is open"; check http://127.0.0.1:1; issue 7 "www.cyberscore.org is not healthy" true
did "another site's issue is left alone" report "$opens"
begin "the probe itself broke off"; VERDICT=""
did "a probe that broke off is reported too" report "$opens"
says "and says so" posted-create.md "$CUTSHORT"

echo "A recovery is reported"
begin "well again"; issue 7 "$ISSUE_TITLE" true
did "our issue is closed with a comment" close "issue close -R csnp/status 7 --comment (text)"
says "the comment says that it recovered" posted-close.md "Recovered: all four predicates passed at TIME."
begin "well, nothing open"; did "nothing open, nothing done" close ""
begin "well, a stranger's issue is open"; issue 7 "$ISSUE_TITLE" false; did "a stranger's issue is not closed" close ""

echo "How the steps hang together"
hang_together

echo "Slow answers"
begin "the page, once, then quick"; answer home.1 "200 2.2"; check; expect ok
begin "the page, every time"; answer home "200 2.2"; check; expect unhealthy "$PAGE took Nms (expected under 2000)."
begin "the check-in, every time"; answer checkin "401 1.7"; check; expect unhealthy "POST check-in took Nms (expected under 1500)."

finish
