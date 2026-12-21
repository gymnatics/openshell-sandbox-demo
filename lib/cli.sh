#!/usr/bin/env bash
# openshell CLI: pinned download, sha256 check (fail closed), per-cluster config dir.

# cli_asset -> "<tarball name> <sha256>" for this machine
cli_asset() {
  local os arch
  os="$(uname -s)"; arch="$(uname -m)"
  case "$os/$arch" in
    Darwin/arm64)         echo "openshell-aarch64-apple-darwin.tar.gz $OPENSHELL_CLI_SHA256_DARWIN_ARM64" ;;
    Linux/x86_64)         echo "openshell-x86_64-unknown-linux-musl.tar.gz $OPENSHELL_CLI_SHA256_LINUX_X86_64" ;;
    Linux/aarch64|Linux/arm64) echo "openshell-aarch64-unknown-linux-musl.tar.gz $OPENSHELL_CLI_SHA256_LINUX_AARCH64" ;;
    *) die "no openshell $OPENSHELL_VERSION CLI build for $os/$arch (Intel macOS has none; set OSH_CLI_BIN to your own 0.1.3 binary)" ;;
  esac
}

# cli_bin_dir -> directory holding the openshell binary
cli_bin_dir() { printf '%s/cli-%s\n' "$(state_root)" "$OPENSHELL_VERSION"; }

# cli_ensure -> sets OSH_BIN (downloads and verifies when needed)
cli_ensure() {
  local asset sum dir tmp got
  if [ -n "${OSH_CLI_BIN:-}" ]; then
    [ -x "$OSH_CLI_BIN" ] || die "OSH_CLI_BIN is not executable: $OSH_CLI_BIN"
    OSH_BIN="$OSH_CLI_BIN"; return 0
  fi
  dir="$(cli_bin_dir)"
  if [ -x "$dir/openshell" ]; then OSH_BIN="$dir/openshell"; return 0; fi
  require_cmd curl tar
  read -r asset sum <<EOF_ASSET
$(cli_asset)
EOF_ASSET
  mkdir -p "$dir"
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/osh-cli.XXXXXX")"
  log "downloading openshell CLI $OPENSHELL_VERSION ($asset)"
  curl -fsSL -o "$tmp/$asset" "https://github.com/NVIDIA/OpenShell/releases/download/v${OPENSHELL_VERSION}/${asset}" \
    || { rm -rf "$tmp"; die "download failed: $asset"; }
  got="$(sha256 "$tmp/$asset")"
  if [ "$got" != "$sum" ]; then
    rm -rf "$tmp"
    die "sha256 mismatch for $asset (expected $sum, got $got); refusing to use it"
  fi
  tar -xzf "$tmp/$asset" -C "$tmp"
  [ -f "$tmp/openshell" ] || { rm -rf "$tmp"; die "tarball $asset does not contain an openshell binary"; }
  mv "$tmp/openshell" "$dir/openshell"
  chmod 0755 "$dir/openshell"
  rm -rf "$tmp"
  OSH_BIN="$dir/openshell"
}

# osh ARGS...  -> run the CLI against this demo's gateway with the automation client credentials.
# OSH_AUTOMATION_SECRET is loaded once per process from the cluster Secret and passed through env.
osh() {
  osh_fresh_login
  XDG_CONFIG_HOME="$(state_dir)/xdg" OPENSHELL_GATEWAY="$NS" \
  OPENSHELL_OIDC_CLIENT_SECRET="${OSH_AUTOMATION_SECRET:-}" "$OSH_BIN" "$@"
}

# osh_fresh_login -> client-credentials tokens get no refresh token and Keycloak's default access
# token lifespan is 5 min, so re-run `gateway login` (non-interactive with the client secret in
# env) when the last login is older than OSH_LOGIN_MAX_AGE seconds (default 240).
osh_fresh_login() {
  local stamp now last
  [ -n "${OSH_AUTOMATION_SECRET:-}" ] || return 0
  stamp="$(state_dir)/.last-login"
  [ -f "$(state_dir)/xdg/openshell/active_gateway" ] || [ -d "$(state_dir)/xdg/openshell/gateways/$NS" ] || return 0
  now="$(date +%s)"; last="$(cat "$stamp" 2>/dev/null || echo 0)"
  [ $((now - last)) -lt "${OSH_LOGIN_MAX_AGE:-240}" ] && return 0
  if XDG_CONFIG_HOME="$(state_dir)/xdg" OPENSHELL_GATEWAY="$NS" OPENSHELL_OIDC_CLIENT_SECRET="$OSH_AUTOMATION_SECRET" \
       "$OSH_BIN" gateway login "$NS" </dev/null >/dev/null 2>&1; then
    printf '%s\n' "$now" > "$stamp"
  fi
}

# cli_load_secret -> read the automation client secret from the cluster (env only)
cli_load_secret() {
  [ -n "${OSH_AUTOMATION_SECRET:-}" ] && return 0
  OSH_AUTOMATION_SECRET="$(secret_get "$NS" openshell-automation client-secret)"
  [ -n "$OSH_AUTOMATION_SECRET" ] || die "Secret openshell-automation not found in $NS (run: deploy.sh deploy --only realm)"
}
