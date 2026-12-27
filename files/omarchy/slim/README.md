# Omarchy desktop memory slimming (2026-12-27)

Goal: reduce desktop resident memory (PSS) to lower memory-pressure triggered
kernel hangs. Baseline before: osborn user PSS ~1186 MB (all processes 1333 MB):
quickshell omarchy shell 472 MB, quickshell ripple overlay 144 MB, Hyprland 130,
fcitx5 80, journalctl crash-watch 38, Xwayland 36, wireplumber 34, indicator.py
26, portals (incl. gnome 40), ...

Applied changes (all reversible, backups `*.bak-osborn` / `*.orig-osborn`):

1. `~/.config/xdg-desktop-portal/hyprland-portals.conf`:
   `FileChooser=gnome;gtk` -> `FileChooser=gtk` (no xdg-desktop-portal-gnome).
2. Touch ripple: replace Quickshell overlay + Python `osborn-touchd` with native
   `/usr/local/bin/osborn-ripple` (Rust; source in
   `files/omarchy/touch-feedback/ripple/`); `autostart.lua` launches the binary.
3. `/usr/share/omarchy/bin/omarchy-launch-shell`: add `MALLOC_ARENA_MAX=2` to
   the quickshell env; `~/.config/omarchy/shell.json`: remove
   `omarchy.system-update` and `omarchy.agents` bar widgets.
4. `~/.config/hypr/hyprland.lua`: `hl.config({ xwayland = { enabled = false } })`
   (no X11 apps; takes effect on next Hyprland start).
5. Mask user unit `omarchy-crash-watch.service` (drops the resident
   `journalctl -f -o json` ~38 MB).

Run: `bash files/omarchy/slim/apply-slim.sh` (root; it patches configs as
root then chowns to osborn; needs the osborn-ripple binary already installed in
/usr/local/bin).
