#!/usr/bin/env bash
# performance.*  and display.tearfree / display.splash: CPU governor/EPP, platform extras (PC: Intel GPU clock
# floor, i915 options), low-latency kernel options, boot splash, TearFree in the Xorg config.
# Run by kioskctl apply and (with --boot) by kiosk-cpufreq.service.
#   performance.gpu_min_freq: auto | max | <MHz>     (Intel only)
#   performance.low_latency: false | true            (PC: intel_idle.max_cstate=1 processor.max_cstate=1)
#   display.splash: true | false                     (false: no plymouth, "splash" removed from the kernel arguments)
#   display.tearfree: true | false                   (modesetting / amdgpu Option "TearFree")
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/common.sh"
LOG_TAG="performance"
boot_only=0; [ "${1:-}" = "--boot" ] && boot_only=1

# --- CPU: performance governor and energy preference (every boot) ---
for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do [ -w "$f" ] && echo performance > "$f" 2>/dev/null; done
for f in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do [ -w "$f" ] && echo performance > "$f" 2>/dev/null; done
platform_performance_boot "$boot_only"
[ "$boot_only" = 1 ] && exit 0

# kernel_args <group> <message when changed> [args...]   (platform_cmdline_set: 0 changed, 1 unchanged, 2 failed)
kernel_args() {
    local group="$1" msg="$2" rc=0; shift 2
    platform_cmdline_set "$group" "$@" || rc=$?
    case "$rc" in 0) log "$msg" ;; 2) warn "could not change the kernel command line ($group)" ;; esac
}

# --- low latency: shallow C-states via the kernel command line ---
if [ "$(cfg '.performance.low_latency' false)" = true ]; then
    ll="$(platform_low_latency_args)"
    if [ -n "$ll" ]; then
        # shellcheck disable=SC2086
        kernel_args performance "low_latency on: shallow C-states after the next reboot" $ll
    else
        warn "performance.low_latency is not supported on platform $(platform_name)"
    fi
else
    kernel_args performance "low_latency off after the next reboot"
fi

# --- boot splash (display.splash): plymouth costs 1-3 s before X; false = plain black boot without it ---
if [ "$(cfg '.display.splash' true)" = false ]; then
    kernel_args splash "boot splash off after the next reboot" -splash
else
    kernel_args splash "boot splash on after the next reboot"
fi

platform_performance_apply

# --- TearFree in the Xorg config ---
tf="$(cfg '.display.tearfree' true)"; changed=0
for f in /etc/X11/xorg.conf.d/20-kiosk-modesetting.conf /etc/X11/xorg.conf.d/20-kiosk-amdgpu.conf; do
    [ -f "$f" ] || continue
    if grep -q "\"TearFree\" *\"$tf\"" "$f"; then continue; fi
    sed -i -E "s/(\"TearFree\" *\")(true|false)(\")/\1${tf}\3/" "$f" && changed=1
done
[ "$changed" = 1 ] && log "display.tearfree=$tf written; takes effect after: sudo systemctl restart kiosk-session"
exit 0
