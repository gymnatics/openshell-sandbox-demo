#!/usr/bin/env bash
# Helm helpers. Static values live in manifests/helm; cluster-specific values are generated with
# yq into a temp file (never sed or envsubst on checked-in files).

GATEWAY_HOST_PREFIX="gateway"
DASHBOARD_HOST_PREFIX="dashboard"

gateway_host()   { printf '%s-%s.%s\n' "$GATEWAY_HOST_PREFIX" "$NS" "$(apps_domain)"; }
dashboard_host() { printf '%s-%s.%s\n' "$DASHBOARD_HOST_PREFIX" "$NS" "$(apps_domain)"; }

# gen_gateway_values OUTFILE
gen_gateway_values() {
  local issuer gw_host
  issuer="$(kc_issuer)"; gw_host="$(gateway_host)"
  OSH_NS="$NS" ISSUER="$issuer" AUDIENCE="openshell-api-${NS}" GW_HOST="$gw_host" \
  yq -n '
    .server.sandboxNamespace = strenv(OSH_NS) |
    .server.oidc.issuer = strenv(ISSUER) |
    .server.oidc.audience = strenv(AUDIENCE) |
    .pkiInitJob.serverDnsNames = [strenv(GW_HOST), "openshell." + strenv(OSH_NS) + ".svc", "openshell." + strenv(OSH_NS) + ".svc.cluster.local"] |
    .openshiftRoute.host = strenv(GW_HOST)' > "$1"
}

# gen_dashboard_values OUTFILE
gen_dashboard_values() {
  local issuer dash_host
  issuer="$(kc_issuer)"; dash_host="$(dashboard_host)"
  OSH_NS="$NS" ISSUER="$issuer" AUDIENCE="openshell-api-${NS}" CLIENT_ID="openshell-dashboard-${NS}" \
  DASH_HOST="$dash_host" \
  yq -n '
    .gateway.url = "grpcs://openshell." + strenv(OSH_NS) + ".svc.cluster.local:8080" |
    .oidc.issuer = strenv(ISSUER) |
    .oidc.clientId = strenv(CLIENT_ID) |
    .oidc.audience = strenv(AUDIENCE) |
    .openshiftRoute.host = strenv(DASH_HOST)' > "$1"
}

# helm_render_charts -> helm template of both charts to stdout. Degrades with a WARN when the OCI
# registries are unreachable (offline CI): the kustomize part of render still succeeds.
helm_render_charts() {
  local tmp rc=0
  if ! command -v helm >/dev/null 2>&1; then warn "helm not found; skipping chart rendering"; return 0; fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/osh-helm.XXXXXX")"
  gen_gateway_values "$tmp/gw.yaml"
  gen_dashboard_values "$tmp/dash.yaml"
  # preflight.enabled=false: the chart's lookup-based Agent Sandbox check cannot run in `helm template`
  if helm template openshell "$GATEWAY_CHART" --version "$GATEWAY_CHART_VERSION" -n "$NS" \
       -f "$SCRIPT_DIR/manifests/helm/gateway-values.yaml" -f "$tmp/gw.yaml" \
       --set agentSandbox.preflight.enabled=false >"$tmp/gw.out" 2>"$tmp/gw.err"; then
    printf -- '---\n'; cat "$tmp/gw.out"
  else
    warn "helm template of the gateway chart failed (registry unreachable?): $(head -n 1 "$tmp/gw.err")"; rc=0
  fi
  if helm template openshell-dashboard "$DASHBOARD_CHART" --version "$DASHBOARD_CHART_VERSION" -n "$NS" \
       -f "$SCRIPT_DIR/manifests/helm/dashboard-values.yaml" -f "$tmp/dash.yaml" >"$tmp/dash.out" 2>"$tmp/dash.err"; then
    printf -- '---\n'; cat "$tmp/dash.out"
  else
    warn "helm template of the dashboard chart failed (registry unreachable?): $(head -n 1 "$tmp/dash.err")"
  fi
  rm -rf "$tmp"
  return "$rc"
}

helm_install_gateway() {
  local tmp
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/osh-helm.XXXXXX")"
  gen_gateway_values "$tmp/gw.yaml"
  helm upgrade --install openshell "$GATEWAY_CHART" --version "$GATEWAY_CHART_VERSION" -n "$NS" \
    -f "$SCRIPT_DIR/manifests/helm/gateway-values.yaml" -f "$tmp/gw.yaml" \
    --wait --wait-for-jobs --timeout 15m
  local rc=$?
  rm -rf "$tmp"
  return "$rc"
}

helm_install_dashboard() {
  local tmp
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/osh-helm.XXXXXX")"
  gen_dashboard_values "$tmp/dash.yaml"
  helm upgrade --install openshell-dashboard "$DASHBOARD_CHART" --version "$DASHBOARD_CHART_VERSION" -n "$NS" \
    -f "$SCRIPT_DIR/manifests/helm/dashboard-values.yaml" -f "$tmp/dash.yaml" \
    --wait --timeout 15m
  local rc=$?
  rm -rf "$tmp"
  return "$rc"
}
