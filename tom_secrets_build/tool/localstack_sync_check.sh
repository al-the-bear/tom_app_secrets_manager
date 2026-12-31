#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# `tsm sync` into AWS Secrets Manager and Parameter Store against LocalStack
# (buildkit :pipeline ci -- :localstack, L-D): a throwaway LocalStack container on a loopback
# port, then tsm's test/cloud_sync_localstack_test.dart with
# TSM_LOCALSTACK_ENDPOINT naming it (the service in the test's process plans,
# tsm writes through tom_core's AWS providers). The container is removed at
# the end, red or green. Never a real AWS account; demo data only.
#
# Argument: the tsm package folder. LOCALSTACK_IMAGE names another image.
set -u

tsm="${1:?the tsm package folder}"
image="${LOCALSTACK_IMAGE:-localstack/localstack:3.8}"
run="tsm-localstack-$$"

cleanup() {
  docker rm -fv "$run" >/dev/null 2>&1
}
trap cleanup EXIT

echo "== LocalStack ($image)"
docker run -d --name "$run" -p 127.0.0.1::4566 \
  -e SERVICES=secretsmanager,ssm "$image" >/dev/null \
  || { echo "FAIL: LocalStack"; exit 1; }
port="$(docker port "$run" 4566/tcp | head -1 | sed 's/.*://')"
endpoint="http://127.0.0.1:$port"
ready=""
for _ in $(seq 1 90); do
  health="$(curl -fsS "$endpoint/_localstack/health" 2>/dev/null || true)"
  if printf '%s' "$health" | grep -q '"secretsmanager": "\(available\|running\)"' &&
    printf '%s' "$health" | grep -q '"ssm": "\(available\|running\)"'; then
    ready=1
    break
  fi
  sleep 1
done
[ -n "$ready" ] || { echo "FAIL: LocalStack does not answer at $endpoint"; exit 1; }
echo "LocalStack at $endpoint"

echo "== tsm sync into Secrets Manager and Parameter Store"
cd "$tsm" || exit 1
output="$(TSM_LOCALSTACK_ENDPOINT="$endpoint/" dart test \
  test/cloud_sync_localstack_test.dart --reporter expanded --concurrency 1 2>&1)"
status=$?
printf '%s\n' "$output"
if [ "$status" -ne 0 ]; then
  echo "FAIL: tsm sync against LocalStack"
  exit "$status"
fi
if printf '%s' "$output" | grep -q 'Skip:'; then
  echo "FAIL: a LocalStack test skipped"
  exit 1
fi
echo "PASS: tsm sync into Secrets Manager and Parameter Store"
