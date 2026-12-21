#!/usr/bin/env bash
# Source in the presenter terminal (recording/term.rc does this): puts the pinned `openshell`
# CLI on PATH, points it at this demo's gateway and loads the automation client secret from the
# cluster into this shell's environment only.
#
#   source scripts/osh-env.sh

_osh_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../versions.env
. "$_osh_root/versions.env"
# shellcheck source=../lib/common.sh
. "$_osh_root/lib/common.sh"
# shellcheck source=../lib/secrets.sh
. "$_osh_root/lib/secrets.sh"
# shellcheck disable=SC2034  # read by the sourced helpers
DEMO_NAME=openshell-sandbox
NS="${DEMO_NAMESPACE:-openshell-demo}"
if [ -z "${DEMO_APPS_DOMAIN:-}" ]; then DEMO_APPS_DOMAIN="$(apps_domain)"; export DEMO_APPS_DOMAIN; fi
_osh_state="$(state_dir)"
export XDG_CONFIG_HOME="$_osh_state/xdg"
unset _osh_state
export OPENSHELL_GATEWAY="$NS"
if [ -n "${OSH_CLI_BIN:-}" ]; then PATH="$(dirname "$OSH_CLI_BIN"):$PATH"; else PATH="$(state_root)/cli-$OPENSHELL_VERSION:$PATH"; fi
export PATH
OPENSHELL_OIDC_CLIENT_SECRET="$(secret_get "$NS" openshell-automation client-secret)"
export OPENSHELL_OIDC_CLIENT_SECRET
unset _osh_root
