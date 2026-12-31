#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The enclave image of a server whose keys live in a Nitro enclave
# (security.md, Measured key release), built from the checked-out source:
#
#   1. assembles the build context in CONTEXT: the tracked (and new, not
#      ignored) files of tom_secrets_service, without tests and documents,
#      and enclave/;
#   2. builds tom-secrets-enclave:<version> twice without the cache, and
#      each into an EIF with nitro-cli (in a container, through the Docker
#      socket: no Nitro host needed), signed with the enclave signing key
#      (PCR8, $TSM_ENCLAVE_SIGNING, default ~/.tom/enclave, made by
#      tool/enclave_signing_key.sh);
#   3. fails unless both builds have the same PCR0, PCR1, PCR2 and PCR8
#      (the build is reproducible);
#   4. writes OUT/tom-secrets-enclave-<version>-<arch>.eif, OUT/enclave.pcrs.json
#      ({version, arch, eif, eifSha256, hashAlgorithm, pcrs {"0": <hex>,
#      ...}}) and OUT/SHA256SUMS over both;
#   5. checks the EIF with nitro-cli describe-eif: the same measurements
#      and a valid signature.
#
# The EIF is of this machine's architecture (arm64 for Graviton instances,
# x86_64 for the others): nitro-cli's kernel and init are the build
# machine's.
#
# Arguments: the secrets manager repository's folder, the context folder,
# the output folder, the version.
set -u

manager="${1:?the secrets manager repository folder}"
context="${2:?the context folder}"
out="${3:?the output folder}"
version="${4:?the version}"
build="$(cd "$(dirname "$0")/.." && pwd)"
. "$build/tool/image_cleanup.sh"
signing="${TSM_ENCLAVE_SIGNING:-$HOME/.tom/enclave}"
nitro="tom-secrets-nitro-cli:1.5.4"
arch="$(uname -m)"
case "$arch" in arm64 | aarch64) arch="arm64" ;; *) arch="x86_64" ;; esac

for f in key.pem cert.pem; do
  [ -f "$signing/$f" ] || {
    echo "FAIL: no $signing/$f: make the enclave signing key with"
    echo "      tool/enclave_signing_key.sh (or set TSM_ENCLAVE_SIGNING)"
    exit 1
  }
done

echo "== the context $context"
rm -rf "$context" && mkdir -p "$context" || exit 1
(cd "$manager/tom_secrets_service" && git ls-files -co --exclude-standard \
  | grep -v '^test/\|^doc/\|^example/' > "$context/files") \
  || { echo "FAIL: listing tom_secrets_service"; exit 1; }
rsync -a --files-from="$context/files" "$manager/tom_secrets_service/" \
  "$context/tom_secrets_service/" || { echo "FAIL: copying"; exit 1; }
rm -f "$context/files"
cp -R "$build/enclave" "$context/enclave" || exit 1

echo "== nitro-cli ($nitro)"
docker image inspect "$nitro" >/dev/null 2>&1 \
  || docker build -t "$nitro" -f "$build/enclave/Dockerfile.nitro-cli" \
    "$build/enclave" || { echo "FAIL: the nitro-cli image"; exit 1; }

work="$context/eif"
mkdir -p "$work" "$out" || exit 1
for n in 1 2; do
  tag="tom-secrets-enclave:$version-build$n"
  echo "== build $n: $tag (no cache)"
  docker build --no-cache -f "$context/enclave/Dockerfile" \
    --label "org.opencontainers.image.version=$version" \
    -t "$tag" "$context" > "$work/docker$n.log" 2>&1 \
    || { tail -30 "$work/docker$n.log"; echo "FAIL: the image, build $n"; exit 1; }
  echo "== EIF $n"
  docker run --rm \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -v "$work:/work" -v "$signing:/signing:ro" \
    -e NITRO_CLI_ARTIFACTS=/tmp/nitro \
    "$nitro" build-enclave --docker-uri "$tag" \
      --output-file "/work/enclave$n.eif" \
      --signing-certificate /signing/cert.pem --private-key /signing/key.pem \
      > "$work/measurements$n.json" 2> "$work/nitro$n.log" \
    || { cat "$work/nitro$n.log"; echo "FAIL: nitro-cli, build $n"; exit 1; }
done

echo "== reproducible: PCR0 to PCR2 and PCR8 of both builds"
python3 - "$work/measurements1.json" "$work/measurements2.json" <<'PY' || exit 1
import json, sys
a, b = (json.load(open(p))["Measurements"] for p in sys.argv[1:3])
for pcr in ("PCR0", "PCR1", "PCR2", "PCR8"):
    if a.get(pcr) != b.get(pcr):
        print(f"FAIL: {pcr} differs between two builds of the same source:")
        print(f"  {a.get(pcr)}\n  {b.get(pcr)}")
        sys.exit(1)
    print(f"  {pcr} {a[pcr][:24]}... the same")
PY

eif="tom-secrets-enclave-$version-$arch.eif"
cp "$work/enclave1.eif" "$out/$eif" || exit 1
docker tag "tom-secrets-enclave:$version-build1" "tom-secrets-enclave:$version"
docker rmi -f "tom-secrets-enclave:$version-build2" >/dev/null 2>&1
# Build 1 lives on as <version>; the earlier versions' images go, by name.
docker rmi "tom-secrets-enclave:$version-build1" >/dev/null 2>&1
tsm_drop_other_tags tom-secrets-enclave "$version"
python3 - "$work/measurements1.json" "$out" "$eif" "$version" "$arch" <<'PY' || exit 1
import hashlib, json, os, sys
m = json.load(open(sys.argv[1]))["Measurements"]
out, eif, version, arch = sys.argv[2:6]
digest = hashlib.sha256(open(os.path.join(out, eif), "rb").read()).hexdigest()
pcrs = {k[3:]: v.lower() for k, v in m.items() if k.startswith("PCR")}
record = {"version": version, "arch": arch, "eif": eif, "eifSha256": digest,
          "hashAlgorithm": m.get("HashAlgorithm", ""), "pcrs": pcrs}
with open(os.path.join(out, "enclave.pcrs.json"), "w") as f:
    json.dump(record, f, indent=2, sort_keys=True)
    f.write("\n")
sums = hashlib.sha256(open(os.path.join(out, "enclave.pcrs.json"), "rb").read()).hexdigest()
with open(os.path.join(out, "SHA256SUMS"), "w") as f:
    f.write(f"{digest}  {eif}\n{sums}  enclave.pcrs.json\n")
print(f"  wrote {eif}, enclave.pcrs.json, SHA256SUMS")
PY

echo "== describe-eif: the same measurements, a valid signature"
docker run --rm -v "$out:/out:ro" "$nitro" describe-eif \
  --eif-path "/out/$eif" > "$work/describe.json" 2> "$work/describe.log" \
  || { cat "$work/describe.log"; echo "FAIL: describe-eif"; exit 1; }
python3 - "$work/describe.json" "$out/enclave.pcrs.json" <<'PY' || exit 1
import json, sys
d = json.load(open(sys.argv[1]))
want = json.load(open(sys.argv[2]))["pcrs"]
have = {k[3:]: v.lower() for k, v in d["Measurements"].items() if k.startswith("PCR")}
for k, v in want.items():
    if have.get(k) != v:
        print(f"FAIL: describe-eif names another PCR{k}")
        sys.exit(1)
if not (d.get("IsSigned") and d.get("SignatureCheck")):
    print("FAIL: the EIF's signature does not verify")
    sys.exit(1)
print("  measurements and signature checked")
PY
echo "enclave image $version ($arch) built"
