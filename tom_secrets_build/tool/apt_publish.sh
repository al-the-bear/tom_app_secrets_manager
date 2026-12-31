#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# Publishes Debian packages into the APT repository of Tom Secrets Manager
# (al-the-bear/tom_apt_repository, served by GitHub Pages at
# https://al-the-bear.github.io/tom_apt_repository): reprepro, in a
# throwaway Ubuntu 24.04 container, puts the packages into the suite named
# (`stable` or `testing`, component `main`, amd64 and arm64) and signs the
# suite's Release files with the repository key; then the clone is
# committed as ONE new commit replacing the branch (force-pushed with
# --push). Started by a person; no workflow.
#
#   tool/apt_publish.sh <clone> <stable|testing> <package.deb>... [--push]
#
# Old versions go by themselves: reprepro keeps one version of each package
# per suite and architecture (a new one replaces it; `deleteunreferenced`
# drops the files no suite names), and the branch is one commit, so its
# history holds nothing older either.
#
# The key: TSM_APT_GNUPGHOME (default ~/.tom/apt/gnupg, outside every
# repository) holds its secret key, TSM_APT_KEY names it (default: the
# fingerprint below). Nothing of the key leaves that folder but the
# signatures and the public key (tom-secrets-manager.gpg / .asc).
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
key=${TSM_APT_KEY:-4D2EAD973973FB5CC5C319D12B4FC47EC92DC5ED}
gnupg=${TSM_APT_GNUPGHOME:-$HOME/.tom/apt/gnupg}
push=0
args=()
for a in "$@"; do
  if [ "$a" = --push ]; then push=1; else args+=("$a"); fi
done
[ ${#args[@]} -ge 3 ] || { echo "usage: $0 <clone> <stable|testing> <package.deb>... [--push]" >&2; exit 2; }
clone=$(cd "${args[0]}" && pwd)
suite=${args[1]}
case "$suite" in stable | testing) ;; *) echo "the suite is stable or testing, not $suite" >&2; exit 2 ;; esac
debs=("${args[@]:2}")
[ -d "$gnupg" ] || { echo "no key folder $gnupg (TSM_APT_GNUPGHOME)" >&2; exit 2; }

mkdir -p "$clone/conf"
for s in stable testing; do
  cat <<EOD
Origin: Tom Secrets Manager
Label: Tom Secrets Manager
Suite: $s
Codename: $s
Architectures: amd64 arm64
Components: main
Description: Tom Secrets Manager ($s; in development)
SignWith: $key

EOD
done >"$clone/conf/distributions"
printf 'verbose\n' >"$clone/conf/options"

. "$here/image_cleanup.sh"
image=tom-secrets-apt-publish:latest
replaced=$(tsm_image_id "$image")
docker build -q -t "$image" - >/dev/null <<'EOD'
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends reprepro gnupg ca-certificates && rm -rf /var/lib/apt/lists/*
EOD
tsm_drop_replaced "$replaced" "$image"
container=$(docker run -d --rm "$image" sleep infinity)
trap 'docker rm -f "$container" >/dev/null 2>&1 || true' EXIT
# The key folder is copied in (an agent's sockets do not work across a bind
# mount on macOS) and gone with the container.
# COPYFILE_DISABLE and --no-xattrs: no macOS ._ files in the copies.
export COPYFILE_DISABLE=1
tar -C "$gnupg" --no-xattrs --exclude='S.*' --exclude='._*' -cf - . | docker exec -i "$container" sh -c 'mkdir -m 700 /gnupg && tar -C /gnupg -xf -'
tar -C "$clone" --no-xattrs --exclude=.git --exclude='._*' -cf - . | docker exec -i "$container" sh -c 'mkdir /repo && tar -C /repo -xf -'
docker exec "$container" mkdir /debs
for d in "${debs[@]}"; do docker cp "$d" "$container:/debs/" >/dev/null; done
docker exec -e GNUPGHOME=/gnupg "$container" sh -ec "
  chmod -R go-rwx /gnupg
  reprepro -b /repo includedeb $suite /debs/*.deb
  reprepro -b /repo export
  reprepro -b /repo deleteunreferenced
  gpg --batch --export $key > /repo/tom-secrets-manager.gpg
  gpg --batch --armor --export $key > /repo/tom-secrets-manager.asc
  reprepro -b /repo list $suite
"
# The result back into the clone (everything but .git replaced).
find "$clone" -mindepth 1 -maxdepth 1 ! -name .git -exec rm -rf {} +
docker exec "$container" tar -C /repo -cf - . | tar -C "$clone" -xf -
find "$clone" -name '._*' ! -path '*/.git/*' -delete
touch "$clone/.nojekyll"
cp "$here/apt_repository_index.html" "$clone/index.html"

if [ "$push" = 1 ]; then
  cd "$clone"
  git checkout -q --orphan publish
  git add -A
  git commit -q -m "Tom Secrets Manager packages ($(date -u +%Y-%m-%d))"
  git branch -M main
  git push -q --force origin main
  echo "published: https://al-the-bear.github.io/tom_apt_repository/dists/$suite/"
else
  echo "built into $clone (not pushed: --push)"
fi
