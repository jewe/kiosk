# Kiosk core: notes for Claude

This repo is the core of the kiosk system and runs on two platforms:
- **pc**: x86, Ubuntu Server, GRUB (hooks in `lib/platform-pc.sh`, the default)
- **pi**: Raspberry Pi 3/4/5, Raspberry Pi OS Lite 64-bit, via the platform repo `jewe/kiosk-pi`
  (local clone `../kiosk-pi`, on devices `/opt/kiosk-platform`; it is the second folder of `kiosk.code-workspace`)

## Rules for every change
- Features go into this repo only. kiosk-pi holds just the Pi side of the platform hooks, its own
  setup modules (`core/NN_*.sh`, same name replaces the core module), services and the SD image builder.
- Anything that touches the boot loader / kernel command line, GPU vendor specifics, browser packages,
  distribution-only tools (add-apt-repository, ubuntu-drivers, kdump) or x86 packages goes through a
  `platform_*` hook (list at the top of `lib/platform-pc.sh`). `tools/lint-platform.sh` runs in the
  pre-commit hook and fails on such code elsewhere; `# platform-ok` marks a line that is fine on every platform.
- A new hook, or a changed hook contract, needs the Pi implementation in `../kiosk-pi/platform.sh` in the same
  session, and kiosk-pi's `REQUIRES` raised to the core version that introduced it.
- Kernel arguments: `platform_cmdline_set <group> [arg...]` (`-word` removes a word, no args drop the group).
  Never edit `/etc/default/grub` or `cmdline.txt` directly.
- When a feature behaves differently on the Pi (no Chrome on ARM, Pi 3 has 1 GB RAM, Pi 5 has no H.264
  hardware decode), say so in the commit message and in kiosk-pi's README.
- Changes must stay generic: an installed disk or SD card must boot in another machine of the same platform.
