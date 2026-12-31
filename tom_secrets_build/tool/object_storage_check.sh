#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The tsm server's `object` storage kind against MinIO and its store on
# PostgreSQL (buildkit :pipeline ci -- :object starts both): a throwaway MinIO container on a
# loopback port with access keys made for this run, the bucket tsm-ci
# (versioning on) and tsm-ci-plain (versioning off), made with the image's
# own mc; a throwaway PostgreSQL container with a password made for this
# run; then tom_secrets_relay's test/store_database_test.dart,
# test/store_test.dart and test/object_storage_test.dart with
# TSM_MINIO_ENDPOINT, TSM_MINIO_ACCESS_KEY, TSM_MINIO_SECRET_KEY and
# TSM_POSTGRES_HOST, TSM_POSTGRES_PORT, TSM_POSTGRES_USER,
# TSM_POSTGRES_PASSWORD (each harness in a database of its own; two server
# processes on one database and one bucket).
# The containers are removed at the end, red or green.
# Never real cloud storage; demo data only.
#
# Argument: the tom_secrets_relay package folder. MINIO_IMAGE names another
# MinIO server image, MC_IMAGE another MinIO client image (`mc` as its
# entry point; it runs in the server container's network), POSTGRES_IMAGE
# another PostgreSQL image. The defaults are Chainguard's: MinIO no longer
# publishes `minio/minio` images to pull.
set -u

relay="${1:?the tom_secrets_relay folder}"
minio_image="${MINIO_IMAGE:-cgr.dev/chainguard/minio:latest}"
mc_image="${MC_IMAGE:-cgr.dev/chainguard/minio-client:latest}"
postgres_image="${POSTGRES_IMAGE:-postgres:17}"
run="tsm-object-$$"
pg="tsm-postgres-$$"
user="tsmci$(openssl rand -hex 4)"
secret="$(openssl rand -hex 20)"
pg_password="$(openssl rand -hex 20)"

cleanup() {
  docker rm -fv "$run" "$pg" >/dev/null 2>&1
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
mc() {
  docker run --rm --network "container:$run" \
    -e "MC_HOST_ci=http://$user:$secret@127.0.0.1:9000" "$mc_image" "$@"
}
{ mc mb ci/tsm-ci ci/tsm-ci-plain && mc version enable ci/tsm-ci; } \
  || { echo "FAIL: buckets"; exit 1; }

echo "== PostgreSQL ($postgres_image)"
docker run -d --name "$pg" -p 127.0.0.1::5432 \
  -e "POSTGRES_PASSWORD=$pg_password" \
  "$postgres_image" >/dev/null || { echo "FAIL: postgres"; exit 1; }
pg_port="$(docker port "$pg" 5432/tcp | head -1 | sed 's/.*://')"
for _ in $(seq 1 60); do
  docker exec "$pg" pg_isready -U postgres -h 127.0.0.1 >/dev/null 2>&1 \
    && break
  sleep 1
done
docker exec "$pg" pg_isready -U postgres -h 127.0.0.1 >/dev/null \
  || { echo "FAIL: PostgreSQL does not answer"; exit 1; }
echo "PostgreSQL at 127.0.0.1:$pg_port"

echo "== the store on PostgreSQL, object storage against MinIO"
cd "$relay" || exit 1
TSM_MINIO_ENDPOINT="$endpoint" TSM_MINIO_ACCESS_KEY="$user" \
  TSM_MINIO_SECRET_KEY="$secret" \
  TSM_POSTGRES_HOST=127.0.0.1 TSM_POSTGRES_PORT="$pg_port" \
  TSM_POSTGRES_USER=postgres TSM_POSTGRES_PASSWORD="$pg_password" \
  dart test test/store_database_test.dart test/store_test.dart \
  test/backup_targets_test.dart \
  test/object_storage_test.dart --reporter expanded --concurrency 1
status=$?
if [ "$status" -ne 0 ]; then
  echo "FAIL: the store and object storage tests"
  exit "$status"
fi
echo "PASS: the store on PostgreSQL, object storage against MinIO"
