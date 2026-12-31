#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The node service's image (K-A, protocol.md 6.29), built from the
# checked-out source for linux/amd64 and linux/arm64:
#
#   1. assembles the build context in CONTEXT: the tracked (and new, not
#      ignored) files of tom_secrets_service, its path dependencies
#      tom_secrets_core and tom_secrets_age, tsm, and node/ (Dockerfile and
#      entrypoint), without tests and documents;
#   2. with --context-only stops there (tool/publish_node_image.sh builds
#      and pushes from it);
#   3. builds tom-secrets-node:<version>-amd64 and -arm64 (the other
#      architecture than the host's runs under QEMU, which takes a while)
#      and tags the host's as ghcr.io/al-the-bear/tom-secrets-node:<version>;
#   4. checks each: tsm and the service execute, the entrypoint refuses a
#      state on the container's layer, and the entrypoint without
#      a bootstrap or an enrollment ends at once with what is missing.
#
# Arguments: the secrets manager repository's folder, the tsm package folder,
# the context folder, the version, optionally --context-only.
set -u

manager="${1:?the secrets manager repository folder}"
tsm="${2:?the tsm package folder}"
context="${3:?the context folder}"
version="${4:?the version}"
mode="${5:-}"
build="$(cd "$(dirname "$0")/.." && pwd)"
repository="ghcr.io/al-the-bear/tom-secrets-node"
. "$build/tool/image_cleanup.sh"

echo "== the context $context"
rm -rf "$context" && mkdir -p "$context" || exit 1
copy() {
  local name="$1" dir="$2"
  (cd "$dir" && git ls-files -co --exclude-standard \
    | grep -v '^test/\|^doc/\|^example/' > "$context/$name.files") \
    || { echo "FAIL: listing $dir"; exit 1; }
  rsync -a --files-from="$context/$name.files" "$dir/" "$context/$name/" \
    || { echo "FAIL: copying $dir"; exit 1; }
  rm -f "$context/$name.files"
}
copy tom_secrets_service "$manager/tom_secrets_service"
copy tom_secrets_core "$manager/tom_secrets_core"
copy tom_secrets_age "$manager/tom_secrets_age"
copy tsm "$tsm"
cp -R "$build/node" "$context/node" || exit 1
[ "$mode" = "--context-only" ] && { echo "context written"; exit 0; }

host="arm64"
case "$(uname -m)" in x86_64 | amd64) host="amd64" ;; esac
labels=(
  --label "org.opencontainers.image.source=https://github.com/al-the-bear/tom_app_secrets_manager"
  --label "org.opencontainers.image.title=tom-secrets-node"
  --label "org.opencontainers.image.description=The Tom Secrets Manager's node service for Kubernetes"
  --label "org.opencontainers.image.version=$version"
  --label "org.opencontainers.image.licenses=BSD-3-Clause"
)
for arch in "$host" $([ "$host" = arm64 ] && echo amd64 || echo arm64); do
  tag="tom-secrets-node:$version-$arch"
  echo "== build $tag"
  docker build --platform "linux/$arch" -f "$context/node/Dockerfile" \
    "${labels[@]}" -t "$tag" "$context" \
    || { echo "FAIL: the $arch image"; exit 1; }
  echo "== check $tag"
  run() { docker run --rm --platform "linux/$arch" "$@"; }
  run --entrypoint tsm "$tag" --version 2>&1 | grep -q "^tsm v" \
    || { echo "FAIL: tsm does not run in $tag"; exit 1; }
  run --entrypoint /app/bin/tom_secrets_service "$tag" </dev/null 2>&1 \
    | grep -q '"code":"handover"' \
    || { echo "FAIL: the service does not run in $tag"; exit 1; }
  # The state on the container's own layer: refused before anything starts
  # (protocol.md 6.31).
  out="$(run "$tag" 2>&1)"
  status=$?
  if [ "$status" -eq 0 ] || ! printf '%s' "$out" | grep -q 'state_ephemeral'; then
    printf '%s\n' "$out"
    echo "FAIL: the entrypoint with its state on the container layer (exit $status)"
    exit 1
  fi
  # Meant (cattle), or on a volume: on to the start, which has no bootstrap.
  for how in "-e TSM_STATE_EPHEMERAL=1" "--tmpfs /var/lib/tsm -e TSM_STATE_EPHEMERAL=1" \
    "-v tsm-node-check-$$:/var/lib/tsm"; do
    # Word splitting of the options is meant here.
    # shellcheck disable=SC2086
    out="$(run $how "$tag" 2>&1)"
    status=$?
    if [ "$status" -eq 0 ] || ! printf '%s' "$out" | grep -q 'no bootstrap file'; then
      printf '%s\n' "$out"
      echo "FAIL: the entrypoint without a bootstrap ($how, exit $status)"
      exit 1
    fi
  done
  docker volume rm "tsm-node-check-$$" >/dev/null 2>&1
  echo "checked: $tag ($(docker image inspect -f '{{.Size}}' "$tag") bytes)"
done
docker tag "tom-secrets-node:$version-$host" "$repository:$version" || exit 1
# The earlier versions' images this one replaces, by name.
tsm_drop_other_tags tom-secrets-node "$version-amd64" "$version-arm64"
tsm_drop_other_tags "$repository" "$version"
echo "PASS: $repository:$version (amd64 and arm64)"
