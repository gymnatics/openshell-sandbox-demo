#!/usr/bin/env bash
# reset-demo.sh  -> put the presenter sandbox back to the recording start state:
# base policy loaded and the OCSF JSON stream off. Needs `openshell` on PATH (see osh-env.sh).
set -euo pipefail
SB="${1:-agent}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
openshell policy set "$SB" --policy "$ROOT/policies/base.yaml" --wait
openshell settings set "$SB" --key ocsf_json_enabled --value false
echo "reset: $SB is on the base policy with OCSF JSON off"
