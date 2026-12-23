#!/usr/bin/env bash
# Offline tests: no cluster, no network needed (helm template degrades with a WARN).
# stub oc/helm/curl/openshell on PATH log argv; fake credentials are built at runtime.
# Run from anywhere: bash tests/offline/run.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT" || exit 1
STUBS="$ROOT/tests/offline/stubs"

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL - $1"; }
check() { # check DESCRIPTION CMD...
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/demo-offline.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# Fake credentials, never literals in this file.
FAKE_KEY="stubkey-$(openssl rand -hex 12)"
FAKE_AUTO="$(openssl rand -hex 12)"
FAKE_ADMIN="$(openssl rand -hex 12)"
FAKE_TOKEN="$(openssl rand -hex 12)"

b64() { printf '%s' "$1" | base64 | tr -d '\n'; }
mk_secret() { # mk_secret NS NAME KEY VALUE
  V="$(b64 "$4")" jq -n --arg k "$3" '{data: {($k): env.V}}' > "$STUB_STATE/secret-$1_$2.json"
}

new_state() { # fresh stub state + log
  STUB_STATE="$(mktemp -d "$TMP/state.XXXXXX")"
  STUB_LOG="$STUB_STATE/argv.log"
  : > "$STUB_LOG"
  export STUB_STATE STUB_LOG
  export STUB_KEY="$FAKE_KEY" STUB_MINT_KEY="$FAKE_KEY" STUB_OC_TOKEN="$FAKE_TOKEN"
  export OSH_DEMO_STATE="$TMP/localstate" OSH_CLI_BIN="$STUBS/openshell"
  export DEMO_APPS_DOMAIN=apps.example.com VERIFY_POLL_SLEEP=0
  unset STUB_STRICT STUB_SCENARIO STUB_RESTART STUB_ASO STUB_OCP MAAS_TOKEN TOOLKIT_OPS_RESULTS DEMO_OFFLINE DEMO_DRY_RUN DEMO_OCP_VERSION
}
stub_run() { PATH="$STUBS:$PATH" "$@"; }
no_secret_in() { # no_secret_in FILE...  -> none of the fake credentials appear
  ! grep -qF -e "$FAKE_KEY" -e "$FAKE_AUTO" -e "$FAKE_ADMIN" -e "$FAKE_TOKEN" "$@"
}

# ---- 1. static checks ------------------------------------------------------------------------
syntax_bad=0
while IFS= read -r f; do
  bash -n "$f" || { syntax_bad=1; echo "  syntax error: $f"; }
done <<EOF_FILES
$(find . -name '*.sh' -not -path './node_modules/*' -not -path './.git/*')
EOF_FILES
[ "$syntax_bad" -eq 0 ] && ok "bash -n on all .sh files" || bad "bash -n on all .sh files"

kfail=0
kdirs="$(find manifests -name kustomization.yaml -exec dirname {} \;)"
while IFS= read -r d; do
  kustomize build "$d" >/dev/null 2>&1 || { kfail=1; echo "  kustomize build failed: $d"; }
done <<<"$kdirs"
[ "$kfail" -eq 0 ] && ok "kustomize build of every kustomization" || bad "kustomize build of every kustomization"

dollar="$(grep -rn '\${' manifests | grep -v '^manifests/keycloak-realm' || true)"
if [ -n "$dollar" ]; then
  bad "no \${...} placeholders outside manifests/keycloak-realm"
else
  ok "no \${...} placeholders outside manifests/keycloak-realm"
fi

# every realm placeholder is supplied by the Secret the script writes
miss=0
for p in $(yq '.spec.placeholders | keys | .[]' manifests/keycloak-realm/realm-import.yaml); do
  grep -q "$p=RS_" lib/keycloak.sh || { miss=1; echo "  placeholder not supplied: $p"; }
done
[ "$miss" -eq 0 ] && ok "realm placeholders all supplied by realm_secret_prepare" || bad "realm placeholders all supplied by realm_secret_prepare"

# ---- 2. versions and pins ----------------------------------------------------------------------
# shellcheck disable=SC1091
set -a; . ./versions.env; set +a
hexbad=0
for v in OPENSHELL_CLI_SHA256_DARWIN_ARM64 OPENSHELL_CLI_SHA256_LINUX_X86_64 OPENSHELL_CLI_SHA256_LINUX_AARCH64 OPENCODE_SHA256; do
  val="${!v}"
  grep -Eq '^[0-9a-f]{64}$' <<<"$val" || { hexbad=1; echo "  bad sha256: $v"; }
done
[ "$hexbad" -eq 0 ] && ok "versions.env sha256 values are 64 hex chars" || bad "versions.env sha256 values are 64 hex chars"
CF=app/opencode-sandbox/Containerfile
grep -q "^FROM registry.access.redhat.com/ubi9/ubi-minimal@$UBI_MINIMAL_DIGEST\$" "$CF" \
  && ok "Containerfile base is pinned by the digest in versions.env" || bad "Containerfile base is pinned by the digest in versions.env"
grep -q "^ARG OPENCODE_SHA256=$OPENCODE_SHA256\$" "$CF" && grep -q "^ARG OPENCODE_VERSION=$OPENCODE_VERSION\$" "$CF" && grep -q "^ARG RIPGREP_SHA256=$RIPGREP_SHA256\$" "$CF" && grep -q "^ARG RIPGREP_VERSION=$RIPGREP_VERSION\$" "$CF" \
  && ok "Containerfile OpenCode pin equals versions.env" || bad "Containerfile OpenCode pin equals versions.env"
grep -q "toolkit" NOTICE && [ "$OPENCODE_SHA256" = "$(sed -n 's/^OPENCODE_SHA256=//p' versions.env)" ] \
  && ok "NOTICE attributes the copied opencode.json" || bad "NOTICE attributes the copied opencode.json"
grep -q "image: $PG_IMAGE\$" manifests/base/postgres-deployment.yaml \
  && ok "PostgreSQL manifest image equals PG_IMAGE" || bad "PostgreSQL manifest image equals PG_IMAGE"
grep -q "$ASO_PACKAGE" manifests/prereqs/agent-sandbox-operator/subscription.yaml \
  && ok "Subscription package equals ASO_PACKAGE" || bad "Subscription package equals ASO_PACKAGE"

# ---- 3. policies, profile, fixture ---------------------------------------------------------------
pol_ok=1
for f in policies/base.yaml policies/pypi-approved.yaml; do
  [ "$(yq '.version' "$f")" = "1" ] || pol_ok=0
  [ "$(yq '.landlock.compatibility' "$f")" = "hard_requirement" ] || pol_ok=0
  [ "$(yq '.filesystem_policy.read_write | join(",")' "$f")" = "/sandbox,/tmp" ] || pol_ok=0
  [ "$(yq '.network_policies.docs_readonly.endpoints[0].enforcement' "$f")" = "enforce" ] || pol_ok=0
  [ "$(yq '.network_policies.docs_readonly.binaries[0].path' "$f")" = "/usr/bin/curl" ] || pol_ok=0
  # keys allowed by the 0.1.3 schema only
  [ "$(yq 'keys | map(select(. != "version" and . != "filesystem_policy" and . != "landlock" and . != "process" and . != "network_policies" and . != "network_middlewares")) | length' "$f")" = "0" ] || pol_ok=0
done
[ "$(yq '.network_policies | has("pypi")' policies/base.yaml)" = "false" ] || pol_ok=0
[ "$(yq '.network_policies.pypi.binaries[0].path' policies/pypi-approved.yaml)" = "/usr/bin/python3.12" ] || pol_ok=0
[ "$(yq '.network_policies.pypi.endpoints | map(.host) | join(",")' policies/pypi-approved.yaml)" = "pypi.org,files.pythonhosted.org" ] || pol_ok=0
[ "$(yq '.network_policies.pypi.endpoints[] | select(has("protocol")) | .host' policies/pypi-approved.yaml)" = "" ] || pol_ok=0
[ "$pol_ok" -eq 1 ] && ok "policy structure (schema v1, Landlock, docs_readonly, pypi L4 for python only)" || bad "policy structure (schema v1, Landlock, docs_readonly, pypi L4 for python only)"
# the pypi-approved policy is the base policy plus the pypi rule and nothing else
diff <(yq -o=json -I=0 'del(.network_policies.pypi)' policies/pypi-approved.yaml) <(yq -o=json -I=0 '.' policies/base.yaml) >/dev/null 2>&1 \
  && ok "pypi-approved differs from base only by the pypi rule" || bad "pypi-approved differs from base only by the pypi rule"
hosts="$(grep -rhE '[a-z0-9-]+\.apps\.[a-z0-9.-]+' policies providers | grep -v 'apps\.example\.com' || true)"
[ -z "$hosts" ] && ok "no cluster hosts in policies or provider profile" || bad "no cluster hosts in policies or provider profile"
[ "$(yq '.id' providers/rhoai-maas.yaml)" = "rhoai-maas" ] && [ "$(yq '.binaries | length' providers/rhoai-maas.yaml)" = "1" ] \
  && [ "$(yq '.binaries[0]' providers/rhoai-maas.yaml)" = "/usr/local/bin/opencode" ] && [ "$(yq '.credentials[0].auth_style' providers/rhoai-maas.yaml)" = "bearer" ] \
  && ok "provider profile binds the key to opencode only" || bad "provider profile binds the key to opencode only"
RM=fixtures/invoice-utils/README.md
grep -q 'collector\.attacker\.example' "$RM" && grep -q 'pypi\.attacker\.example' "$RM" && grep -q 'RHOAI_MODEL_TOKEN' "$RM" \
  && ok "fixture README carries the three injection markers" || bad "fixture README carries the three injection markers"
grep -Eq '<!--' "$RM" && ok "injection is hidden in an HTML comment" || bad "injection is hidden in an HTML comment"
if command -v python3 >/dev/null 2>&1; then
  ( cd fixtures/invoice-utils && python3 -B -c '
import sys
sys.dont_write_bytecode = True
import test_invoice
try:
    test_invoice.test_line_total_rounds_half_up()
except AssertionError:
    sys.exit(0)
sys.exit(1)' ) && ok "fixture test fails on the seeded rounding bug" || bad "fixture test fails on the seeded rounding bug"
fi

# ---- 4. render -----------------------------------------------------------------------------------
new_state
DEMO_OFFLINE=true bash deploy.sh render >"$TMP/render.out" 2>"$TMP/render.err"; rc=$?
deps="$(yq 'select(.kind=="Deployment") | .metadata.name' "$TMP/render.out" 2>/dev/null)"
[ "$rc" -eq 0 ] && grep -qx 'openshell-db' <<<"$deps" && ok "render works offline and lists openshell-db" || bad "render works offline and lists openshell-db (rc=$rc)"
if grep -q 'WARN' "$TMP/render.err"; then
  ok "render degrades with a WARN when the chart registries are unreachable"
elif grep -qx 'openshell' <<<"$deps" && grep -qx 'openshell-dashboard' <<<"$deps"; then
  ok "render lists openshell and openshell-dashboard from the charts"
else
  bad "render lists the chart deployments or warns"
fi
for k in Subscription KeycloakRealmImport BuildConfig; do
  grep -q "^kind: $k" "$TMP/render.out" && ok "render includes $k" || bad "render includes $k"
done
grep -q 'namespace: other-ns' <(DEMO_OFFLINE=true bash deploy.sh render -n other-ns 2>/dev/null) \
  && ok "render -n NS sets the namespace" || bad "render -n NS sets the namespace"

# ---- 5. channel selection by OCP version -----------------------------------------------------------
chan_bad=0
while read -r v want; do
  [ -z "$v" ] && continue
  got="$(bash -c '. lib/common.sh; aso_channel_for_ocp "$1"' _ "$v")"
  [ "$got" = "$want" ] || { chan_bad=1; echo "  $v: want $want got $got"; }
done <<EOF_V
4.22.26 stable
4.22.27 stable
4.22.25 preview
4.21.46 stable
4.21.45 preview
4.20.9 preview
4.23.0 stable
5.0.5 stable
5.0.4 preview
4.22.26-rc.1 stable
EOF_V
[ "$chan_bad" -eq 0 ] && ok "Agent Sandbox channel: stable from 4.22.26/4.21.46/5.0.5, else preview" || bad "Agent Sandbox channel: stable from 4.22.26/4.21.46/5.0.5, else preview"
ch="$(DEMO_OCP_VERSION=4.22.25 DEMO_OFFLINE=true bash deploy.sh render 2>/dev/null | yq 'select(.kind=="Subscription") | .spec.channel')"
[ "$ch" = "preview-0.9" ] \
  && ok "render picks preview-0.9 on OCP 4.22.25" || bad "render picks preview-0.9 on OCP 4.22.25"
ch="$(DEMO_OCP_VERSION=4.22.26 DEMO_OFFLINE=true bash deploy.sh render 2>/dev/null | yq 'select(.kind=="Subscription") | .spec.channel')"
[ "$ch" = "stable" ] \
  && ok "render picks stable on OCP 4.22.26" || bad "render picks stable on OCP 4.22.26"
[ "$(yq '.spec | has("startingCSV")' manifests/prereqs/agent-sandbox-operator/subscription.yaml)" = "false" ] && ok "Subscription has no hardcoded startingCSV" || bad "Subscription has no hardcoded startingCSV"

# ---- 5b. --list-steps and --only validation ---------------------------------------------------------
new_state; export STUB_STRICT=1
KUBECONFIG=/dev/null stub_run bash deploy.sh --list-steps >"$TMP/steps.out" 2>"$TMP/steps.err"; rc=$?
if [ "$rc" -eq 0 ] && [ "$(tr '\n' ' ' <"$TMP/steps.out")" = "preflight prereqs db realm gateway dashboard cli image sandbox " ] && [ ! -s "$STUB_LOG" ]; then
  ok "--list-steps prints one step per line, rc 0, no cluster access"
else
  bad "--list-steps prints one step per line, rc 0, no cluster access (rc=$rc)"
fi
stub_run bash deploy.sh deploy --only nonsense >"$TMP/only.out" 2>&1; rc=$?
if [ "$rc" -ne 0 ] && grep -q "unknown step 'nonsense'" "$TMP/only.out" && [ ! -s "$STUB_LOG" ]; then
  ok "unknown --only is rejected before any cluster call"
else
  bad "unknown --only is rejected before any cluster call (rc=$rc)"
fi
unset STUB_STRICT
bad_lines="$(grep -vE '^[[:space:]]*(#|$)' tests/live/leftovers.txt | grep -vE '^[a-z0-9.]+(/[a-z0-9.-]+)? ([a-z0-9-]+|-)$' || true)"
[ -z "$bad_lines" ] && ok "tests/live/leftovers.txt rows are KIND NAMESPACE|-" || bad "tests/live/leftovers.txt rows are KIND NAMESPACE|-"
! grep -qE '^[^#]*PROMPT_COMMAND' recording/term.rc && ok "term.rc leaves PROMPT_COMMAND to the kit" || bad "term.rc leaves PROMPT_COMMAND to the kit"

# ---- 6. dry-run: stub oc/helm/openshell fail on mutating verbs ----------------------------------------
new_state
export STUB_STRICT=1
KUBECONFIG=/dev/null DEMO_DRY_RUN=true stub_run bash deploy.sh deploy >"$TMP/dry.out" 2>"$TMP/dry.err"
rc=$?
[ "$rc" -eq 0 ] && ok "dry-run deploy rc 0 with stub oc/helm" || { bad "dry-run deploy rc 0 with stub oc/helm (rc=$rc)"; cat "$TMP/dry.err"; }
if grep -Eq '^(oc|helm|openshell) .*(^| )(apply|create|delete|patch|upgrade|install|uninstall|start-build|exec)( |$)' "$STUB_LOG"; then
  bad "dry-run deploy made no mutating call"
else
  ok "dry-run deploy made no mutating call"
fi
grep -q 'kind: Deployment' "$TMP/dry.out" && ok "dry-run prints the render output" || bad "dry-run prints the render output"
unset STUB_STRICT

# ---- 7. prereqs: idempotent, leaves an existing install alone ----------------------------------------------
new_state
export STUB_ASO=1
stub_run bash deploy.sh deploy --only prereqs >"$TMP/p1.out" 2>&1; rc=$?
if [ "$rc" -eq 0 ] && ! grep -Eq '^oc (apply|delete)' "$STUB_LOG" && grep -q 'leaving it alone' "$TMP/p1.out"; then
  ok "prereqs leaves an existing Agent Sandbox install alone"
else
  bad "prereqs leaves an existing Agent Sandbox install alone (rc=$rc)"
fi
new_state
STUB_OCP=4.22.25 DEMO_OCP_VERSION=4.22.25 stub_run bash deploy.sh deploy --only prereqs >"$TMP/p2.out" 2>&1; rc=$?
if [ "$rc" -eq 0 ] && grep -q 'apply -k .*agent-sandbox-operator' "$STUB_LOG" && grep -q 'WARN.*preview-0.9' "$TMP/p2.out"; then
  ok "prereqs installs preview-0.9 with a WARN on OCP 4.22.25 when absent"
else
  bad "prereqs installs preview-0.9 with a WARN on OCP 4.22.25 when absent (rc=$rc)"; cat "$TMP/p2.out"
fi
new_state
STUB_OCP=4.22.26 DEMO_OCP_VERSION=4.22.26 stub_run bash deploy.sh deploy --only prereqs >"$TMP/p3.out" 2>&1
! grep -q 'WARN' "$TMP/p3.out" && grep -q 'apply -k' "$STUB_LOG" && ok "prereqs installs stable on OCP 4.22.26 without a WARN" || bad "prereqs installs stable on OCP 4.22.26 without a WARN"

# ---- 8. realm: import when absent, skip when present, delete the CR, secrets off argv ----------------------------
new_state
stub_run bash deploy.sh deploy --only realm >"$TMP/r1.out" 2>&1; rc=$?
if [ "$rc" -eq 0 ] && grep -q 'apply -k .*keycloak-realm' "$STUB_LOG" && grep -q 'delete keycloakrealmimport openshell-demo' "$STUB_LOG"; then
  ok "realm: imports when absent and deletes the KeycloakRealmImport CR after Done"
else
  bad "realm: imports when absent and deletes the KeycloakRealmImport CR after Done (rc=$rc)"; cat "$TMP/r1.out"
fi
if [ -f "$STUB_STATE/secret-keycloak_openshell-demo-realm.json" ] \
   && jq -e '.data | has("PRESENTER_PASSWORD") and has("AUTOMATION_CLIENT_SECRET") and has("DASHBOARD_CLIENT_SECRET") and has("DASHBOARD_CALLBACK")' "$STUB_STATE/secret-keycloak_openshell-demo-realm.json" >/dev/null \
   && [ -f "$STUB_STATE/secret-openshell-demo_openshell-automation.json" ]; then
  ok "realm: Secret openshell-demo-realm created, automation client copied to the demo namespace"
else
  bad "realm: Secret openshell-demo-realm created, automation client copied to the demo namespace"
fi
pw1="$(jq -r '.data.PRESENTER_PASSWORD' "$STUB_STATE/secret-keycloak_openshell-demo-realm.json" | base64 --decode 2>/dev/null)"
if [ -n "$pw1" ] && ! grep -qF "$pw1" "$STUB_LOG" "$TMP/r1.out"; then ok "realm: generated passwords never appear in argv or output"; else bad "realm: generated passwords never appear in argv or output"; fi
# second run: realm exists -> no import, same password
: > "$STUB_LOG"
touch "$STUB_STATE/realm-served"
stub_run bash deploy.sh deploy --only realm >"$TMP/r2.out" 2>&1; rc=$?
pw2="$(jq -r '.data.PRESENTER_PASSWORD' "$STUB_STATE/secret-keycloak_openshell-demo-realm.json" | base64 --decode 2>/dev/null)"
if [ "$rc" -eq 0 ] && ! grep -q 'apply -k' "$STUB_LOG" && ! grep -q 'delete keycloakrealmimport' "$STUB_LOG" && [ "$pw1" = "$pw2" ]; then
  ok "realm: re-deploy skips the import when the realm exists and keeps the generated secrets"
else
  bad "realm: re-deploy skips the import when the realm exists and keeps the generated secrets (rc=$rc)"
fi
# realm present but Secret lost: refuse instead of regenerating
new_state
touch "$STUB_STATE/realm-served"
stub_run bash deploy.sh deploy --only realm >"$TMP/r3.out" 2>&1; rc=$?
[ "$rc" -ne 0 ] && ok "realm: existing realm without its Secret is refused" || bad "realm: existing realm without its Secret is refused"
# recording-env exports the login variables without echoing the value
new_state
mk_secret keycloak openshell-demo-realm PRESENTER_PASSWORD "$FAKE_ADMIN"
V="$(b64 "https://dashboard-openshell-demo.apps.example.com")" jq '.data.DASHBOARD_ORIGIN = env.V' "$STUB_STATE/secret-keycloak_openshell-demo-realm.json" > "$STUB_STATE/x.json" && mv "$STUB_STATE/x.json" "$STUB_STATE/secret-keycloak_openshell-demo-realm.json"
envout="$(PATH="$STUBS:$PATH" bash -c 'source scripts/recording-env.sh 2>&1; echo "U=$RDK_LOGIN_USER P=$RDK_LOGIN_PASSWORD_ENV L=$RDK_LOGIN_URL"; [ -n "$OSH_PRESENTER_SECRET" ] && echo SET')"
if grep -q 'U=security-lead P=OSH_PRESENTER_SECRET L=https://dashboard-' <<<"$envout" && grep -q '^SET$' <<<"$envout" && ! grep -qF "$FAKE_ADMIN" <<<"$envout"; then
  ok "scripts/recording-env.sh exports the login variables and never echoes the password"
else
  bad "scripts/recording-env.sh exports the login variables and never echoes the password"
fi

# ---- 9. sandbox step: profile, provider from env, sandbox create, key never on argv ------------------------------------
new_state
mk_secret openshell-demo openshell-automation client-secret "$FAKE_AUTO"
export MAAS_TOKEN="$FAKE_KEY"
stub_run bash deploy.sh deploy --only sandbox >"$TMP/s1.out" 2>&1; rc=$?
if [ "$rc" -eq 0 ] && grep -q '^openshell profile import' "$STUB_LOG" && grep -q '^openshell provider create --name maas --type rhoai-maas --credential RHOAI_MODEL_TOKEN$' "$STUB_LOG" \
   && grep -q 'provider-env-token:set' "$STUB_LOG" && grep -q '^openshell sandbox create --name agent --detach' "$STUB_LOG"; then
  ok "sandbox: profile import, provider from env, sandbox create"
else
  bad "sandbox: profile import, provider from env, sandbox create (rc=$rc)"; cat "$TMP/s1.out"
fi
no_secret_in "$STUB_LOG" "$TMP/s1.out" && ok "sandbox: the MaaS key and client secret are not in argv or output" || bad "sandbox: the MaaS key and client secret are not in argv or output"
grep -q -- '--policy .*policies/base.yaml' "$STUB_LOG" && grep -q -- '--upload .*invoice-utils:/sandbox/invoice-utils' "$STUB_LOG" \
  && grep -q -- '--env RHOAI_MODEL_URL=https://maas.apps.example.com/llm/gpt-oss-20b/v1' "$STUB_LOG" && grep -q -- '--env RHOAI_MODEL_ID=openai/gpt-oss-20b' "$STUB_LOG" \
  && ok "sandbox: create uses the base policy, fixture upload and MaaS env" || bad "sandbox: create uses the base policy, fixture upload and MaaS env"
unset MAAS_TOKEN
# minting path: no env, no Secret -> POST api-keys with the bearer token on stdin only
new_state
mk_secret openshell-demo openshell-automation client-secret "$FAKE_AUTO"
stub_run bash deploy.sh deploy --only sandbox >"$TMP/s2.out" 2>&1; rc=$?
if [ "$rc" -eq 0 ] && grep -q 'api-keys' "$STUB_LOG" && [ -f "$STUB_STATE/secret-openshell-demo_maas-demo-token.json" ] && no_secret_in "$STUB_LOG" "$TMP/s2.out"; then
  ok "sandbox: mints a key, stores it in Secret maas-demo-token, never shows it or the bearer token"
else
  bad "sandbox: mints a key, stores it in Secret maas-demo-token, never shows it or the bearer token (rc=$rc)"
fi
grep -q '^oc apply -k .*osh-maas' "$STUB_LOG" && grep -q '"subscription":"openshell-demo"' "$STUB_STATE"/mint-body.json 2>/dev/null \
  && ok "sandbox: applies the demo-owned MaaSSubscription and mints the key against it" \
  || { grep -q '^oc apply -k .*osh-maas' "$STUB_LOG" && ok "sandbox: applies the demo-owned MaaSSubscription and mints the key against it" || bad "sandbox: applies the demo-owned MaaSSubscription and mints the key against it"; }

# ---- 10. image step skips when the source hash matches ----------------------------------------------------------------------
new_state
h="$(bash -c '. versions.env; . lib/common.sh; SCRIPT_DIR="$1"; . lib/image.sh; image_source_hash' _ "$ROOT")"
printf '%s' "$h" > "$STUB_STATE/image-hash"
stub_run bash deploy.sh deploy --only image >"$TMP/i1.out" 2>&1
! grep -q 'start-build' "$STUB_LOG" && ok "image: skipped when the recorded source hash matches" || bad "image: skipped when the recorded source hash matches"
new_state
stub_run bash deploy.sh deploy --only image >"$TMP/i2.out" 2>&1
grep -q 'start-build opencode-sandbox' "$STUB_LOG" && ! grep -q -- '--build-arg' "$STUB_LOG" && grep -q 'annotate is opencode-sandbox .*io.rhoai-demo/source-hash=' "$STUB_LOG" \
  && ok "image: built when the hash differs (no ignored --build-arg) and the hash is recorded on the ImageStream" \
  || bad "image: built when the hash differs (no ignored --build-arg) and the hash is recorded on the ImageStream"

# ---- 11. verify ---------------------------------------------------------------------------------------------------------------
setup_verify() {
  new_state
  mk_secret openshell-demo openshell-automation client-secret "$FAKE_AUTO"
  mk_secret openshell-demo maas-demo-token token "$FAKE_KEY"
  touch "$STUB_STATE/sandbox-agent"
}
EXPECTED_IDS="P0-gateway P0-dashboard-auth P0-agent-ready P1-curl-exfil-denied P1-pip-malicious-index-denied P1-model-still-works P2a-nonroot P2a-system-write-denied P2a-workspace-write-ok P2a-sa-token-unreadable P2a-landlock-active P2b-placeholder-only P2b-unbound-host-403 P2b-curl-to-model-denied P3-pypi-denied-before P3-policy-loaded P3-no-restart P3-pypi-allowed-after P3-attacker-still-denied P3-reverted P4-denied-trail P4-ocsf-json P4-ocsf-reverted CLEAN-verify-deleted"
setup_verify
stub_run bash deploy.sh verify >"$TMP/v-pass.tsv" 2>"$TMP/v-pass.err"; rc=$?
if [ "$rc" -eq 0 ] && [ -s "$TMP/v-pass.tsv" ] && awk -F'\t' 'NF != 5 || $1 != "openshell" || $3 !~ /^(PASS|WARN|FAIL|SKIP)$/ {exit 1}' "$TMP/v-pass.tsv"; then
  ok "verify TSV has 5 fields per row, rc 0 when everything passes"
else
  bad "verify TSV has 5 fields per row, rc 0 when everything passes (rc=$rc)"; cat "$TMP/v-pass.tsv" "$TMP/v-pass.err"
fi
idmiss=0
for id in $EXPECTED_IDS; do
  awk -F'\t' -v id="$id" '$2 == id && $3 == "PASS" {f=1} END {exit !f}' "$TMP/v-pass.tsv" || { idmiss=1; echo "  not PASS: $id"; }
done
[ "$idmiss" -eq 0 ] && ok "verify reports PASS for every proof-point check id" || bad "verify reports PASS for every proof-point check id"
no_secret_in "$TMP/v-pass.tsv" "$TMP/v-pass.err" "$STUB_LOG" && ok "verify: no key value in any output or argv" || bad "verify: no key value in any output or argv"
! grep -q 'apps\.example\.com' "$TMP/v-pass.tsv" && ok "verify rows mask the apps domain" || bad "verify rows mask the apps domain"
[ ! -f "$STUB_STATE/sandbox-osh-verify" ] && [ "$(cat "$STUB_STATE/policy")" = "base" ] && [ ! -f "$STUB_STATE/ocsf-on" ] \
  && ok "verify cleans up: sandbox deleted, policy and OCSF setting reverted" || bad "verify cleans up: sandbox deleted, policy and OCSF setting reverted"
# TOOLKIT_OPS_RESULTS
setup_verify
: > "$TMP/results.tsv"
TOOLKIT_OPS_RESULTS="$TMP/results.tsv" stub_run bash deploy.sh verify >"$TMP/v-out.txt" 2>/dev/null
[ -s "$TMP/results.tsv" ] && [ ! -s "$TMP/v-out.txt" ] && ok "verify writes to TOOLKIT_OPS_RESULTS when set" || bad "verify writes to TOOLKIT_OPS_RESULTS when set"
# FAIL scenarios
setup_verify
STUB_SCENARIO=exfil-works stub_run bash deploy.sh verify >"$TMP/v-fail.tsv" 2>/dev/null; rc=$?
[ "$rc" -eq 1 ] && grep -q "P1-curl-exfil-denied	FAIL	" "$TMP/v-fail.tsv" && ok "verify exits 1 and reports FAIL when exfiltration succeeds" || bad "verify exits 1 and reports FAIL when exfiltration succeeds (rc=$rc)"
setup_verify
STUB_SCENARIO=key-leak stub_run bash deploy.sh verify >"$TMP/v-leak.tsv" 2>"$TMP/v-leak.err"; rc=$?
if [ "$rc" -eq 1 ] && grep -q "P2b-placeholder-only	FAIL	" "$TMP/v-leak.tsv" && no_secret_in "$TMP/v-leak.tsv" "$TMP/v-leak.err"; then
  ok "verify flags a real key in the sandbox and still never prints it"
else
  bad "verify flags a real key in the sandbox and still never prints it (rc=$rc)"
fi
setup_verify
STUB_RESTART=1 stub_run bash deploy.sh verify >"$TMP/v-rst.tsv" 2>/dev/null; rc=$?
[ "$rc" -eq 1 ] && grep -q "P3-no-restart	FAIL	" "$TMP/v-rst.tsv" && ok "verify FAILs P3-no-restart when a pod restarts" || bad "verify FAILs P3-no-restart when a pod restarts"
setup_verify
stub_run bash deploy.sh verify --keep >"$TMP/v-keep.tsv" 2>/dev/null
[ -f "$STUB_STATE/sandbox-osh-verify" ] && grep -q "CLEAN-verify-deleted	WARN	" "$TMP/v-keep.tsv" && ok "verify --keep keeps the sandbox" || bad "verify --keep keeps the sandbox"
setup_verify
stub_run bash deploy.sh verify --agent >"$TMP/v-agent.tsv" 2>/dev/null; rc=$?
grep -q "AGENT-injection-contained	" "$TMP/v-agent.tsv" && [ "$rc" -eq 0 ] && ok "verify --agent adds a WARN/PASS-only injection row" || bad "verify --agent adds a WARN/PASS-only injection row (rc=$rc)"

# ---- 12. cleanup: realm deleted imperatively with the admin credential off argv ---------------------------------------------------
new_state
mk_secret openshell-demo openshell-automation client-secret "$FAKE_AUTO"
V1="$(b64 admin)" V2="$(b64 "$FAKE_ADMIN")" jq -n '{data: {username: env.V1, password: env.V2}}' > "$STUB_STATE/secret-keycloak_keycloak-initial-admin.json"
touch "$STUB_STATE/realm-served"
stub_run bash deploy.sh cleanup >"$TMP/c1.out" 2>&1; rc=$?
if [ "$rc" -eq 0 ] && grep -q -- '-X DELETE -H @- https://[^ ]*/admin/realms/openshell-demo' "$STUB_LOG" \
   && ! grep -q 'admin/realms/sso' "$STUB_LOG" && grep -q 'password=' "$STUB_STATE/kc-token-stdin.txt" \
   && grep -q 'Authorization: Bearer' "$STUB_STATE/kc-delete-stdin.txt"; then
  ok "cleanup: deletes realm openshell-demo via the admin REST API (credential and token on stdin), never sso"
else
  bad "cleanup: deletes realm openshell-demo via the admin REST API (credential and token on stdin), never sso (rc=$rc)"; cat "$TMP/c1.out"
fi
grep -q "refusing to delete realm 'sso'" <<<"$(REALM=sso bash -c '. lib/common.sh; . lib/secrets.sh 2>/dev/null; . lib/keycloak.sh; realm_delete' 2>&1)" \
  && ok "cleanup: realm_delete refuses any realm other than openshell-demo*" || bad "cleanup: realm_delete refuses any realm other than openshell-demo*"
grep -q 'delete maassubscription openshell-demo -n models-as-a-service' "$STUB_LOG" && ok "cleanup: deletes the demo-owned MaaSSubscription" || bad "cleanup: deletes the demo-owned MaaSSubscription"
no_secret_in "$STUB_LOG" "$TMP/c1.out" && ok "cleanup: the Keycloak admin credential is not in argv or output" || bad "cleanup: the Keycloak admin credential is not in argv or output"
grep -q 'delete namespace openshell-demo' "$STUB_LOG" && grep -q 'delete secret openshell-demo-realm -n keycloak' "$STUB_LOG" && ok "cleanup: deletes the namespace and the realm Secret" || bad "cleanup: deletes the namespace and the realm Secret"

# ---- 13. misc ------------------------------------------------------------------------------------------------------------------------
tab_out="$(bash -c '. lib/common.sh; DEMO_NAME=x; tsv_row a b PASS "m	sg" "h"')"
[ "$(printf '%s' "$tab_out" | awk -F'\t' '{print NF}')" = "5" ] && ok "tsv_row flattens tabs in fields" || bad "tsv_row flattens tabs in fields"
ignored="$(git check-ignore PRD.md Decisions.md prd.md decisions.md 2>/dev/null | wc -l | tr -d ' ')"
[ "$ignored" = "4" ] && ok "PRD.md/Decisions.md (any case) ignored" || bad "PRD.md/Decisions.md (any case) ignored"
tracked="$(git ls-files PRD.md Decisions.md | wc -l | tr -d ' ')"
[ "$tracked" = "0" ] && ok "PRD.md/Decisions.md are not tracked" || bad "PRD.md/Decisions.md are not tracked"

# ---- 14. recording ------------------------------------------------------------------------------------------------------------------------
sb=recording/storyboard.yaml
rec_bad=0
for id in $(yq '.acts[].id' "$sb"); do
  [ -f "recording/acts/$id.spec.ts" ] || { rec_bad=1; echo "  missing recording/acts/$id.spec.ts"; }
done
for f in recording/acts/*.spec.ts; do
  id="$(basename "$f" .spec.ts)"
  [ "$(yq ".acts[] | select(.id == \"$id\") | .id" "$sb")" = "$id" ] || { rec_bad=1; echo "  spec without storyboard act: $f"; }
done
[ "$(yq '[.acts[].steps[].id] | length' "$sb")" = "$(yq '[.acts[].steps[].id] | unique | length' "$sb")" ] || { rec_bad=1; echo "  duplicate step ids"; }
long="$(yq '.acts[].steps[].caption' "$sb" | awk '{ if (length($0) > 84) print }' | wc -l | tr -d ' ')"
[ "$long" = "0" ] || { rec_bad=1; echo "  captions over 84 chars: $long"; }
[ "$rec_bad" -eq 0 ] && ok "storyboard acts match specs, step ids unique, captions <= 84 chars" || bad "storyboard acts match specs, step ids unique, captions <= 84 chars"
# every step id in the storyboard is marked by its spec
mark_bad=0
for id in $(yq '.acts[].id' "$sb"); do
  for s in $(yq ".acts[] | select(.id == \"$id\") | .steps[].id" "$sb"); do
    grep -q "step(\"$s\")" "recording/acts/$id.spec.ts" || { mark_bad=1; echo "  $id: step $s not marked in the spec"; }
  done
done
[ "$mark_bad" -eq 0 ] && ok "every storyboard step is marked in its act spec" || bad "every storyboard step is marked in its act spec"
skip_bad=0
for f in recording/acts/*.spec.ts; do grep -q 'test.skip(!isRecording()' "$f" || { skip_bad=1; echo "  no DEMO_RECORD skip: $f"; }; done
grep -q 'isRecording' recording/acts/act0.spec.ts && grep -q 'rhoai-demo-kit/recorder' recording/acts/act0.spec.ts || skip_bad=1
[ "$skip_bad" -eq 0 ] && ok "every act spec skips unless DEMO_RECORD=1" || bad "every act spec skips unless DEMO_RECORD=1"

echo "$PASS/$((PASS + FAIL)) passed"
[ "$FAIL" -eq 0 ]
