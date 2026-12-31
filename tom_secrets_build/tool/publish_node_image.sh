#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# Publishes the node service's image to ghcr.io/al-the-bear/tom-secrets-node
# (a person's step, with the publisher's registry token and signing key),
# versioned as the secrets service it carries:
#
#   1. assembles the build context (tool/node_image.sh --context-only) and
#      builds it for linux/amd64 and linux/arm64 with docker buildx (a
#      builder of the docker-container driver, made once as tsm-publish;
#      the other architecture runs under QEMU, which takes a while), pushing
#      <version> and latest;
#   2. signs the pushed index by its digest with cosign (the key in
#      COSIGN_KEY, default ~/.tom/cosign/cosign.key; its password in
#      COSIGN_PASSWORD), recorded in the public transparency log.
#
# The registry token (a classic token with write:packages) is read from
# GHCR_TOKEN, never an argument. cosign runs from its image (COSIGN_IMAGE).
# Run from tom_secrets_build after buildkit :pipeline ci -- :node-image :node-kind are green:
#
#   GHCR_TOKEN=... COSIGN_PASSWORD=... tool/publish_node_image.sh
#
# Verifying (anyone, with the public key cosign.pub of the release):
#   cosign verify --key cosign.pub ghcr.io/al-the-bear/tom-secrets-node:<version>
set -eu

build="$(cd "$(dirname "$0")/.." && pwd)"
# The two other repositories where the CI finds them (repositories.yaml,
# the workspace layout, or side-by-side clones), unless named.
eval "$(cd "$build" && dart run bin/repository_roots.dart)"
manager="${TSM_MANAGER_ROOT:-$manager}"
tsm="${TSM_CLIENTS_ROOT:-$clients}/clients/dart/tsm"
version="$(sed -n 's/^version: *//p' "$manager/tom_secrets_service/pubspec.yaml")"
repository="ghcr.io/al-the-bear/tom-secrets-node"
out="$build/release/node-$version"
context="$build/.dart_tool/node-image/context"
key="${COSIGN_KEY:-$HOME/.tom/cosign/cosign.key}"
cosign_image="${COSIGN_IMAGE:-ghcr.io/sigstore/cosign/cosign:v2.4.1}"

: "${GHCR_TOKEN:?GHCR_TOKEN holds the registry token (write:packages)}"
: "${COSIGN_PASSWORD:?COSIGN_PASSWORD holds the password of the signing key}"
[ -f "$key" ] || { echo "no signing key at $key (cosign generate-key-pair)"; exit 1; }
mkdir -p "$out"

"$build/tool/node_image.sh" "$manager" "$tsm" "$context" "$version" --context-only

echo "== log in to ghcr.io"
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io -u al-the-bear --password-stdin

echo "== build and push $repository:$version (amd64, arm64)"
docker buildx inspect tsm-publish >/dev/null 2>&1 \
  || docker buildx create --name tsm-publish --driver docker-container >/dev/null
docker buildx build --builder tsm-publish --pull \
  --platform linux/amd64,linux/arm64 \
  -f "$context/node/Dockerfile" \
  --label "org.opencontainers.image.source=https://github.com/al-the-bear/tom_app_secrets_manager" \
  --label "org.opencontainers.image.title=tom-secrets-node" \
  --label "org.opencontainers.image.version=$version" \
  --label "org.opencontainers.image.licenses=BSD-3-Clause" \
  -t "$repository:$version" -t "$repository:latest" \
  --metadata-file "$out/build-metadata.json" \
  --push "$context"
digest="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["containerimage.digest"])' \
  "$out/build-metadata.json")"
reference="$repository@$digest"
echo "pushed $reference"

echo "== sign"
docker run --rm -e COSIGN_PASSWORD -v "$key:/keys/cosign.key:ro" \
  "$cosign_image" sign --yes --key /keys/cosign.key "$reference" \
  --registry-username al-the-bear --registry-password "$GHCR_TOKEN"

echo "$reference" > "$out/digest.txt"
echo "PUBLISHED: $reference (signed); pin it in the chart with"
echo "  nodeService.image.digest=$digest"
