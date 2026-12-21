#!/usr/bin/env bash
# MaaS access for the agent. The key lives only in the Secret maas-demo-token and in process env.

maas_host() { printf 'maas.%s\n' "$(apps_domain)"; }
maas_model_url() { printf 'https://%s/llm/%s/v1\n' "$(maas_host)" "$MODEL_NAME"; }

# maas_mint -> prints a fresh key on stdout. Same API as the toolkit (POST /maas-api/v1/api-keys).
# The caller's bearer token and the response go through stdin/stdout only, never argv.
maas_mint() {
  local ttl="${MAAS_KEY_TTL:-168h}" body key extra=""
  [ "${MAAS_INSECURE:-false}" = "true" ] && extra="-k"
  body="$(jq -n --arg n "osh-demo-$(date +%s)" --arg s "$MAAS_SUBSCRIPTION" --arg t "$ttl" \
          '{name: $n, subscription: $s, expiresIn: $t}')"
  # shellcheck disable=SC2086
  key="$(printf 'Authorization: Bearer %s\n' "$(oc whoami -t)" \
        | curl -sS $extra -m 30 -X POST "https://$(maas_host)/maas-api/v1/api-keys" \
            -H @- -H 'Content-Type: application/json' -d "$body" \
        | jq -r '.key // empty' 2>/dev/null)"
  [ -n "$key" ] || return 1
  printf '%s' "$key"
}

# maas_key_load -> exports OSH_MAAS_KEY (env MAAS_TOKEN, else Secret maas-demo-token, else mint + store)
maas_key_load() {
  local k
  if [ -n "${MAAS_TOKEN:-}" ]; then
    OSH_MAAS_KEY="$MAAS_TOKEN"
  else
    k="$(secret_get "$NS" maas-demo-token token)"
    if [ -z "$k" ]; then
      maas_ensure_subscription
      log "minting a MaaS key for subscription $MAAS_SUBSCRIPTION (ttl ${MAAS_KEY_TTL:-168h})"
      k="$(maas_mint)" || die "could not mint a MaaS key (set MAAS_TOKEN to use your own, or check the subscription $MAAS_SUBSCRIPTION)"
    fi
    OSH_MAAS_KEY="$k"
  fi
  export OSH_MAAS_KEY
  if [ "$(secret_get "$NS" maas-demo-token token)" != "$OSH_MAAS_KEY" ]; then
    secret_apply "$NS" maas-demo-token token=OSH_MAAS_KEY
  fi
}

# maas_ensure_subscription -> apply the demo-owned MaaSSubscription (model ref + limit from
# versions.env, set with yq in a staged copy) before minting a key against it.
maas_ensure_subscription() {
  local tmp
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/osh-maas.XXXXXX")"
  cp "$SCRIPT_DIR/manifests/maas/"*.yaml "$tmp/"
  SUB="$MAAS_SUBSCRIPTION" SUBNS="$MAAS_SUBSCRIPTION_NAMESPACE" MN="$MODEL_NAME" MNS="$MODEL_NAMESPACE" LIM="$MAAS_TOKENS_PER_MINUTE" \
    yq -i '.metadata.name = strenv(SUB) | .metadata.namespace = strenv(SUBNS) |
           .spec.modelRefs[0].name = strenv(MN) | .spec.modelRefs[0].namespace = strenv(MNS) |
           .spec.modelRefs[0].tokenRateLimits[0].limit = (strenv(LIM) | tonumber)' "$tmp/maassubscription.yaml"
  oc apply -k "$tmp" >/dev/null || { rm -rf "$tmp"; die "could not apply MaaSSubscription $MAAS_SUBSCRIPTION"; }
  rm -rf "$tmp"
  log "MaaS subscription $MAAS_SUBSCRIPTION: $MAAS_TOKENS_PER_MINUTE tokens/min for $MODEL_NAMESPACE/$MODEL_NAME"
}

# maas_delete_subscription -> cleanup counterpart (keys minted against it stop working)
maas_delete_subscription() {
  oc delete maassubscription "$MAAS_SUBSCRIPTION" -n "$MAAS_SUBSCRIPTION_NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
}

