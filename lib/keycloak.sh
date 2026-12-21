#!/usr/bin/env bash
# Keycloak (RHBK) helpers. The realm "openshell-demo" lives in the shared Keycloak; the existing
# "sso" realm is never touched. KeycloakRealmImport is create-only, so the realm is an imperative
# step: import, wait for Done, delete the CR (RHBK docs). See Architecture.md.

KEYCLOAK_NS="${KEYCLOAK_NS:-keycloak}"
KEYCLOAK_CR="${KEYCLOAK_CR:-keycloak}"
KEYCLOAK_POD="${KEYCLOAK_POD:-keycloak-0}"
REALM="${REALM:-openshell-demo}"
REALM_SECRET="openshell-demo-realm"

# kc_host -> Keycloak public hostname
kc_host() {
  local h
  if [ "${DEMO_OFFLINE:-false}" = "true" ]; then printf 'keycloak.%s\n' "$(apps_domain)"; return 0; fi
  h="$(oc get keycloak "$KEYCLOAK_CR" -n "$KEYCLOAK_NS" -o jsonpath='{.spec.hostname.hostname}' 2>/dev/null || true)"
  h="${h#https://}"; h="${h%%/*}"
  if [ -z "$h" ]; then
    h="$(oc get route -n "$KEYCLOAK_NS" -o jsonpath='{.items[0].spec.host}' 2>/dev/null || true)"
  fi
  [ -n "$h" ] || die "cannot determine the Keycloak hostname (Keycloak CR $KEYCLOAK_NS/$KEYCLOAK_CR)"
  printf '%s\n' "$h"
}

kc_issuer() { printf 'https://%s/realms/%s\n' "$(kc_host)" "$REALM"; }

# discovery_ok URL -> rc 0 on HTTP 200 with strict TLS
discovery_ok() {
  local code
  code="$(curl -sS -o /dev/null -m 15 -w '%{http_code}' "$1/.well-known/openid-configuration" 2>/dev/null || true)"
  [ "$code" = "200" ]
}

realm_exists() { discovery_ok "$(kc_issuer)"; }

# keycloak pod identity "uid restartCount", used to notice a restart during the import (spike S9)
kc_pod_state() {
  oc get pod "$KEYCLOAK_POD" -n "$KEYCLOAK_NS" -o json 2>/dev/null \
    | jq -r '[.metadata.uid, (.status.containerStatuses[0].restartCount // 0 | tostring)] | join(" ")' 2>/dev/null || true
}

# realm_import_done -> rc 0 when the KeycloakRealmImport reports Done=True
realm_import_done() {
  [ "$(oc get keycloakrealmimport "$REALM" -n "$KEYCLOAK_NS" -o jsonpath='{.status.conditions[?(@.type=="Done")].status}' 2>/dev/null)" = "True" ]
}
realm_import_errors() {
  [ "$(oc get keycloakrealmimport "$REALM" -n "$KEYCLOAK_NS" -o jsonpath='{.status.conditions[?(@.type=="HasErrors")].status}' 2>/dev/null)" = "True" ]
}

# realm_secret_prepare -> exports RS_* env vars (existing Secret values win, missing ones are generated)
# and applies the Secret openshell-demo-realm in the Keycloak namespace.
realm_secret_prepare() {
  local domain dash_origin
  domain="$(apps_domain)"
  dash_origin="https://dashboard-${NS}.${domain}"
  RS_API_AUDIENCE="openshell-api-${NS}"
  RS_DASHBOARD_CLIENT_ID="openshell-dashboard-${NS}"
  RS_CLI_CLIENT_ID="openshell-cli-${NS}"
  RS_AUTOMATION_CLIENT_ID="openshell-automation-${NS}"
  RS_DASHBOARD_ORIGIN="$dash_origin"
  RS_DASHBOARD_CALLBACK="${dash_origin}/oauth2/callback"
  load_secret_into RS_DASHBOARD_CLIENT_SECRET "$KEYCLOAK_NS" "$REALM_SECRET" DASHBOARD_CLIENT_SECRET
  load_secret_into RS_AUTOMATION_CLIENT_SECRET "$KEYCLOAK_NS" "$REALM_SECRET" AUTOMATION_CLIENT_SECRET
  load_secret_into RS_PRESENTER_PASSWORD "$KEYCLOAK_NS" "$REALM_SECRET" PRESENTER_PASSWORD
  [ -n "${RS_DASHBOARD_CLIENT_SECRET:-}" ] || RS_DASHBOARD_CLIENT_SECRET="$(rand_hex 24)"
  [ -n "${RS_AUTOMATION_CLIENT_SECRET:-}" ] || RS_AUTOMATION_CLIENT_SECRET="$(rand_hex 24)"
  [ -n "${RS_PRESENTER_PASSWORD:-}" ] || RS_PRESENTER_PASSWORD="$(rand_alnum 24)"
  export RS_API_AUDIENCE RS_DASHBOARD_CLIENT_ID RS_CLI_CLIENT_ID RS_AUTOMATION_CLIENT_ID \
         RS_DASHBOARD_ORIGIN RS_DASHBOARD_CALLBACK RS_DASHBOARD_CLIENT_SECRET \
         RS_AUTOMATION_CLIENT_SECRET RS_PRESENTER_PASSWORD
  secret_apply "$KEYCLOAK_NS" "$REALM_SECRET" \
    API_AUDIENCE=RS_API_AUDIENCE DASHBOARD_CLIENT_ID=RS_DASHBOARD_CLIENT_ID \
    DASHBOARD_CLIENT_SECRET=RS_DASHBOARD_CLIENT_SECRET DASHBOARD_CALLBACK=RS_DASHBOARD_CALLBACK \
    DASHBOARD_ORIGIN=RS_DASHBOARD_ORIGIN CLI_CLIENT_ID=RS_CLI_CLIENT_ID \
    AUTOMATION_CLIENT_ID=RS_AUTOMATION_CLIENT_ID AUTOMATION_CLIENT_SECRET=RS_AUTOMATION_CLIENT_SECRET \
    PRESENTER_PASSWORD=RS_PRESENTER_PASSWORD
}

# realm_import  -> apply the KeycloakRealmImport, wait for Done=True, delete the CR.
realm_import() {
  local before after
  before="$(kc_pod_state)"
  oc apply -k "$SCRIPT_DIR/manifests/keycloak-realm" >/dev/null
  log "waiting for the realm import (up to 5 min)"
  if ! poll 300 5 realm_import_done; then
    realm_import_errors && die "KeycloakRealmImport reports HasErrors; see: oc get keycloakrealmimport $REALM -n $KEYCLOAK_NS -o yaml"
    die "KeycloakRealmImport did not reach Done=True in time"
  fi
  realm_import_errors && die "KeycloakRealmImport reports HasErrors; see: oc get keycloakrealmimport $REALM -n $KEYCLOAK_NS -o yaml"
  # The import is create-only; RHBK docs recommend deleting the CR afterwards (cleans the Job/Pod).
  oc delete keycloakrealmimport "$REALM" -n "$KEYCLOAK_NS" --ignore-not-found >/dev/null
  poll 120 5 realm_exists || die "realm $REALM imported but its discovery endpoint is not serving (HTTP 200) yet"
  after="$(kc_pod_state)"
  if [ -n "$before" ] && [ "$before" != "$after" ]; then
    warn "Keycloak pod $KEYCLOAK_POD changed during the import (before: $before, after: $after); the shared Keycloak restarted"
  else
    log "Keycloak pod $KEYCLOAK_POD was not restarted by the import"
  fi
}

# realm_delete -> remove the demo realm through the Keycloak admin REST API on the public route
# (publicly trusted cert; the pod's localhost:8443 cert is issued for the public hostname, so kcadm
# inside the pod fails TLS, and plain HTTP is disabled). Deleting the import CR does NOT delete the
# realm. Credentials and the token travel on stdin, never argv.
realm_delete() {
  local user pass token code host
  case "$REALM" in
    openshell-demo*) ;;
    *) warn "refusing to delete realm '$REALM': only the demo's own realm (openshell-demo*) is ever deleted"; return 0 ;;
  esac
  if ! secret_exists "$KEYCLOAK_NS" keycloak-initial-admin; then
    warn "Secret keycloak-initial-admin not found; delete realm $REALM by hand in the Keycloak admin console"
    return 0
  fi
  host="$(kc_host)"
  user="$(secret_get "$KEYCLOAK_NS" keycloak-initial-admin username)"
  pass="$(secret_get "$KEYCLOAK_NS" keycloak-initial-admin password)"
  token="$(printf 'grant_type=password&client_id=admin-cli&username=%s&password=%s' \
             "$(jq -rn --arg v "$user" '$v|@uri')" "$(jq -rn --arg v "$pass" '$v|@uri')" \
           | curl -sS "https://$host/realms/master/protocol/openid-connect/token" --data @- 2>/dev/null \
           | jq -r '.access_token // empty' 2>/dev/null || true)"
  unset user pass
  if [ -z "$token" ]; then
    warn "could not get a Keycloak admin token; delete realm $REALM by hand in the admin console (never the sso realm)"
    return 0
  fi
  code="$(printf 'Authorization: Bearer %s\n' "$token" \
          | curl -sS -o /dev/null -w '%{http_code}' -X DELETE -H @- "https://$host/admin/realms/$REALM" 2>/dev/null || true)"
  unset token
  case "$code" in
    204) log "realm $REALM deleted" ;;
    404) log "realm $REALM already absent" ;;
    *)   warn "deleting realm $REALM returned HTTP $code; remove it in the Keycloak admin console (never the sso realm)" ;;
  esac
}
