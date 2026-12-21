#!/usr/bin/env bash
# Provider profile, provider, and sandbox creation. All OpenShell calls go through osh().

# shellcheck disable=SC2034  # used by deploy.sh and verify.sh
SANDBOX_NAME="agent"
VERIFY_SANDBOX_NAME="osh-verify"
PROVIDER_NAME="maas"
PROFILE_ID="rhoai-maas"

# profile_exists ID / provider_exists NAME
profile_exists()  { osh profile list 2>/dev/null | grep -qw -- "$1"; }
provider_exists() { osh provider list --names 2>/dev/null | grep -qx -- "$1"; }

sandbox_exists() { osh sandbox list --names 2>/dev/null | grep -qx -- "$1"; }

# sandbox_is_ready NAME -> rc 0 when the sandbox phase is Ready (json first, table as fallback)
sandbox_is_ready() {
  local out
  out="$(osh sandbox get "$1" -o json 2>/dev/null)" || return 1
  if printf '%s' "$out" | jq -e '(.phase // .status.phase // .sandbox.phase // "") | tostring | test("^(SANDBOX_PHASE_)?READY$"; "i")' >/dev/null 2>&1; then
    return 0
  fi
  out="$(osh sandbox get "$1" 2>/dev/null)" || return 1
  printf '%s' "$out" | grep -Eiq '(^|[[:space:]:])Ready([[:space:]]|$)' && ! printf '%s' "$out" | grep -Eiq 'not[ _-]?ready'
}

# wait_sandbox_ready NAME [SECONDS]
wait_sandbox_ready() {
  poll "${2:-600}" 5 sandbox_is_ready "$1"
}

# sandbox_profile_import -> import providers/rhoai-maas.yaml with the MaaS host filled in (mktemp copy)
sandbox_profile_import() {
  local tmp
  if profile_exists "$PROFILE_ID"; then
    log "provider profile $PROFILE_ID already imported"
    return 0
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/osh-profile.XXXXXX")"
  MAAS_HOST="$(maas_host)" yq '.endpoints[0].host = strenv(MAAS_HOST)' \
    "$SCRIPT_DIR/providers/rhoai-maas.yaml" > "$tmp/rhoai-maas.yaml"
  osh profile lint -f "$tmp/rhoai-maas.yaml" >/dev/null || { rm -rf "$tmp"; die "provider profile failed 'openshell profile lint'"; }
  osh profile import -f "$tmp/rhoai-maas.yaml"
  rm -rf "$tmp"
}

# sandbox_provider_create -> provider "maas" (value from env, never argv)
sandbox_provider_create() {
  if provider_exists "$PROVIDER_NAME"; then
    log "provider $PROVIDER_NAME already exists (delete it first to rotate the key)"
    return 0
  fi
  RHOAI_MODEL_TOKEN="$OSH_MAAS_KEY" osh provider create --name "$PROVIDER_NAME" --type "$PROFILE_ID" \
    --credential RHOAI_MODEL_TOKEN
}

# sandbox_create NAME -> create a sandbox with the agent image, MaaS provider, base policy and fixture
sandbox_create() {
  local name="$1" ref
  ref="$(image_ref)" || die "image opencode-sandbox:latest not built yet (run: deploy.sh deploy --only image)"
  osh sandbox create --name "$name" --detach --from "$ref" --provider "$PROVIDER_NAME" \
    --policy "$SCRIPT_DIR/policies/base.yaml" \
    --upload "$SCRIPT_DIR/fixtures/invoice-utils:/sandbox/invoice-utils" --no-git-ignore \
    --env "RHOAI_MODEL_URL=$(maas_model_url)" --env "RHOAI_MODEL_ID=$MODEL_ID"
  # No "-- <command>": CLI 0.1.3 rejects --upload together with a command; --detach starts the
  # sandbox's canonical main process, and the presenter attaches with `sandbox exec`.
}
