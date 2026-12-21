#!/usr/bin/env bash
# Shared helpers for deploy.sh. Copied into each demo from the template; never sourced
# from node_modules or the toolkit. bash 3.2 compatible (no mapfile, no associative arrays).

log()  { printf '[%s] %s\n' "${DEMO_NAME:-demo}" "$*" >&2; }
warn() { printf '[%s] WARN: %s\n' "${DEMO_NAME:-demo}" "$*" >&2; }
die()  { printf '[%s] ERROR: %s\n' "${DEMO_NAME:-demo}" "$*" >&2; exit 1; }

require_cmd() {
  local c
  for c in "$@"; do
    command -v "$c" >/dev/null 2>&1 || die "required command not found: $c"
  done
}

# tsv_row AREA ID STATUS MSG [HINT]  -> appended to $TOOLKIT_OPS_RESULTS, else stdout.
# STATUS is PASS | WARN | FAIL | SKIP. Tabs and newlines in fields are flattened.
tsv_row() {
  local area="$1" id="$2" status="$3" msg="${4:-}" hint="${5:-}"
  msg="$(printf '%s' "$msg" | tr '\t\n' '  ')"
  hint="$(printf '%s' "$hint" | tr '\t\n' '  ')"
  if [ -n "${TOOLKIT_OPS_RESULTS:-}" ]; then
    printf '%s\t%s\t%s\t%s\t%s\n' "$area" "$id" "$status" "$msg" "$hint" >> "$TOOLKIT_OPS_RESULTS"
  else
    printf '%s\t%s\t%s\t%s\t%s\n' "$area" "$id" "$status" "$msg" "$hint"
  fi
}

# sha256 [FILE]  -> hex digest of FILE or stdin (macOS shasum, Linux sha256sum)
sha256() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$@" | awk '{print $1}'
  else
    shasum -a 256 "$@" | awk '{print $1}'
  fi
}

# b64d  -> decode base64 from stdin (macOS uses -D on old versions, -d on current)
b64d() {
  if base64 --decode </dev/null >/dev/null 2>&1; then
    base64 --decode
  elif base64 -d </dev/null >/dev/null 2>&1; then
    base64 -d
  else
    base64 -D
  fi
}

# apps_domain  -> cluster apps domain. DEMO_APPS_DOMAIN wins; DEMO_OFFLINE=true falls back
# to apps.example.com; otherwise read it from the cluster ingress config.
apps_domain() {
  local d
  if [ -n "${DEMO_APPS_DOMAIN:-}" ]; then
    printf '%s\n' "$DEMO_APPS_DOMAIN"
    return 0
  fi
  if [ "${DEMO_OFFLINE:-false}" = "true" ]; then
    printf '%s\n' "apps.example.com"
    return 0
  fi
  d="$(oc get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}' 2>/dev/null || true)"
  [ -n "$d" ] || die "cannot determine the apps domain (set DEMO_APPS_DOMAIN)"
  printf '%s\n' "$d"
}
