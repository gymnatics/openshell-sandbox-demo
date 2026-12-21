#!/usr/bin/env bash
# pods.sh  -> UID and restart count of the sandbox pods (before/after table for the policy reload)
set -euo pipefail
NS="${DEMO_NAMESPACE:-openshell-demo}"
oc get pods -n "$NS" -l openshell.ai/boundary-pair -o json \
  | jq -r '["POD","UID","RESTARTS"], (.items[] | [.metadata.name, .metadata.uid[0:8], ([.status.containerStatuses[]?.restartCount] | add // 0)]) | @tsv' \
  | column -t -s "$(printf '\t')"
