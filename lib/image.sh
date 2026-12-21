#!/usr/bin/env bash
# Agent image: binary BuildConfig build of app/opencode-sandbox, skipped when the source hash matches.

# image_source_hash -> sha256 over app/opencode-sandbox plus the pinned OpenCode and base digests
image_source_hash() {
  local dir="$SCRIPT_DIR/app/opencode-sandbox"
  {
    printf 'opencode=%s %s\nubi=%s\n' "$OPENCODE_VERSION" "$OPENCODE_SHA256" "$UBI_MINIMAL_DIGEST"
    ( cd "$dir" && find . -type f -print | LC_ALL=C sort | while IFS= read -r f; do
        printf '%s  %s\n' "$(sha256 "$f")" "$f"
      done )
  } | sha256
}

# image_label_hash -> source-hash label of the current ImageStreamTag (empty when absent)
image_label_hash() {
  oc get istag opencode-sandbox:latest -n "$NS" -o json 2>/dev/null \
    | jq -r '.image.dockerImageMetadata.Config.Labels["io.rhoai-demo/source-hash"] // empty' 2>/dev/null || true
}

# image_ref -> internal registry reference pinned by digest
image_ref() {
  local d
  d="$(oc get istag opencode-sandbox:latest -n "$NS" -o jsonpath='{.image.metadata.name}' 2>/dev/null || true)"
  [ -n "$d" ] || return 1
  printf 'image-registry.openshift-image-registry.svc:5000/%s/opencode-sandbox@%s\n' "$NS" "$d"
}

image_build() {
  local want have
  want="$(image_source_hash)"
  have="$(image_label_hash)"
  if [ -n "$have" ] && [ "$have" = "$want" ]; then
    log "image up to date (source-hash $(printf %s "$want" | cut -c1-12)); skipping the build"
    return 0
  fi
  log "building opencode-sandbox on the cluster"
  oc start-build opencode-sandbox -n "$NS" --from-dir="$SCRIPT_DIR/app/opencode-sandbox" \
    --build-arg "OPENCODE_VERSION=$OPENCODE_VERSION" \
    --build-arg "OPENCODE_SHA256=$OPENCODE_SHA256" \
    --build-arg "SOURCE_HASH=$want" \
    --follow --wait
}
