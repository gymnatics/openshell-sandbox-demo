#!/usr/bin/env bash
# deploy.sh - standalone entrypoint for the openshell-sandbox demo.
#
#   deploy.sh deploy|verify|cleanup|status|render [-n NS] [--dry-run] [--only STEP]
#             verify:  [--agent] [--keep]       cleanup: [--with-prereqs]
#   deploy.sh --list-steps          # one deploy step per line, no cluster access
#
# Env: DEMO_NAMESPACE, DEMO_DRY_RUN, DEMO_OFFLINE, DEMO_APPS_DOMAIN, DEMO_OCP_VERSION,
#      TOOLKIT_OPS_RESULTS (verify writes TSV rows there, else stdout), MAAS_TOKEN, MAAS_KEY_TTL,
#      MAAS_INSECURE, OSH_DEMO_STATE (local state, default ~/.local/state/openshell-sandbox-demo),
#      OSH_CLI_BIN (use this openshell 0.1.3 binary instead of downloading one).
# Needs bash 3.2+, oc, helm >= 3.17.3, jq, yq v4, kustomize, openssl, curl, tar. No npm, no toolkit libs.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEMO_NAME="openshell-sandbox"
DEFAULT_NS="openshell-demo"

# shellcheck source=versions.env
. "$SCRIPT_DIR/versions.env"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/secrets.sh
. "$SCRIPT_DIR/lib/secrets.sh"
# shellcheck source=lib/keycloak.sh
. "$SCRIPT_DIR/lib/keycloak.sh"
# shellcheck source=lib/helm.sh
. "$SCRIPT_DIR/lib/helm.sh"
# shellcheck source=lib/cli.sh
. "$SCRIPT_DIR/lib/cli.sh"
# shellcheck source=lib/image.sh
. "$SCRIPT_DIR/lib/image.sh"
# shellcheck source=lib/maas.sh
. "$SCRIPT_DIR/lib/maas.sh"
# shellcheck source=lib/sandbox.sh
. "$SCRIPT_DIR/lib/sandbox.sh"
# shellcheck source=lib/verify.sh
. "$SCRIPT_DIR/lib/verify.sh"

STEPS="preflight prereqs db realm gateway dashboard cli image sandbox"

usage() {
  cat >&2 <<USAGE
Usage: deploy.sh <deploy|verify|cleanup|status|render> [-n NS] [--dry-run] [--only STEP]
                 verify:  [--agent] [--keep]
                 cleanup: [--with-prereqs]
       deploy.sh --list-steps
Steps for deploy (in order): $STEPS   (--only runs just that step)
USAGE
  exit 2
}

CMD=""
NS="${DEMO_NAMESPACE:-$DEFAULT_NS}"
DRY="${DEMO_DRY_RUN:-false}"
ONLY=""
AGENT=false
KEEP=false
WITH_PREREQS=false
LIST=false

while [ $# -gt 0 ]; do
  case "$1" in
    deploy|verify|cleanup|status|render) CMD="$1" ;;
    -n) [ $# -ge 2 ] || usage; NS="$2"; shift ;;
    --dry-run) DRY=true ;;
    --only) [ $# -ge 2 ] || usage; ONLY="$2"; shift ;;
    --agent) AGENT=true ;;
    --keep) KEEP=true ;;
    --with-prereqs) WITH_PREREQS=true ;;
    --list-steps) LIST=true ;;
    -h|--help) usage ;;
    *) warn "unknown argument: $1"; usage ;;
  esac
  shift
done
if [ "$LIST" = "true" ]; then
  for s in $STEPS; do printf '%s\n' "$s"; done
  exit 0
fi
[ -n "$CMD" ] || usage
if [ -n "$ONLY" ]; then
  case " $STEPS " in *" $ONLY "*) ;; *) die "unknown step '$ONLY' (steps: $STEPS)" ;; esac
fi
# A dry run never talks to a cluster: use the example domain unless one is given.
if is_dry && [ -z "${DEMO_APPS_DOMAIN:-}" ]; then DEMO_APPS_DOMAIN="apps.example.com"; export DEMO_APPS_DOMAIN; fi

STAGE=""
cleanup_stage() { [ -z "$STAGE" ] || rm -rf "$STAGE"; }
trap cleanup_stage EXIT

# Copy manifests/ to a temp dir; set the namespace with kustomize and the operator channel with yq
# (never sed or envsubst on checked-in files).
stage_manifests() {
  [ -z "$STAGE" ] || return 0
  require_cmd kustomize yq
  STAGE="$(mktemp -d "${TMPDIR:-/tmp}/${DEMO_NAME}.XXXXXX")"
  cp -R "$SCRIPT_DIR/manifests" "$STAGE/manifests"
  ( cd "$STAGE/manifests/overlays/default" && kustomize edit set namespace "$NS" )
  OVERLAY_DIR="$STAGE/manifests/overlays/default"
  PREREQ_DIR="$STAGE/manifests/prereqs/agent-sandbox-operator"
  if [ "$(aso_channel)" = "preview" ]; then
    CHANNEL="$ASO_CHANNEL_PREVIEW"
  else
    CHANNEL="$ASO_CHANNEL_STABLE"
  fi
  CHANNEL="$CHANNEL" yq -i '.spec.channel = strenv(CHANNEL)' "$PREREQ_DIR/subscription.yaml"
}

# ocp_version -> cluster version (DEMO_OCP_VERSION wins; empty when unknown/offline)
ocp_version() {
  if [ -n "${DEMO_OCP_VERSION:-}" ]; then printf '%s\n' "$DEMO_OCP_VERSION"; return 0; fi
  [ "${DEMO_OFFLINE:-false}" = "true" ] && return 0
  is_dry && return 0
  oc get clusterversion version -o jsonpath='{.status.desired.version}' 2>/dev/null || true
}

# aso_channel -> stable | preview (unknown version: stable, nothing to warn about offline)
aso_channel() {
  local v
  v="$(ocp_version)"
  if [ -z "$v" ]; then echo stable; return 0; fi
  aso_channel_for_ocp "$v"
}

# ---------------------------------------------------------------------------------------------
# deploy steps
# ---------------------------------------------------------------------------------------------

step_preflight() {
  local v net sc pull
  log "preflight: namespace=$NS"
  if is_dry; then dry "preflight: oc login, cluster-admin, OCP >= 4.20, OVN-Kubernetes, default StorageClass, RHBK + Keycloak Ready, MaaS model Ready with tool calling, pull secret, helm version"; return 0; fi
  require_cmd oc helm jq yq kustomize openssl curl tar
  oc whoami >/dev/null 2>&1 || die "not logged in to a cluster (oc login first)"
  [ "$(oc auth can-i '*' '*' 2>/dev/null)" = "yes" ] || die "cluster-admin is required (oc auth can-i '*' '*' said no)"
  v="$(ocp_version)"
  [ -n "$v" ] && ver_ge "$v" 4.20 || die "OpenShift 4.20 or newer is required (found: ${v:-unknown})"
  net="$(oc get network.config cluster -o jsonpath='{.status.networkType}' 2>/dev/null || true)"
  [ "$net" = "OVNKubernetes" ] || die "OVN-Kubernetes is required (networkType: ${net:-unknown})"
  sc="$(oc get storageclass -o json 2>/dev/null | jq -r '[.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"] == "true")] | length')"
  [ "${sc:-0}" -ge 1 ] || die "no default StorageClass (the database and workspace PVCs need one)"
  oc get csv -A -o json 2>/dev/null | jq -e '[.items[] | select((.metadata.name | startswith("rhbk-operator")) and .status.phase == "Succeeded")] | length > 0' >/dev/null \
    || die "Red Hat build of Keycloak operator (rhbk-operator) is not installed or not Succeeded"
  [ "$(oc get keycloak "$KEYCLOAK_CR" -n "$KEYCLOAK_NS" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" = "True" ] \
    || die "Keycloak CR $KEYCLOAK_NS/$KEYCLOAK_CR is not Ready"
  discovery_ok "https://$(kc_host)/realms/master" || die "Keycloak issuer discovery did not answer HTTP 200 with strict TLS (the OIDC issuer must be publicly trusted)"
  oc get maasmodelref "$MODEL_NAME" -n "$MODEL_NAMESPACE" -o json 2>/dev/null \
    | jq -e '(.status.phase // "") == "Ready" or ([.status.conditions[]? | select(.type == "Ready" and .status == "True")] | length > 0)' >/dev/null \
    || die "MaaSModelRef $MODEL_NAMESPACE/$MODEL_NAME is missing or not Ready"
  oc get llminferenceservice "$MODEL_NAME" -n "$MODEL_NAMESPACE" -o json 2>/dev/null \
    | jq -e '[.. | strings] | any(contains("--enable-auto-tool-choice"))' >/dev/null \
    || die "LLMInferenceService $MODEL_NAMESPACE/$MODEL_NAME does not enable tool calling (--enable-auto-tool-choice)"
  pull="$(oc get secret pull-secret -n openshift-config -o json 2>/dev/null | jq -r '.data[".dockerconfigjson"] // empty' | b64d 2>/dev/null | jq -r '.auths | has("registry.redhat.io")' 2>/dev/null || true)"
  [ "$pull" = "true" ] || die "the cluster pull secret has no registry.redhat.io entry (the gateway images come from there)"
  ver_ge "$(helm version --template '{{.Version}}' | sed 's/^v//')" 3.17.3 || die "helm 3.17.3 or newer is required"
  log "preflight ok (OCP $v, apps domain $(apps_domain | mask_domain))"
}

aso_crd_versions() {
  oc get crd sandboxes.agents.x-k8s.io -o jsonpath='{.spec.versions[?(@.served==true)].name}' 2>/dev/null || true
}

aso_check_installed() {
  local vers
  vers="$(aso_crd_versions)"
  case " $vers " in
    *" v1beta1 "*|*" v1alpha1 "*) ;;
    *) die "CRD sandboxes.agents.x-k8s.io does not serve v1beta1 or v1alpha1 (served: ${vers:-none})" ;;
  esac
  oc wait --for=condition=Available deployment --all -n "$ASO_NAMESPACE" --timeout=180s >/dev/null \
    || die "Agent Sandbox controller deployments in $ASO_NAMESPACE are not Available"
  log "Agent Sandbox Operator ok (CRD serves: $vers)"
}

aso_installed_csv() {
  oc get subscription "$ASO_PACKAGE" -n "$ASO_NAMESPACE" -o jsonpath='{.status.installedCSV}' 2>/dev/null || true
}
aso_csv_succeeded() {
  local csv
  csv="$(aso_installed_csv)"
  [ -n "$csv" ] && [ "$(oc get csv "$csv" -n "$ASO_NAMESPACE" -o jsonpath='{.status.phase}' 2>/dev/null)" = "Succeeded" ]
}

step_prereqs() {
  local ch
  if is_dry; then dry "prereqs: install the Agent Sandbox Operator (channel by OCP version) unless CRD sandboxes.agents.x-k8s.io already exists"; return 0; fi
  if oc get crd sandboxes.agents.x-k8s.io >/dev/null 2>&1; then
    log "Agent Sandbox Operator already installed; leaving it alone"
    aso_check_installed
    return 0
  fi
  stage_manifests
  ch="$CHANNEL"
  if [ "$ch" = "$ASO_CHANNEL_PREVIEW" ]; then
    warn "OCP $(ocp_version) is older than 4.22.26 / 4.21.46 / 5.0.5: installing the Technology Preview channel $ch (deprecated by OLM)"
  fi
  oc apply -k "$PREREQ_DIR" >/dev/null
  log "waiting for the operator CSV to reach Succeeded (up to 10 min)"
  poll 600 10 aso_csv_succeeded || die "Agent Sandbox Operator CSV did not reach Succeeded; see: oc get subscription,csv -n $ASO_NAMESPACE"
  poll 120 5 oc get crd sandboxes.agents.x-k8s.io || die "CRD sandboxes.agents.x-k8s.io did not appear"
  aso_check_installed
}

step_db() {
  local pw
  if is_dry; then dry "db: oc apply -k overlays/default (namespace, PostgreSQL, ImageStream, BuildConfig); Secrets openshell-db-secret and openshell-gateway-db (generated); wait for deployment/openshell-db"; return 0; fi
  stage_manifests
  oc apply -k "$OVERLAY_DIR" >/dev/null
  pw="$(secret_get "$NS" openshell-db-secret password)"
  if [ -z "$pw" ]; then
    pw="$(rand_hex 16)"
    log "generated the database password (stored only in Secret openshell-db-secret)"
  fi
  DB_USER=openshell DB_PASSWORD="$pw" \
    secret_apply "$NS" openshell-db-secret username=DB_USER password=DB_PASSWORD
  GW_DB_URI="postgresql://openshell:${pw}@openshell-db.${NS}.svc.cluster.local:5432/openshell" \
    secret_apply "$NS" openshell-gateway-db uri=GW_DB_URI
  unset pw
  oc rollout status deployment/openshell-db -n "$NS" --timeout=300s
}

step_realm() {
  local cb
  if is_dry; then dry "realm: Secret $REALM_SECRET in $KEYCLOAK_NS (generated); import realm $REALM unless it exists; delete the KeycloakRealmImport; copy the automation client into Secret openshell-automation in $NS"; return 0; fi
  if realm_exists; then
    secret_exists "$KEYCLOAK_NS" "$REALM_SECRET" \
      || die "realm $REALM already exists but Secret $REALM_SECRET is missing; run deploy.sh cleanup (or delete the realm) and deploy again"
    log "realm $REALM already exists; skipping the import"
    realm_secret_prepare
  else
    realm_secret_prepare
    realm_import
  fi
  secret_apply "$NS" openshell-automation \
    client-id=RS_AUTOMATION_CLIENT_ID client-secret=RS_AUTOMATION_CLIENT_SECRET
  cb="$RS_DASHBOARD_CALLBACK"
  log "dashboard callback registered: ${cb%%.*}.<apps-domain>/oauth2/callback"
}

step_gateway() {
  if is_dry; then dry "gateway: Secret openshell-credential-storage-kek (generated); helm upgrade --install openshell $GATEWAY_CHART $GATEWAY_CHART_VERSION"; return 0; fi
  if ! secret_exists "$NS" openshell-credential-storage-kek; then
    KEK="$(openssl rand -base64 32 | tr -d '\n')" \
      secret_apply "$NS" openshell-credential-storage-kek key-encryption-key=KEK
    log "generated the credential key-encryption key (back it up together with the database)"
  fi
  helm_install_gateway
}

step_dashboard() {
  local cs
  if is_dry; then dry "dashboard: Secret openshell-dashboard-oidc (client secret from $REALM_SECRET, generated cookie secret); helm upgrade --install openshell-dashboard $DASHBOARD_CHART $DASHBOARD_CHART_VERSION"; return 0; fi
  cs="$(secret_get "$KEYCLOAK_NS" "$REALM_SECRET" DASHBOARD_CLIENT_SECRET)"
  [ -n "$cs" ] || die "Secret $REALM_SECRET has no DASHBOARD_CLIENT_SECRET (run deploy.sh deploy --only realm)"
  DASH_CLIENT_SECRET="$cs"
  DASH_COOKIE_SECRET="$(secret_get "$NS" openshell-dashboard-oidc cookie-secret)"
  [ -n "$DASH_COOKIE_SECRET" ] || DASH_COOKIE_SECRET="$(rand_b64url 32)"
  export DASH_CLIENT_SECRET DASH_COOKIE_SECRET
  secret_apply "$NS" openshell-dashboard-oidc client-secret=DASH_CLIENT_SECRET cookie-secret=DASH_COOKIE_SECRET
  unset cs
  helm_install_dashboard
}

write_gateway_ca() {
  local d="$1/xdg/openshell/gateways/$NS/mtls"
  mkdir -p "$d"
  oc get secret openshell-client-tls -n "$NS" -o json | jq -r '.data["ca.crt"]' | b64d > "$d/ca.crt"
  [ -s "$d/ca.crt" ] || die "Secret openshell-client-tls has no ca.crt (gateway PKI job not finished?)"
}

step_cli() {
  local sd
  if is_dry; then dry "cli: download openshell $OPENSHELL_VERSION into the local state dir and verify its sha256; write the gateway CA; openshell gateway add (OIDC client credentials); openshell status"; return 0; fi
  cli_ensure
  cli_load_secret
  sd="$(state_dir)"
  mkdir -p "$sd/xdg"
  chmod 700 "$sd" "$sd/xdg" 2>/dev/null || true
  write_gateway_ca "$sd"
  # `openshell status` exits 0 even with no gateway registered, so check the registration itself.
  if ! grep -qw -- "$NS" <<<"$(osh gateway list 2>/dev/null)"; then
    osh gateway add --name "$NS" --oidc-issuer "$(kc_issuer)" \
      --oidc-client-id "openshell-automation-${NS}" --oidc-audience "openshell-api-${NS}" \
      "https://$(gateway_host):443" || warn "openshell gateway add reported an error; checking status anyway"
    write_gateway_ca "$sd"
  fi
  osh status | mask_domain
  grep -qi "no gateway configured" <<<"$(osh status 2>&1)" && die "openshell CLI has no gateway registered for $NS"
  return 0
}

step_image() {
  if is_dry; then dry "image: oc start-build opencode-sandbox --from-dir=app/opencode-sandbox (skipped when the source-hash label matches)"; return 0; fi
  image_build
  log "agent image: $(image_ref | sed 's|@.*||')@<digest>"
}

step_sandbox() {
  if is_dry; then dry "sandbox: mint or load the MaaS key (Secret maas-demo-token); openshell profile import; provider create $PROVIDER_NAME; sandbox create $SANDBOX_NAME; wait Ready"; return 0; fi
  cli_ensure
  cli_load_secret
  maas_key_load
  sandbox_profile_import
  sandbox_provider_create
  if sandbox_exists "$SANDBOX_NAME" && [ "${OSH_RECREATE:-false}" != "true" ]; then
    log "sandbox $SANDBOX_NAME already exists (OSH_RECREATE=true to recreate)"
  else
    if sandbox_exists "$SANDBOX_NAME"; then osh sandbox delete "$SANDBOX_NAME" >/dev/null; fi
    sandbox_create "$SANDBOX_NAME"
  fi
  wait_sandbox_ready "$SANDBOX_NAME" 600 || die "sandbox $SANDBOX_NAME did not become Ready in 10 min (openshell sandbox get $SANDBOX_NAME)"
  log "sandbox $SANDBOX_NAME is Ready; attach with: openshell sandbox exec -n $SANDBOX_NAME --tty -- opencode"
}

cmd_deploy() {
  local s
  for s in $STEPS; do
    want_step "$s" || continue
    "step_$s"
  done
  if is_dry; then
    dry "render output follows (what kustomize and helm would apply)"
    cmd_render
  fi
  log "deploy done"
}

# ---------------------------------------------------------------------------------------------
# render / status / cleanup
# ---------------------------------------------------------------------------------------------

cmd_render() {
  stage_manifests
  require_cmd kustomize yq
  kustomize build "$OVERLAY_DIR"
  printf -- '---\n'
  kustomize build "$PREREQ_DIR"
  printf -- '---\n'
  kustomize build "$STAGE/manifests/keycloak-realm"
  printf -- '---\n'
  kustomize build "$SCRIPT_DIR/manifests/maas"
  helm_render_charts
}

cmd_status() {
  require_cmd oc
  echo "== helm releases"; helm list -n "$NS" 2>&1 || true
  echo "== pods ($NS)"; oc get pods -n "$NS" 2>&1 || true
  echo "== realm import ($KEYCLOAK_NS)"
  oc get keycloakrealmimport "$REALM" -n "$KEYCLOAK_NS" -o jsonpath='{.status.conditions[*].type}={.status.conditions[*].status}{"\n"}' 2>&1 \
    || echo "(no import CR: expected after a successful deploy, the CR is deleted once Done)"
  if realm_exists; then echo "realm $REALM: serving"; else echo "realm $REALM: not found"; fi
  if cli_ensure 2>/dev/null && cli_load_secret 2>/dev/null; then
    echo "== sandboxes"; osh sandbox list 2>&1 | mask_domain || true
  fi
}

cmd_cleanup() {
  local sb sd root csv crd
  if is_dry; then dry "cleanup: delete sandboxes/provider/profile, helm uninstall, oc delete -k overlays/default, delete namespace $NS, delete MaaSSubscription $MAAS_SUBSCRIPTION, delete realm import CR + Secret + realm $REALM, remove local state"; return 0; fi
  require_cmd oc
  if cli_ensure 2>/dev/null && cli_load_secret 2>/dev/null; then
    for sb in "$SANDBOX_NAME" "$VERIFY_SANDBOX_NAME"; do
      if sandbox_exists "$sb"; then osh sandbox delete "$sb" >/dev/null 2>&1 || warn "could not delete sandbox $sb"; fi
    done
    osh provider delete "$PROVIDER_NAME" >/dev/null 2>&1 || true
    osh profile delete "$PROFILE_ID" >/dev/null 2>&1 || true
  else
    warn "gateway CLI not usable; sandboxes, provider and profile go away with the namespace"
  fi
  helm uninstall openshell-dashboard -n "$NS" >/dev/null 2>&1 || true
  helm uninstall openshell -n "$NS" >/dev/null 2>&1 || true
  stage_manifests
  oc delete -k "$OVERLAY_DIR" --ignore-not-found >/dev/null 2>&1 || true
  oc delete pvc --all -n "$NS" --ignore-not-found >/dev/null 2>&1 || true
  oc delete secret openshell-db-secret openshell-gateway-db openshell-credential-storage-kek openshell-dashboard-oidc \
    openshell-automation maas-demo-token -n "$NS" --ignore-not-found >/dev/null 2>&1 || true
  oc delete namespace "$NS" --ignore-not-found --wait=true --timeout=300s >/dev/null 2>&1 || warn "namespace $NS is still terminating"
  maas_delete_subscription
  # Deleting the import CR does not delete the realm: remove the realm itself, imperatively.
  oc delete keycloakrealmimport "$REALM" -n "$KEYCLOAK_NS" --ignore-not-found >/dev/null 2>&1 || true
  if realm_exists; then realm_delete; fi
  oc delete secret "$REALM_SECRET" -n "$KEYCLOAK_NS" --ignore-not-found >/dev/null 2>&1 || true
  # Local state: only inside the state root, only this cluster's directory.
  root="$(state_root)"; sd="$(state_dir)"
  case "$sd" in
    "$root"/?*) rm -rf "$sd"; log "removed local state for this cluster" ;;
  esac
  if [ "$WITH_PREREQS" = "true" ]; then
    warn "removing the Agent Sandbox Operator (--with-prereqs)"
    csv="$(aso_installed_csv)"
    oc delete subscription "$ASO_PACKAGE" -n "$ASO_NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
    [ -z "$csv" ] || oc delete csv "$csv" -n "$ASO_NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
    oc delete operatorgroup --all -n "$ASO_NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
    oc delete namespace "$ASO_NAMESPACE" --ignore-not-found --wait=true --timeout=300s >/dev/null 2>&1 || true
    if [ -z "$(oc get sandboxes.agents.x-k8s.io -A -o name 2>/dev/null || true)" ]; then
      for crd in $(oc get crd -o name 2>/dev/null | grep -E '\.agents\.x-k8s\.io$' || true); do
        oc delete "$crd" >/dev/null 2>&1 || true
      done
    else
      warn "Sandbox objects still exist; leaving the Agent Sandbox CRDs in place"
    fi
  fi
  log "cleanup done"
}

# Resolve the apps domain once (every osh call needs it for the state dir).
resolve_domain() {
  [ -z "${DEMO_APPS_DOMAIN:-}" ] || return 0
  DEMO_APPS_DOMAIN="$(apps_domain)"
  export DEMO_APPS_DOMAIN
}
case "$CMD" in
  deploy|verify|cleanup|status)
    if ! is_dry; then
      require_cmd oc
      oc whoami >/dev/null 2>&1 || die "not logged in to a cluster (oc login first)"
      resolve_domain
    fi ;;
esac

case "$CMD" in
  deploy)  cmd_deploy ;;
  verify)  cmd_verify ;;
  cleanup) cmd_cleanup ;;
  status)  cmd_status ;;
  render)  cmd_render ;;
esac
