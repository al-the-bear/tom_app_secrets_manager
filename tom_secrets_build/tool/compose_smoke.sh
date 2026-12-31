#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The tsm server's Docker Compose kit (tom_secrets_relay/deploy/compose)
# started as a user would, with MinIO (docker-compose.minio.yml,
# server.object.yaml), from the image IMAGE (buildkit :pipeline ci -- :compose builds it),
# under a project name of this run; then tom_secrets_relay's
# test/deploy_smoke_test.dart against it: a client invited, its first realm
# created in the bucket, the primary written and read back, a backup. The
# plain kit and the tunnel profile are checked by `docker compose config`.
# The project and its volumes are removed at the end, red or green. MinIO's
# password and the instance tokens are made for this run; demo data only.
#
# Arguments: the tom_secrets_relay package folder, the image.
set -u

relay="${1:?the tom_secrets_relay folder}"
image="${2:?the image}"
project="tsm-smoke-$$"
work="$relay/.dart_tool/compose-smoke-$$"
kit="$relay/deploy/compose"

cleanup() {
  [ -d "$work" ] && (cd "$work" && docker compose -p "$project" \
    -f docker-compose.yml -f docker-compose.minio.yml down -v \
    >/dev/null 2>&1)
  rm -rf "$work"
}
trap cleanup EXIT

mkdir -p "$work" || exit 1
cp "$kit"/docker-compose.yml "$kit"/docker-compose.minio.yml \
  "$kit"/server.yaml "$kit"/server.object.yaml "$kit"/relay.yaml "$work"/ \
  || exit 1
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
relay_port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
cat > "$work/.env" <<ENV
TSM_SERVER_IMAGE=$image
TSM_SERVER_CONFIG=server.object.yaml
TSM_BIND=127.0.0.1
TSM_PORT=$port
TSM_RELAY_PORT=$relay_port
TSM_MINIO_USER=tsmsmoke$(openssl rand -hex 4)
TSM_MINIO_PASSWORD=$(openssl rand -hex 24)
TSM_BUCKET=tsm-server
ENV
for f in server.yaml server.object.yaml relay.yaml; do
  sed -i.bak "s/replace-with-openssl-rand-hex-24/$(openssl rand -hex 24)/" \
    "$work/$f" && rm "$work/$f.bak"
done
# The test makes its requests in a burst from one address: the per-address
# limits are raised in this run's copy only (the kit keeps the defaults).
python3 - "$work/server.object.yaml" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read().replace(
    "relay:\n",
    "relay:\n  dos: {perSecond: 1000, perMinute: 100000, perDay: 1000000}\n",
    1,
)
open(path, "w").write(text)
PY

cd "$work" || exit 1
echo "== the plain kit and the tunnel profile"
docker compose -p "$project" config >/dev/null \
  && docker compose -p "$project" --profile tunnel config >/dev/null \
  || { echo "FAIL: docker compose config"; exit 1; }

echo "== up with MinIO ($image)"
docker compose -p "$project" -f docker-compose.yml \
  -f docker-compose.minio.yml up -d --wait \
  || { docker compose -p "$project" -f docker-compose.yml \
         -f docker-compose.minio.yml logs --tail 80; \
       echo "FAIL: the kit did not come up"; exit 1; }
url="http://127.0.0.1:$port"
curl -fsS "$url/ready" || { echo "FAIL: /ready"; exit 1; }
echo

echo "== the owner key out of the volume"
docker compose -p "$project" cp server:/data/store/keys "$work/keys" \
  || { echo "FAIL: docker compose cp"; exit 1; }

echo "== the smoke test"
cd "$relay" || exit 1
TSM_SMOKE_URL="$url" TSM_SMOKE_KEYS="$work/keys" TSM_SMOKE_STORAGE=object \
  dart test test/deploy_smoke_test.dart --reporter expanded
status=$?
if [ "$status" -ne 0 ]; then
  (cd "$work" && docker compose -p "$project" -f docker-compose.yml \
    -f docker-compose.minio.yml logs --tail 80 server)
  echo "FAIL: the smoke test"
  exit "$status"
fi
echo "PASS: the Compose kit with MinIO"
