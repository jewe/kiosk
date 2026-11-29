#!/usr/bin/env bash
# Platform layer loader. Sourced by lib/common.sh and apps/web/chrome-flags.sh, never executed.
#
# The kiosk runs on more than one kind of hardware. Everything that depends on the boot loader, the
# GPU vendor, the browser package or the distribution is a hook function (platform_*):
#   1. lib/platform-pc.sh defines every hook for x86 PCs with Ubuntu Server and GRUB (the default).
#   2. A platform repo checked out at KIOSK_PLATFORM_DIR (default /opt/kiosk-platform, e.g. jewe/kiosk-pi)
#      may override any hook in its platform.sh, add setup modules (core/NN_*.sh, same name = replaces the
#      core module), services (services/<name>/apply.sh, run by kioskctl apply) and config rules (config-check.jq).
# Features use the hooks and work on every platform. tools/lint-platform.sh keeps platform-specific
# commands out of the rest of the tree.
_kiosk_lib_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KIOSK_PLATFORM_DIR="${KIOSK_PLATFORM_DIR:-/opt/kiosk-platform}"
# shellcheck source=lib/platform-pc.sh
source "${_kiosk_lib_dir}/platform-pc.sh"
if [ -f "${KIOSK_PLATFORM_DIR}/platform.sh" ]; then
    # shellcheck disable=SC1091
    source "${KIOSK_PLATFORM_DIR}/platform.sh"
fi
