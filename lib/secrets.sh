#!/usr/bin/env bash
# Secret helpers. Values travel through process env and stdin only, never argv.

# secret_exists NS NAME
secret_exists() { oc get secret "$2" -n "$1" >/dev/null 2>&1; }

# secret_get NS NAME KEY -> decoded value (empty when missing). KEY may contain dots or dashes.
secret_get() {
  local ns="$1" name="$2" key="$3" b64
  b64="$(oc get secret "$name" -n "$ns" -o json 2>/dev/null | jq -r --arg k "$key" '.data[$k] // empty' 2>/dev/null || true)"
  [ -n "$b64" ] || return 0
  printf '%s' "$b64" | b64d
}

# secret_apply NS NAME KEY=ENVVAR...
# Builds an Opaque Secret from the named environment variables and applies it via stdin.
# The values never appear in argv (jq reads them from $ENV).
secret_apply() {
  local ns="$1" name="$2" spec="" kv
  shift 2
  for kv in "$@"; do spec="$spec,$kv"; done
  jq -n --arg ns "$ns" --arg name "$name" --arg spec "${spec#,}" '
    {apiVersion: "v1", kind: "Secret",
     metadata: {name: $name, namespace: $ns,
                labels: {"app.kubernetes.io/part-of": "openshell-sandbox"}},
     type: "Opaque",
     data: ($spec | split(",") | map(split("=") | {key: .[0], value: ($ENV[.[1]] // "" | @base64)}) | from_entries)}' \
    | oc apply -f - >/dev/null
}

# env_or_secret VAR NS NAME KEY  -> sets VAR from the Secret when it exists there, else generates nothing
# (callers generate and apply). Prints nothing.
load_secret_into() {
  local var="$1" v
  v="$(secret_get "$2" "$3" "$4")"
  # shellcheck disable=SC2163
  [ -z "$v" ] || export "$var=$v"
}
