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

# shellcheck disable=SC2120  # callers pass a file or pipe stdin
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

# ---------------------------------------------------------------------------------------------
# Helpers added for the openshell-sandbox demo
# ---------------------------------------------------------------------------------------------

is_dry()    { [ "${DRY:-false}" = "true" ]; }
want_step() { [ -z "${ONLY:-}" ] || [ "$ONLY" = "$1" ]; }

# dry NOTE...  -> print what a step would do (dry-run only)
dry() { printf '[%s] [dry-run] %s\n' "${DEMO_NAME:-demo}" "$*" >&2; }

# sq STRING  -> STRING single-quoted for a POSIX shell
sq() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"; }

# ver_ge A B  -> rc 0 when dotted version A >= B (numeric, any depth; suffix after - or + ignored)
ver_ge() {
  awk -v a="${1%%[-+]*}" -v b="${2%%[-+]*}" 'BEGIN {
    na = split(a, x, "."); nb = split(b, y, ".");
    n = (na > nb) ? na : nb;
    for (i = 1; i <= n; i++) {
      xi = x[i] + 0; yi = y[i] + 0;
      if (xi > yi) exit 0;
      if (xi < yi) exit 1;
    }
    exit 0
  }'
}

# aso_channel_for_ocp VERSION -> prints "stable" or "preview".
# The Agent Sandbox Operator is GA (stable channel) from OCP 4.22.26, 4.21.46 and 5.0.5.
aso_channel_for_ocp() {
  local v="${1%%[-+]*}" maj min
  maj="${v%%.*}"
  min="${v#*.}"; min="${min%%.*}"
  case "$maj" in
    ''|*[!0-9]*) echo preview; return 0 ;;
  esac
  case "$min" in
    ''|*[!0-9]*) echo preview; return 0 ;;
  esac
  if [ "$maj" -lt 4 ]; then echo preview
  elif [ "$maj" -eq 4 ]; then
    if [ "$min" -lt 21 ]; then echo preview
    elif [ "$min" -eq 21 ]; then ver_ge "$v" 4.21.46 && echo stable || echo preview
    elif [ "$min" -eq 22 ]; then ver_ge "$v" 4.22.26 && echo stable || echo preview
    else echo stable
    fi
  elif [ "$maj" -eq 5 ]; then ver_ge "$v" 5.0.5 && echo stable || echo preview
  else echo stable
  fi
}

# poll TIMEOUT_SECONDS INTERVAL CMD [ARGS...]  -> rc 0 once CMD succeeds, 1 on timeout
poll() {
  local timeout="$1" interval="$2" waited=0
  shift 2
  while :; do
    if "$@" >/dev/null 2>&1; then return 0; fi
    [ "$waited" -lt "$timeout" ] || return 1
    sleep "$interval"
    waited=$((waited + interval))
  done
}

# Local state lives outside the checkout. Never holds secrets.
state_root() { printf '%s\n' "${OSH_DEMO_STATE:-$HOME/.local/state/openshell-sandbox-demo}"; }

# cluster_id -> 12 hex chars derived from the apps domain (no hostname is stored on disk)
cluster_id() { printf '%s' "$(apps_domain)" | sha256 | cut -c1-12; }

state_dir() { printf '%s/%s\n' "$(state_root)" "$(cluster_id)"; }

# rand_hex BYTES / rand_b64url BYTES -> random secret material (never printed by callers)
rand_hex()     { openssl rand -hex "$1" | tr -d '\n'; }
rand_b64url()  { openssl rand -base64 "$1" | tr '+/' '-_' | tr -d '=\n'; }
rand_alnum()   { openssl rand -base64 "$(( $1 * 2 ))" | tr -d '/+=\n' | cut -c1-"$1"; }

# mask_domain  -> stdin to stdout with the apps domain replaced by <apps-domain>
mask_domain() {
  local d
  d="$(apps_domain 2>/dev/null || true)"
  if [ -n "$d" ]; then
    sed "s|$(printf '%s' "$d" | sed 's/[.[\*^$|]/\\&/g')|<apps-domain>|g"
  else
    cat
  fi
}
