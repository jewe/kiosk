#!/usr/bin/env bash
# Run by kiosk-reboot.timer: reboot when the uptime is longer than MIN_UPTIME_DAYS (default 5).
set -euo pipefail
days="${MIN_UPTIME_DAYS:-5}"
up="$(cut -d. -f1 /proc/uptime)"
if [ "$up" -gt $(( days * 86400 )) ]; then
    logger -t kiosk-reboot "uptime $(( up / 86400 )) d > ${days} d, rebooting"
    systemctl reboot
else
    logger -t kiosk-reboot "uptime $(( up / 86400 )) d, not longer than ${days} d, no reboot"
fi
