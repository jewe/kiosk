#!/usr/bin/env bash
# services.reboot: weekly reboot, only when the box has been up longer than min_uptime_days.
#   enabled: false | true
#   day: mon                  mon tue wed thu fri sat sun
#   time: "03:00"             HH:MM
#   min_uptime_days: 5        reboot only if the uptime is longer than this
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/common.sh"
LOG_TAG="reboot"
install -m 0644 "${KIOSK_SYS}/services/reboot/kiosk-reboot.service" /etc/systemd/system/
if [ "$(cfg '.services.reboot.enabled' false)" != "true" ]; then
    systemctl disable --now kiosk-reboot.timer >/dev/null 2>&1 || true
    systemctl daemon-reload
    exit 0
fi
day="$(cfg '.services.reboot.day' mon)"; time="$(cfg '.services.reboot.time' 03:00)"; days="$(cfg '.services.reboot.min_uptime_days' 5)"
[[ "$day" =~ ^(mon|tue|wed|thu|fri|sat|sun)$ ]] || { warn "reboot.day '$day' invalid, using mon"; day=mon; }
[[ "$time" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { warn "reboot.time '$time' invalid, using 03:00"; time=03:00; }
[[ "$days" =~ ^[0-9]+$ ]] || { warn "reboot.min_uptime_days '$days' invalid, using 5"; days=5; }
day="${day^}"
sed "s/^OnCalendar=.*/OnCalendar=${day} *-*-* ${time}:00/" "${KIOSK_SYS}/services/reboot/kiosk-reboot.timer" | write_file /etc/systemd/system/kiosk-reboot.timer || true
mkdir -p /etc/systemd/system/kiosk-reboot.service.d
printf '[Service]\nEnvironment=MIN_UPTIME_DAYS=%s\n' "$days" | write_file /etc/systemd/system/kiosk-reboot.service.d/kiosk.conf || true
systemctl daemon-reload
systemctl enable --now kiosk-reboot.timer >/dev/null 2>&1
log "weekly reboot: $day $time when up longer than $days days"
