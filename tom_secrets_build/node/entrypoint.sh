#!/bin/sh
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The node service's PID 1 (K-A, protocol.md 6.29): `tsm start --unlock`
# (on the first start it enrolls the node into its server group with
# TSM_ENROLL_PROOF and TSM_ENROLL_BUNDLE_FILE, then starts the service in
# server mode and unlocks it), then waits while the service runs. SIGTERM
# (the pod stopping) locks and stops the service and ends with it; the
# service ending by itself ends the container, so the kubelet restarts it.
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
  echo "tom-secrets-node: stopping the service"
  tsm stop || kill "${pid:-0}" 2>/dev/null
}

mkdir -p "$TSM_DATA_DIR" "$TSM_RUNTIME_DIR" "$TSM_CONFIG_DIR"
chmod 0700 "$TSM_DATA_DIR" "$TSM_RUNTIME_DIR" "$TSM_CONFIG_DIR"

if ! tsm start --unlock; then
  echo "tom-secrets-node: tsm start --unlock failed" >&2
  exit 1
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
