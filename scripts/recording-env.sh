#!/usr/bin/env bash
# Source this before `npx rdk login`:
#
#   source scripts/recording-env.sh && npx rdk login
#
# Exports RDK_LOGIN_URL, RDK_LOGIN_USER, RDK_LOGIN_PASSWORD_ENV and OSH_PRESENTER_SECRET (the
# presenter's generated password, read from the cluster Secret). The value is never echoed.
# Needs oc logged in to the cluster. Namespace: DEMO_NAMESPACE (default openshell-demo).

_osh_ns="${DEMO_NAMESPACE:-openshell-demo}"
_osh_kc="${KEYCLOAK_NS:-keycloak}"
_osh_get() {
  oc get secret openshell-demo-realm -n "$_osh_kc" -o json 2>/dev/null \
    | jq -r --arg k "$1" '.data[$k] // empty' \
    | { base64 --decode 2>/dev/null || base64 -D 2>/dev/null || base64 -d; }
}
_osh_origin="$(_osh_get DASHBOARD_ORIGIN)"
_osh_pw="$(_osh_get PRESENTER_PASSWORD)"
if [ -z "$_osh_origin" ] || [ -z "$_osh_pw" ]; then
  echo "recording-env: Secret openshell-demo-realm not readable in namespace $_osh_kc (oc login? deploy.sh deploy --only realm)" >&2
  unset _osh_ns _osh_kc _osh_origin _osh_pw
  unset -f _osh_get
  return 1 2>/dev/null || exit 1
fi
export RDK_LOGIN_URL="$_osh_origin"
export RDK_LOGIN_USER="security-lead"
export RDK_LOGIN_PASSWORD_ENV="OSH_PRESENTER_SECRET"
export OSH_PRESENTER_SECRET="$_osh_pw"
unset _osh_ns _osh_kc _osh_origin _osh_pw
unset -f _osh_get
echo "recording-env: login variables set for user security-lead (password in OSH_PRESENTER_SECRET, not shown)" >&2
