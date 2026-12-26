#!/bin/sh
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The node service's PID 1 (K-A, protocol.md 6.29): `tsm doctor --state`
# (protocol.md 6.31), then `tsm start --unlock`
# (on the first start it enrolls the node into its server group with
# TSM_ENROLL_PROOF and TSM_ENROLL_BUNDLE_FILE, then starts the service in
# server mode and unlocks it), then waits while the service runs. SIGTERM
# (the pod stopping) is passed to the service, which drains (protocol.md
# 6.31: no new connection, open requests finish for up to 10 seconds) and
# stops; the container ends with it. The service ending by itself ends the
# container, so the kubelet restarts it.
#
# With TSM_SYNC set (K-D, the sync controller), `tsm sync $TSM_SYNC` runs
# beside the service (e.g. "--to kubernetes --namespace apps"); its ending
# ends the container too.
set -u

terminated=0
sync_pid=""
stop_service() {
  terminated=1
  if [ -n "$sync_pid" ]; then kill "$sync_pid" 2>/dev/null; fi
  echo "tom-secrets-node: the service drains and stops"
  if [ -n "${pid:-}" ]; then
    kill -TERM "$pid" 2>/dev/null || tsm stop
  else
    tsm stop
  fi
}

state="${TSM_STATE_DIR:-${TSM_DATA_DIR:-/var/lib/tsm}}"
data="${TSM_DATA_DIR:-$state}"
config="${TSM_CONFIG_DIR:-$state/config}"
mkdir -p "$data" "$TSM_RUNTIME_DIR" "$config"
chmod 0700 "$data" "$TSM_RUNTIME_DIR" "$config"

# The state must outlive the container (protocol.md 6.31): a volume, or
# TSM_STATE_EPHEMERAL=1 where members are cattle (they enroll again by
# their group's policy) or restore sealed state (TSM_STATE_FROM).
if [ "${TSM_STATE_EPHEMERAL:-}" = 1 ] || [ -n "${TSM_STATE_FROM:-}" ]; then
  tsm doctor --state --ephemeral || exit 1
elif ! tsm doctor --state; then
  echo "tom-secrets-node: the state at $data is lost with the container" >&2
  exit 1
fi

# With TSM_STATE_FROM and an empty state, tsm start restores the sealed
# state of the instance this one replaces first.
if ! tsm start --unlock; then
  echo "tom-secrets-node: tsm start --unlock failed" >&2
  exit 1
fi

# Sealed state: sealed now and again after each change, into
# TSM_STATE_STORE under TSM_STATE_SEAL_TO, where the group allows it. A
# restored state keeps sealing by itself.
if [ -n "${TSM_STATE_SEAL_TO:-}" ] && [ -n "${TSM_STATE_STORE:-}" ] &&
  [ ! -f "$data/sealed-state.json" ]; then
  if ! tsm state seal --to "$TSM_STATE_SEAL_TO" --store "$TSM_STATE_STORE"; then
    echo "tom-secrets-node: the state is not sealed (does the group allow" \
      "it? tsm groups policy <group> --sealed-state)" >&2
  fi
fi
pid="$(sed -n 's/^{"pid":\([0-9]*\).*/\1/p' "$TSM_RUNTIME_DIR/service.json")"
if [ -z "$pid" ]; then
  echo "tom-secrets-node: no service.json with the service's pid" >&2
  exit 1
fi
echo "tom-secrets-node: the service runs as pid $pid"

if [ -n "${TSM_SYNC:-}" ]; then
  # Word splitting of the arguments is meant here.
  # shellcheck disable=SC2086
  tsm sync $TSM_SYNC &
  sync_pid=$!
  echo "tom-secrets-node: tsm sync runs as pid $sync_pid"
fi

# Running and not a zombie: the service, started detached, is PID 1's
# child once tsm has ended.
alive() {
  state="$(sed -n 's/^[0-9]* ([^)]*) \(.\).*/\1/p' "/proc/$pid/stat" 2>/dev/null)"
  [ -n "$state" ] && [ "$state" != Z ]
}

syncing() {
  [ -z "$sync_pid" ] || kill -0 "$sync_pid" 2>/dev/null
}

trap stop_service TERM INT
while alive && syncing; do
  # A sleep in the background, so a signal is taken at once.
  sleep 2 &
  wait $! 2>/dev/null
done
if [ "$terminated" = 1 ]; then
  echo "tom-secrets-node: stopped"
  exit 0
fi
if ! syncing; then
  echo "tom-secrets-node: tsm sync ended" >&2
  tsm stop || kill "$pid" 2>/dev/null
  exit 1
fi
echo "tom-secrets-node: the service ended" >&2
exit 1
