#!/usr/bin/env bash
# ocsf-tail.sh  -> the latest OCSF JSON network event (class_uid 4001) from the sandbox supervisor.
# Needs oc logged in. Enable the stream first: openshell settings set agent --key ocsf_json_enabled --value true
set -euo pipefail
NS="${DEMO_NAMESPACE:-openshell-demo}"
pod="$(oc get pods -n "$NS" -l openshell.ai/boundary-pair -o name | grep 'os-supervisor-' | head -n 1)"
[ -n "$pod" ] || { echo "no supervisor pod found" >&2; exit 1; }
oc logs "$pod" -n "$NS" -c supervisor --since=2m \
  | sed -n 's/.*OCSF-JSON //p' \
  | jq -c 'select(.class_uid == 4001) | {class_uid, activity_name, disposition, dst_endpoint, process: .actor.process.name}' \
  | tail -n 1
