-- Extra autostart processes.
-- o.launch_on_start("my-service")

-- On-screen keyboard: omarchy-osk (aarch64 port under /opt/omarchy-osk, see
-- docs/15-omarchy-osk.md). It sends key events through zwp_virtual_keyboard_v1
-- (so fcitx5 pinyin works, and without --auto it does not take Hyprland's
-- input-method slot). Started hidden; the left-side Smart key toggles it via
-- osborn-smartkey.service (short press -> SIGRTMIN to omarchy-oskd, long press
-- -> toggle fcitx5 pinyin/keyboard-us).
o.launch_on_start("sh -c 'exec /usr/local/bin/omarchy-osk --hidden'")

-- Chinese input method (fcitx5). squeekboard is not started, so fcitx5
-- waylandim gets Hyprland's input-method slot (works for text-input-v3
-- clients such as foot); GTK/Qt apps use GTK_IM_MODULE/QT_IM_MODULE=fcitx5.
o.launch_on_start("fcitx5 -d")

-- Touch tap feedback: native click-through ripple overlay (Rust, wayland-client +
-- wl_shm + wlr-layer-shell). Reads touchscreen evdev directly and maps with the
-- current output rotation/scale; replaces the quickshell overlay + osborn-touchd.
-- See files/omarchy/touch-feedback/ripple/ and docs/15-omarchy-osk.md.
o.launch_on_start("/usr/local/bin/osborn-ripple")
