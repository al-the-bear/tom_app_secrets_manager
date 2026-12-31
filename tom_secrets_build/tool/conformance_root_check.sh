#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The conformance suite as root in a throwaway Linux container (buildkit :pipeline ci --
# :conformance-root starts it): every runner over every table, the cases
# that need a second user included (protocol.md 3.3: a runtime directory or
# client.sock of another user, a service answering as another user), and the
# function libraries' gateway table (protocol.md 6.30). Only
# root has a second user to hand them: the driver runs the fake service as
# nobody where a case asks for it. Demo data only; nothing leaves the
# container.
#
# Mounted: /mnt/clients (tom_secrets_clients). RUNNERS (space-separated)
# narrows the runners; default every one. Exits non-zero when a runner is
# red or not measured.
set -u

echo "== tools"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq >/dev/null && apt-get install -y -qq \
  python3 python3-jsonschema python3-venv nodejs npm default-jdk-headless \
  maven cmake gcc g++ clang make curl ca-certificates iproute2 >/dev/null \
  || { echo "FAIL: apt-get"; exit 1; }
arch="$(dpkg --print-architecture)"
go_version="$(curl -fsSL 'https://go.dev/VERSION?m=text' | head -1)"
curl -fsSL "https://go.dev/dl/${go_version}.linux-${arch}.tar.gz" \
  | tar -C /usr/local -xzf - || { echo "FAIL: Go"; exit 1; }
curl -fsSL https://sh.rustup.rs \
  | sh -s -- -y -q --profile minimal >/dev/null || { echo "FAIL: Rust"; exit 1; }
export PATH="/usr/local/go/bin:$HOME/.cargo/bin:$PATH"

echo "== the working tree"
mkdir -p /src/clients
tar -C /mnt/clients --exclude=.dart_tool --exclude=build --exclude=testlog \
  --exclude=node_modules --exclude=target --exclude=ztmp --exclude=dist \
  -cf - protocol conformance clients | tar -C /src/clients -xf -
cd /src/clients || exit 1

echo "== conformance as root ($(id -un), a second user: nobody)"
args=(--strict -v)
for r in ${RUNNERS:-}; do args+=(--runner "$r"); done
python3 conformance/tool/conformance.py run "${args[@]}" \
  | grep -v '^  ok '
exit "${PIPESTATUS[0]}"
