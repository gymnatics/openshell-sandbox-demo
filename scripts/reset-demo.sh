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
phase() { openshell sandbox get "$SB" -o json 2>/dev/null | jq -r '(.phase // .status.phase // .sandbox.phase // "") | tostring | ascii_upcase | sub("^SANDBOX_PHASE_"; "")'; }
# A cluster resume leaves the sandbox Stopped while policy commands still succeed: start it and wait.
if [ "$(phase)" != "READY" ]; then
  echo "reset: $SB is $(phase), starting it"
  openshell sandbox start "$SB"
  for _ in $(seq 1 60); do [ "$(phase)" = "READY" ] && break; sleep 5; done
  [ "$(phase)" = "READY" ] || { echo "reset: $SB did not become Ready in 5 min (phase $(phase))" >&2; exit 1; }
fi
openshell policy set "$SB" --policy "$ROOT/policies/base.yaml" --wait
openshell settings set "$SB" --key ocsf_json_enabled --value false
echo "reset: $SB is on the base policy with OCSF JSON off"
