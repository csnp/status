# What the two lists of breakages share: mutations.sh beside this file, and the one in
# test/portal-health. Sourced, never run. The caller sets WF, the workflow, and CASES, the
# cases that have to notice.
#
# A change that altered nothing, or left a file that is not YAML, proves nothing and counts
# as not caught. If the unbroken check does not pass, nothing that follows means anything,
# so this stops there.

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT

bash "$CASES" "$WF" > "$ROOT/log" 2>&1 || { echo "the unbroken check does not pass:"; tail -20 "$ROOT/log"; exit 1; }
echo "the unbroken check passes"

caught=0; missed=0
broken() { # broken <what is wrong with it> <the text to change> <what it becomes>
  local result
  if ! python3 - "$WF" "$ROOT/broken.yml" "$2" "$3" <<'EOF'
import sys
import yaml
source, target, old, new = sys.argv[1:]
text = open(source).read()
changed = text.replace(old, new)
yaml.safe_load(changed)
open(target, "w").write(changed)
sys.exit(changed == text)
EOF
  then result="NOT TESTED"
  elif STOP=1 bash "$CASES" "$ROOT/broken.yml" > "$ROOT/log" 2>&1; then result="MISSED"
  else result="caught"; fi
  if [ "$result" = caught ]; then caught=$((caught + 1)); else missed=$((missed + 1)); fi
  printf '  %-10s %-45s by: %s\n' "$result" "$1" "$(sed -n 's/^  FAIL  //p' "$ROOT/log")"
}

summary() { echo; echo "caught $caught, not caught $missed"; [ "$missed" -eq 0 ]; }
