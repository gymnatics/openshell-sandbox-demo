#!/usr/bin/env bash
# reset-demo.sh  -> put the presenter sandbox back to the recording start state:
# base policy loaded and the OCSF JSON stream off. Loads scripts/osh-env.sh itself when needed.
set -euo pipefail
SB="${1:-agent}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Load the pinned CLI, gateway selection and automatic re-login unless the caller already did.
if ! command -v openshell >/dev/null 2>&1 || [ -z "${OPENSHELL_GATEWAY:-}" ]; then
  # shellcheck source=osh-env.sh
  . "$ROOT/scripts/osh-env.sh"
fi
openshell policy set "$SB" --policy "$ROOT/policies/base.yaml" --wait
openshell settings set "$SB" --key ocsf_json_enabled --value false
echo "reset: $SB is on the base policy with OCSF JSON off"
