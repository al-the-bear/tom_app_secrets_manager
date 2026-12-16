#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The tsm server's `object` storage kind against MinIO (ci.sh :object starts
# it): a throwaway MinIO container on a loopback port with access keys made
# for this run, the bucket tsm-ci (versioning on) and tsm-ci-plain
# (versioning off), made with the image's own mc, then tom_secrets_relay's
# test/object_storage_test.dart with TSM_MINIO_ENDPOINT,
# TSM_MINIO_ACCESS_KEY and TSM_MINIO_SECRET_KEY.
# The container is removed at the end, red or green.
# Never real cloud storage; demo data only.
#
# Argument: the tom_secrets_relay package folder. MINIO_IMAGE names another
# image (it must carry `mc`, as minio/minio does).
set -u

relay="${1:?the tom_secrets_relay folder}"
minio_image="${MINIO_IMAGE:-minio/minio:latest}"
run="tsm-object-$$"
user="tsmci$(openssl rand -hex 4)"
secret="$(openssl rand -hex 20)"

cleanup() {
  docker rm -f "$run" >/dev/null 2>&1
}
trap cleanup EXIT

echo "== MinIO ($minio_image)"
docker run -d --name "$run" -p 127.0.0.1::9000 \
  -e "MINIO_ROOT_USER=$user" -e "MINIO_ROOT_PASSWORD=$secret" \
  "$minio_image" server /data >/dev/null || { echo "FAIL: minio"; exit 1; }
port="$(docker port "$run" 9000/tcp | head -1 | sed 's/.*://')"
endpoint="http://127.0.0.1:$port"
for _ in $(seq 1 60); do
  curl -fsS "$endpoint/minio/health/live" >/dev/null 2>&1 && break
  sleep 1
done
curl -fsS "$endpoint/minio/health/live" >/dev/null \
  || { echo "FAIL: MinIO does not answer at $endpoint"; exit 1; }
echo "MinIO at $endpoint"

echo "== the buckets"
docker exec "$run" /bin/sh -c "
  mc alias set ci http://127.0.0.1:9000 $user $secret >/dev/null &&
  mc mb ci/tsm-ci ci/tsm-ci-plain &&
  mc version enable ci/tsm-ci" || { echo "FAIL: buckets"; exit 1; }

echo "== test/object_storage_test.dart"
cd "$relay" || exit 1
TSM_MINIO_ENDPOINT="$endpoint" TSM_MINIO_ACCESS_KEY="$user" \
  TSM_MINIO_SECRET_KEY="$secret" \
  dart test test/object_storage_test.dart --reporter expanded
status=$?
if [ "$status" -ne 0 ]; then
  echo "FAIL: the object storage tests"
  exit "$status"
fi
echo "PASS: object storage against MinIO"
