#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# Builds the Linux release and its Debian packages (`:release :deb` of the CI,
# run in the container as `dart run bin/tom_secrets_build.dart`, the program
# the pipeline `ci` runs: the container has no buildkit) in
# a throwaway Ubuntu 24.04 container for one architecture (--arch amd64 or
# arm64; default this host's; the other one runs emulated, e.g. amd64 on
# Apple silicon through Docker Desktop, slower; there the release's smoke
# run is red, as the service sees the emulator as every program's
# executable, and the packages are written all the same), from the
# working trees of the three repositories (build output left out), and
# copies the packages to tom_secrets_build/release/<version>/deb/. Started
# by a person on a host with Docker; nothing else is changed.
#
#   tool/deb_in_container.sh [--arch amd64|arm64] [--revision N]
#
# The other two repositories: TSM_MANAGER_REPO and TSM_CLIENTS_REPO, else
# beside this repository under their GitHub names, else as the workspace
# lays them out. The apps' resource files are checked first, on this host
# (buildkit :tom-resources --check; a stale one stops it before the
# container). Prints the packages built; exits non-zero when the resources
# check, :release or :deb is red (its summary line says which step).
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
build=$(cd "$here/.." && pwd)
. "$here/image_cleanup.sh"
app=$(cd "$build/.." && pwd)
revision=1
case "$(uname -m)" in x86_64 | amd64) arch=amd64 ;; *) arch=arm64 ;; esac
while [ $# -gt 0 ]; do
  case "$1" in
    --revision) revision=$2; shift 2 ;;
    --arch) arch=$2; shift 2 ;;
    *) echo "usage: $0 [--arch amd64|arm64] [--revision N]" >&2; exit 2 ;;
  esac
done
case "$arch" in amd64 | arm64) ;; *) echo "the architecture is amd64 or arm64, not $arch" >&2; exit 2 ;; esac

manager=${TSM_MANAGER_REPO:-}
clients=${TSM_CLIENTS_REPO:-}
for base in "$app/.." "$app/../tom_ai"; do
  for name in tom_secrets_manager secrets_manager; do
    [ -z "$manager" ] && [ -d "$base/$name/tom_secrets_service" ] && manager=$(cd "$base/$name" && pwd)
  done
  for name in tom_secrets_clients secrets_clients; do
    [ -z "$clients" ] && [ -d "$base/$name/clients/dart/tsm" ] && clients=$(cd "$base/$name" && pwd)
  done
done
[ -n "$manager" ] && [ -n "$clients" ] \
  || { echo "the tom_secrets_manager and tom_secrets_clients clones are not found (TSM_MANAGER_REPO, TSM_CLIENTS_REPO)" >&2; exit 2; }

# The apps' resource files are checked here, in the trees the container
# builds from: the container has no resourcekit, and the packages carry the
# committed files. A stale one stops the build (assemble and commit it with
# buildkit :tom-resources in the app first).
resources=0
for a in tom_secrets_app tom_secrets_mobile; do
  echo "== resources: buildkit :tom-resources --check in $a"
  (cd "$app/$a" && buildkit :tom-resources --check) || resources=1
done
if [ "$resources" != 0 ]; then
  echo "RED: resources: a committed resource file is stale; run buildkit :tom-resources in the app and commit it" >&2
  exit 1
fi
echo "[resources] … green"

image=tom-secrets-deb-build:$arch
replaced=$(tsm_image_id "$image")
# The base image pulled for the architecture named (a tag shared between
# architectures would otherwise hold whichever was pulled last).
docker build -q --pull --platform "linux/$arch" -t "$image" -f "$build/linux/Dockerfile.deb" "$build/linux" >/dev/null
# The builder image the rebuild replaced (a new base or toolchain), by id.
tsm_drop_replaced "$replaced" "$image"

version=$(sed -n 's/^version: *\([0-9.]*\).*/\1/p' "$app/tom_secrets_app/pubspec.yaml")
out="$build/release/$version/deb"
mkdir -p "$out"

# The working trees, without build output, side by side under their GitHub
# names (the CI's side-by-side layout).
copy() { # copy <tree> <name>: the tree into the container's /src/<name>
  COPYFILE_DISABLE=1 tar -C "$1" --no-xattrs --exclude=._\* --exclude=.dart_tool --exclude=build --exclude=testlog \
    --exclude=node_modules --exclude=release --exclude=ztmp --exclude=.git \
    -cf - . | docker exec -i "$container" sh -c "mkdir -p /src/$2 && tar -C /src/$2 -xf -"
}
container=$(docker run -d --rm --platform "linux/$arch" "$image" sleep infinity)
trap 'docker rm -f "$container" >/dev/null 2>&1 || true' EXIT
copy "$app" tom_app_secrets_manager
copy "$manager" tom_secrets_manager
copy "$clients" tom_secrets_clients
# The CI reads git metadata of the repositories (the standalone check): an
# empty repository each is enough for :release and :deb.
docker exec "$container" sh -c 'for r in /src/*; do git -C "$r" init -q; done'

status=0
docker exec -e TSM_DEB_REVISION="$revision" -e TSM_RESOURCES_CHECKED=1 \
  -w /src/tom_app_secrets_manager/tom_secrets_build \
  "$container" dart run bin/tom_secrets_build.dart :release :deb || status=$?
docker exec "$container" sh -c "tar -C /src/tom_app_secrets_manager/tom_secrets_build/release/$version/deb -cf - ." \
  | tar -C "$out" -xf - || true
docker exec "$container" sh -c "tar -C /src/tom_app_secrets_manager/tom_secrets_build -cf - testlog" \
  | tar -C "$build/release/$version" -xf - || true
ls -l "$out"
exit "$status"
