#!/bin/bash
# Run the shipped CyberScore check against a stand-in site, and require the right verdict
# in the right words.
#
#   bash test/cyberscore-health/cases.sh .github/workflows/cyberscore-health.yml
#
# The shell and the settings come out of the workflow itself, see extract.py. Only the
# address and the pause between rounds are replaced. STOP=1 stops at the first case that
# fails. SHOW=1 prints the issue as it would be opened. Needs bash, curl, jq, python3 and
# python3-yaml.
set -uo pipefail

WF="${1:?usage: cases.sh <workflow>}"
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(mktemp -d)"
SERVER=""
trap '[ -z "$SERVER" ] || kill "$SERVER" 2>/dev/null; rm -rf "$ROOT"' EXIT

take() { python3 "$HERE/extract.py" "$WF" "$@"; }
take env > "$ROOT/env" || { echo "the settings could not be taken out of $WF"; exit 1; }
for step in check report close fail; do
  take run "$step" > "$ROOT/$step.sh" && [ -s "$ROOT/$step.sh" ] \
    || { echo "the step called $step could not be taken out of $WF"; exit 1; }
done
set -a; . "$ROOT/env"; set +a

# The stand-in has to win over a real gh, or these cases would write to GitHub.
mkdir "$ROOT/bin" && cp "$HERE/gh-stub" "$ROOT/bin/gh" && chmod +x "$ROOT/bin/gh"
export PATH="$ROOT/bin:$PATH"
[ "$(command -v gh)" = "$ROOT/bin/gh" ] || { echo "gh is not the stand-in, refusing to run"; exit 1; }
export GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=csnp/status GITHUB_RUN_ID=12345 GH_TOKEN=none
export WAIT_S=0

passed=0; failed=0
say() { # say <whether it held> <name> [what was seen]
  if [ "$1" = yes ]; then passed=$((passed + 1)); echo "  ok    $2"
  else failed=$((failed + 1)); echo "  FAIL  $2"; printf '        %s\n' "${@:3}"; [ -z "${STOP:-}" ] || exit 1; fi
}

answer() { printf '%s\n%s\n' "$2" "${3:-}" > "$CASE/$1"; }   # answer <question> <first line> [body]
begin() {  # a new case in which the site answers every question as it does when all is well
  NAME="$1"; CASE="$(mktemp -d "$ROOT/case.XXXXXX")"
  answer home    200 '<!doctype html><title>CyberScore</title>'
  answer version 200 '{"commit":"0123456789abcdef0123456789abcdef01234567","ref":"main"}'
  answer health  200 '{"status":"ok","checkedAt":"2026-01-01T00:00:00.000Z"}'
  answer industries 200 '{"industries":[{},{},{},{},{},{},{},{},{}],"distribution":{"total":1}}'
  echo '[]' > "$CASE/issues.json"
}

# The command line GitHub uses for "shell: bash". The -e in it is the point: a script that
# finishes without it can still end halfway on GitHub, before it has told anyone.
run_step() { (cd "$CASE" && bash --noprofile --norc -eo pipefail "$ROOT/$1.sh") >> "$CASE/log" 2>&1; }

check() { # check [address]: the check, against the stand-in unless an address is given
  if [ $# -eq 0 ]; then
    python3 "$HERE/server.py" "$CASE" 2>> "$CASE/log" & SERVER=$!
    for _ in $(seq 100); do [ -s "$CASE/port" ] && break; sleep 0.05; done
  fi
  : > "$CASE/output"
  SITE="${1:-http://127.0.0.1:$(cat "$CASE/port")}" GITHUB_OUTPUT="$CASE/output" run_step check
  STATUS=$?
  [ -z "$SERVER" ] || { kill "$SERVER"; wait "$SERVER"; } 2>/dev/null; SERVER=""
  VERDICT="$(cat "$CASE/output")"; SENTENCE="$(cat "$CASE/sentence.txt" 2>/dev/null)"
}

expect() { # expect <verdict> [the whole sentence the project lead reads]
  local held=yes
  [ "$STATUS" -eq 0 ] && [ "$VERDICT" = "verdict=$1" ] && [ "$SENTENCE" = "${2:-}" ] || held=no
  say "$held" "$NAME" "wanted: $1 | ${2:-no sentence}" "got:    ${VERDICT:-no verdict} (exit $STATUS) | ${SENTENCE:-no sentence}" "$(tail -4 "$CASE/log")"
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

# What happens to the issue.
issue() { printf '[{"number":%s,"title":"%s","author":{"is_bot":%s}}]\n' "$1" "$2" "$3" > "$CASE/issues.json"; }
did() { # did <name> <step> <the calls to gh it should have made, or nothing>
  run_step "$2"; local status=$? calls held=yes
  calls="$(cat "$CASE/gh.log" 2>/dev/null)"
  [ "$status" -eq 0 ] && [ "$calls" = "$3" ] || held=no
  say "$held" "$1" "wanted: ${3:-no call}" "got:    ${calls:-no call} (exit $status)" "$(tail -4 "$CASE/log")"
}
opens="issue create -R csnp/status --title $ISSUE_TITLE --assignee $ASSIGNEE --body-file issue.md"
says() { # says <name> <file> <first line>
  local held=no
  [ "$(head -1 "$CASE/$2" 2>/dev/null)" = "$3" ] && grep -qF "https://github.com/csnp/status/actions/runs/12345" "$CASE/$2" && held=yes
  say "$held" "$1" "wanted first: $3" "got first:    $(head -1 "$CASE/$2" 2>/dev/null)"
}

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
for step in report fail; do
  # Without "!cancelled()" GitHub skips the step when the check itself broke off.
  condition="$(take if "$step")"
  case "$condition" in *'!cancelled()'*"steps.check.outputs.verdict != 'ok'"*) held=yes ;; *) held=no ;; esac
  say "$held" "$step runs on every verdict but ok, and when the check broke off" "$condition"
done
condition="$(take if close)"
[ "$condition" = "steps.check.outputs.verdict == 'ok'" ] && held=yes || held=no
say "$held" "close runs on ok alone" "$condition"
begin "fails"; run_step fail && held=no || held=yes
say "$held" "a run that did not pass is red"
grep -nE 'secrets\.|uses:' "$WF" && held=no || held=yes
say "$held" "no stored key, no checkout, nobody else's code"

echo "A slow home page"
begin "is slow once, then quick"; answer home.1 "200 2.2"; check; expect ok
begin "is slow every time"; answer home "200 2.2"; check; one "the home page took 2 seconds or more"

echo
[ -z "${SHOW:-}" ] || cat "$ROOT/example.md"
echo "passed $passed, failed $failed"
[ "$failed" -eq 0 ]
