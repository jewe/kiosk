#!/usr/bin/env bash
# Platform hooks for x86 PCs: Ubuntu Server LTS, GRUB, dracut or initramfs-tools, Intel/AMD/nvidia GPUs,
# Google Chrome or Chromium from the xtradeb PPA. Loaded by lib/platform.sh; a platform repo overrides
# single functions (see lib/platform.sh). Helpers like log, warn, run_on_real_root come from lib/common.sh.
#
# Hooks (every platform implements all of them, or inherits these):
#   platform_name                          pc | pi | ...
#   platform_cmdline_set <set> [arg...]    a named group of kernel arguments, active after the next reboot.
#                                          "-word" removes a word from the command line, no args drop the group.
#                                          Returns 0 changed, 1 unchanged, 2 failed.
#   platform_overlay_args on|off           kernel arguments that switch the root overlay (kioskctl mount)
#   platform_low_latency_args              kernel arguments for performance.low_latency; empty = not supported
#   platform_splash_setup                  boot loader / kernel arguments for the plymouth splash (branding/install.sh)
#   platform_boot_tune                     boot loader speed, crash kernel (core/11_boot.sh)
#   platform_gpu_setup                     GPU drivers and the Xorg driver config (display/install.sh)
#   platform_performance_boot              extra settings at every boot (services/performance --boot)
#   platform_performance_apply             extra settings at kioskctl apply (services/performance)
#   platform_browsers                      supported browsers (chrome, chromium), the first is the fallback
#   platform_browser_install <browser>     install it as a deb
#   platform_chrome_features               appends to the arrays enable / disable in chrome_flags
#   platform_update_origins <sec_only>     apt.conf block choosing the unattended-upgrade sources
#   platform_metrics                       JSON object merged into the metrics line (monitoring/collect.sh)
#   platform_status                        extra "label: value" lines for kioskctl status

platform_name() { echo pc; }

# --- kernel command line: one GRUB drop-in per group, update-grub on the real root ---
# The first three file names predate the hook and must stay, so devices keep their existing drop-ins.
_pc_grub_dropin() {
    case "$1" in
        overlay)     echo 90-kiosk-overlay.cfg ;;
        performance) echo 91-kiosk-performance.cfg ;;
        splash)      echo 92-kiosk-splash.cfg ;;
        *)           echo "93-kiosk-$1.cfg" ;;
    esac
}
platform_cmdline_set() {
    local group="$1"; shift
    local f a content="" cur add=() del=()
    f="/etc/default/grub.d/$(_pc_grub_dropin "$group")"
    for a in "$@"; do case "$a" in -*) del+=("${a#-}") ;; *) add+=("$a") ;; esac; done
    # shellcheck disable=SC2016
    [ "${#add[@]}" -gt 0 ] && content='GRUB_CMDLINE_LINUX_DEFAULT="$GRUB_CMDLINE_LINUX_DEFAULT '"${add[*]}"'"'
    # removals filter the words (sourced by grub-mkconfig, so the order of the drop-ins does not matter)
    # shellcheck disable=SC2016
    [ "${#del[@]}" -gt 0 ] && content+="${content:+$'\n'}"'GRUB_CMDLINE_LINUX_DEFAULT="$(for w in $GRUB_CMDLINE_LINUX_DEFAULT; do case " '"${del[*]}"' " in *" $w "*) ;; *) printf "%s " "$w" ;; esac; done)"'
    cur="$(cat "$(real_file "$f")" 2>/dev/null || true)"
    if [ -z "$content" ]; then
        [ -f "$(real_file "$f")" ] || return 1
        run_on_real_root bash -c 'rm -f "$1" && update-grub >/dev/null 2>&1' _ "$f" || return 2
    else
        [ "$cur" = "$content" ] && return 1
        run_on_real_root bash -c 'mkdir -p /etc/default/grub.d && printf "%s\n" "$2" > "$1" && update-grub >/dev/null 2>&1' _ "$f" "$content" || return 2
    fi
    return 0
}

platform_overlay_args() { [ "$1" = on ] && echo rd.overlay; return 0; }   # dracut (Ubuntu >= 25.10)
platform_low_latency_args() { echo "intel_idle.max_cstate=1 processor.max_cstate=1"; }

platform_splash_setup() {
    if ! grep -q 'splash' /etc/default/grub; then
        sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT=.*/GRUB_CMDLINE_LINUX_DEFAULT="quiet splash loglevel=3 vt.global_cursor_default=0"/' /etc/default/grub
        grep -q '^GRUB_TIMEOUT=' /etc/default/grub && sed -i 's/^GRUB_TIMEOUT=.*/GRUB_TIMEOUT=1/' /etc/default/grub
        update-grub
    fi
}

platform_boot_tune() {
    # crash dumps: reserve RAM and 3 s at boot; a kiosk reboots instead of debugging a kernel crash
    if dpkg -l kdump-tools 2>/dev/null | grep -q '^ii'; then
        DEBIAN_FRONTEND=noninteractive apt-get purge -y -q kdump-tools linux-crashdump >/dev/null 2>&1 || true
        rm -f /etc/default/grub.d/kdump-tools.cfg
        log "kdump removed (crashkernel reservation gone after the next reboot)"
    fi
    # the boot menu: hidden, no wait (hold Shift during boot still opens it)
    if [ -f /etc/default/grub ] && grep -q '^GRUB_TIMEOUT=1' /etc/default/grub; then
        sed -i 's/^GRUB_TIMEOUT=1/GRUB_TIMEOUT=0/' /etc/default/grub
        run_on_real_root update-grub >/dev/null 2>&1 && log "GRUB timeout 0" || warn "update-grub failed"
    fi
    # GRUB in text mode: gfxterm (mode switch + font from LVM) cost 2.7 s in the loader on a Celeron N3000
    # (wetho, 7.8 → 5.0 s). The menu is hidden anyway; plymouth still draws the splash from the kernel's framebuffer.
    if [ -d /etc/default/grub.d ] && [ ! -f /etc/default/grub.d/80-kiosk-terminal.cfg ]; then
        echo 'GRUB_TERMINAL=console' > /etc/default/grub.d/80-kiosk-terminal.cfg
        run_on_real_root update-grub >/dev/null 2>&1 && log "GRUB text mode" || warn "update-grub failed"
    fi
}

platform_gpu_setup() {
    if has_gpu nvidia; then
        log "nvidia GPU detected"
        apt_install ubuntu-drivers-common
        if ! dpkg -l 2>/dev/null | grep -q '^ii  nvidia-driver-'; then
            log "installing recommended nvidia driver"
            ubuntu-drivers install || warn "nvidia driver install failed; check 'ubuntu-drivers devices'"
        fi
        install -m 0644 "${KIOSK_SYS}/display/xorg.conf.d/20-kiosk-nvidia.conf" /etc/X11/xorg.conf.d/
    elif has_gpu amd; then
        log "AMD GPU detected"
        install -m 0644 "${KIOSK_SYS}/display/xorg.conf.d/20-kiosk-amdgpu.conf" /etc/X11/xorg.conf.d/
    elif has_gpu intel; then
        log "Intel GPU detected"
        apt_install intel-media-va-driver-non-free 2>/dev/null || apt_install intel-media-va-driver
        apt_install intel-gpu-tools mesa-vulkan-drivers 2>/dev/null || true
        install -m 0644 "${KIOSK_SYS}/display/xorg.conf.d/20-kiosk-modesetting.conf" /etc/X11/xorg.conf.d/
    else
        log "no known GPU detected (VM?), using modesetting"
        install -m 0644 "${KIOSK_SYS}/display/xorg.conf.d/20-kiosk-modesetting.conf" /etc/X11/xorg.conf.d/
    fi
}

# Intel: turbo on, GPU clock floor (performance.gpu_min_freq: auto | max | <MHz>). $1 = 1 when called at boot.
platform_performance_boot() {
    local boot_only="${1:-0}" want card rp0 rpn
    [ -w /sys/devices/system/cpu/intel_pstate/no_turbo ] && echo 0 > /sys/devices/system/cpu/intel_pstate/no_turbo 2>/dev/null
    want="$(cfg '.performance.gpu_min_freq' auto)"
    for card in /sys/class/drm/card*; do
        [ -w "$card/gt_min_freq_mhz" ] || continue
        rp0="$(cat "$card/gt_RP0_freq_mhz" 2>/dev/null)"; rpn="$(cat "$card/gt_RPn_freq_mhz" 2>/dev/null)"
        case "$want" in
            auto) [ -n "$rpn" ] && echo "$rpn" > "$card/gt_min_freq_mhz" 2>/dev/null ;;
            max)  [ -n "$rp0" ] && echo "$rp0" > "$card/gt_min_freq_mhz" 2>/dev/null && [ "$boot_only" = 0 ] && log "GPU clock floor ${rp0} MHz ($(basename "$card"))" ;;
            *[!0-9]*) warn "performance.gpu_min_freq: '$want' is not auto|max|<MHz>" ;;
            *)    echo "$want" > "$card/gt_min_freq_mhz" 2>/dev/null && [ "$boot_only" = 0 ] && log "GPU clock floor ${want} MHz ($(basename "$card"))" ;;
        esac
    done
    return 0
}

# i915 module options (Intel): frame buffer compression on, panel self refresh off
platform_performance_apply() {
    has_gpu intel || return 0
    if write_file /etc/modprobe.d/kiosk-i915.conf <<'M'
options i915 enable_fbc=1 enable_psr=0
M
    then
        if overlayroot_active; then warn "i915 options written; rebuild the initramfs in rw mode (kioskctl mount rw)"
        elif command -v dracut >/dev/null; then dracut -f >/dev/null 2>&1 && log "i915 options set, initramfs rebuilt (reboot)" || warn "dracut failed"
        elif command -v update-initramfs >/dev/null; then update-initramfs -u >/dev/null 2>&1 && log "i915 options set, initramfs rebuilt (reboot)" || warn "update-initramfs failed"
        fi
    fi
    return 0
}

# --- browser: both are debs, never snaps ---
platform_browsers() { echo "chrome chromium"; }
platform_browser_install() {
    local tmp
    case "$1" in
        chrome)
            dpkg-query -W -f='${Status}' google-chrome-stable 2>/dev/null | grep -q "install ok installed" && return 0
            apt_update_once
            apt_install wget gnupg ca-certificates
            tmp="$(mktemp -d)"
            wget -qO "$tmp/chrome.deb" https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb
            apt-get install -y "$tmp/chrome.deb"
            rm -rf "$tmp"
            # Chrome adds its own apt repo; updates only happen via `kioskctl update`.
            ;;
        chromium)
            dpkg-query -W -f='${Status}' chromium 2>/dev/null | grep -q "install ok installed" && return 0
            # Ubuntu's "chromium-browser" is a transitional package that pulls in snapd; the kiosk has no snaps.
            apt_install software-properties-common ca-certificates
            if ! grep -rqs "xtradeb/apps" /etc/apt/sources.list.d/; then
                log "adding the xtradeb PPA (Chromium as a deb)"
                add-apt-repository -y ppa:xtradeb/apps
            fi
            apt-get update
            apt_install chromium
            dpkg-query -W -f='${Status}' chromium 2>/dev/null | grep -q "install ok installed" \
                || die "chromium could not be installed from ppa:xtradeb/apps (no package for this Ubuntu release?)"
            ;;
        *) return 1 ;;
    esac
}
# VA-API video decode (Intel iHD/i965, AMD radeonsi)
platform_chrome_features() { enable+=(VaapiVideoDecodeLinuxGL VaapiIgnoreDriverChecks); }

platform_update_origins() {
    local o='"${distro_id}:${distro_codename}-security";'
    [ "$1" = true ] || o="$o
    \"\${distro_id}:\${distro_codename}\";
    \"\${distro_id}:\${distro_codename}-updates\";"
    printf 'Unattended-Upgrade::Allowed-Origins {\n    %s\n};\n' "$o"
}

platform_metrics() { echo '{}'; }
platform_status() { :; }
