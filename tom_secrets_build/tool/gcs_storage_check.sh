#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The tsm server's `object` storage with `credentials: gcp` against a GCS
# emulator (buildkit :pipeline ci -- :gcs): a throwaway fake-gcs-server container on a
# loopback port, then tom_secrets_relay's test/object_storage_test.dart with
# TSM_GCS_EMULATOR naming it (the tests make their buckets there and serve
# the workload's token from a metadata server of their own). The container
# is removed at the end, red or green. Never real cloud storage; demo data
# only.
#
# Argument: the tom_secrets_relay package folder. GCS_IMAGE names another
# emulator image.
set -u

relay="${1:?the tom_secrets_relay folder}"
gcs_image="${GCS_IMAGE:-fsouza/fake-gcs-server:latest}"
run="tsm-gcs-$$"

cleanup() {
  docker rm -fv "$run" >/dev/null 2>&1
}
trap cleanup EXIT

echo "== the GCS emulator ($gcs_image)"
docker run -d --name "$run" -p 127.0.0.1::4443 "$gcs_image" \
  -scheme http -backend memory >/dev/null || { echo "FAIL: emulator"; exit 1; }
port="$(docker port "$run" 4443/tcp | head -1 | sed 's/.*://')"
endpoint="http://127.0.0.1:$port"
for _ in $(seq 1 60); do
  curl -fsS "$endpoint/storage/v1/b?project=demo" >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS "$endpoint/storage/v1/b?project=demo" >/dev/null \
  || { echo "FAIL: the emulator does not answer at $endpoint"; exit 1; }
echo "the GCS emulator at $endpoint"

echo "== object storage with the workload identity against the emulator"
cd "$relay" || exit 1
TSM_GCS_EMULATOR="$endpoint" dart test test/object_storage_test.dart \
  --reporter expanded --concurrency 1
status=$?
if [ "$status" -ne 0 ]; then
  echo "FAIL: the object storage tests against the GCS emulator"
  exit "$status"
fi
echo "PASS: object storage with the workload identity against the emulator"
