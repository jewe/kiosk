#!/usr/bin/env bash
# Faster boot: drop services a kiosk never uses, no crash kernel, no snap/apport/cloud-init, fast boot loader.
# Measured on kiosk-01/02 (Ubuntu 26.04): kdump alone cost 3 s and 512 MB RAM. Everything here is reversible
# with systemctl unmask / apt install.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
LOG_TAG="boot"

# boot loader and crash kernel (PC: kdump off, GRUB hidden and in text mode)
platform_boot_tune

# cloud-init only matters for the first boot (autoinstall); the units still cost time on every boot
[ -f /etc/cloud/cloud-init.disabled ] || touch /etc/cloud/cloud-init.disabled

units=(
    cloud-init-local.service cloud-init-main.service cloud-init-network.service cloud-config.service cloud-final.service cloud-init-hotplugd.socket
    multipathd.service multipathd.socket open-iscsi.service iscsid.socket iscsid.service
    apport.service apport-autoreport.path apport-autoreport.timer apport-forward.socket
    e2scrub_reap.service e2scrub_all.timer secureboot-db.service
    lxd-installer.socket ModemManager.service fwupd.service fwupd-refresh.timer motd-news.timer
)
for u in "${units[@]}"; do
    systemctl list-unit-files "$u" >/dev/null 2>&1 || continue
    systemctl disable --now "$u" >/dev/null 2>&1 || true
    systemctl mask "$u" >/dev/null 2>&1 || true
done
log "unused services masked: cloud-init, multipath, iscsi, apport, e2scrub, secureboot-db, modem, fwupd"

# ufw stays on the stock unit (Before=network-pre.target: firewall before network). Tried and reverted 0.2.87:
# a copy of the unit without that ordering took ufw off the session's critical path, but gained only ~0.5 s on a
# Celeron N3000 (ufw still competes for the CPU), not worth an own copy of a system unit and a boot-time gap.
# Remove that copy where an earlier version wrote it.
if grep -qs '^# kiosk: copy of the ufw unit' /etc/systemd/system/ufw.service; then
    rm -f /etc/systemd/system/ufw.service && systemctl daemon-reload && log "ufw back on the stock unit"
fi
log "done"
