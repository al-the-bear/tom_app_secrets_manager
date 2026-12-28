#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The enclave image's signing key (security.md, Measured key release):
# nitro-cli signs the EIF with it, and PCR8 is the hash of its certificate,
# so a key policy can name the signer beside the image. An ECDSA P-384 key
# and a self-signed certificate (three years) in the folder named (default
# $TSM_ENCLAVE_SIGNING, else ~/.tom/enclave): key.pem (0600) and cert.pem.
# An existing key is never replaced: PCR8 would change with it.
#
#   tool/enclave_signing_key.sh [folder]
set -eu
dir="${1:-${TSM_ENCLAVE_SIGNING:-$HOME/.tom/enclave}}"
mkdir -p "$dir"
chmod 700 "$dir"
if [ -e "$dir/key.pem" ]; then
  echo "$dir/key.pem exists: kept (a new key changes PCR8)"
  exit 0
fi
umask 077
openssl ecparam -name secp384r1 -genkey -noout -out "$dir/key.pem"
openssl req -new -x509 -key "$dir/key.pem" -out "$dir/cert.pem" -days 1095 \
  -subj "/CN=Tom Secrets Manager enclave image" -sha384
chmod 600 "$dir/key.pem"
chmod 644 "$dir/cert.pem"
echo "the enclave signing key: $dir/key.pem, its certificate $dir/cert.pem"
