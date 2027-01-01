#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The guest half of the TPM2 sealed-credential check: what runs inside the
# two Ubuntu 24.04 VMs, as root, one phase per call. The host half is the
# D4rt step tool/steps/sealed_credential_tpm2_check.dart
# (buildkit :pipeline tpm2-check -- <work directory>), which copies this
# file to /home/ubuntu/check.sh and runs
#
#     sudo bash /home/ubuntu/check.sh <phase> [argument]
#
# with the phases guest-setup [tpm-only], guest-seal, guest-boot <label>,
# guest-pcr, guest-refuse and guest-cleanup. The working tree's sources are
# in /home/ubuntu/src.tar, the guest's Dart SDK in /home/ubuntu/dartsdk.zip.
# Each check prints a PASS or FAIL line; the host counts them. Demo data
# only.
set -u

password='primary-demo-pw'
unit=tsm-unlock-demo.service


pass_line() { echo "PASS: $*"; }
fail_line() { echo "FAIL: $*"; }
expect() { # expect <what> <command...>: the command succeeds
  local what="$1"; shift
  if "$@" >/dev/null 2>&1; then pass_line "$what"; else fail_line "$what"; fi
}
# No file holds the plain password (the check's own files and the pub
# cache's copy of the demo installation aside). grep exits 2 for a file it
# cannot read (lxcfs, sockets) even when nothing matched, and 0 on a match.
no_plain_password() {
  grep -rqs -D skip --exclude-dir=ubuntu --exclude-dir=.pub-cache "$password" "$@"
  [ $? -ne 0 ]
}
# As the user would in a login session, whose runtime directory pam_systemd
# names (su from a script gets none on Ubuntu).
as() { local who="$1"; shift; su - "$who" -c "export XDG_RUNTIME_DIR=/run/user/$(id -u "$who"); $*"; }

# The checks of a start of the unit: unlocked, the service running as demo
# in the unit, the credential gone, demo's own tsm finding it unlocked.
guest_started_checks() { # <label> <journal options>
  local label="$1" journal="$2" uid pid log
  uid=$(id -u demo)
  expect "$label: the unit is active" test "$(systemctl is-active $unit)" = active
  # shellcheck disable=SC2086
  log=$(journalctl $journal -u $unit --no-pager -o cat)
  echo "$log" | grep -qx unlocked && pass_line "$label: tsm started and unlocked the service" \
    || { echo "$log" | tail -20; fail_line "$label: tsm started and unlocked the service"; }
  pid=$(sed -n 's/.*"pid": *\([0-9]*\).*/\1/p' "/run/user/$uid/tsm/service.json" 2>/dev/null)
  expect "$label: the service runs as demo, in the unit" \
    sh -c "test -n '$pid' && test \"\$(stat -c %U /proc/$pid)\" = demo && grep -q $unit /proc/$pid/cgroup"
  # systemd 255 keeps the decrypted credential in /run/credentials/<unit>
  # while the unit is active (a oneshot that remains); 257 shows none there.
  local creds="/run/credentials/$unit"
  if [ -e "$creds" ]; then
    echo "INFO: $label: the decrypted credential stays in $creds while the unit is active"
    findmnt -no FSTYPE,OPTIONS "$creds"
    expect "$label: it is in memory only (tmpfs, read-only, never swapped)" \
      sh -c "findmnt -no FSTYPE,OPTIONS '$creds' | grep -q '^tmpfs .*ro,.*noswap'"
    expect "$label: another user cannot read it" \
      sh -c "! runuser -u nobody -- cat '$creds/tsm-master'"
  else
    pass_line "$label: the credential is gone once the start has finished"
  fi
  local status
  # The password on su's standard input: in its command line the journal
  # would keep it (_CMDLINE).
  status=$(printf '%s\n' "$password" | as demo "tsm --password-stdin status" 2>&1)
  echo "$status" | grep -q 'running, unlocked' \
    && pass_line "$label: demo's own tsm finds it (/run/user/$uid/tsm), unlocked" \
    || { echo "$status"; fail_line "$label: demo's own tsm finds it, unlocked"; }
}

guest_setup() { # the tools, the service and tsm built, a demo user
  echo "== TPM support before the TPM libraries"
  ls -l /dev/tpm0 /dev/tpmrm0
  expect "the kernel sees a TPM 2.0" test "$(cat /sys/class/tpm/tpm0/tpm_version_major)" = 2
  systemd --version | head -1
  systemd-creds has-tpm2 || true
  printf x | systemd-creds encrypt --with-key=tpm2 - /root/probe.cred 2>&1 \
    && echo "INFO: sealing to the TPM works without the TPM libraries" \
    || echo "INFO: sealing to the TPM fails without the TPM libraries"
  rm -f /root/probe.cred
  echo "== tools"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq >/dev/null
  apt-get install -y -qq tpm2-tools unzip gcc clang libc6-dev >/dev/null \
    || { fail_line "apt-get"; return; }
  echo "== TPM support with the TPM libraries (tpm2-tools brings libtss2)"
  systemd-creds has-tpm2
  expect "systemd-creds finds a usable TPM 2.0" systemd-creds has-tpm2
  [ "${1:-}" = tpm-only ] && return
  unzip -q /home/ubuntu/dartsdk.zip -d /usr/lib && mv /usr/lib/dart-sdk /usr/lib/dart
  export PATH=/usr/lib/dart/bin:$PATH HOME=/root PUB_CACHE=/root/.pub-cache
  dart --version
  mkdir -p /src && tar -C /src -xf /home/ubuntu/src.tar
  echo "== build"
  local service=/src/manager/tom_secrets_service
  (cd "$service" && dart pub get >/dev/null && dart build cli \
    -t bin/tom_secrets_service.dart -o /build >/dev/null) \
    || { fail_line "build the service"; return; }
  # dart build cli (tsm's closure has build hooks): its executable and
  # its program library (libdartaottsm.so) join the service's bundle.
  (cd /src/clients/tsm && dart pub get >/dev/null && dart build cli -t bin/tsm.dart \
    -o /build/tsm >/dev/null && cp /build/tsm/bundle/bin/tsm /build/bundle/bin/tsm \
    && cp /build/tsm/bundle/lib/libdartaottsm.so /build/bundle/lib/) || { fail_line "build tsm"; return; }
  chmod -R a+rX /build
  echo "== step 1: tsm install --system, lingering"
  expect "tsm install --system" /build/bundle/bin/tsm install --system --accept-admin-risk
  useradd -m -s /bin/bash demo
  (cd "$service" && dart run tool/demo_installation.dart \
    /home/demo/.local/share/tom-secrets-manager /home/demo/vaults >/dev/null) \
    || { fail_line "the demo installation"; return; }
  chown -R demo:demo /home/demo
  expect "lingering for demo" loginctl enable-linger demo
}

guest_seal_and_start() { # steps 2 to 4 as the guide shows them
  local uid; uid=$(id -u demo)
  echo "== step 2: the master password sealed to the TPM"
  mkdir -p /etc/tsm && chmod 700 /etc/tsm
  printf '%s' "$password" | systemd-creds encrypt --name=tsm-master \
    --with-key=tpm2 --tpm2-pcrs= - /etc/tsm/tsm-master.cred \
    || { fail_line "systemd-creds encrypt --with-key=tpm2 --tpm2-pcrs="; return; }
  chmod 600 /etc/tsm/tsm-master.cred
  # tsm doctor reads what the seal is bound to from its header.
  expect "tsm doctor: the seal is bound to the TPM alone" \
    sh -c "/build/bundle/bin/tsm doctor --update --credential /etc/tsm/tsm-master.cred | grep -q 'tsm-master.cred: bound to the TPM alone'"
  expect "the sealed file holds no plain password" sh -c "! grep -q '$password' /etc/tsm/tsm-master.cred"
  expect "root opens it on this machine" \
    sh -c "systemd-creds decrypt --name=tsm-master /etc/tsm/tsm-master.cred - | grep -qx '$password'"
  # Sealed to the TPM alone: the host key is not needed to open it.
  mv /var/lib/systemd/credential.secret /var/lib/systemd/credential.secret.aside 2>/dev/null
  expect "it opens without the host key (the TPM alone)" \
    sh -c "systemd-creds decrypt --name=tsm-master /etc/tsm/tsm-master.cred - | grep -qx '$password'"
  [ -e /var/lib/systemd/credential.secret.aside ] \
    && mv /var/lib/systemd/credential.secret.aside /var/lib/systemd/credential.secret

  echo "== step 3: the unit, as the guide shows it"
  sed -e "s/<user>/demo/g" -e "s/<uid>/$uid/g" >/etc/systemd/system/$unit <<'EOF'
[Unit]
Description=Tom Secrets Manager for <user>, unlocked at boot
Wants=network-online.target
After=network-online.target user-runtime-dir@<uid>.service
Requires=user-runtime-dir@<uid>.service

[Service]
Type=oneshot
RemainAfterExit=yes
User=<user>
Environment=XDG_RUNTIME_DIR=/run/user/<uid>
# The process hardening a server needs (below).
LimitCORE=0
LimitMEMLOCK=infinity
LoadCredentialEncrypted=tsm-master:/etc/tsm/tsm-master.cred
ExecStart=/bin/sh -c 'exec tsm --password-stdin start --unlock < "$CREDENTIALS_DIRECTORY/tsm-master"'

[Install]
WantedBy=multi-user.target
EOF
  expect "systemd reads the unit" systemd-analyze verify /etc/systemd/system/$unit
  echo "== step 4: enabled and started"
  systemctl daemon-reload
  if systemctl enable --now $unit; then pass_line "the unit started"; else
    journalctl -u $unit --no-pager -o cat | tail -20; fail_line "the unit started"; return
  fi
  systemctl show -p After $unit | tr ' ' '\n' | grep -q '^tpm2.target$' \
    && echo "INFO: systemd orders the unit after tpm2.target" \
    || echo "INFO: systemd does not order the unit after tpm2.target (the boots below show whether it needs to)"
  guest_started_checks "first start" ""
  expect "no plain password on the disk (the journal included)" \
    no_plain_password /etc /home /var /tmp /root /usr/local /opt
}

guest_after_boot() { # <label>: the unit's start at this boot
  local label="$1"
  systemctl is-system-running --wait >/dev/null 2>&1 || true
  guest_started_checks "$label" "-b"
}

guest_pcr() { # the guide's seal (the TPM alone) and the default (PCR 7)
  echo "== systemd's default seal binds PCR 7; the guide's binds none"
  tpm2_pcrread sha256:7 2>&1 | tail -1
  printf '%s' "$password" | systemd-creds encrypt --name=tsm-master \
    --with-key=tpm2 - /root/pcr7.cred \
    || { fail_line "systemd-creds encrypt --with-key=tpm2 (default PCRs)"; return; }
  local doctor
  doctor=$(/build/bundle/bin/tsm doctor --update --credential /root/pcr7.cred 2>&1)
  echo "$doctor" | grep -q 'pcr7.cred: bound to the TPM and the values of PCR 7' \
    && echo "$doctor" | grep -q '^seal_pcrs:' \
    && pass_line "tsm doctor: the default seal is bound to PCR 7, a finding" \
    || { echo "$doctor"; fail_line "tsm doctor: the default seal is bound to PCR 7, a finding"; }
  tpm2_pcrextend 7:sha256=0000000000000000000000000000000000000000000000000000000000000001 \
    || { fail_line "tpm2_pcrextend"; return; }
  if systemd-creds decrypt --name=tsm-master /root/pcr7.cred - >/dev/null 2>&1; then
    fail_line "with PCR 7 changed the default seal no longer opens"
  else
    pass_line "with PCR 7 changed the default seal no longer opens"
  fi
  rm -f /root/pcr7.cred
  expect "the guide's seal (no PCR) opens after the PCR change" \
    sh -c "systemd-creds decrypt --name=tsm-master /etc/tsm/tsm-master.cred - | grep -qx '$password'"
  systemctl stop $unit
  expect "with PCR 7 changed the unit still starts" systemctl start $unit
  guest_started_checks "after the PCR change" "-b"
}

guest_refuse() { # on machine B: the file copied from A
  echo "== machine B: the sealed file copied from machine A"
  expect "B has a TPM 2.0 of its own" systemd-creds has-tpm2
  local out
  out=$(systemd-creds decrypt --name=tsm-master /root/tsm-master.cred - 2>&1)
  if [ $? -ne 0 ] && ! echo "$out" | grep -q "$password"; then
    pass_line "machine B refuses the copied credential"
    echo "$out" | tail -2
  else
    fail_line "machine B refuses the copied credential"
  fi
  rm -f /root/tsm-master.cred
  expect "nothing of it left on B" test ! -e /root/tsm-master.cred
}

guest_cleanup() { # the unit, the sealed file, the install and the demo user
  local uid; uid=$(id -u demo)
  echo "== cleanup"
  systemctl disable --now $unit >/dev/null 2>&1
  rm -f /etc/systemd/system/$unit
  rm -rf /etc/tsm
  systemctl daemon-reload
  loginctl disable-linger demo
  loginctl terminate-user demo 2>/dev/null
  sleep 1
  /build/bundle/bin/tsm uninstall --system --purge >/dev/null 2>&1 \
    || /usr/local/bin/tsm uninstall --system --purge
  userdel -r demo 2>/dev/null
  expect "the demo user is gone" sh -c "! id demo"
  expect "its home is gone" test ! -e /home/demo
  expect "its runtime directory is gone" test ! -e "/run/user/$uid"
  expect "the unit is gone" sh -c "test ! -e /etc/systemd/system/$unit && ! systemctl cat $unit"
  expect "the sealed file is gone" test ! -e /etc/tsm
  expect "no credential left in /run/credentials" test ! -e "/run/credentials/$unit"
  expect "the system install is gone" sh -c "! command -v tsm && test ! -e /var/lib/tom-secrets-manager"
  expect "no plain password anywhere" \
    no_plain_password /etc /home /var /tmp /root /run /usr/local /opt
}

case "${1:-}" in
  guest-setup) guest_setup "${2:-}"; exit 0 ;;
  guest-seal) guest_seal_and_start; exit 0 ;;
  guest-boot) guest_after_boot "$2"; exit 0 ;;
  guest-pcr) guest_pcr; exit 0 ;;
  guest-refuse) guest_refuse; exit 0 ;;
  guest-cleanup) guest_cleanup; exit 0 ;;
esac
echo "usage: $0 guest-setup|guest-seal|guest-boot|guest-pcr|guest-refuse|guest-cleanup" >&2
exit 2
