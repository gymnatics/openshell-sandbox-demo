#!/usr/bin/env bash
# Offline tests: no cluster, no network. Run from anywhere: bash tests/offline/run.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT" || exit 1

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/demo-offline.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# 1. bash -n on every shell script
syntax_bad=0
while IFS= read -r f; do
  bash -n "$f" || { syntax_bad=1; echo "  syntax error: $f"; }
done <<EOF_FILES
$(find . -name '*.sh' -not -path './node_modules/*' -not -path './.git/*')
EOF_FILES
[ "$syntax_bad" -eq 0 ] && ok "bash -n on all .sh files" || bad "bash -n on all .sh files"

# 2. render works offline
if DEMO_OFFLINE=true DEMO_APPS_DOMAIN=apps.example.com bash deploy.sh render >"$TMP/render.out" 2>"$TMP/render.err" \
   && grep -q '^kind: ConfigMap' "$TMP/render.out"; then
  ok "deploy.sh render works offline"
else
  bad "deploy.sh render works offline"
fi

# 3. -n overrides the namespace without sed
if grep -q 'namespace: other-ns' <<<"$(bash deploy.sh render -n other-ns 2>/dev/null)"; then
  ok "render -n NS sets the namespace"
else
  bad "render -n NS sets the namespace"
fi

# 4. dry-run deploy with a stub oc that fails on mutating verbs
mkdir -p "$TMP/bin"
cat > "$TMP/bin/oc" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_LOG"
for a in "$@"; do
  case "$a" in
    apply|create|delete|patch|replace|label|annotate|scale|rollout) echo "stub oc: mutating verb: $a" >&2; exit 99 ;;
  esac
done
if [ "${STUB_FAIL_GET:-0}" = "1" ]; then exit 1; fi
exit 0
STUB
chmod +x "$TMP/bin/oc"
export STUB_LOG="$TMP/oc.log"
: > "$STUB_LOG"
KUBECONFIG=/dev/null DEMO_DRY_RUN=true PATH="$TMP/bin:$PATH" bash deploy.sh deploy >"$TMP/dry.out" 2>&1
rc=$?
[ "$rc" -eq 0 ] && ok "dry-run deploy rc 0 with stub oc" || { bad "dry-run deploy rc 0 with stub oc (rc=$rc)"; cat "$TMP/dry.out"; }
if grep -Eq '(^| )(apply|create|delete|patch) ' "$STUB_LOG"; then
  bad "dry-run deploy made no mutating oc call"
else
  ok "dry-run deploy made no mutating oc call"
fi

# 5. verify TSV format (PASS and FAIL), exit 1 on FAIL
PATH="$TMP/bin:$PATH" bash deploy.sh verify >"$TMP/v-pass.tsv" 2>/dev/null; rc=$?
if [ "$rc" -eq 0 ] && awk -F'\t' 'NF!=5 || $3!~/^(PASS|WARN|FAIL|SKIP)$/ {exit 1}' "$TMP/v-pass.tsv" && [ -s "$TMP/v-pass.tsv" ]; then
  ok "verify TSV has 5 fields, rc 0 on PASS"
else
  bad "verify TSV has 5 fields, rc 0 on PASS (rc=$rc)"
fi
STUB_FAIL_GET=1 PATH="$TMP/bin:$PATH" bash deploy.sh verify >"$TMP/v-fail.tsv" 2>/dev/null; rc=$?
if [ "$rc" -eq 1 ] && grep -q "	FAIL	" "$TMP/v-fail.tsv"; then
  ok "verify exits 1 and reports FAIL"
else
  bad "verify exits 1 and reports FAIL (rc=$rc)"
fi
: > "$TMP/results.tsv"
TOOLKIT_OPS_RESULTS="$TMP/results.tsv" PATH="$TMP/bin:$PATH" bash deploy.sh verify >"$TMP/v-out.txt" 2>/dev/null
if [ -s "$TMP/results.tsv" ] && [ ! -s "$TMP/v-out.txt" ]; then
  ok "verify writes to TOOLKIT_OPS_RESULTS when set"
else
  bad "verify writes to TOOLKIT_OPS_RESULTS when set"
fi

# 6. local-only planning docs are ignored
ignored="$(git check-ignore PRD.md Decisions.md prd.md decisions.md 2>/dev/null | wc -l | tr -d ' ')"
[ "$ignored" = "4" ] && ok "PRD.md/Decisions.md (any case) ignored" || bad "PRD.md/Decisions.md (any case) ignored"

echo "$PASS/$((PASS + FAIL)) passed"
[ "$FAIL" -eq 0 ]
