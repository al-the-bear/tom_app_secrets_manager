#!/usr/bin/env bash
# Copyright (c) 2026 Peter Nicolai Alexis Kyaw
# SPDX-License-Identifier: BSD-3-Clause
#
# The unattended start of a service that unlocks the primary, with the
# master password kept as a systemd credential sealed to the host key
# (the tsm user guide, tsm start › Unattended start), checked on a real
# systemd in a throwaway privileged container (buildkit :pipeline ci -- :credential starts
# it). Demo data only; nothing leaves the container.
#
# Started as the container's first process, it installs systemd and the
# build tools, makes / shared (as on a host; Docker mounts it private, and
# systemd moves a unit's credentials directory into place from another
# mount namespace) and runs systemd as PID 1, with a unit that calls this
# script again with `checks`. The checks build the service and tsm from
# the working tree, install them for the system, make a demo user with a
# demo installation, seal the demo master password, write the unit the
# guide shows, start it, and check that the service is unlocked where the
# user's own tsm finds it, that the credential is gone once the start has
# finished and that the service stops with the unit. The result is the
# container's exit code (systemctl exit).
#
# Mounted: /mnt/manager (tom_secrets_manager), /mnt/clients
# (tom_secrets_clients), /mnt/tool (this folder), /mnt/out (where
# sealed_credential_check.log goes, with a PASS / FAIL line per check).
set -u

if [ "${1:-}" != checks ]; then
  echo "== tools"
  apt-get update -qq >/dev/null && DEBIAN_FRONTEND=noninteractive \
    apt-get install -y -qq systemd systemd-sysv dbus libpam-systemd procps \
    clang gcc libc6-dev >/dev/null || { echo "FAIL: apt-get"; exit 1; }
  cat >/etc/systemd/system/tsm-credential-check.service <<'EOF'
[Unit]
Description=The sealed-credential check
After=multi-user.target
[Service]
Type=oneshot
# The image's PATH (the Dart SDK) is not a unit's.
Environment=PATH=/usr/lib/dart/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=/bin/bash /mnt/tool/sealed_credential_check.sh checks
[Install]
WantedBy=multi-user.target
EOF
  systemctl enable tsm-credential-check.service >/dev/null 2>&1
  # Neither a login prompt nor a TTY: the container has no console user.
  systemctl mask console-getty.service getty@tty1.service >/dev/null 2>&1
  mount --make-rshared /
  exec /lib/systemd/systemd
fi

# The output into the folder the run mounted (a unit's output does not
# reach docker run's), and into the journal.
if [ -d /mnt/out ]; then exec > >(tee -a /mnt/out/sealed_credential_check.log) 2>&1; fi

pass=0
fail=0
ok() { echo "PASS: $*"; pass=$((pass + 1)); }
bad() { echo "FAIL: $*"; fail=$((fail + 1)); }
expect() { # expect <what> <command...>: the command succeeds
  local what="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$what"; else bad "$what"; fi
}
finish() { echo "== $pass passed, $fail failed"; systemctl exit "$([ "$fail" -eq 0 ] && echo 0 || echo 1)"; exit 0; }
as() { local who="$1"; shift; su - "$who" -c "$*"; }
password='primary-demo-pw'

echo "== the working tree"
mkdir -p /src/manager /src/clients
tar -C /mnt/manager --exclude=.dart_tool --exclude=build --exclude=testlog \
  -cf - tom_secrets_service tom_secrets_core tom_secrets_age \
  | tar -C /src/manager -xf -
tar -C /mnt/clients/clients/dart --exclude=.dart_tool --exclude=build \
  --exclude=testlog -cf - tom_secrets_client tsm \
  | tar -C /src/clients -xf -

echo "== build"
export HOME=/root PUB_CACHE=/root/.pub-cache
service=/src/manager/tom_secrets_service
(cd "$service" && dart pub get >/dev/null && dart build cli \
  -t bin/tom_secrets_service.dart -o /build >/dev/null) \
  || { bad "build the service"; finish; }
# dart build cli (tsm's closure has build hooks): its executable and
# its program library (libdartaottsm.so) join the service's bundle.
(cd /src/clients/tsm && dart pub get >/dev/null && dart build cli -t bin/tsm.dart \
  -o /build/tsm >/dev/null && cp /build/tsm/bundle/bin/tsm /build/bundle/bin/tsm \
  && cp /build/tsm/bundle/lib/libdartaottsm.so /build/bundle/lib/) || { bad "build tsm"; finish; }
chmod -R a+rX /build
/build/bundle/bin/tsm install --system --accept-admin-risk >/dev/null 2>&1 || { bad "tsm install --system"; finish; }

echo "== a demo user"
useradd -m -s /bin/bash demo
(cd "$service" && dart run tool/demo_installation.dart \
  /home/demo/.local/share/tom-secrets-manager /home/demo/vaults >/dev/null) \
  || { bad "the demo installation"; finish; }
chown -R demo:demo /home/demo
uid=$(id -u demo)

echo "== step 1: the master password sealed to the host key"
mkdir -p /etc/tsm && chmod 700 /etc/tsm
printf '%s' "$password" | systemd-creds encrypt --name=tsm-master \
  --with-key=host - /etc/tsm/tsm-master.cred >/dev/null 2>&1 \
  || { bad "systemd-creds encrypt"; finish; }
chmod 600 /etc/tsm/tsm-master.cred
expect "the sealed file holds no plain password" sh -c "! grep -q '$password' /etc/tsm/tsm-master.cred"

echo "== step 2: the unit, as the guide shows it"
loginctl enable-linger demo
sed -e "s/<user>/demo/g" -e "s/<uid>/$uid/g" >/etc/systemd/system/tsm-unlock-demo.service <<'EOF'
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
LoadCredentialEncrypted=tsm-master:/etc/tsm/tsm-master.cred
ExecStart=/bin/sh -c 'exec tsm --password-stdin start --unlock < "$CREDENTIALS_DIRECTORY/tsm-master"'

[Install]
WantedBy=multi-user.target
EOF
unit=tsm-unlock-demo.service
expect "systemd reads the unit" systemd-analyze verify /etc/systemd/system/$unit
systemctl daemon-reload
expect "the unit is enabled for the boot" systemctl enable $unit

echo "== start"
if systemctl start $unit; then ok "the unit started"; else
  journalctl -u $unit --no-pager -o cat | tail -20; bad "the unit started"; finish
fi
log=$(journalctl -u $unit --no-pager -o cat)
echo "$log" | grep -qx unlocked && ok "tsm started and unlocked the service" \
  || { echo "$log"; bad "tsm started and unlocked the service"; }
expect "the unit stays active" test "$(systemctl is-active $unit)" = active
pid=$(sed -n 's/.*"pid": *\([0-9]*\).*/\1/p' "/run/user/$uid/tsm/service.json" 2>/dev/null)
expect "the service runs as demo, in the unit" \
  sh -c "test \"\$(stat -c %U /proc/$pid)\" = demo && grep -q $unit /proc/$pid/cgroup"
expect "the credential is gone once the start has finished" \
  test ! -e "/run/credentials/$unit"
expect "no plain password on the disk" \
  sh -c "! grep -rqs '$password' /etc /home /var/lib /tmp /run"
status=$(as demo "printf '%s\n' $password | tsm --password-stdin status" 2>&1)
echo "$status" | grep -q 'running, unlocked' \
  && ok "demo's own tsm finds it (/run/user/$uid/tsm), unlocked" \
  || { echo "$status"; bad "demo's own tsm finds it, unlocked"; }
# demo's tsm keeps its admin key from the start: reading the status needs
# no password. A command that does need the master password (a device
# setting, compared with the primary's keys) says how to pass it when no
# terminal is there, and changes nothing.
plain=$(as demo "tsm status </dev/null" 2>&1)
echo "$plain" | grep -q 'running, unlocked' \
  && ok "tsm status needs no password once tsm holds its admin key" \
  || { echo "$plain"; bad "tsm status needs no password once tsm holds its admin key"; }
nopass=$(as demo "tsm settings set refreshMinutes=7 </dev/null" 2>&1)
echo "$nopass" | grep -q -- '--password-stdin' \
  && ok "without a terminal tsm names --password-stdin for a setting" \
  || { echo "$nopass"; bad "without a terminal tsm names --password-stdin for a setting"; }
kept=$(as demo "tsm settings get refreshMinutes </dev/null" 2>&1)
echo "$kept" | grep -Eq '(^|[^0-9])7([^0-9]|$)' \
  && { echo "$kept"; bad "the setting is unchanged without the password"; } \
  || ok "the setting is unchanged without the password"

echo "== stop"
systemctl stop $unit
sleep 1
expect "the service stopped with the unit" sh -c "! kill -0 $pid"
expect "the credential is not there" test ! -e "/run/credentials/$unit"

echo "== a second start (the boot's)"
systemctl start $unit && ok "started again" || bad "started again"
journalctl -u $unit --no-pager -o cat | tail -3 | grep -qx unlocked \
  && ok "unlocked again" || bad "unlocked again"
systemctl stop $unit

finish
