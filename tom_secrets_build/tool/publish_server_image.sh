#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# Publishes the tsm server's image to ghcr.io/al-the-bear/tom-secrets-server
# (a person's step, with the publisher's registry token and signing key):
#
#   1. builds it for linux/amd64 and linux/arm64 with docker buildx (a
#      builder of the docker-container driver, made once as tsm-publish;
#      the other architecture runs under QEMU, which takes a while) and
#      pushes <version> and latest;
#   2. signs the pushed index by its digest with cosign (the key in
#      COSIGN_KEY, default ~/.tom/cosign/cosign.key; its password in
#      COSIGN_PASSWORD), recorded in the public transparency log;
#   3. attests the SBOM buildkit :pipeline ci -- :relay wrote (release/server-<version>/
#      tom-secrets-server-<version>.spdx.json) to the same digest.
#
# The registry token (a classic token with write:packages) is read from
# GHCR_TOKEN, never an argument. cosign runs from its image (COSIGN_IMAGE).
# Run from tom_secrets_build after buildkit :pipeline ci -- :relay :compose :helm are green:
#
#   GHCR_TOKEN=... COSIGN_PASSWORD=... tool/publish_server_image.sh
#
# Verifying (anyone, with the public key cosign.pub of the release):
#   cosign verify --key cosign.pub ghcr.io/al-the-bear/tom-secrets-server:<version>
set -eu

build="$(cd "$(dirname "$0")/.." && pwd)"
repo_root="$(cd "$build/.." && pwd)"
relay="$repo_root/tom_secrets_relay"
version="$(sed -n 's/^version: *//p' "$relay/pubspec.yaml")"
repository="ghcr.io/al-the-bear/tom-secrets-server"
sbom="$build/release/server-$version/tom-secrets-server-$version.spdx.json"
key="${COSIGN_KEY:-$HOME/.tom/cosign/cosign.key}"
cosign_image="${COSIGN_IMAGE:-ghcr.io/sigstore/cosign/cosign:v2.4.1}"

: "${GHCR_TOKEN:?GHCR_TOKEN holds the registry token (write:packages)}"
: "${COSIGN_PASSWORD:?COSIGN_PASSWORD holds the password of the signing key}"
[ -f "$key" ] || { echo "no signing key at $key (cosign generate-key-pair)"; exit 1; }
[ -f "$sbom" ] || { echo "no SBOM at $sbom: run buildkit :pipeline ci -- :relay first"; exit 1; }

echo "== log in to ghcr.io"
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io -u al-the-bear --password-stdin

echo "== build and push $repository:$version (amd64, arm64)"
docker buildx inspect tsm-publish >/dev/null 2>&1 \
  || docker buildx create --name tsm-publish --driver docker-container >/dev/null
labels=(
  --label "org.opencontainers.image.source=https://github.com/al-the-bear/tom_app_secrets_manager"
  --label "org.opencontainers.image.title=tom-secrets-server"
  --label "org.opencontainers.image.version=$version"
  --label "org.opencontainers.image.licenses=BSD-3-Clause"
)
docker buildx build --builder tsm-publish --pull \
  --platform linux/amd64,linux/arm64 \
  -f tom_secrets_relay/Dockerfile "${labels[@]}" \
  -t "$repository:$version" -t "$repository:latest" \
  --metadata-file "$build/release/server-$version/build-metadata.json" \
  --push "$repo_root"
digest="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["containerimage.digest"])' \
  "$build/release/server-$version/build-metadata.json")"
reference="$repository@$digest"
echo "pushed $reference"

cosign() {
  docker run --rm -e COSIGN_PASSWORD \
    -v "$key:/keys/cosign.key:ro" -v "$(dirname "$sbom"):/sbom:ro" \
    "$cosign_image" "$@" \
    --registry-username al-the-bear --registry-password "$GHCR_TOKEN"
}

echo "== sign"
cosign sign --yes --key /keys/cosign.key "$reference"

echo "== attest the SBOM"
cosign attest --yes --key /keys/cosign.key --type spdxjson \
  --predicate "/sbom/$(basename "$sbom")" "$reference"

echo "$reference" > "$build/release/server-$version/digest.txt"
echo "PUBLISHED: $reference (signed, SBOM attested)"
