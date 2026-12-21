#!/usr/bin/env bash
# deploy.sh - standalone entrypoint for this demo.
#
#   deploy.sh deploy|verify|cleanup|status|render [-n NS] [--dry-run] [--only STEP]
#
# Env: DEMO_NAMESPACE, DEMO_DRY_RUN, DEMO_OFFLINE, DEMO_APPS_DOMAIN, DEMO_OVERLAY,
#      TOOLKIT_OPS_RESULTS (verify writes TSV rows there, else stdout).
# Needs only bash 3.2+, oc and kustomize. No npm install, no toolkit libraries.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEMO_NAME="example-demo"
DEFAULT_NS="example-demo"
DEMO_OVERLAY="${DEMO_OVERLAY:-default}"

# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

usage() {
  cat >&2 <<USAGE
Usage: deploy.sh <deploy|verify|cleanup|status|render> [-n NS] [--dry-run] [--only STEP]
Steps for deploy: preflight, manifests, wait   (--only runs just that step)
USAGE
  exit 2
}

CMD=""
NS="${DEMO_NAMESPACE:-$DEFAULT_NS}"
DRY="${DEMO_DRY_RUN:-false}"
ONLY=""

while [ $# -gt 0 ]; do
  case "$1" in
    deploy|verify|cleanup|status|render) CMD="$1" ;;
    -n) [ $# -ge 2 ] || usage; NS="$2"; shift ;;
    --dry-run) DRY=true ;;
    --only) [ $# -ge 2 ] || usage; ONLY="$2"; shift ;;
    -h|--help) usage ;;
    *) warn "unknown argument: $1"; usage ;;
  esac
  shift
done
[ -n "$CMD" ] || usage

STAGE=""
cleanup_stage() { [ -z "$STAGE" ] || rm -rf "$STAGE"; }
trap cleanup_stage EXIT

# Copy manifests/ to a temp dir and set the namespace with kustomize (never sed).
stage_manifests() {
  require_cmd kustomize
  STAGE="$(mktemp -d "${TMPDIR:-/tmp}/${DEMO_NAME}.XXXXXX")"
  cp -R "$SCRIPT_DIR/manifests" "$STAGE/manifests"
  ( cd "$STAGE/manifests/overlays/$DEMO_OVERLAY" && kustomize edit set namespace "$NS" )
  OVERLAY_DIR="$STAGE/manifests/overlays/$DEMO_OVERLAY"
}

is_dry() { [ "$DRY" = "true" ]; }
want_step() { [ -z "$ONLY" ] || [ "$ONLY" = "$1" ]; }

step_preflight() {
  log "preflight: namespace=$NS"
  if is_dry; then
    oc get namespace "$NS" >/dev/null 2>&1 || log "[dry-run] namespace $NS not found yet"
    return 0
  fi
  require_cmd oc
  oc whoami >/dev/null 2>&1 || die "not logged in to a cluster (oc login first)"
}

step_manifests() {
  stage_manifests
  if is_dry; then
    log "[dry-run] would run: oc apply -k <staged overlay $DEMO_OVERLAY> (namespace $NS)"
    kustomize build "$OVERLAY_DIR" >/dev/null
    return 0
  fi
  oc apply -k "$OVERLAY_DIR"
}

step_wait() {
  if is_dry; then
    log "[dry-run] would wait for demo resources in $NS"
    return 0
  fi
  # Replace with `oc rollout status` / `oc wait --for=condition=Ready ...` for real workloads.
  oc get configmap example-demo-config -n "$NS" >/dev/null
}

cmd_deploy() {
  want_step preflight && step_preflight
  want_step manifests && step_manifests
  want_step wait && step_wait
  log "deploy done"
}

cmd_render() {
  stage_manifests
  kustomize build "$OVERLAY_DIR"
}

cmd_verify() {
  local fails=0
  if oc get configmap example-demo-config -n "$NS" >/dev/null 2>&1; then
    tsv_row example configmap PASS "configmap example-demo-config present in $NS" ""
  else
    tsv_row example configmap FAIL "configmap example-demo-config missing in $NS" "run: deploy.sh deploy -n $NS"
    fails=$((fails + 1))
  fi
  [ "$fails" -eq 0 ] || exit 1
}

cmd_status() {
  oc get all,configmap -n "$NS" 2>&1 || true
}

cmd_cleanup() {
  stage_manifests
  if is_dry; then
    log "[dry-run] would run: oc delete -k <staged overlay> --ignore-not-found"
    return 0
  fi
  oc delete -k "$OVERLAY_DIR" --ignore-not-found
  # Add imperative undo steps here; each must be safe to repeat.
}

case "$CMD" in
  deploy)  cmd_deploy ;;
  verify)  cmd_verify ;;
  cleanup) cmd_cleanup ;;
  status)  cmd_status ;;
  render)  cmd_render ;;
esac
