#!/usr/bin/env bash
# Shared helpers for all kiosk scripts. Source this file, do not execute it.
# shellcheck disable=SC2034

KIOSK_SYS="${KIOSK_SYS:-/opt/kiosksystem}"   # immutable git checkout
KIOSK_DIR="${KIOSK_DIR:-/opt/kiosk}"         # mutable runtime directory
KIOSK_USER="${KIOSK_USER:-kiosk}"
KIOSK_CONFIG="${KIOSK_DIR}/config/kiosk.yaml"
KIOSK_STATE="${KIOSK_DIR}/state"
KIOSK_SECRETS="${KIOSK_DIR}/secrets"

export DEBIAN_FRONTEND=noninteractive

log()  { printf '[%s] %s\n' "${LOG_TAG:-kiosk}" "$*"; }
warn() { printf '[%s] WARNING: %s\n' "${LOG_TAG:-kiosk}" "$*" >&2; }
die()  { printf '[%s] ERROR: %s\n' "${LOG_TAG:-kiosk}" "$*" >&2; exit 1; }

require_root() {
    [ "$(id -u)" -eq 0 ] || die "run as root (sudo)"
}

# apt_install pkg...  Installs only packages that are missing.
apt_install() {
    local missing=()
    local pkg
    for pkg in "$@"; do
        dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q "install ok installed" || missing+=("$pkg")
    done
    if [ "${#missing[@]}" -gt 0 ]; then
        log "installing: ${missing[*]}"
        apt-get install -y --no-install-recommends "${missing[@]}"
    fi
}

apt_update_once() {
    if [ -z "${_KIOSK_APT_UPDATED:-}" ]; then
        apt-get update
        export _KIOSK_APT_UPDATED=1
    fi
}

# write_file <path> <mode>  (content on stdin). Writes only when content differs.
# Returns 0 when the file was changed, 1 when unchanged.
write_file() {
    local path="$1" mode="${2:-0644}" tmp
    tmp="$(mktemp)"
    cat > "$tmp"
    if [ -f "$path" ] && cmp -s "$tmp" "$path"; then
        rm -f "$tmp"
        chmod "$mode" "$path"
        return 1
    fi
    mkdir -p "$(dirname "$path")"
    install -m "$mode" "$tmp" "$path"
    rm -f "$tmp"
    log "wrote $path"
    return 0
}

# cfg <jq-expression> [default]   Reads a value from kiosk.yaml.
# Note: Ubuntu's `yq` package is the Python wrapper around jq: jq syntax, no in-place edits.
cfg() {
    local expr="$1" default="${2:-}" val
    [ -f "$KIOSK_CONFIG" ] || { printf '%s' "$default"; return; }
    # not `//`: that would turn a YAML false into the default. Only null/missing falls back.
    val="$(yq -r "($expr) | if . == null then \"\" else . end" "$KIOSK_CONFIG" 2>/dev/null || true)"
    if [ -z "$val" ] || [ "$val" = "null" ]; then
        printf '%s' "$default"
    else
        printf '%s' "$val"
    fi
}

# The root overlay (dracut: rd.overlay, initramfs-tools: overlayroot) makes / an overlay filesystem.
overlayroot_active() {
    [ "$(findmnt -n -o FSTYPE / 2>/dev/null)" = "overlay" ]
}

# real_root  → mount point of the read-only lower root while the overlay is active
real_root() {
    if findmnt -n /run/rootfsbase >/dev/null 2>&1; then echo /run/rootfsbase      # dracut
    elif findmnt -n /media/root-ro >/dev/null 2>&1; then echo /media/root-ro      # initramfs-tools
    else return 1; fi
}

# real_file <path>  → the path of that file on the real root (differs only while the overlay is active)
real_file() {
    local rr
    if overlayroot_active && rr="$(real_root)"; then echo "$rr$1"; else echo "$1"; fi
}

# run_on_real_root <cmd...>  Runs a command with the real root as /, writable for the duration.
# /dev /proc /sys /run /boot /boot/efi /boot/firmware are bind-mounted so that boot loader tools work inside.
run_on_real_root() {
    local rr rc=0 was_ro=0 m
    if overlayroot_active; then
        rr="$(real_root)" || die "overlay active but the lower root is not mounted"
        if findmnt -n -o OPTIONS "$rr" | grep -q '^ro,\|,ro,\|,ro$\|^ro$'; then was_ro=1; mount -o remount,rw "$rr"; fi
        for m in /dev /proc /sys /run /boot /boot/efi /boot/firmware; do
            [ -d "$m" ] && mountpoint -q "$m" && mkdir -p "$rr$m" && mount --bind "$m" "$rr$m"
        done
        chroot "$rr" "$@" || rc=$?
        for m in /boot/firmware /boot/efi /boot /run /sys /proc /dev; do umount -l "$rr$m" 2>/dev/null || true; done
        sync; [ "$was_ro" = 1 ] && mount -o remount,ro "$rr" 2>/dev/null || true
        return $rc
    else
        "$@"
    fi
}

# has_gpu intel|amd|nvidia   Matches on the PCI vendor id of display controllers,
# not on names ("Corporation" contains "ati").
has_gpu() {
    local vid
    case "$1" in
        intel)  vid=8086 ;;
        amd)    vid=1002 ;;
        nvidia) vid=10de ;;
        *) return 1 ;;
    esac
    lspci -nn 2>/dev/null | grep -i 'vga\|3d\|display' | grep -q "\[${vid}:"
}

# --- browser (config: chrome.browser) ---
# chrome   = Google Chrome (deb from Google), the default where the platform has it.
# chromium = Chromium as a deb (PC: xtradeb PPA, Ubuntu itself only ships a snap; Raspberry Pi: Pi OS repo).
#            Same flags, same policies, but its own binary and its own policy directory.
# A browser the platform does not offer (Chrome on ARM) falls back to the platform's first one.
kiosk_browser() {
    local want list; want="$(cfg '.chrome.browser' chrome)"
    read -ra list <<<"$(platform_browsers)"
    case " ${list[*]} " in *" $want "*) echo "$want" ;; *) echo "${list[0]}" ;; esac
}
# browser_bin [chrome|chromium]  /  browser_policy_dir [chrome|chromium]   default: the configured one
browser_bin()        { [ "${1:-$(kiosk_browser)}" = chromium ] && echo chromium || echo google-chrome-stable; }
browser_policy_dir() { [ "${1:-$(kiosk_browser)}" = chromium ] && echo /etc/chromium/policies/managed || echo /etc/opt/chrome/policies/managed; }
browser_version()    { "$(browser_bin)" --version 2>/dev/null | grep -o '[0-9][0-9.]*' | head -1; }

# --- platform hooks (lib/platform.sh): PC defaults, overridden by the platform repo ---
# shellcheck source=lib/platform.sh
source "$(dirname "${BASH_SOURCE[0]}")/platform.sh"
# platform_version → VERSION of the platform repo (empty on a plain PC)
platform_version() { cat "${KIOSK_PLATFORM_DIR}/VERSION" 2>/dev/null || true; }
# platform_check_core → 0 when the core is at least the version the platform repo names in REQUIRES
platform_check_core() {
    local need have
    need="$(cat "${KIOSK_PLATFORM_DIR}/REQUIRES" 2>/dev/null)" || return 0
    have="$(cat "${KIOSK_SYS}/VERSION" 2>/dev/null || echo 0.0.0)"
    [ "$(printf '%s\n%s\n' "$need" "$have" | sort -V | head -1)" = "$need" ] && return 0
    warn "platform $(platform_name) $(platform_version) needs kiosk core >= $need, this is $have (git pull in ${KIOSK_SYS})"
    return 1
}
