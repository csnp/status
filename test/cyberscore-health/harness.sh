# What the cases of the two health probes share: cases.sh beside this file, and the one in
# test/portal-health. Sourced, never run. The caller sets WF, the workflow, and WORDS, the
# file its check writes for the reader.
#
# The shell and the settings come out of the workflow itself, see extract.py. Only the
# address and the pause between rounds are replaced. STOP=1 stops at the first case that
# fails. SHOW=1 prints the issue as it would be opened. Needs bash, curl, jq, python3 and
# python3-yaml.

SHARED="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(mktemp -d)"
SERVER=""
trap '[ -z "$SERVER" ] || kill "$SERVER" 2>/dev/null; rm -rf "$ROOT"' EXIT

take() { python3 "$SHARED/extract.py" "$WF" "$@"; }
take env > "$ROOT/env" || { echo "the settings could not be taken out of $WF"; exit 1; }
for step in check report close fail; do
  take run "$step" > "$ROOT/$step.sh" && [ -s "$ROOT/$step.sh" ] \
    || { echo "the step called $step could not be taken out of $WF"; exit 1; }
done
set -a; . "$ROOT/env"; set +a

# The stand-in has to win over a real gh, or these cases would write to GitHub.
mkdir "$ROOT/bin" && cp "$SHARED/gh-stub" "$ROOT/bin/gh" && chmod +x "$ROOT/bin/gh"
export PATH="$ROOT/bin:$PATH"
[ "$(command -v gh)" = "$ROOT/bin/gh" ] || { echo "gh is not the stand-in, refusing to run"; exit 1; }
export GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=csnp/status GITHUB_RUN_ID=12345 GH_TOKEN=none
export WAIT_S=0 VERDICT=""

passed=0; failed=0
say() { # say <whether it held> <name> [what was seen]
  if [ "$1" = yes ]; then passed=$((passed + 1)); echo "  ok    $2"
  else failed=$((failed + 1)); echo "  FAIL  $2"; printf '        %s\n' "${@:3}"; [ -z "${STOP:-}" ] || exit 1; fi
}

new_case() { NAME="$1"; CASE="$(mktemp -d "$ROOT/case.XXXXXX")"; echo '[]' > "$CASE/issues.json"; }
answer() { printf '%s\n%s\n' "$2" "${3:-}" > "$CASE/$1"; }   # answer <question> <first line> [body]

# The command line GitHub uses for "shell: bash". The -e in it is the point: a script that
# finishes without it can still end halfway on GitHub, before it has told anyone.
run_step() { (cd "$CASE" && bash --noprofile --norc -eo pipefail "$ROOT/$1.sh") >> "$CASE/log" 2>&1; }

check() { # check [address]: the check, against the stand-in unless an address is given
  local at="${1:-}"
  if [ -z "$at" ]; then
    python3 "$SHARED/server.py" "$CASE" 2>> "$CASE/log" & SERVER=$!
    for _ in $(seq 100); do [ -s "$CASE/port" ] && break; sleep 0.05; done
    at="http://127.0.0.1:$(cat "$CASE/port")"
  fi
  : > "$CASE/output"
  SITE="$at" API="$at" GITHUB_OUTPUT="$CASE/output" run_step check
  STATUS=$?
  [ -z "$SERVER" ] || { kill "$SERVER"; wait "$SERVER"; } 2>/dev/null; SERVER=""
  VERDICT="$(sed 's/^verdict=//' "$CASE/output")"; SAID="$(plain "$CASE/$WORDS")"
}

# What differs from run to run, made the same: the stand-in's address, a duration, a time.
plain() {
  sed -E 's#http://127\.0\.0\.1:[0-9]+#SITE#g; s/[0-9]+ms/Nms/g; s/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z/TIME/g' "$1" 2>/dev/null
}

expect() { # expect <verdict> [all the words the reader gets]
  local held=yes
  [ "$STATUS" -eq 0 ] && [ "$VERDICT" = "$1" ] && [ "$SAID" = "${2:-}" ] || held=no
  say "$held" "$NAME" "wanted: $1 | ${2:-no words}" "got:    ${VERDICT:-no verdict} (exit $STATUS) | ${SAID:-no words}" "$(tail -4 "$CASE/log")"
}

# What happens to the issue.
issue() { printf '[{"number":%s,"title":"%s","author":{"is_bot":%s}}]\n' "$1" "$2" "$3" > "$CASE/issues.json"; }
did() { # did <name> <step> <the calls to gh it should have made, or nothing>
  run_step "$2"; local status=$? calls held=yes
  calls="$(cat "$CASE/gh.log" 2>/dev/null)"
  [ "$status" -eq 0 ] && [ "$calls" = "$3" ] || held=no
  say "$held" "$1" "wanted: ${3:-no call}" "got:    ${calls:-no call} (exit $status)" "$(tail -4 "$CASE/log")"
}
says() { # says <name> <file> <first line>
  local held=no first; first="$(plain "$CASE/$2" | head -1)"
  [ "$first" = "$3" ] && grep -qF "https://github.com/csnp/status/actions/runs/12345" "$CASE/$2" && held=yes
  say "$held" "$1" "wanted first: $3" "got first:    $first"
}

hang_together() { # how the steps hang together
  local step condition held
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
}

finish() {
  echo
  [ -z "${SHOW:-}" ] || cat "$ROOT/example.md"
  echo "passed $passed, failed $failed"
  [ "$failed" -eq 0 ]
}
