#!/usr/bin/env bash
# show-denied.sh [SANDBOX] [SINCE]  -> table of DENIED events from the sandbox log.
# Hostnames of the cluster are shown as <apps-domain>. Needs `openshell` on PATH (see osh-env.sh).
set -euo pipefail

SB="${1:-agent}"
SINCE="${2:-30m}"
DOMAIN="${DEMO_APPS_DOMAIN:-}"

printf '%-10s %-28s %-42s %s\n' EVENT BINARY DESTINATION REASON
openshell logs "$SB" --source sandbox --since "$SINCE" 2>&1 \
  | grep 'DENIED' \
  | sed -E 's/.*(NET:[A-Z]+|HTTP:[A-Z]+).*DENIED ([^ (]+)(\([0-9]+\))? -> ([^ ]+).*\[reason:([^]]*)\].*/\1\t\2\t\4\t\5/' \
  | { if [ -n "$DOMAIN" ]; then sed "s|$DOMAIN|<apps-domain>|g"; else cat; fi; } \
  | awk -F'\t' 'NF == 4 { printf "%-10s %-28s %-42s %s\n", $1, $2, $3, $4 }' \
  | sort -u
