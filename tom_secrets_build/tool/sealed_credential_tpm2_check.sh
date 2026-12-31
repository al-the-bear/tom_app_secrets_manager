#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The unattended start of a service that unlocks the primary, with the
# master password kept as a systemd credential sealed to a TPM 2.0
# (`--with-key=tpm2`; the tsm user guide, tsm start › Unattended start),
# checked in two throwaway Ubuntu 24.04 VMs (QEMU), each with a software
# TPM 2.0 of its own (swtpm, the TCG reference implementation). Run by a
# person, never scheduled; not a stage of the CI pipeline (it needs QEMU, swtpm and a
# hardware hypervisor: macOS on Apple silicon, or Linux with KVM). Demo
# data only; nothing leaves the VMs but the sealed demo file, which the
# check carries from machine A to machine B.
#
#     tool/sealed_credential_tpm2_check.sh <work directory>
#
# The work directory keeps the downloads (the Ubuntu cloud image, the
# Dart SDK for the guest) and the run's VMs; the VMs and TPM states are
# deleted at the end, the downloads kept for the next run. The log is
# `<work directory>/sealed_credential_tpm2_check.log`, a PASS / FAIL line
# per check. Machine A is set up as the guide says and booted three
# times: the first start, a reboot, and a power cycle (QEMU and the TPM
# stopped and started again, the TPM's state kept). Machine B gets the
# sealed file copied over and cannot open it. The guide seals to the TPM
# alone (`--tpm2-pcrs=`), which tsm doctor reports; between the reboot and
# the power cycle PCR 7 is extended on A: systemd's default seal, which
# binds it (a tsm doctor finding), no longer opens, while the guide's seal
# still opens and the unit starts. Last, the demo user, the unit,
# the sealed file and the system install are removed and nothing of them
# may be left. With TSM_TPM2_KEEP set, a failed run leaves the machines
# running for a look (it prints how to reach them; stop QEMU and swtpm by
# hand afterwards).
#
# Inside a VM the script runs again as `guest-<phase>` (copied to
# /home/ubuntu/check.sh), with the working tree's sources in
# /home/ubuntu/src.tar.
set -u

password='primary-demo-pw'
unit=tsm-unlock-demo.service

# ---------------------------------------------------------------- guest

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

# ----------------------------------------------------------------- host

[ $# -eq 1 ] || { echo "usage: $0 <work directory>" >&2; exit 2; }
script=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
build=$(cd "$(dirname "$0")/.." && pwd)
work=$(mkdir -p "$1" && cd "$1" && pwd)
log="$work/sealed_credential_tpm2_check.log"
: >"$log"
exec > >(tee -a "$log") 2>&1

# The other two repositories: beside tom_secrets_build's, or as the
# workspace lays them out.
manager=${TSM_MANAGER_REPO:-}
clients=${TSM_CLIENTS_REPO:-}
for base in "$build/../.." "$build/../../tom_ai"; do
  [ -z "$manager" ] && [ -d "$base/secrets_manager/tom_secrets_service" ] && manager=$(cd "$base/secrets_manager" && pwd)
  [ -z "$clients" ] && [ -d "$base/secrets_clients/clients/dart/tsm" ] && clients=$(cd "$base/secrets_clients" && pwd)
done
[ -n "$manager" ] && [ -n "$clients" ] \
  || { echo "the tom_secrets_manager and tom_secrets_clients clones are not found (TSM_MANAGER_REPO, TSM_CLIENTS_REPO)"; exit 2; }

case "$(uname -s)/$(uname -m)" in
  Darwin/arm64) arch=arm64 accel=hvf ;;
  Linux/aarch64) arch=arm64 accel=kvm ;;
  Linux/x86_64) arch=amd64 accel=kvm ;;
  *) echo "unsupported host $(uname -s)/$(uname -m)"; exit 2 ;;
esac
if [ $arch = arm64 ]; then
  # No physical-presence interface: Arm has none, and its small RAM region
  # is refused by HVF, whose pages are 16 KiB.
  qemu=qemu-system-aarch64 machine="virt" tpmdev=tpm-tis-device,ppi=off
  code=edk2-aarch64-code.fd vars=edk2-arm-vars.fd dartarch=arm64
else
  qemu=qemu-system-x86_64 machine="q35" tpmdev=tpm-tis
  code=edk2-x86_64-code.fd vars=edk2-i386-vars.fd dartarch=x64
fi
for tool in $qemu qemu-img swtpm ssh ssh-keygen curl; do
  command -v $tool >/dev/null || { echo "$tool is not on the PATH"; exit 2; }
done
firmware=${QEMU_FIRMWARE_DIR:-$(cd "$(dirname "$(command -v $qemu)")/../share/qemu" && pwd)}
[ -f "$firmware/$code" ] || { echo "no $code in $firmware (QEMU_FIRMWARE_DIR)"; exit 2; }

pass=0 fail=0
tally() { pass=$((pass + $(grep -c '^PASS: ' "$1"))); fail=$((fail + $(grep -c '^FAIL: ' "$1"))); }

cd "$work" || exit 2
echo "== downloads"
image=noble-server-cloudimg-$arch.img
[ -f "$image" ] || curl -fsSL -o "$image" \
  "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-$arch.img" \
  || { echo "FAIL: the Ubuntu image"; exit 1; }
dart_version=$(dart --version 2>&1 | sed -n 's/.*SDK version: \([0-9.]*\).*/\1/p')
dartzip=dartsdk-$dart_version-linux-$dartarch.zip
[ -f "$dartzip" ] || curl -fsSL -o "$dartzip" \
  "https://storage.googleapis.com/dart-archive/channels/stable/release/$dart_version/sdk/dartsdk-linux-$dartarch-release.zip" \
  || { echo "FAIL: the Dart SDK"; exit 1; }

rm -rf run && mkdir run && cd run || exit 2
ssh-keygen -q -t ed25519 -N '' -f key
ssh_opts=(-i key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5)
port_of() { [ "$1" = a ] && echo 2422 || echo 2423; }
on() { local vm="$1"; shift; ssh "${ssh_opts[@]}" -p "$(port_of "$vm")" ubuntu@127.0.0.1 "$@"; }
to() { scp -q "${ssh_opts[@]}" -P "$(port_of "$1")" "$2" "ubuntu@127.0.0.1:$3"; }

seed() { # <vm>: the cloud-init seed, a volume named cidata
  mkdir -p "seed-$1"
  printf 'instance-id: tpmcheck-%s\nlocal-hostname: tpmcheck-%s\n' "$1" "$1" >"seed-$1/meta-data"
  cat >"seed-$1/user-data" <<EOF
#cloud-config
users:
  - name: ubuntu
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys: [$(cat key.pub)]
EOF
  if command -v hdiutil >/dev/null; then
    hdiutil makehybrid -quiet -iso -joliet -default-volume-name cidata -o "seed-$1.iso" "seed-$1"
  elif command -v cloud-localds >/dev/null; then
    cloud-localds "seed-$1.iso" "seed-$1/user-data" "seed-$1/meta-data"
  else
    genisoimage -quiet -output "seed-$1.iso" -volid cidata -joliet -rock "seed-$1"
  fi
}

boot() { # <vm> <memory MiB>: its TPM (state kept across boots) and QEMU
  local vm="$1" mem="$2"
  mkdir -p "tpm-$vm"
  # Relative socket paths: a unix socket's path is short (104 bytes on macOS).
  swtpm socket --tpm2 --tpmstate dir="tpm-$vm" --ctrl type=unixio,path="tpm-$vm.sock" \
    --log file="swtpm-$vm.log" --pid file="swtpm-$vm.pid" --daemon
  local accel_opts=(-accel "$accel" -cpu host)
  $qemu -M "$machine" "${accel_opts[@]}" -smp 4 -m "$mem" -display none \
    -drive if=pflash,format=raw,readonly=on,file="$firmware/$code" \
    -drive if=pflash,format=raw,file="vars-$vm.fd" \
    -drive if=virtio,format=qcow2,file="disk-$vm.qcow2" \
    -drive if=virtio,format=raw,readonly=on,file="seed-$vm.iso" \
    -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:"$(port_of "$vm")"-:22 \
    -chardev socket,id=chrtpm,path="tpm-$vm.sock" -tpmdev emulator,id=tpm0,chardev=chrtpm \
    -device $tpmdev,tpmdev=tpm0 \
    -serial file:"console-$vm.log" -pidfile "qemu-$vm.pid" -daemonize
}

wait_ssh() { # <vm>
  for _ in $(seq 1 120); do on "$1" true 2>/dev/null && return 0; sleep 5; done
  echo "FAIL: machine $1 answers on SSH"; return 1
}

power_off() { # <vm>: shut down, wait for QEMU and the TPM to end
  on "$1" 'sudo systemctl poweroff' 2>/dev/null
  for _ in $(seq 1 60); do kill -0 "$(cat "qemu-$1.pid" 2>/dev/null)" 2>/dev/null || break; sleep 2; done
  kill "$(cat "qemu-$1.pid" 2>/dev/null)" 2>/dev/null
  for _ in $(seq 1 10); do kill -0 "$(cat "swtpm-$1.pid" 2>/dev/null)" 2>/dev/null || break; sleep 1; done
  kill "$(cat "swtpm-$1.pid" 2>/dev/null)" 2>/dev/null
  rm -f "tpm-$1.sock"
}

guest() { # <vm> <phase> [arg]: the phase in the VM as root, tallied
  on "$1" "sudo bash /home/ubuntu/check.sh $2 '${3:-}'" >"phase.out" 2>&1
  cat phase.out
  tally phase.out
}

finish() {
  if [ "$fail" -gt 0 ] && [ -n "${TSM_TPM2_KEEP:-}" ]; then
    echo "== $pass passed, $fail failed; the machines keep running (TSM_TPM2_KEEP):"
    echo "   ssh -i $PWD/key -p 2422 ubuntu@127.0.0.1 (B: 2423)"
    exit 1
  fi
  echo "== shutting down"
  power_off a; power_off b
  cd "$work" && rm -rf run
  echo "== $pass passed, $fail failed"
  [ "$fail" -eq 0 ] && [ "$pass" -gt 0 ]
  exit $?
}

echo "== two machines, each with a TPM 2.0 of its own"
for vm in a b; do
  qemu-img create -q -f qcow2 -F qcow2 -b "$work/$image" "disk-$vm.qcow2" 20G
  cp "$firmware/$vars" "vars-$vm.fd"
  seed $vm
done
boot a 6144
boot b 2048
wait_ssh a && wait_ssh b || finish
on a 'cloud-init status --wait >/dev/null'; on b 'cloud-init status --wait >/dev/null'

echo "== the sources from the working tree"
mkdir -p src/manager src/clients
tar -C "$manager" --exclude=.dart_tool --exclude=build --exclude=testlog \
  -cf - tom_secrets_service tom_secrets_core tom_secrets_age | tar -C src/manager -xf -
tar -C "$clients/clients/dart" --exclude=.dart_tool --exclude=build --exclude=testlog \
  -cf - tom_secrets_client tsm | tar -C src/clients -xf -
COPYFILE_DISABLE=1 tar -C src -cf src.tar manager clients
to a src.tar /home/ubuntu/src.tar
to a "$work/$dartzip" /home/ubuntu/dartsdk.zip
for vm in a b; do to $vm "$script" /home/ubuntu/check.sh; done

echo "== machine A: step 1, the build and a demo user"
guest a guest-setup
echo "== machine B: the TPM libraries"
guest b guest-setup tpm-only
[ "$fail" -eq 0 ] || finish

echo "== machine A: steps 2 to 4"
guest a guest-seal
[ "$fail" -eq 0 ] || finish

echo "== machine A: a reboot"
on a 'sudo systemctl reboot' 2>/dev/null
sleep 10
wait_ssh a || finish
guest a guest-boot "after a reboot"

echo "== the sealed file carried to machine B"
on a 'sudo cat /etc/tsm/tsm-master.cred' >moved.cred
on b 'cat >/home/ubuntu/tsm-master.cred && sudo mv /home/ubuntu/tsm-master.cred /root/tsm-master.cred' <moved.cred
rm -f moved.cred
guest b guest-refuse

echo "== machine A: a PCR changed"
guest a guest-pcr

echo "== machine A: a power cycle (QEMU and the TPM stopped; the TPM's state kept)"
power_off a
boot a 6144
wait_ssh a || finish
guest a guest-boot "after a power cycle"

echo "== machine A: the demo removed"
guest a guest-cleanup
finish
