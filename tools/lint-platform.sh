#!/usr/bin/env bash
# Keeps platform-specific commands in the platform layer, so every feature also works on the Raspberry Pi
# (jewe/kiosk-pi) without a port. Run by .githooks/pre-commit and by the kiosk-pi CI; exits 1 on a finding.
#
#   tools/lint-platform.sh [repo-dir]
#
# A finding means: this line talks to the boot loader, a GPU vendor, the PC browser packages or an Ubuntu-only
# tool directly. Put it into a hook in lib/platform-pc.sh (and implement the hook in kiosk-pi/platform.sh),
# or, if it is harmless on every platform, end the line with the marker comment  # platform-ok
set -euo pipefail
dir="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
cd "$dir"

# what breaks or means nothing on a Raspberry Pi (no GRUB, no x86 packages, no PCI GPU, Debian not Ubuntu)
pattern='update-grub|/etc/default/grub|grub\.d/|GRUB_[A-Z_]+=|rd\.overlay|intel_pstate|intel_idle|options i915|kiosk-i915|_amd64\.deb|arch=amd64|xtradeb|add-apt-repository|ubuntu-drivers|kdump-tools|dracut -f'

# the platform layer itself, the PC installer, and files that only describe these things
allowed='^(lib/platform-pc\.sh|autoinstall/|tools/lint-platform\.sh|docs/|display/xorg\.conf\.d/|.*\.md$)'

found=0
while IFS= read -r f; do
    [[ "$f" =~ $allowed ]] && continue
    [ -f "$f" ] || continue
    # code lines only: skip comment lines and lines marked as fine on every platform
    hits="$(grep -nE "$pattern" "$f" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*#' | grep -v '# platform-ok' || true)"
    [ -n "$hits" ] || continue
    while IFS= read -r h; do echo "$f:$h"; done <<<"$hits"
    found=1
done < <(git ls-files 2>/dev/null || find . -type f -not -path './.git/*' | sed 's#^\./##')

if [ "$found" = 1 ]; then
    echo "lint-platform: platform-specific code outside lib/platform-pc.sh (see the header of $0)" >&2
    exit 1
fi
echo "lint-platform: ok"
