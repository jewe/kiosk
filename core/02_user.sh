#!/usr/bin/env bash
# Kiosk user, runtime directories, kioskctl in PATH.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
LOG_TAG="user"

if ! id "$KIOSK_USER" >/dev/null 2>&1; then
    useradd -m -s /bin/bash -c "Kiosk" "$KIOSK_USER"
    log "created user $KIOSK_USER"
fi
passwd -l "$KIOSK_USER" >/dev/null
for g in video input audio render tty plugdev; do
    getent group "$g" >/dev/null && usermod -aG "$g" "$KIOSK_USER"
done

mkdir -p "$KIOSK_DIR"/{config,apps,data,logs,state/apps}
mkdir -p "$KIOSK_SECRETS"
chown -R "$KIOSK_USER:$KIOSK_USER" "$KIOSK_DIR"/{apps,data,state}
chown root:root "$KIOSK_DIR" "$KIOSK_DIR/config" "$KIOSK_DIR/logs" "$KIOSK_SECRETS"
chmod 0755 "$KIOSK_DIR" "$KIOSK_DIR/config"
chmod 0700 "$KIOSK_SECRETS"

# runtime dir and session bus of the kiosk user for the app units (they have no PAM session to set them)
kuid="$(id -u "$KIOSK_USER")"
printf 'XDG_RUNTIME_DIR=/run/user/%s\nDBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/%s/bus\n' "$kuid" "$kuid" \
    | write_file "${KIOSK_STATE}/user.env" 0644 || true

ln -sfn "${KIOSK_SYS}/bin/kioskctl" /usr/local/bin/kioskctl
# the system repo (and the platform repo, e.g. kiosk-pi) are root-owned; let every user run git in them
# (kioskctl status reads the revision)
for d in "$KIOSK_SYS" "$KIOSK_PLATFORM_DIR"; do
    git config --system --get-all safe.directory 2>/dev/null | grep -qx "$d" || git config --system --add safe.directory "$d"
done

# the kiosk user may read status, nothing else (sudo forbids wildcards in arguments)
write_file /etc/sudoers.d/90-kiosk 0440 <<SUDO || true
$KIOSK_USER ALL=(root) NOPASSWD: /usr/local/bin/kioskctl status, /usr/local/bin/kioskctl status --json, /usr/local/bin/kioskctl doctor, /usr/local/bin/kioskctl app list
SUDO
visudo -cf /etc/sudoers.d/90-kiosk >/dev/null || { rm -f /etc/sudoers.d/90-kiosk; warn "sudoers rule invalid, removed"; }
log "done"
