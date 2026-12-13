#!/bin/bash
# Break the check on purpose and require the case suite to notice.
#
# A suite that only ever sees a working check proves nothing about the suite. Each
# mutation below is a plausible way someone could write this wrong, several of them being
# exactly how the csnp-connect original was written. Every one must turn the suite red.
#
# Each mutation is verified to have actually changed the file before it is run. A sed that
# matched nothing would leave the shipped text in place and "pass" for no reason.
set -uo pipefail

WF="${1:?usage: mutations.sh <workflow.yml>}"
HARNESS="$(cd "$(dirname "$0")" && pwd)"
# Private root per run, same reasoning as cases.sh.
ROOT="$(mktemp -d)"
MUTANT="$ROOT/mutant.yml"
MUTLOG="$ROOT/mut.log"
trap 'rm -rf "$ROOT"' EXIT

PASS=0; FAIL=0

mutate() {
  local name="$1" expr="$2"
  cp "$WF" "$MUTANT"
  perl -0777 -pi -e "$expr" "$MUTANT"

  if cmp -s "$WF" "$MUTANT"; then
    FAIL=$((FAIL+1))
    printf '  VOID  %-52s mutation matched nothing, so nothing was tested\n' "$name"
    return
  fi
  if ! python3 -c "import yaml,sys; yaml.safe_load(open('$MUTANT'))" 2>/dev/null; then
    FAIL=$((FAIL+1))
    printf '  VOID  %-52s mutant is not valid YAML, so the suite fails for the wrong reason\n' "$name"
    return
  fi

  if bash "$HARNESS/cases.sh" "$MUTANT" >"$MUTLOG" 2>&1; then
    FAIL=$((FAIL+1))
    printf '  SURVIVED  %-48s the suite passed a broken check\n' "$name"
  else
    PASS=$((PASS+1))
    local n; n="$(grep -c '^  FAIL' "$MUTLOG" || true)"
    printf '  caught    %-48s (%s case(s) went red)\n' "$name" "$n"
  fi
}

# The control. Without it every number below is worthless: mutations.sh scores a mutation
# as caught whenever the suite goes red, and the suite also goes red when the harness
# itself breaks. A port that failed to bind, a missing python3-yaml, a bad path, would all
# turn every mutation green-looking. If the unmutated check does not PASS the suite, no
# mutation result means anything and this exits rather than reporting eleven successes.
echo "Control: the unmutated check must PASS the suite."
if bash "$HARNESS/cases.sh" "$WF" >"$MUTLOG" 2>&1; then
  echo "  control ok"
else
  echo "  CONTROL FAILED. The suite does not pass against the unmutated check, so a red"
  echo "  suite proves nothing about any mutation. Last 15 lines:"
  tail -15 "$MUTLOG" | sed 's/^/    /'
  exit 1
fi
echo ""

echo "Mutations. Each must turn the suite red."
echo ""

mutate "data-age comparison inverted" \
  's/-gt "\$MAX_DATA_AGE_H"/-lt "\$MAX_DATA_AGE_H"/'

mutate "data-age limit raised so nothing is ever stale" \
  's/MAX_DATA_AGE_H: 48/MAX_DATA_AGE_H: 999999/'

mutate "data-age question removed entirely" \
  's/if \[ "\$DATA_AGE_H" -gt "\$MAX_DATA_AGE_H" \]; then/if false; then/'

mutate "branch on curl exit status instead of the status code" \
  's/STATUS="\$\(curl -sS -o served -w .%\{http_code\}. --max-time 30 --max-filesize 10485760 "\$SITE\/\$WITNESS" 2>\/dev\/null\)"/curl -fsS -o served --max-time 30 "\$SITE\/\$WITNESS" 2>\/dev\/null \&\& STATUS=200 || STATUS=000/'

mutate "redirect verdict removed, redirects fall through to not-serving" \
  's/elif \[ "\$STATUS" -ge 300 \] 2>\/dev\/null && \[ "\$STATUS" -lt 400 \] 2>\/dev\/null; then/elif false; then/'

mutate "the 000-on-failure fallback that yields 000000" \
  's/STATUS="\$\(curl -sS -o served -w .%\{http_code\}. --max-time 30 --max-filesize 10485760 "\$SITE\/\$WITNESS" 2>\/dev\/null\)"/STATUS="\$(curl -sS -o served -w \x27%{http_code}\x27 --max-time 30 --max-filesize 10485760 "\$SITE\/\$WITNESS" 2>\/dev\/null || echo 000)"/'

mutate "a request with no answer ends the check, as bash -e would have it" \
  's/ \|\| \[ \$\? -eq 63 \] \|\| STATUS=000\n/\n/'

mutate "an answer that broke off halfway counts as one" \
  's/ \|\| \[ \$\? -eq 63 \] \|\| STATUS=000\n/ || true\n/'

mutate "an answer that is too big reads as no answer" \
  's/ \|\| \[ \$\? -eq 63 \]//'

mutate "pages guard back to accepting any JSON, error bodies included" \
  's/jq -e .has\("commit"\). >\/dev\/null/jq -e . >\/dev\/null/'

mutate "runs guard back to accepting any JSON" \
  "s/jq -e '\\.workflow_runs' >\\/dev\\/null/jq -e . >\\/dev\\/null/"

mutate "the portal probe is not asked about" \
  's/ "portal-health\.yml portal\.csnp\.org"//'

mutate "the CyberScore probe is not asked about" \
  's/ "cyberscore-health\.yml www\.cyberscore\.org"//'

mutate "a probe that never ran is not mentioned" \
  's/(if \[ "\$SEEN" -eq 0 \]; then\n *)echo [^\n]*/$1true/'

mutate "monitor-health question removed" \
  's/elif \[ "\$ENDED_AS" != "success" \]; then/elif false; then/'

mutate "the newest run is judged, still going or not" \
  's/select\(\.status == "completed" and /select(/'

mutate "a run cancelled while it waited is judged" \
  's/ and \.conclusion != "cancelled"//'

mutate "a run started by hand is judged" \
  's/event=schedule&//'

mutate "nothing has to have ended lately" \
  's/MAX_SILENCE_MIN: 60/MAX_SILENCE_MIN: 999999/'

mutate "a pause longer than the limit is passed over" \
  's/elif \[ "\$ENDED_MIN" -gt "\$MAX_SILENCE_MIN" \]; then/elif false; then/g'

mutate "a run counts from when it began" \
  's/max_by\(\.updated_at\) \| if \. == null then "none never" else "\\\(\.conclusion\) \\\(\.updated_at\)"/max_by(.updated_at) | if . == null then "none never" else "\\(.conclusion) \\(.created_at)"/'

mutate "a run may go on for ever" \
  's/MAX_RUN_MIN: 15/MAX_RUN_MIN: 999999/'

mutate "only the newest open run is looked at" \
  's/\| \.created_at\] \| min \/\/ empty/| .created_at] | max \/\/ empty/'

mutate "a hung run is passed over for the monitor" \
  's/\n *hung uptime\.yml//'

mutate "a hung run is passed over for the probes" \
  's/\n *hung "\$PROBE_WF"//'

mutate "runs that never end are passed over" \
  's/if \[ "\$ENDED_AS" = "none" \]; then/if false; then/g; s/none never/success never/; s/else echo 999999/else echo 0/'

mutate "any end of a probe is an answer" \
  's/elif \[ "\$ENDED_AS" != "success" \] && \[ "\$ENDED_AS" != "failure" \]; then/elif false; then/'

mutate "CDN window widened so a real mismatch is always excused" \
  's/if \[ "\$PAGES_AGE_MIN" -lt 30 \]; then/if [ "\$PAGES_AGE_MIN" -lt 999999 ]; then/'

mutate "sha guard dropped, an API string is handed straight to git" \
  's/if ! \[\[ "\$PAGES_COMMIT" =~ \^\[0-9a-f\]\{40\}\$ \]\]; then/if false; then/'

mutate "sha guard back to the line-based grep form" \
  's/! \[\[ "\$PAGES_COMMIT" =~ \^\[0-9a-f\]\{40\}\$ \]\]/! printf '%s' "\$PAGES_COMMIT" | grep -Eq '^[0-9a-f]{40}$'/'

mutate "pages build status never checked" \
  's/if \[ "\$PAGES_STATUS" != "built" \]; then/if false; then/'

mutate "verdict hardcoded to ok" \
  's/echo "verdict=drift" >> "\$GITHUB_OUTPUT"\n          else/echo "verdict=ok" >> "\$GITHUB_OUTPUT"\n          else/'

mutate "a check that broke off goes unreported" \
  's/!cancelled\(\) && //g'

mutate "the report does not say that the check broke off" \
  's/\n *\[ -n "\$VERDICT" \][^\n]*//'

mutate "the issue stays open after a recovery" \
  's/gh issue close "\$EXISTING" --comment/true/'

mutate "a check that did not pass closes the issue" \
  "s/if: steps\\.check\\.outputs\\.verdict == 'ok'/if: always()/"

mutate "a stranger's issue stands in for ours" \
  's/ and \.author\.is_bot//'

echo ""
echo "==================================================================="
echo "caught $PASS, not caught $FAIL"
[ "$FAIL" -gt 0 ] && exit 1
exit 0
